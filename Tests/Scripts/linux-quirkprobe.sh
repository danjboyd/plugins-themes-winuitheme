#!/bin/sh
# Runs QuirkProbe on Linux under a virtual X display (Xvfb), one
# configuration at a time, with the same arguments Invoke-QuirkProbe.ps1
# passes on Windows, so its pictures can be compared with the Windows
# matrix's (linux-parity.yml, parity_compare.py).
#
#   linux-quirkprobe.sh OUTPUT_DIR CONFIG [CONFIG...]
#
# Pictures go to OUTPUT_DIR/CONFIG/*.png and the probe's PASS/FAIL lines to
# OUTPUT_DIR/CONFIG.out. The Windows-only configurations (system,
# theme-roundtrip, the forced GSScaleFactor ones) aren't offered: they test
# Windows' own settings or its back end. Needs GNUstep.sh sourced, the
# theme installed in the user domain and QuirkProbe built.
#
# Exits 0 when every configuration finished, whatever its checks said: this
# job reports parity, and the Windows build owns pass/fail. A probe that
# crashes or hangs (no SUMMARY line) makes it exit non-zero.

set -u

out="$1"
shift
timeout_seconds="${QUIRKPROBE_TIMEOUT:-600}"
probe="Examples/QuirkProbe/QuirkProbe.app/QuirkProbe"
status=0

if [ ! -x "$probe" ]; then
  echo "FAIL  probe: $probe not built" >&2
  exit 2
fi
mkdir -p "$out"

for config in "$@"; do
  case "$config" in
    light)              args="--mode light" ;;
    dark)               args="--mode dark" ;;
    high-contrast)      args="--mode light --high-contrast yes" ;;
    high-contrast-dark) args="--mode dark --high-contrast yes" ;;
    light-150)          args="--mode light --scale 1.5" ;;
    dark-150)           args="--mode dark --scale 1.5" ;;
    large-text)         args="--mode light -WinUIThemeTextScaleFactor 150" ;;
    large-text-225)     args="--mode light -WinUIThemeTextScaleFactor 225" ;;
    compact)            args="--mode light -WinUIThemeMetrics compact" ;;
    dusk)               args="--mode light --high-contrast yes --contrast-theme dusk" ;;
    desert)             args="--mode light --high-contrast yes --contrast-theme desert" ;;
    *)
      echo "FAIL  probe: unknown or Windows-only configuration '$config'" >&2
      status=2
      continue
      ;;
  esac
  mkdir -p "$out/$config"
  echo "== $config"
  # A fresh display for each configuration, at Windows' default 96 dpi, so
  # one run's windows can't affect the next. -nolisten tcp: local only.
  # shellcheck disable=SC2086
  timeout --kill-after=10 "$timeout_seconds" \
    xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24 -dpi 96 -nolisten tcp" \
      "$probe" -GSTheme WinUITheme -WinUIThemeWindowTabs YES $args \
               -ProbeOutput "$out/$config" \
      > "$out/$config.out" 2> "$out/$config.err"
  code=$?
  grep -E '^(PASS|FAIL|SKIP|KNOWN|SUMMARY)' "$out/$config.out" | tail -n 1
  # The probe exits with its number of failed checks, so the exit code
  # alone can't tell a finished run from a crash: a finished run ends with
  # its SUMMARY line.
  if ! grep -q '^SUMMARY' "$out/$config.out"; then
    echo "FAIL  probe: $config didn't finish (exit $code; 124 is the timeout)"
    tail -n 20 "$out/$config.err" | sed 's/^/  err: /'
    status=1
  fi
  echo "  $(find "$out/$config" -name '*.png' | wc -l) pictures"
done

exit "$status"
