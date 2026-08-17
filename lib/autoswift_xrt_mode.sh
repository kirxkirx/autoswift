#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later

# Pure XRT mode-selection helpers. This file is intentionally sourceable so the
# selection policy can be tested without HEASoft or Swift data.

autoswift_xrt_normalize_mode() {
 local requested_mode
 requested_mode=`printf '%s' "${1:-AUTO}" | tr '[:lower:]' '[:upper:]'`
 requested_mode="${requested_mode#DATAMODE=}"

 case "$requested_mode" in
  ""|AUTO)
   printf '%s\n' "AUTO"
   ;;
  PC|WT)
   printf '%s\n' "$requested_mode"
   ;;
  *)
   echo "ERROR: unsupported XRT data mode '$1' (expected auto, pc, wt, datamode=PC, or datamode=WT)" >> /dev/stderr
   return 1
   ;;
 esac
}

autoswift_xrt_exposure_is_usable() {
 local exposure_seconds="${1:-}"
 local minimum_seconds="${2:-0}"

 awk -v exposure="$exposure_seconds" -v minimum="$minimum_seconds" 'BEGIN {
  numeric = "^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$"
  if (exposure ~ numeric && minimum ~ numeric && exposure > minimum) exit 0
  exit 1
 }'
}

# Print PC or WT. Empty/invalid exposure strings represent unavailable modes.
# AUTO chooses the longer usable exposure and resolves exact ties in favor of PC.
autoswift_xrt_select_mode() {
 local requested_mode pc_exposure_seconds wt_exposure_seconds minimum_seconds
 local pc_usable=0 wt_usable=0

 requested_mode=`autoswift_xrt_normalize_mode "${1:-AUTO}"` || return 1
 pc_exposure_seconds="${2:-}"
 wt_exposure_seconds="${3:-}"
 minimum_seconds="${4:-0}"

 if autoswift_xrt_exposure_is_usable "$pc_exposure_seconds" "$minimum_seconds";then
  pc_usable=1
 fi
 if autoswift_xrt_exposure_is_usable "$wt_exposure_seconds" "$minimum_seconds";then
  wt_usable=1
 fi

 case "$requested_mode" in
  PC)
   if [ "$pc_usable" -eq 1 ];then
    printf '%s\n' "PC"
    return 0
   fi
   echo "ERROR: PC mode was requested, but no usable PC exposure is available" >> /dev/stderr
   return 1
   ;;
  WT)
   if [ "$wt_usable" -eq 1 ];then
    printf '%s\n' "WT"
    return 0
   fi
   echo "ERROR: WT mode was requested, but no usable WT exposure is available" >> /dev/stderr
   return 1
   ;;
 esac

 if [ "$pc_usable" -eq 1 ] && [ "$wt_usable" -eq 1 ];then
  awk -v pc="$pc_exposure_seconds" -v wt="$wt_exposure_seconds" 'BEGIN {
   if (pc >= wt) print "PC"; else print "WT"
  }'
 elif [ "$pc_usable" -eq 1 ];then
  printf '%s\n' "PC"
 elif [ "$wt_usable" -eq 1 ];then
  printf '%s\n' "WT"
 else
  echo "ERROR: no usable PC or WT exposure is available" >> /dev/stderr
  return 1
 fi
}

# FILTER_GRADE remains a legacy all-mode override. In its absence use the
# standard mode-specific defaults.
autoswift_xrt_grade_for_mode() {
 local selected_mode legacy_override pc_default wt_default
 selected_mode=`autoswift_xrt_normalize_mode "$1"` || return 1
 legacy_override="${2:-}"
 pc_default="${3:-0-12}"
 wt_default="${4:-0-2}"

 if [ ! -z "$legacy_override" ];then
  printf '%s\n' "$legacy_override"
  return 0
 fi

 case "$selected_mode" in
  PC) printf '%s\n' "$pc_default" ;;
  WT) printf '%s\n' "$wt_default" ;;
  *)
   echo "ERROR: a concrete PC or WT mode is required to select event grades" >> /dev/stderr
   return 1
   ;;
 esac
}

autoswift_xrt_stem_for_mode() {
 local selected_mode
 selected_mode=`autoswift_xrt_normalize_mode "$1"` || return 1
 case "$selected_mode" in
  PC) printf '%s\n' "xpcw3po" ;;
  WT) printf '%s\n' "xwtw2po" ;;
  *)
   echo "ERROR: a concrete PC or WT mode is required to select XRT products" >> /dev/stderr
   return 1
   ;;
 esac
}

autoswift_xrt_selected_mode_from_record() {
 local record_file="$1"
 if [ ! -s "$record_file" ];then
  return 1
 fi
 awk -F'\t' 'NR == 2 && ($2 == "PC" || $2 == "WT") {print $2; found=1} END {if (!found) exit 1}' "$record_file"
}
