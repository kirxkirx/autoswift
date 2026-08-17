#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

TEST_DIR=`cd "$(dirname "${BASH_SOURCE[0]}")" && pwd`
. "$TEST_DIR/../../lib/autoswift_xrt_mode.sh"

fail() {
 echo "FAIL: $*" >> /dev/stderr
 exit 1
}

assert_equal() {
 local expected="$1" actual="$2" description="$3"
 if [ "$actual" != "$expected" ];then
  fail "$description: expected '$expected', got '$actual'"
 fi
}

assert_selection_fails() {
 local description="$1"
 shift
 if autoswift_xrt_select_mode "$@" >/dev/null 2>&1;then
  fail "$description: selection unexpectedly succeeded"
 fi
}

assert_equal AUTO "`autoswift_xrt_normalize_mode ''`" "empty override means AUTO"
assert_equal PC "`autoswift_xrt_normalize_mode datamode=pc`" "pipeline PC syntax"
assert_equal WT "`autoswift_xrt_normalize_mode wt`" "lowercase WT syntax"

assert_equal PC "`autoswift_xrt_select_mode AUTO 500 '' 100`" "PC-only visit"
assert_equal WT "`autoswift_xrt_select_mode AUTO '' 500 100`" "WT-only visit"
assert_equal PC "`autoswift_xrt_select_mode AUTO 600 500 100`" "longer PC exposure"
assert_equal WT "`autoswift_xrt_select_mode AUTO 500 600 100`" "longer WT exposure"
assert_equal PC "`autoswift_xrt_select_mode AUTO 500 500 100`" "PC wins an exposure tie"
assert_equal PC "`autoswift_xrt_select_mode PC 200 900 100`" "forced PC mode"
assert_equal WT "`autoswift_xrt_select_mode datamode=WT 900 200 100`" "forced WT pipeline mode"
assert_equal WT "`autoswift_xrt_select_mode AUTO 100 101 100`" "minimum exposure is strict"
assert_selection_fails "all exposures below threshold" AUTO 100 99 100
assert_selection_fails "forced unavailable mode" WT 500 '' 100
assert_selection_fails "invalid override" WINDOWED 500 500 100

assert_equal 0-12 "`autoswift_xrt_grade_for_mode PC ''`" "default PC grades"
assert_equal 0-2 "`autoswift_xrt_grade_for_mode WT ''`" "default WT grades"
assert_equal 0 "`autoswift_xrt_grade_for_mode PC 0`" "legacy grade-0 PC override"
assert_equal 0 "`autoswift_xrt_grade_for_mode WT 0`" "legacy grade-0 WT override"
assert_equal 0-4 "`autoswift_xrt_grade_for_mode WT 0-4`" "legacy range override"

assert_equal xpcw3po "`autoswift_xrt_stem_for_mode PC`" "PC product stem"
assert_equal xwtw2po "`autoswift_xrt_stem_for_mode WT`" "WT product stem"

SELECTION_RECORD=`mktemp`
trap 'rm -f "$SELECTION_RECORD"' EXIT
printf 'obsid\tmode\texposure_s\tevent_file\tgrade\tregion_file\texposure_map\n00000000001\tWT\t500\tevent.evt\t0-2\tregion.reg\texposure.img\n' > "$SELECTION_RECORD"
assert_equal WT "`autoswift_xrt_selected_mode_from_record "$SELECTION_RECORD"`" "stacking record mode"

echo "XRT mode-selection unit tests passed"
