#!/usr/bin/env python3
"""ForgeSwift launch stability gate (simulator, no app changes, no UI test target).

Scenarios, each on a freshly installed app:
  cold          fresh install, cold launch
  kill_relaunch launch, SIGKILL 1s in (a crash mid-launch), cold relaunch
  prep_wedge    crash-surviving AriaForgePrep handoff flag set, then launch

Checks (thresholds in thresholds.env only):
  alive         app process exists at every checkpoint (launch crash)
  first_frame   non-blank screenshot within FIRST_FRAME_MAX_S (blank-screen hang).
                simctl time past the deadline is not a miss. A fast shot that
                is still blank at the deadline is a miss. A slow capture
                with no such proof retries the scenario once, then fails closed
  main_thread   `sample` of the main thread after main()/the run loop has
                started, every main-thread block summed: time outside the
                idle run-loop wait. A sustained window over
                MAIN_THREAD_BLOCK_MAX_S fails. The first window after a fast
                frame is the startup burst and does not fail on its own
  memory        phys_footprint peak <= MEMORY_MAX_MB, early->steady growth
                <= MEMORY_GROWTH_MAX_MB
  prep_watchdog (prep_wedge only) handoff flag no longer pending by
                PREP_WATCHDOG_S (stuck in AriaForgePrep / relaunch wedge)
  interview_held (cold only) with no input, still not onboarded at
                FRESH_INSTALL_HOLD_S (left the interview on its own)

Any failed check, or any measurement that cannot be taken, fails the gate.
"""
import json, os, plistlib, re, struct, subprocess, sys, time, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
BUNDLE = "com.forge.ForgeSwift"
OUT = os.environ.get("LAUNCH_GATE_OUT", "/tmp/launch-gate")
# Only the kernel traps themselves; wrappers (mach_msg_overwrite, mach_msg2_internal)
# sit above the trap in the same stack and would double-count idle.
IDLE_FRAMES = ("mach_msg2_trap", "mach_msg_trap")
RUNLOOP_WAIT = ("__CFRunLoopServiceMachPort", "CFRunLoopRun", "__CFRunLoopRun")


def load_thresholds():
    t = {}
    with open(os.path.join(HERE, "thresholds.env")) as fh:
        for line in fh:
            line = line.strip()
            if line and not line.startswith("#"):
                k, v = line.split("=", 1)
                t[k] = float(v)
    return t


T = load_thresholds()


def sh(*args, check=True, timeout=120, extra_env=None):
    env = None
    if extra_env:
        env = os.environ.copy()
        env.update(extra_env)
    r = subprocess.run(args, capture_output=True, text=True, timeout=timeout, env=env)
    if check and r.returncode != 0:
        raise RuntimeError(f"{' '.join(args)} -> {r.returncode}: {r.stderr.strip()}")
    return r


def simctl(*a, **kw):
    return sh("xcrun", "simctl", *a, **kw)


# ---------- PNG (8-bit RGB/RGBA, non-interlaced) ----------
def png_pixels(path, step=8, want_pixels=False):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, idat, hdr = 8, b"", None
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if typ == b"IHDR":
            hdr = struct.unpack(">IIBBBBB", body)
        elif typ == b"IDAT":
            idat += body
        pos += 12 + n
    w, h, depth, ctype, _, _, interlace = hdr
    if depth != 8 or ctype not in (2, 6) or interlace:
        raise RuntimeError(f"unsupported PNG depth={depth} ctype={ctype} interlace={interlace}")
    bpp = 4 if ctype == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    prev = bytearray(stride)
    counts, pixels, i = {}, [], 0
    for y in range(h):
        f = raw[i]; line = bytearray(raw[i + 1:i + 1 + stride]); i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        prev = line
        if y % step == 0:
            for x in range(0, w, step):
                px = bytes(line[x * bpp:x * bpp + 3])
                counts[px] = counts.get(px, 0) + 1
                pixels.append(px)
    return (counts, pixels) if want_pixels else counts


def diff_share(path_a, path_b, tol=24):
    """Share of sampled pixels that differ (any channel > tol) between two shots."""
    _, a = png_pixels(path_a, want_pixels=True)
    _, b = png_pixels(path_b, want_pixels=True)
    if len(a) != len(b) or not a:
        raise RuntimeError(f"screenshot size mismatch {len(a)} vs {len(b)}")
    d = sum(1 for p, q in zip(a, b) if max(abs(x - y) for x, y in zip(p, q)) > tol)
    return d / len(a)


