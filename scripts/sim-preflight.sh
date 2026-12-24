#!/usr/bin/env bash
# Simulator preflight: read-only checks for the host conditions behind
# "stock Apple apps die at launch" (0x8BADF00D launch/scene-create watchdogs
# in MobileCal, Health, PosterBoard). See ForgeSwift/SIMULATORS.md.
#
# It changes nothing. Exit 1 if any check FAILs; WARN never fails.
# Checks that need a tool this machine lacks are skipped, not failed, so the
# script is safe to run anywhere.
set -u

WARN_FREE_GB=${SIM_PREFLIGHT_WARN_FREE_GB:-20}
FAIL_FREE_GB=${SIM_PREFLIGHT_FAIL_FREE_GB:-10}
WARN_MEM_FREE_PCT=${SIM_PREFLIGHT_WARN_MEM_FREE_PCT:-20}
WARN_BOOTED=${SIM_PREFLIGHT_WARN_BOOTED:-2}

fails=0
warns=0
ok()   { printf '  [ OK ] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; warns=$((warns + 1)); }
fail() { printf '  [FAIL] %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf '  [SKIP] %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

echo "Simulator preflight"

# 1. Low Power Mode throttles CPU and widens every launch watchdog's miss.
if have pmset; then
  if pmset -g 2>/dev/null | grep -Eiq 'lowpowermode[[:space:]]+1'; then
    warn "Low Power Mode is on. Turn it off while testing."
  else
    ok "Low Power Mode is off"
  fi
else
  skip "pmset not found (not macOS)"
fi

# 2. Free disk on the data volume. Page-ins and the runtime need headroom.
vol=/System/Volumes/Data
[ -d "$vol" ] || vol=/
free_kb=$(df -k "$vol" 2>/dev/null | awk 'NR==2 {print $4}')
if [ -n "${free_kb:-}" ] && [ "$free_kb" -eq "$free_kb" ] 2>/dev/null; then
  free_gb=$((free_kb / 1024 / 1024))
  if [ "$free_gb" -lt "$FAIL_FREE_GB" ]; then
    fail "only ${free_gb} GB free on $vol (need >= ${FAIL_FREE_GB})"
  elif [ "$free_gb" -lt "$WARN_FREE_GB" ]; then
    warn "${free_gb} GB free on $vol (want >= ${WARN_FREE_GB})"
  else
    ok "${free_gb} GB free on $vol"
  fi
else
  skip "could not read free disk space"
fi

# 3. Memory pressure. A stalled page-in ("Waiting on busy page") is the
# Health scene-create signature.
if have memory_pressure; then
  pct=$(memory_pressure 2>/dev/null | sed -n 's/.*free percentage: *\([0-9][0-9]*\)%.*/\1/p' | head -1)
  if [ -n "${pct:-}" ]; then
    if [ "$pct" -lt "$WARN_MEM_FREE_PCT" ]; then
      warn "system memory ${pct}% free (want >= ${WARN_MEM_FREE_PCT}%). Quit apps or shut down simulators."
    else
      ok "system memory ${pct}% free"
    fi
  else
    skip "could not parse memory_pressure output"
  fi
else
  skip "memory_pressure not found (not macOS)"
fi

# 4. Booted simulators each hold a runtime in memory.
if have xcrun; then
  booted=$(xcrun simctl list devices booted 2>/dev/null | grep -c 'Booted')
  if [ "${booted:-0}" -gt "$WARN_BOOTED" ]; then
    warn "${booted} simulators booted (want <= ${WARN_BOOTED}). Run: xcrun simctl shutdown all"
  else
    ok "${booted:-0} simulator(s) booted"
  fi

  # 5. Host build vs runtime. Printed, not parsed: a runtime built for a
  # different macOS build is the first suspect when stock apps die.
  if have sw_vers; then
    printf '  [INFO] host macOS %s (%s)\n' "$(sw_vers -productVersion 2>/dev/null)" "$(sw_vers -buildVersion 2>/dev/null)"
  fi
  printf '  [INFO] installed runtimes (compare their build to the host build above):\n'
  xcrun simctl runtime list 2>/dev/null | sed 's/^/           /' | head -20
else
  skip "xcrun not found (no Xcode command line tools)"
fi

echo
if [ "$fails" -gt 0 ]; then
  echo "Preflight FAILED: ${fails} failure(s), ${warns} warning(s)."
  exit 1
fi
echo "Preflight passed: ${warns} warning(s)."
exit 0
