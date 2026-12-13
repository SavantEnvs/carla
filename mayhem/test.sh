#!/usr/bin/env bash
#
# mayhem/test.sh — run upstream's LibCarla gtest suite and the LibCarla known-answer self-test that
# mayhem/build.sh built (normal flags).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Each check is one "name value" line the self-test prints for a known input (an OpenDRIVE map shipped
# in the repo, an OSM extract converted to OpenDRIVE, a multi-GPU frame packet, a serialized camera image); it passes when the
# value equals the golden one in mayhem/selftest/expected/<mode>.txt (parser output counts, waypoint
# and topology sizes, mesh vertex counts, tree placements, decoded frame numbers).
BIN="$SRC/Build/mayhem/carla_selftest"
if [ ! -x "$BIN" ]; then
  echo "missing $BIN — mayhem/build.sh did not build the self-test" >&2
  emit_ctrf "carla-selftest" 0 1 0
  exit 1
fi
passed=0; failed=0
run_mode() {
  local mode="$1" input="$2" out
  out=$("$BIN" "$mode" "$input" 2>/dev/null) || echo "self-test exited non-zero for $mode" >&2
  while read -r name want; do
    got=$(printf '%s\n' "$out" | awk -v n="$name" '$1 == n { $1 = ""; sub(/^ /, ""); print; exit }')
    if [ "$got" = "$want" ]; then
      passed=$((passed + 1)); echo "PASS $name = $got"
    else
      failed=$((failed + 1)); echo "FAIL $name: got '$got', want '$want'"
    fi
  done < "$SRC/mayhem/selftest/expected/$mode.txt"
}
run_mode xodr "$SRC/mayhem/selftest/data/TemplateOpenDrive.xodr"
run_mode osm "$SRC/mayhem/selftest/data/crossing.osm"
run_mode multigpu "$SRC/mayhem/selftest/data/frame_time.bin"
run_mode sensor "$SRC/mayhem/selftest/data/image.bin"

# Upstream's LibCarla gtest suites, built by build.sh with normal flags: libcarla_test_server
# (test/common + test/server, the ROS2 middleware test excluded) and libcarla_test_client (the
# self-contained client test files: road regression 9565, episode state, recurrent shared future; the
# rest are excluded for the reasons in mayhem/build.sh). Each gtest case is one CTRF test. Cases that
# never report OK or SKIPPED (a failure, or a crash that ends the run early) count as failed, against
# the list the binary itself reports; a binary listing fewer than its known count also fails.
skipped=0
run_gtest() {
  local name="$1" min="$2" GT="$SRC/Build/mayhem/$1" gt_total gt_dir gt_log gt_rc gt_passed gt_skipped gt_failed
  if [ ! -x "$GT" ]; then
    echo "missing $GT — mayhem/build.sh did not build the $name gtest suite" >&2
    failed=$((failed + 1)); return
  fi
  gt_total=$("$GT" --gtest_list_tests | grep -c '^  ')
  gt_dir=$(mktemp -d)
  gt_log="$gt_dir/gtest.log"
  ( cd "$gt_dir" && timeout 900 "$GT" --gtest_color=no ) > "$gt_log" 2>&1
  gt_rc=$?
  grep -E '^\[ +(OK|FAILED|SKIPPED) +\] .*\([0-9]+ ms\)$' "$gt_log"
  gt_passed=$(grep -cE '^\[ +OK +\] .*\([0-9]+ ms\)$' "$gt_log")
  gt_skipped=$(grep -cE '^\[ +SKIPPED +\] .*\([0-9]+ ms\)$' "$gt_log")
  gt_failed=$(( gt_total - gt_passed - gt_skipped ))
  if [ "$gt_rc" -ne 0 ] && [ "$gt_failed" -le 0 ]; then gt_failed=1; fi
  if [ "$gt_total" -lt "$min" ]; then
    echo "$name lists only $gt_total tests ($min expected)" >&2
    gt_failed=$(( gt_failed + 1 ))
  fi
  [ "$gt_failed" -gt 0 ] && tail -50 "$gt_log"
  echo "$name: $gt_total listed, $gt_passed passed, $gt_failed failed, $gt_skipped skipped (rc=$gt_rc)"
  passed=$((passed + gt_passed)); failed=$((failed + gt_failed)); skipped=$((skipped + gt_skipped))
  rm -rf "$gt_dir"
}
run_gtest libcarla_test_server 373
run_gtest libcarla_test_client 21
emit_ctrf "libcarla-gtest+carla-selftest" "$passed" "$failed" "$skipped"
