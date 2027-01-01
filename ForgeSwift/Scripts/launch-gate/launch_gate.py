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
  cpu_steady    whole-process CPU of the settled app over CPU_WINDOW_S, as a
                share of one core, <= CPU_STEADY_MAX_PCT (runaway loop,
                busy background thread). The window is monotonic. A missing
                or backwards reading fails the check. If the app is already
                dead at the steady point, the check fails instead of being skipped
  data_size     app data container size <= DATA_MAX_MB (runaway caches, logs).
                Sized even when the process has already exited
  bundle_size   installed .app size <= BUNDLE_MAX_MB (models/assets added).
                Sized even when the process has already exited
  prep_watchdog (prep_wedge only) handoff flag no longer pending by
                PREP_WATCHDOG_S of app time (stuck in AriaForgePrep). The
                flag is read even when the gate clock is already past that
                limit. A logged "prep watchdog exit elapsed=" is the app
                clock and wins over the plist stamp. An unreadable flag fails.
  interview_held (cold only) with no input, still not onboarded at
                FRESH_INSTALL_HOLD_S (left the interview on its own)

Any failed check, or any measurement that cannot be taken, fails the gate.
"""
import json, math, os, plistlib, re, struct, subprocess, sys, tempfile, threading, time, zlib
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
BUNDLE = "com.forge.ForgeSwift"
OUT = os.environ.get("LAUNCH_GATE_OUT", os.path.join(tempfile.gettempdir(), "launch-gate"))
# Only the kernel traps themselves; wrappers (mach_msg_overwrite, mach_msg2_internal)
# sit above the trap in the same stack and would double-count idle.
IDLE_FRAMES = ("mach_msg2_trap", "mach_msg_trap")
RUNLOOP_WAIT = ("__CFRunLoopServiceMachPort", "CFRunLoopRun", "__CFRunLoopRun")
# How often prep_wedge re-reads the handoff flag. Not a pass/fail threshold;
# PREP_WATCHDOG_S is still the only prep limit, and it is app time.
PREP_FLAG_POLL_S = 2.0
PREP_INTERVIEW_KEY = "forge.onboarding.interviewComplete"
PREP_ONBOARDED_KEY = "forge.onboarding.completed"
PREP_EXIT_KEY = "forge.prep.watchdog.exitElapsed"
_PREP_EXIT_RE = re.compile(r"prep watchdog exit elapsed=(\d+(?:\.\d+)?)s")
# prep.watchdog only. The rest of com.forge.aria (kokoro, audio) stays out
# of the gate artifact. print() lines have no subsystem, so the message
# text is the second arm.
_APP_LOG_PREDICATE = (
    '(subsystem == "com.forge.aria" AND category == "prep.watchdog")'
    ' OR eventMessage CONTAINS "prep watchdog"'
)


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


def gatewall(scenario, event):
    """UTC wall clock with milliseconds. Print-only; callers record timing first."""
    now = datetime.now(timezone.utc)
    stamp = now.strftime("%Y-%m-%dT%H:%M:%S.") + f"{now.microsecond // 1000:03d}Z"
    print(f"[GATEWALL] {scenario} {event} {stamp}", flush=True)


def shot(udid, path, timeout=30, scenario="", capture=""):
    """Screenshot + downscale (sips, fast) so decoding is cheap. Returns the
    small PNG path and the monotonic time the capture FINISHED."""
    gatewall(scenario, f"{capture} screenshot_start")
    simctl("io", udid, "screenshot", "--type=png", path, timeout=timeout)
    done = time.monotonic()
    gatewall(scenario, f"{capture} screenshot_end")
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


def parse_cputime_s(text):
    """`ps -o cputime=` -> seconds. Accepts [[H:]M:]S[.cc] and `D-H:M:S`."""
    t = text.strip()
    if not t:
        raise ValueError("empty cputime")
    days = 0
    if "-" in t:
        d, t = t.split("-", 1)
        days = int(d)
    parts = [float(x) for x in t.split(":")]
    if not 1 <= len(parts) <= 3:
        raise ValueError(f"unrecognised cputime {text!r}")
    secs = 0.0
    for p in parts:
        secs = secs * 60 + p
    return days * 86400 + secs


def cpu_time_s(pid):
    r = sh("ps", "-o", "cputime=", "-p", str(pid), check=False)
    if r.returncode != 0 or not r.stdout.strip():
        raise RuntimeError(
            f"could not read cpu time for pid {pid}: {r.stderr.strip() or r.stdout.strip()}"
        )
    return parse_cputime_s(r.stdout)


# `ps` prints cputime in centiseconds. A dip of a few ticks is rounding.
_CPU_TIME_BACKSTEP_S = 0.05


def cpu_pct(cpu_delta_s, wall_delta_s):
    """Share of ONE core used over the window (100 = one core fully busy)."""
    if wall_delta_s <= 0:
        raise ValueError("non-positive wall window")
    if cpu_delta_s < 0:
        if cpu_delta_s < -_CPU_TIME_BACKSTEP_S:
            raise ValueError(f"cpu time went backwards by {-cpu_delta_s:.3f}s")
        cpu_delta_s = 0.0
    return 100.0 * cpu_delta_s / wall_delta_s


def measure_cpu_pct(pid, window_s, sleep=time.sleep, now=time.monotonic):
    """CPU share of one core across a monotonic window, and the window length.

    `now` is monotonic so a wall-clock step cannot shrink the window and hide
    a busy process. Raises RuntimeError if the process exits or `ps` fails,
    and ValueError if the reading itself is unusable.
    """
    c0 = cpu_time_s(pid)
    w0 = now()
    sleep(window_s)
    if not pid_alive(pid):
        raise RuntimeError("app exited during the CPU window")
    c1 = cpu_time_s(pid)
    wall = now() - w0
    return cpu_pct(c1 - c0, wall), wall


def dir_size_mb(path):
    """On-disk size of a file or directory tree, in MB (`du -sk`)."""
    r = sh("du", "-sk", path, check=False, timeout=120)
    m = re.match(r"\s*(\d+)", r.stdout)
    if r.returncode != 0 or not m:
        raise RuntimeError(f"could not size {path}: {r.stderr.strip() or r.stdout.strip()}")
    return int(m.group(1)) / 1024


def app_container(udid, kind):
    """`simctl get_app_container` path for BUNDLE; kind is 'app' or 'data'."""
    r = simctl("get_app_container", udid, BUNDLE, kind, check=False)
    path = r.stdout.strip()
    # An error string on stdout must not be handed to `du` (that would size
    # the wrong place and could pass the budget).
    if r.returncode != 0 or not path.startswith("/"):
        raise RuntimeError(f"no {kind} container for {BUNDLE}: {r.stderr.strip() or path}")
    return path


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
    """A coarse reading near the limit is taken again. The line is not moved."""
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


def launch(udid, env=None, scenario="", event="launch_returned"):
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
    launched_at = time.monotonic()
    gatewall(scenario, event)
    return int(m.group(1)), launched_at


def app_data_container(udid):
    r = simctl("get_app_container", udid, BUNDLE, "data")
    path = r.stdout.strip()
    if not path:
        raise RuntimeError("get_app_container returned empty path")
    return path


def prep_flag_pending(interview_complete, onboarded):
    """Still in AriaForgePrep: interview handoff set, onboarding not completed."""
    return pref_is_true(interview_complete) and not pref_is_true(onboarded)


def _fmt_seconds(value):
    text = f"{float(value):.3f}".rstrip("0").rstrip(".")
    return text or "0"


def _coerce_elapsed(value):
    """App-time seconds from a plist value. NaN, inf, and negatives are not times."""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        number = float(value)
    else:
        text = str(value).strip()
        if not text:
            return None
        try:
            number = float(text)
        except ValueError:
            return None
    if not math.isfinite(number) or number < 0:
        return None
    return number


def _pref_text(value):
    if value is None:
        return None
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value).strip()


def _write_json(path, payload):
    directory = os.path.dirname(path)
    if directory:
        os.makedirs(directory, exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, indent=2)
        fh.write("\n")


def parse_prep_watchdog_exit_elapsed(log_text):
    """Last `prep watchdog exit elapsed=` in the app log, in app seconds.

    `prep watchdog timer fired elapsed=` and the no-handoff line are not
    this exit. The app writes the same sentence from os.Logger and print.
    """
    if not log_text:
        return None
    found = _PREP_EXIT_RE.findall(log_text)
    if not found:
        return None
    return float(found[-1])


def read_prep_flag(udid, plist_path=None):
    """Read the AriaForgePrep handoff from the app container plist only.

    `simctl spawn defaults read` is not consulted. It can keep the YES
    `write_prep_wedge_flags` wrote before launch, and that YES would look
    like the app was still in prep. A missing file, a parse error, or a
    plist with neither the interview key nor an exit stamp is unreadable.
    An explicit false in the plist is a real observation that prep was left.
    """
    data = None
    error = None
    path = plist_path
    if path is None:
        try:
            path = prefs_plist(udid)
        except Exception as exc:
            path = None
            error = f"prep flag unreadable: {exc}"

    if path is not None and os.path.isfile(path):
        try:
            with open(path, "rb") as fh:
                loaded = plistlib.load(fh)
            if isinstance(loaded, dict):
                data = loaded
            else:
                error = "prep flag unreadable: prefs plist is not a dict"
        except Exception as exc:
            error = f"prep flag unreadable: {exc}"
    elif error is None:
        error = "prep flag unreadable: prefs plist missing"

    if data is None:
        return {
            "readable": False,
            "interviewComplete": None,
            "onboarded": None,
            "pending": None,
            "exitElapsed": None,
            "error": error or "prep flag unreadable",
        }

    interview = _pref_text(data[PREP_INTERVIEW_KEY]) if PREP_INTERVIEW_KEY in data else None
    onboarded = _pref_text(data[PREP_ONBOARDED_KEY]) if PREP_ONBOARDED_KEY in data else None
    exit_elapsed = _coerce_elapsed(data[PREP_EXIT_KEY]) if PREP_EXIT_KEY in data else None
    if interview is None and exit_elapsed is None:
        return {
            "readable": False,
            "interviewComplete": None,
            "onboarded": onboarded,
            "pending": None,
            "exitElapsed": None,
            "error": "prep flag unreadable: interview flag missing",
        }
    return {
        "readable": True,
        "interviewComplete": interview,
        "onboarded": onboarded,
        "pending": prep_flag_pending(interview, onboarded),
        "exitElapsed": exit_elapsed,
        "error": None,
    }


def judge_prep_watchdog(*, gate_elapsed, flag, log_text, alive, limit, timeline=None):
    """Decide prep_watchdog.

    `limit` is app time (PREP_WATCHDOG_S). `gate_elapsed` is only the
    harness clock since `simctl launch`. A gate clock already past the
    limit does not mean the app was still in prep.

    The logged `prep watchdog exit elapsed=` wins over the plist stamp
    `forge.prep.watchdog.exitElapsed`. Those are the only app-time clocks.
    The 24s fail-open, the 55s cap, and normal completion write neither,
    so a cleared final read passes with no stamp.

    `timeline` is the gate-clock sample log. Its offsets are not compared
    to `limit`. A pending sample at gate time >= 60s does not fail a
    final read that shows prep was left.

    A final read that is still pending fails once the harness poll has
    reached `limit`. That is the same stop the old loop used, after the
    flag has actually been read. It is not a timeline comparison.

    If the flag cannot be read and the log has no exit, the check fails
    closed. A logged exit still decides when the flag is unreadable.

    Returns (ok, measured). ok is None while the flag is still pending and
    the gate clock is still under `limit` — the caller keeps polling.
    """
    logged = parse_prep_watchdog_exit_elapsed(log_text)
    readable = bool(flag and flag.get("readable"))
    flag_exit = None
    pending = None
    if readable:
        flag_exit = _coerce_elapsed(flag.get("exitElapsed"))
        if flag.get("pending") is not None:
            pending = bool(flag.get("pending"))
        else:
            pending = prep_flag_pending(
                flag.get("interviewComplete"), flag.get("onboarded")
            )

    if logged is not None:
        app_exit, source = logged, "log"
    elif flag_exit is not None:
        app_exit, source = flag_exit, "flag"
    else:
        app_exit, source = None, None

    alive_bit = bool(alive)

    def finish(ok, detail):
        if ok is True and not alive_bit:
            ok = False
        return ok, f"{detail}, alive={alive_bit}"

    if app_exit is not None:
        if app_exit < limit:
            return finish(
                True,
                f"left prep at {_fmt_seconds(app_exit)}s app time ({source}), "
                f"gate {gate_elapsed:.0f}s",
            )
        return finish(
            False,
            f"still in AriaForgePrep at {_fmt_seconds(app_exit)}s app time ({source}), "
            f"gate {gate_elapsed:.0f}s",
        )

    if not readable:
        return finish(False, f"prep flag unreadable at gate {gate_elapsed:.0f}s")

    # Gate-clock samples stay in the artifact. They are not app time:
    # comparing offset_s to PREP_WATCHDOG_S failed healthy 24s/55s exits
    # whose final read had already cleared the handoff.
    _ = timeline

    if pending:
        if not alive_bit or gate_elapsed >= limit:
            return finish(
                False,
                f"still in AriaForgePrep at {gate_elapsed:.0f}s",
            )
        return None, f"pending at gate {gate_elapsed:.1f}s, alive={alive_bit}"

    return finish(True, f"left prep at gate {gate_elapsed:.0f}s")


def watch_prep_flag(
    now, read_flag, read_log, *, limit, interval, sleep, alive, timeline=None, lock=None
):
    """Read the prep flag at least once.

    Poll every `interval` while the flag is still pending and the gate
    clock is under `limit`. A gate clock that is already past `limit`
    still performs that read and does not sleep.
    """
    samples = []
    while True:
        gate_elapsed = now()
        try:
            flag = read_flag()
        except Exception as exc:
            flag = {
                "readable": False,
                "interviewComplete": None,
                "onboarded": None,
                "pending": None,
                "exitElapsed": None,
                "error": f"prep flag unreadable: {exc}",
            }
        try:
            log_text = read_log() or ""
        except Exception:
            log_text = ""
        record = prep_flag_timeline_record(gate_elapsed, flag)
        samples.append(record)
        if timeline is not None:
            if lock is None:
                timeline.append(record)
            else:
                with lock:
                    timeline.append(record)
        try:
            is_alive = bool(alive())
        except Exception:
            is_alive = False
        if lock is None:
            seen = list(timeline) if timeline is not None else list(samples)
        else:
            with lock:
                seen = list(timeline) if timeline is not None else list(samples)
        ok, measured = judge_prep_watchdog(
            gate_elapsed=gate_elapsed,
            flag=flag,
            log_text=log_text,
            alive=is_alive,
            limit=limit,
            timeline=seen,
        )
        if ok is None and is_alive and gate_elapsed < limit:
            sleep(interval)
            continue
        if ok is None:
            ok = False
            measured = f"still in AriaForgePrep at {gate_elapsed:.0f}s, alive={is_alive}"
        return {"ok": bool(ok), "measured": measured, "samples": samples}


def prep_flag_timeline_record(offset, flag):
    flag = flag or {}
    readable = bool(flag.get("readable"))
    pending = flag.get("pending") if readable else None
    if readable and pending is not None:
        pending = bool(pending)
    return {
        "offset_s": round(float(offset), 3),
        "readable": readable,
        "interviewComplete": flag.get("interviewComplete") if readable else None,
        "onboarded": flag.get("onboarded") if readable else None,
        "pending": pending,
        "exitElapsed": flag.get("exitElapsed") if readable else None,
        "error": flag.get("error"),
    }


def prep_flag_timeline_loop(el, read_flag, records, stop, interval, lock=None, path=None):
    """Sample the prep flag until `stop` is set. Writes `path` each sample."""
    while not stop.is_set():
        try:
            flag = read_flag()
        except Exception as exc:
            flag = {
                "readable": False,
                "interviewComplete": None,
                "onboarded": None,
                "pending": None,
                "exitElapsed": None,
                "error": f"prep flag unreadable: {exc}",
            }
        try:
            offset = float(el())
        except Exception:
            offset = -1.0
        record = prep_flag_timeline_record(offset, flag)
        if lock is None:
            records.append(record)
            snapshot = list(records)
        else:
            with lock:
                records.append(record)
                snapshot = list(records)
        if path:
            try:
                write_prep_flag_timeline(path, snapshot, interval)
            except Exception as exc:
                print(f"  [prep] flag timeline write failed: {exc}", flush=True)
        if stop.wait(interval):
            break


def start_prep_flag_timeline(udid, el, plist_path=None, interval=PREP_FLAG_POLL_S):
    records = []
    stop = threading.Event()
    lock = threading.Lock()
    path = os.path.join(OUT, "prep_wedge-flag-timeline.json")

    def read_flag():
        return read_prep_flag(udid, plist_path=plist_path)

    thread = threading.Thread(
        target=prep_flag_timeline_loop,
        args=(el, read_flag, records, stop, interval),
        kwargs={"lock": lock, "path": path},
        name="prep-flag-timeline",
        daemon=True,
    )
    thread.start()
    return stop, thread, records, lock


def write_prep_flag_timeline(path, records, interval):
    _write_json(path, {"interval_s": interval, "samples": list(records)})


def app_log_show_args(udid, start=None):
    """`simctl spawn log show` for the prep watchdog lines since `start`."""
    args = ["spawn", udid, "log", "show", "--info", "--style", "compact"]
    if start:
        args.extend(["--start", start])
    else:
        args.extend(["--last", "60m"])
    args.extend(["--predicate", _APP_LOG_PREDICATE])
    return args


def capture_app_log(udid, path, start=None):
    """Write the app's prep-watchdog log into a gate artifact. Returns the text."""
    directory = os.path.dirname(path)
    if directory:
        os.makedirs(directory, exist_ok=True)
    try:
        result = simctl(*app_log_show_args(udid, start), check=False, timeout=90)
        text = result.stdout or ""
        if result.returncode != 0:
            err = (result.stderr or "").strip()
            note = f"app log capture rc={result.returncode}"
            if err:
                note = f"{note}: {err}"
            if text and not text.endswith("\n"):
                text += "\n"
            text += note + "\n"
    except Exception as exc:
        text = f"app log capture failed: {exc}\n"
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
    return text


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
        pid, _ = launch(udid, scenario=name, event="warmup_launch_returned")
        time.sleep(1)
        subprocess.run(["kill", "-9", str(pid)])
        time.sleep(2)
    plist_path = None
    if name == "prep_wedge":
        write_prep_wedge_flags(udid)
        try:
            plist_path = prefs_plist(udid)
        except Exception as exc:
            print(f"  [prep] container lookup failed: {exc}", flush=True)

    # Baseline: the screen with the app NOT running (terminate + settle), so a
    # leftover image from a previous/killed launch can't count as the frame.
    simctl("terminate", udid, BUNDLE, check=False)
    time.sleep(T["BASELINE_SETTLE_S"])
    base, _ = shot(udid, f"{OUT}/{name}-baseline.png", scenario=name, capture="baseline")
    if dominant_share(base) >= T["BLANK_DOMINANT_SHARE"]:
        raise RuntimeError("baseline screenshot is blank; cannot tell app frame apart")

    # prep_wedge flags live in the app-container plist (write_prep_wedge_flags).
    # The app runs the real 45–55s hold; there is no env shortcut.
    recording_prep = name == "prep_wedge"
    log_start = None
    timeline = []
    timeline_stop = None
    timeline_thread = None
    timeline_lock = None
    try:
        # Stamp before launch so `log show --start` includes the process's
        # first watchdog lines. strftime drops subseconds; step back 2s.
        log_start = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(time.time() - 2))
        pid, t0 = launch(udid, scenario=name)
        el = lambda: time.monotonic() - t0
        if recording_prep:
            timeline_stop, timeline_thread, timeline, timeline_lock = start_prep_flag_timeline(
                udid, el, plist_path=plist_path
            )

        # first frame: FIRST_FRAME_CONSECUTIVE consecutive captures that are
        # non-blank AND >= FRAME_DIFF_MIN_SHARE changed vs baseline. The deadline
        # is when a capture may start. A capture already in flight at the
        # deadline still counts, and the credited time stays <= FIRST_FRAME_MAX_S.
        capture_n = 0

        def capture():
            nonlocal capture_n
            capture_n += 1
            small, done = shot(
                udid,
                f"{OUT}/{name}-frame.png",
                scenario=name,
                capture=f"capture {capture_n}",
            )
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

            # CPU: the settled app should be near idle. Whole-process CPU time
            # over a monotonic window, as a share of one core. A bad reading
            # fails this check and still lets storage run.
            try:
                pct, wall = measure_cpu_pct(pid, T["CPU_WINDOW_S"])
            except RuntimeError as exc:
                exited = "exited" in str(exc)
                check(
                    "cpu_steady", False, str(exc),
                    "alive" if exited else f"<= {T['CPU_STEADY_MAX_PCT']:.0f}%",
                )
            except ValueError as exc:
                check("cpu_steady", False, str(exc), f"<= {T['CPU_STEADY_MAX_PCT']:.0f}%")
            else:
                check(
                    "cpu_steady", pct <= T["CPU_STEADY_MAX_PCT"],
                    f"{pct:.1f}% of one core over {wall:.0f}s",
                    f"<= {T['CPU_STEADY_MAX_PCT']:.0f}%",
                )
        else:
            check("cpu_steady", False, "app not alive at steady", "alive")

        # Storage does not need the process. Size even if it already exited,
        # and record a failed check instead of dropping the rows above.
        try:
            data_mb = dir_size_mb(app_container(udid, "data"))
        except RuntimeError as exc:
            check("data_size", False, str(exc), f"<= {T['DATA_MAX_MB']:.0f}MB")
        else:
            check(
                "data_size", data_mb <= T["DATA_MAX_MB"],
                f"{data_mb:.1f}MB", f"<= {T['DATA_MAX_MB']:.0f}MB",
            )
        try:
            bundle_mb = dir_size_mb(app_container(udid, "app"))
        except RuntimeError as exc:
            check("bundle_size", False, str(exc), f"<= {T['BUNDLE_MAX_MB']:.0f}MB")
        else:
            check(
                "bundle_size", bundle_mb <= T["BUNDLE_MAX_MB"],
                f"{bundle_mb:.1f}MB", f"<= {T['BUNDLE_MAX_MB']:.0f}MB",
            )

        if name == "prep_wedge":
            # Always read the flag, even when the gate clock is already past
            # PREP_WATCHDOG_S. The limit is app time. Runs 48535932085 (67s) and
            # 48603008846 (132s) failed here without a single flag read.
            def read_log():
                return capture_app_log(udid, f"{OUT}/{name}-app.log", log_start)

            watched = watch_prep_flag(
                el,
                lambda: read_prep_flag(udid, plist_path=plist_path),
                read_log,
                limit=T["PREP_WATCHDOG_S"],
                interval=PREP_FLAG_POLL_S,
                sleep=time.sleep,
                alive=lambda: pid_alive(pid),
                timeline=timeline,
                lock=timeline_lock,
            )
            if timeline_lock is None:
                n_samples = len(timeline)
            else:
                with timeline_lock:
                    n_samples = len(timeline)
            measured = watched["measured"]
            if n_samples:
                measured = f"{measured}, timeline samples={n_samples}"
            check(
                "prep_watchdog",
                watched["ok"] and pid_alive(pid),
                measured,
                f"left prep by {T['PREP_WATCHDOG_S']:.0f}s",
            )
        if name == "cold":
            held, measured = wait_fresh_install_held(udid, pid, el)
            check("interview_held", held, measured,
                  f"not onboarded at {T['FRESH_INSTALL_HOLD_S']:.0f}s with no input")
        gatewall(name, "end screenshot_start")
        simctl("io", udid, "screenshot", f"{OUT}/{name}-end.png", check=False)
        gatewall(name, "end screenshot_end")
        simctl("terminate", udid, BUNDLE, check=False)
        return res
    finally:
        if timeline_stop is not None:
            timeline_stop.set()
        if timeline_thread is not None:
            timeline_thread.join(timeout=3)
        if recording_prep:
            try:
                if timeline_lock is None:
                    snapshot = list(timeline)
                else:
                    with timeline_lock:
                        snapshot = list(timeline)
                write_prep_flag_timeline(
                    f"{OUT}/prep_wedge-flag-timeline.json", snapshot, PREP_FLAG_POLL_S
                )
            except Exception as exc:
                print(f"  [prep] flag timeline write failed: {exc}", flush=True)
        if log_start is not None:
            try:
                text = capture_app_log(udid, f"{OUT}/{name}-app.log", log_start)
                exit_at = parse_prep_watchdog_exit_elapsed(text)
                if exit_at is not None:
                    print(
                        f"  [log] {name} prep watchdog exit elapsed={exit_at:.3f}s",
                        flush=True,
                    )
                else:
                    print(f"  [log] {name} app log captured ({len(text)} bytes)", flush=True)
            except Exception as exc:
                print(f"  [log] app log capture failed: {exc}", flush=True)



ALL_SCENARIOS = ("cold", "kill_relaunch", "prep_wedge")


def parse_scenarios(raw: str | None) -> tuple[str, ...]:
    if not raw:
        return ALL_SCENARIOS
    chosen = tuple(s.strip() for s in raw.split(",") if s.strip())
    if not chosen or any(s not in ALL_SCENARIOS for s in chosen):
        raise ValueError(f"Unknown scenario in {raw!r}; expected subset of {ALL_SCENARIOS}")
    return chosen


def main():
    args = sys.argv[1:]
    scenarios_raw = os.environ.get("LAUNCH_GATE_SCENARIOS")
    if "--scenarios" in args:
        idx = args.index("--scenarios")
        scenarios_raw = args[idx + 1]
        args = args[:idx] + args[idx + 2:]
    udid, app = args[0], args[1]
    scenarios = parse_scenarios(scenarios_raw)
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
    for name in scenarios:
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