def shot(udid, path, timeout=30):
    """Screenshot + downscale (sips, fast) so decoding is cheap. Returns the
    small PNG path and the monotonic time the capture FINISHED."""
    simctl("io", udid, "screenshot", "--type=png", path, timeout=timeout)
    done = time.monotonic()
    small = path[:-4] + "-small.png"
    sh("sips", "-s", "format", "png", "-Z", str(int(T["SHOT_MAX_PX"])), path, "--out", small, timeout=30)
    return small, done


def ensure_booted(udid):
    """The sim can shut down under a long xcodebuild or a hung screenshot."""
    b = simctl("boot", udid, check=False)
    if b.returncode != 0 and "Booted" not in (b.stderr or "") and "Booted" not in (b.stdout or ""):
        raise RuntimeError(f"simctl boot failed: {(b.stderr or b.stdout).strip()}")
    simctl("bootstatus", udid, "-b", timeout=300)


def summarize(path, label):
    """Text summary of a screenshot for the job log: dominant RGB + share and
    an 8x8 grid of average colours (rows top->bottom)."""
    counts, px = png_pixels(path, step=1, want_pixels=True)
    dom, n = max(counts.items(), key=lambda kv: kv[1])
    w, h = _dims(path)
    print(f"  [frame] {label}: {w}x{h} dominant rgb{tuple(dom)} share {n / len(px):.4f}")
    for gy in range(8):
        row = []
        for gx in range(8):
            acc, k = [0, 0, 0], 0
            for y in range(gy * h // 8, (gy + 1) * h // 8):
                for x in range(gx * w // 8, (gx + 1) * w // 8):
                    p = px[y * w + x]
                    acc[0] += p[0]; acc[1] += p[1]; acc[2] += p[2]; k += 1
            row.append("%02x%02x%02x" % tuple(c // max(k, 1) for c in acc))
        print("    " + " ".join(row))


def _dims(path):
    d = open(path, "rb").read(24)
    return struct.unpack(">II", d[16:24])


def dominant_share(path):
    counts = png_pixels(path)
    return max(counts.values()) / sum(counts.values())


# ---------- process probes ----------
def pid_alive(pid):
    return subprocess.run(["kill", "-0", str(pid)], capture_output=True).returncode == 0


def footprint_mb(pid):
    r = sh("footprint", str(pid), check=False, timeout=60)
    m = re.search(r"phys_footprint:\s*([\d.]+)\s*([KMG]B)", r.stdout)
    if m:
        v = float(m.group(1)); u = m.group(2)
        return v / 1024 if u == "KB" else v * 1024 if u == "GB" else v, "phys_footprint"
    rss = sh("ps", "-o", "rss=", "-p", str(pid), check=False).stdout.strip()
    if rss:
        return int(rss) / 1024, "rss(footprint unavailable)"
    raise RuntimeError(f"could not read memory for pid {pid}: {r.stderr.strip()}")


def run_sample(pid, window, path, timeout):
    """`sample` with retries; a run that never yields a file is a failure."""
    last = ""
    for attempt in range(1, int(T["SAMPLE_RETRIES"]) + 1):
        if os.path.exists(path):
            os.remove(path)
        try:
            r = sh("sample", str(pid), str(int(window)), "1", "-mayDie", "-file", path,
                   check=False, timeout=timeout)
            if os.path.exists(path) and os.path.getsize(path) > 0:
                return open(path).read()
            last = f"rc={r.returncode}: {r.stderr.strip()}"
        except subprocess.TimeoutExpired:
            subprocess.run(["pkill", "-9", "-f", f"sample {pid} "], capture_output=True)
            last = f"timed out after {timeout:.0f}s"
        print(f"    sample attempt {attempt} failed ({last})", flush=True)
        if not pid_alive(pid):
            break
    raise RuntimeError(f"sample failed after retries: {last}")


_APP_MAIN = re.compile(r"^main\s+\(in ")
_THREAD_HEADER = re.compile(
    r"^(\s*)(\d+) Thread_\d+[^\n]*(?:com\.apple\.main-thread|Main Thread)[^\n]*$",
    re.M,
)
_ANY_THREAD = re.compile(r"^\s*\d+ Thread_\d+", re.M)


class MainThreadSample(tuple):
    """(busy_seconds, total_samples, idle_samples).

    pre_main counts samples still inside dyld `start` before the app's
    main() or the run loop. They stay in the denominator so a dyld
    notification storm is not scored as an app hang, and they are not
    idle run-loop waits. blocks is how many main-thread blocks were measured.
    """

    def __new__(cls, busy, total, idle, pre_main=0, blocks=1):
        sample = tuple.__new__(cls, (busy, total, idle))
        sample.pre_main = pre_main
        sample.blocks = blocks
        return sample


def _dyld_start_frame(txt):
    return txt.startswith("start  (in dyld)") or txt.startswith("start (in dyld)")


def _block_body(rest):
    stops = []
    nxt = _ANY_THREAD.search(rest)
    if nxt:
        stops.append(nxt.start())
    for marker in ("\nTotal number", "\nSort by", "\nBinary images"):
        at = rest.find(marker)
        if at != -1:
            stops.append(at)
    end = min(stops) if stops else len(rest)
    return rest[:end]


def _rows(body):
    rows = []
    for line in body.splitlines():
        mm = re.match(r"^([\s+!:|]*)(\d+)\s+(.*)$", line)
        if mm:
            rows.append((len(mm.group(1)), int(mm.group(2)), mm.group(3)))
    return rows


def _classify_block(rows):
    """Return idle, pre_main, started (main or run loop), pure pre-main dyld."""
    has_main = any(_APP_MAIN.match(txt) for _, _, txt in rows)
    has_runloop = any(any(marker in txt for marker in RUNLOOP_WAIT) for _, _, txt in rows)
    idle = pre = leaf_n = dyld_leaf_n = 0
    stack = []
    for i, (ind, n, txt) in enumerate(rows):
        while stack and stack[-1][0] >= ind:
            stack.pop()
        stack.append((ind, txt))
        leaf = i + 1 >= len(rows) or rows[i + 1][0] <= ind
        if not leaf:
            continue
        texts = [frame for _, frame in stack]
        on_main = any(_APP_MAIN.match(frame) for frame in texts)
        on_runloop = any(any(marker in frame for marker in RUNLOOP_WAIT) for frame in texts)
        under_dyld = any(_dyld_start_frame(frame) for frame in texts)
        leaf_n += n
        if under_dyld:
            dyld_leaf_n += n
        # Only the dyld `start` branch that has not reached main() or the
        # run loop is pre-main. A dyld stall beside a live run loop, and
        # app work that is not under the `main` symbol, stay on the
        # existing busy/idle split.
        if has_main and under_dyld and not on_main and not on_runloop:
            pre += n
            continue
        if any(frame in txt for frame in IDLE_FRAMES) and any(
            any(marker in frame for marker in RUNLOOP_WAIT) for _, frame in stack[:-1]
        ):
            idle += n
    pure = (
        not has_main
        and not has_runloop
        and leaf_n > 0
        and dyld_leaf_n == leaf_n
    )
    return idle, pre, has_main or has_runloop, pure


def parse_main_thread_busy(text, window):
    """Busy seconds on the main thread for one `sample` window.

    Idle is a leaf mach_msg trap under the run loop wait. App hangs
    (semaphore / HealthKit / SwiftUI commit / dyld after main) stay busy.
    Samples from before main()/the run loop do not. Every main-thread
    block from that point on is summed; the first block alone is not the
    window. Thresholds are not applied here.
    """
    headers = list(_THREAD_HEADER.finditer(text))
    if not headers:
        raise RuntimeError("main thread not found in sample output")
    blocks = []
    for header in headers:
        total = int(header.group(2))
        body = _block_body(text[header.end():])
        idle, pre, started, pure = _classify_block(_rows(body))
        blocks.append({
            "total": total, "idle": idle, "pre": pre, "started": started, "pure": pure,
        })
    started = [block for block in blocks if block["started"]]
    # Pure pre-main dyld blocks are part of this sample window. They are not
    # busy, and they stay in the denominator. Dropping them makes a short
    # tail of `main` (ForgeSwiftApp.init during dyld) look like the whole
    # 3s window — kill_relaunch sample 0 was 55/61 × 3s = 2.70s when 963 of
    # 1024 samples were still `prepareSim`.
    if started:
        chosen = started
        # Only this path. The all-dyld return below already scores 0, and the
        # fallback scores the first block on its own.
        pure_pre_weight = sum(
            block["total"] for block in blocks if block not in started and block["pure"]
        )
    elif blocks and all(block["pure"] for block in blocks):
        # The window is the dyld synchronous-notification stall. There is
        # no app main-thread time in it, so it is not a 3s hang.
        total = sum(block["total"] for block in blocks)
        if total <= 0:
            raise RuntimeError("main thread total sample count is 0")
        return MainThreadSample(0.0, total, 0, pre_main=total, blocks=0)
    else:
        chosen = [blocks[0]]
        chosen[0] = dict(chosen[0], pre=0)
        pure_pre_weight = 0
    total = sum(block["total"] for block in chosen) + pure_pre_weight
    idle = sum(block["idle"] for block in chosen)
    pre = sum(block["pre"] for block in chosen) + pure_pre_weight
    if total <= 0:
        raise RuntimeError("main thread total sample count is 0")
    if idle > total or pre > total or idle + pre > total:
        raise RuntimeError(
            f"parser invariant broken: idle {idle} + pre_main {pre} > main-thread total {total}"
        )
    return MainThreadSample(
        (total - idle - pre) / total * window,
        total,
        idle,
        pre_main=pre,
        blocks=len(chosen),
    )


def collect_first_frame(now, capture, *, deadline, consecutive, blank_share, diff_min,
                        slow_s=None, fast_s=None, wall=None):
    """Consecutive qualifying screenshots, timed against `deadline`.

    `now()` is seconds since launch. `capture()` blocks for one screenshot
    and returns dominant, diff, and end (seconds since launch when the
    capture finished), or None when no more captures will be taken.
    A capture is qualifying when its dominant share is below `blank_share`
    and its diff vs the baseline is at least `diff_min`.

    The deadline is the product bar (FIRST_FRAME_MAX_S). A capture already
    in flight at the deadline still counts. The credited time is the finish
    of the first qualifying capture when that finish is inside the deadline,
    otherwise its start, so simctl time past the deadline is not a miss.
    Later captures may finish the consecutive run; they do not move the
    credited time past the deadline.

    Returns (frame_at or None, records, verdict). Verdict is "pass",
    "fail", or "inconclusive". A fail is a fast capture that started at or
    after the deadline and is still blank, or a consecutive run whose first
    capture started after the deadline. A slow capture with no such proof
    is inconclusive: the caller retries the scenario once. `deadline` and
    `consecutive` are not changed here.
    """
    if slow_s is None:
        slow_s = T["SHOT_SLOW_S"]
    if fast_s is None:
        fast_s = T["SHOT_FAST_S"]
    if wall is None:
        wall = T["FIRST_FRAME_WALL_S"]
    need = int(consecutive)
    records = []
    streak = 0
    anchor = None
    frame_at = None
    verdict = "inconclusive"
    proof_taken = False
    while True:
        start = now()
        if start >= wall:
            break
        # One shot at or after the deadline can prove a blank screen. It is
        # not a second chance to pass a frame that was never up in time,
        # except as the confirmation of a run that already started in time.
        if start >= deadline and streak == 0:
            if proof_taken:
                break
            proof_taken = True
        sample = capture()
        if not sample:
            break
        end = sample["end"]
        dominant = sample["dominant"]
        diff = sample["diff"]
        qualifies = dominant < blank_share and diff >= diff_min
        duration = end - start
        records.append({
            "start": start,
            "end": end,
            "dominant": dominant,
            "diff": diff,
            "qualifies": qualifies,
            "duration": duration,
            "path": sample.get("path"),
        })
        if not qualifies:
            streak = 0
            anchor = None
            # Fast and late and still the springboard: the app missed the bar.
            # A capture slower than SHOT_SLOW_S is simctl, so it retries
            # instead of failing. SHOT_FAST_S stays below SHOT_SLOW_S.
            if start >= deadline and duration <= fast_s and duration <= slow_s:
                verdict = "fail"
                frame_at = None
                break
            continue
        streak += 1
        if streak == 1:
            # Finish time once the screenshot returned inside the window.
            # A capture still in flight at the deadline is credited at its
            # start, which is inside the window; the return time is simctl.
            anchor = end if end <= deadline else start
        if streak >= need:
            if anchor <= deadline:
                frame_at = anchor
                verdict = "pass"
            else:
                frame_at = None
                verdict = "fail"
            break
        # One qualifying frame, including one slower than SHOT_SLOW_S, is
        # not a pass and not a proven miss.
    return frame_at, records, verdict


def needs_main_thread_resample(busy, total, *, min_samples, marginal_low, marginal_high):
    """A coarse reading near the 2s line is taken again. The line is not moved."""
    return marginal_low <= busy <= marginal_high and total < min_samples


def judge_main_thread(windows, first_frame_s, *, limit, min_samples, marginal_low,
                      marginal_high, startup_frame_s):
    """Decide the main-thread check from sampled windows.

    `windows` is in order, each with index, busy, total. A window over
    `limit` is a hitch, except a coarse reading inside the marginal band
    (that one is re-sampled before it gets here, and if it is still coarse
    it is not a proven hitch).

    A lone window 0 after a first frame faster than `startup_frame_s` is the
    startup burst: it is reported and does not fail. A later hitch, or two
    consecutive hitches, fails. `limit` is not changed here.
    """
    def over_limit(window):
        return window["busy"] > limit

    def proven_hitch(window):
        # Over the line, and either clearly past the resample band or backed
        # by enough samples. A coarse reading still inside the band is not
        # a proven hitch on its own.
        if not over_limit(window):
            return False
        return window["busy"] > marginal_high or window["total"] >= min_samples

    ordered = sorted(windows, key=lambda window: window["index"])
    overs = [window for window in ordered if over_limit(window)]
    consecutive = any(
        overs[i]["index"] + 1 == overs[i + 1]["index"]
        for i in range(len(overs) - 1)
    )
    proven = [window for window in ordered if proven_hitch(window)]
    fast_frame = first_frame_s is not None and first_frame_s < startup_frame_s
    startup = (
        not consecutive
        and len(proven) == 1
        and proven[0]["index"] == 0
        and fast_frame
    )
    later = [window for window in proven if window["index"] > 0]
    if consecutive or later or (proven and not startup):
        reason = consecutive and not later
        worst = max(overs if reason else proven, key=lambda window: window["busy"])
        measured = (
            f"window {worst['index']} {worst['busy']:.2f}s busy "
            f"(samples {worst['total']}) per {T['SAMPLE_WINDOW_S']:.0f}s window"
        )
        return False, measured
    if startup:
        others = [window["busy"] for window in ordered if window["index"] != 0]
        worst_busy = max(others) if others else 0.0
        burst = proven[0]
        measured = (
            f"worst {worst_busy:.2f}s busy per {T['SAMPLE_WINDOW_S']:.0f}s window"
            f"; window 0 startup {burst['busy']:.2f}s not counted "
            f"(first frame {first_frame_s:.2f}s)"
        )
        return True, measured
    worst_busy = max((window["busy"] for window in ordered), default=0.0)
    measured = f"worst {worst_busy:.2f}s busy per {T['SAMPLE_WINDOW_S']:.0f}s window"
    return True, measured


def first_frame_inconclusive(result):
    return any(
        check.get("check") == "first_frame" and check.get("verdict") == "inconclusive"
        for check in result.get("checks", [])
    )


def conclude_inconclusive_first_frame(result):
    """A second inconclusive first frame is a failed measurement, not a pass."""
    for check in result.get("checks", []):
        if check.get("check") == "first_frame" and check.get("verdict") == "inconclusive":
            check["ok"] = False
            check["verdict"] = "fail"
            check["measured"] = "inconclusive after retry: " + check["measured"]
    return result


def resolve_scenario(run, name):
    """Run a scenario, and once more when the first frame could not be judged."""
    result = run(name)
    retries = int(T["FIRST_FRAME_RETRIES"])
    while first_frame_inconclusive(result) and retries > 0:
        retries -= 1
        print(f"== scenario {name} retry (first frame inconclusive)", flush=True)
        result = run(name)
    if first_frame_inconclusive(result):
        result = conclude_inconclusive_first_frame(result)
    return result


def main_thread_busy_s(pid, window, tag, timeout):
    path = f"{OUT}/sample-{tag}.txt"
    last_err = "main thread not found in sample output"
    for attempt in range(1, int(T["SAMPLE_RETRIES"]) + 1):
        text = run_sample(pid, window, f"{path}.{attempt}", timeout)
        try:
            return parse_main_thread_busy(text, window)
        except RuntimeError as e:
            if "main thread not found" not in str(e):
                raise
            last_err = str(e)
            print(f"    sample parse attempt {attempt} failed ({last_err})", flush=True)
            if not pid_alive(pid):
                raise RuntimeError(last_err)
    raise RuntimeError(last_err)


# ---------- scenario ----------
def fresh_install(udid, app):
    ensure_booted(udid)
    simctl("terminate", udid, BUNDLE, check=False)
    simctl("uninstall", udid, BUNDLE, check=False)
    try:
        simctl("install", udid, app)
    except RuntimeError as e:
        if "Shutdown" not in str(e) and "Current state" not in str(e):
            raise
        ensure_booted(udid)
        simctl("install", udid, app)


def launch(udid, env=None):
    # simctl launch has no --env flag (that token is parsed as the device
    # UDID). Child process variables must be prefixed SIMCTL_CHILD_.
    # Do not inject FORGE_LAUNCH_LIGHT_ROOT — the app must meet the
    # first-frame / main-thread limits on the real launch path.
    extra = dict(env or {})
    extra_env = {f"SIMCTL_CHILD_{key}": str(value) for key, value in extra.items()}
    out = simctl("launch", udid, BUNDLE, extra_env=extra_env).stdout
    m = re.search(r":\s*(\d+)", out)
    if not m:
        raise RuntimeError(f"no pid from simctl launch: {out!r}")
    return int(m.group(1)), time.monotonic()


def app_data_container(udid):
    r = simctl("get_app_container", udid, BUNDLE, "data")
    path = r.stdout.strip()
    if not path:
        raise RuntimeError("get_app_container returned empty path")
    return path


def prefs_plist(udid):
    return os.path.join(app_data_container(udid), "Library", "Preferences", f"{BUNDLE}.plist")


def _load_prefs(path):
    if not os.path.isfile(path):
        return {}
    try:
        with open(path, "rb") as fh:
            data = plistlib.load(fh)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def plist_write_bool(udid, key, value):
    # Dotted UserDefaults keys are literal key names. plutil -replace
    # treats dots as a key path and fails with "Key path not found".
    path = prefs_plist(udid)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    data = _load_prefs(path)
    data[key] = bool(value)
    with open(path, "wb") as fh:
        plistlib.dump(data, fh)


def plist_read(udid, key):
    data = _load_prefs(prefs_plist(udid))
    if key not in data:
        return None
    val = data[key]
    if isinstance(val, bool):
        return "true" if val else "false"
    return str(val)


def pref_is_true(value):
    return (value or "").strip().lower() in ("1", "true", "yes")


def defaults_read(udid, key):
    # The app writes UserDefaults into its data-container plist.
    # `simctl spawn defaults` can keep the pre-launch YES the harness
    # wrote. Prefer the plist the process actually flushed.
    boxed = plist_read(udid, key)
    if boxed is not None:
        return boxed
    r = simctl("spawn", udid, "defaults", "read", BUNDLE, key, check=False)
    return r.stdout.strip() if r.returncode == 0 else None


def wait_fresh_install_held(udid, pid, el):
    """Fresh install, no input: wait past the app's 60s prep watchdog, then
    read the onboarded flag the app flushes to its container plist. True
    means the app left the interview on its own (run 46490507866)."""
    while el() < T["FRESH_INSTALL_HOLD_S"] and pid_alive(pid):
        time.sleep(1)
    alive = pid_alive(pid)
    onboarded = defaults_read(udid, "forge.onboarding.completed")
    ok = alive and not pref_is_true(onboarded)
    return ok, f"forge.onboarding.completed={onboarded} at {el():.0f}s, alive={alive}"


def write_prep_wedge_flags(udid):
    # Write the handoff into the same plist UserDefaults.standard reads.
    plist_write_bool(udid, "forge.onboarding.interviewComplete", True)
    plist_write_bool(udid, "forge.onboarding.completed", False)
    plist_write_bool(udid, "forge.auth.session.v1", True)
    simctl("spawn", udid, "defaults", "write", BUNDLE, "forge.onboarding.interviewComplete", "-bool", "YES")
    simctl("spawn", udid, "defaults", "write", BUNDLE, "forge.onboarding.completed", "-bool", "NO")
    simctl("spawn", udid, "defaults", "write", BUNDLE, "forge.auth.session.v1", "-bool", "YES")


def run_scenario(name, udid, app):
    res = {"scenario": name, "checks": []}

    def check(cname, ok, measured, limit, verdict=None):
        item = {"check": cname, "ok": bool(ok), "measured": measured, "limit": limit}
        if verdict:
            item["verdict"] = verdict
        res["checks"].append(item)
        if ok:
            label = "PASS"
        elif verdict == "inconclusive":
            label = "INCONCLUSIVE"
        else:
            label = "FAIL"
        print(f"  [{label}] {name}/{cname}: {measured} (limit {limit})", flush=True)

    fresh_install(udid, app)
    if name == "kill_relaunch":
        pid, _ = launch(udid)
        time.sleep(1)
        subprocess.run(["kill", "-9", str(pid)])
        time.sleep(2)
    if name == "prep_wedge":
        write_prep_wedge_flags(udid)

    # Baseline: the screen with the app NOT running (terminate + settle), so a
    # leftover image from a previous/killed launch can't count as the frame.
    simctl("terminate", udid, BUNDLE, check=False)
    time.sleep(T["BASELINE_SETTLE_S"])
    base, _ = shot(udid, f"{OUT}/{name}-baseline.png")
    if dominant_share(base) >= T["BLANK_DOMINANT_SHARE"]:
        raise RuntimeError("baseline screenshot is blank; cannot tell app frame apart")

    # prep_wedge flags live in the app-container plist (write_prep_wedge_flags).
    # The app runs the real 45–55s hold; there is no env shortcut.
    pid, t0 = launch(udid)
    el = lambda: time.monotonic() - t0

    # first frame: FIRST_FRAME_CONSECUTIVE consecutive captures that are
    # non-blank AND >= FRAME_DIFF_MIN_SHARE changed vs baseline. The deadline
    # is when a capture may start. A capture already in flight at the
    # deadline still counts, and the credited time stays <= FIRST_FRAME_MAX_S.
    def capture():
        small, done = shot(udid, f"{OUT}/{name}-frame.png")
        return {
            "dominant": dominant_share(small),
            "diff": diff_share(base, small),
            "end": done - t0,
            "path": small,
        }

    frame_at, frames, frame_verdict = collect_first_frame(
        el,
        capture,
        deadline=T["FIRST_FRAME_MAX_S"],
        consecutive=T["FIRST_FRAME_CONSECUTIVE"],
        blank_share=T["BLANK_DOMINANT_SHARE"],
        diff_min=T["FRAME_DIFF_MIN_SHARE"],
    )
    for i, rec in enumerate(frames, 1):
        print(
            f"  [frame] {name} capture {i}: start {rec['start']:.2f}s "
            f"end {rec['end']:.2f}s duration {rec['end'] - rec['start']:.2f}s "
            f"dominant {rec['dominant']:.3f} diff {rec['diff']:.3f} "
            f"qualify={'yes' if rec['qualifies'] else 'no'}",
            flush=True,
        )
        if rec.get("path"):
            summarize(rec["path"], f"{name} capture {i} @{rec['end']:.1f}s")
    summarize(base, f"{name} baseline")
    share = frames[-1]["dominant"] if frames else None
    diff = frames[-1]["diff"] if frames else None
    check("alive@first_frame", pid_alive(pid), f"pid {pid}", "alive")
    frame_ok = frame_verdict == "pass" and frame_at is not None and frame_at <= T["FIRST_FRAME_MAX_S"]
    if frame_ok:
        frame_measured = (
            f"{frame_at:.2f}s x{int(T['FIRST_FRAME_CONSECUTIVE'])} frames "
            f"(diff vs baseline {diff:.2f}, dominant {share:.3f})"
        )
    elif frame_verdict == "inconclusive":
        frame_measured = (
            f"inconclusive after {el():.1f}s "
            f"(slow capture, no fast blank proof, diff {diff}, dominant {share})"
        )
    else:
        frame_measured = f"no app frame after {el():.1f}s (diff {diff}, dominant {share})"
    check(
        "first_frame",
        frame_ok,
        frame_measured,
        f"<= {T['FIRST_FRAME_MAX_S']}s, non-blank, >= {T['FRAME_DIFF_MIN_SHARE']} changed vs baseline",
        verdict=frame_verdict if frame_ok or frame_verdict == "inconclusive" else "fail",
    )
    if not pid_alive(pid):
        return res

    early, src = footprint_mb(pid)
    windows = []
    for w in range(int(T["SAMPLE_WINDOWS"])):
        if not pid_alive(pid):
            break
        tmo = T["SAMPLE_TIMEOUT_COLD_S"] if (name == "cold" and w == 0) else T["SAMPLE_TIMEOUT_S"]
        measured = main_thread_busy_s(pid, T["SAMPLE_WINDOW_S"], f"{name}-{w}", tmo)
        busy, total, idle = measured
        if needs_main_thread_resample(
            busy, total,
            min_samples=T["MAIN_THREAD_MIN_SAMPLES"],
            marginal_low=T["MAIN_THREAD_MARGINAL_LOW_S"],
            marginal_high=T["MAIN_THREAD_MARGINAL_HIGH_S"],
        ):
            print(
                f"    sample {w}: {busy:.2f}s on {total} samples is inside "
                f"{T['MAIN_THREAD_MARGINAL_LOW_S']:.1f}-{T['MAIN_THREAD_MARGINAL_HIGH_S']:.1f}s; re-sampling",
                flush=True,
            )
            measured = main_thread_busy_s(pid, T["SAMPLE_WINDOW_S"], f"{name}-{w}-resample", tmo)
            busy, total, idle = measured
        windows.append({"index": w, "busy": busy, "total": total, "idle": idle})
        print(
            f"    sample {w}: main busy {busy:.2f}s "
            f"(samples total={total} idle={idle} "
            f"pre_main={getattr(measured, 'pre_main', 0)} "
            f"blocks={getattr(measured, 'blocks', 1)})"
        )
    thread_ok, thread_measured = judge_main_thread(
        windows,
        frame_at,
        limit=T["MAIN_THREAD_BLOCK_MAX_S"],
        min_samples=T["MAIN_THREAD_MIN_SAMPLES"],
        marginal_low=T["MAIN_THREAD_MARGINAL_LOW_S"],
        marginal_high=T["MAIN_THREAD_MARGINAL_HIGH_S"],
        startup_frame_s=T["STARTUP_FRAME_S"],
    )
    check(
        "main_thread",
        thread_ok and pid_alive(pid) and bool(windows),
        thread_measured,
        f"<= {T['MAIN_THREAD_BLOCK_MAX_S']}s sustained",
    )

    while el() < T["MEMORY_STEADY_AT_S"] and pid_alive(pid):
        time.sleep(1)
    check("alive@steady", pid_alive(pid), f"{el():.0f}s", "alive")
    if pid_alive(pid):
        steady, _ = footprint_mb(pid)
        peak = max(early, steady)
        check("memory_peak", peak <= T["MEMORY_MAX_MB"], f"{peak:.0f}MB ({src})", f"<= {T['MEMORY_MAX_MB']:.0f}MB")
        check("memory_growth", steady - early <= T["MEMORY_GROWTH_MAX_MB"],
              f"{early:.0f}->{steady:.0f}MB", f"<= +{T['MEMORY_GROWTH_MAX_MB']:.0f}MB")

    if name == "prep_wedge":
        pending = True
        while el() < T["PREP_WATCHDOG_S"]:
            ic = defaults_read(udid, "forge.onboarding.interviewComplete")
            ob = defaults_read(udid, "forge.onboarding.completed")
            pending = pref_is_true(ic) and not pref_is_true(ob)
            if not pending:
                break
            time.sleep(2)
        check("prep_watchdog", not pending and pid_alive(pid),
              f"{'still in AriaForgePrep' if pending else 'left prep'} at {el():.0f}s, alive={pid_alive(pid)}",
              f"left prep by {T['PREP_WATCHDOG_S']:.0f}s")
    if name == "cold":
        held, measured = wait_fresh_install_held(udid, pid, el)
        check("interview_held", held, measured,
              f"not onboarded at {T['FRESH_INSTALL_HOLD_S']:.0f}s with no input")
    simctl("io", udid, "screenshot", f"{OUT}/{name}-end.png", check=False)
    simctl("terminate", udid, BUNDLE, check=False)
    return res


def main():
    udid, app = sys.argv[1], sys.argv[2]
    os.makedirs(OUT, exist_ok=True)
    # The sim can be shut down under us during the long build; boot here.
    # "already booted" is the only boot error tolerated; bootstatus must pass.
    ensure_booted(udid)
    def once(name):
        print(f"== scenario {name}", flush=True)
        try:
            return run_scenario(name, udid, app)
        except Exception as e:  # a measurement we cannot take is a failure
            print(f"  [FAIL] {name}/harness: {e}")
            return {"scenario": name, "checks": [{"check": "harness", "ok": False, "measured": str(e), "limit": "measurable"}]}

    results, ok = [], True
    for name in ("cold", "kill_relaunch", "prep_wedge"):
        r = resolve_scenario(once, name)
        results.append(r)
        ok &= all(c["ok"] for c in r["checks"])
    json.dump({"thresholds": T, "results": results}, open(f"{OUT}/results.json", "w"), indent=2)
    summ = os.environ.get("GITHUB_STEP_SUMMARY")
    if summ:
        with open(summ, "a") as f:
            f.write("## Launch stability gate\n\n| scenario | check | result | measured | limit |\n|---|---|---|---|---|\n")
            for r in results:
                for c in r["checks"]:
                    f.write(f"| {r['scenario']} | {c['check']} | {'✅' if c['ok'] else '❌'} | {c['measured']} | {c['limit']} |\n")
    if not ok:
        print("::error::Launch stability gate failed — see table above / results.json")
        sys.exit(1)
    print("Launch stability gate passed.")


if __name__ == "__main__":
    main()
