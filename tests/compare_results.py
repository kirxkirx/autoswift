#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compare autoswift XRT results with a tolerance-based JSON baseline."""

from __future__ import annotations

import argparse
import csv
import json
import math
import sys
from pathlib import Path
from typing import Any


class ComparisonError(Exception):
    """Raised when inputs are missing or do not follow the test schema."""


def _finite_float(value: Any, label: str) -> float:
    try:
        number = float(value)
    except (TypeError, ValueError) as exc:
        raise ComparisonError(f"{label} must be numeric, got {value!r}") from exc
    if not math.isfinite(number):
        raise ComparisonError(f"{label} must be finite, got {value!r}")
    return number


def _candidate_files(root: Path, name: str) -> list[Path]:
    return sorted(
        path
        for path in root.rglob(name)
        if not any(part.endswith("_autobackup") for part in path.parts)
    )


def _one_file(root: Path, name: str) -> Path:
    candidates = _candidate_files(root, name)
    if not candidates:
        raise ComparisonError(f"could not find {name} below {root}")
    if len(candidates) > 1:
        listing = ", ".join(str(path) for path in candidates)
        raise ComparisonError(f"found multiple current {name} files: {listing}")
    return candidates[0]


def _parse_mode_table(path: Path) -> dict[str, dict[str, Any]]:
    required = {"obsid", "mode", "exposure_s", "event_file", "grade"}
    rows: dict[str, dict[str, Any]] = {}
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        fields = set(reader.fieldnames or [])
        missing = required - fields
        if missing:
            raise ComparisonError(
                f"{path} is missing columns: {', '.join(sorted(missing))}"
            )
        for line_number, row in enumerate(reader, start=2):
            obsid = (row.get("obsid") or "").strip()
            if not obsid:
                raise ComparisonError(f"{path}:{line_number}: empty obsid")
            if obsid in rows:
                raise ComparisonError(f"{path}:{line_number}: duplicate obsid {obsid}")
            mode = (row.get("mode") or "").strip().upper()
            if mode not in {"PC", "WT"}:
                raise ComparisonError(
                    f"{path}:{line_number}: mode must be PC or WT, got {mode!r}"
                )
            rows[obsid] = {
                "obsid": obsid,
                "mode": mode,
                "exposure_s": _finite_float(
                    row.get("exposure_s"), f"{path}:{line_number}: exposure_s"
                ),
                "event_file": (row.get("event_file") or "").strip(),
                "grade": (row.get("grade") or "").strip(),
            }
    return rows


def _parse_rate_file(path: Path, classification: str) -> dict[str, dict[str, Any]]:
    rows: dict[str, dict[str, Any]] = {}
    with path.open(encoding="utf-8") as handle:
        for line_number, raw_line in enumerate(handle, start=1):
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            fields = line.split()
            if len(fields) < 4:
                raise ComparisonError(
                    f"{path}:{line_number}: expected JD, rate, error, and obsid"
                )
            obsid = fields[-1]
            if obsid in rows:
                raise ComparisonError(f"{path}:{line_number}: duplicate obsid {obsid}")
            rows[obsid] = {
                "obsid": obsid,
                "classification": classification,
                "jd": _finite_float(fields[0], f"{path}:{line_number}: JD"),
                "count_rate": _finite_float(
                    fields[1], f"{path}:{line_number}: count rate"
                ),
                "count_rate_error": _finite_float(
                    fields[2], f"{path}:{line_number}: count-rate error"
                ),
            }
    return rows


def load_actual_results(root: Path) -> dict[str, dict[str, Any]]:
    """Load the mode table and legacy-format full-band count-rate files."""
    aggregate_tables = _candidate_files(root, "autoswift__xrt_selected_modes.tsv")
    if len(aggregate_tables) > 1:
        listing = ", ".join(str(path) for path in aggregate_tables)
        raise ComparisonError(f"found multiple current aggregate mode tables: {listing}")
    mode_tables = aggregate_tables or _candidate_files(root, "xrt_selected_modes.tsv")
    if not mode_tables:
        raise ComparisonError(
            f"could not find autoswift__xrt_selected_modes.tsv or per-visit "
            f"xrt_selected_modes.tsv below {root}"
        )
    mode_rows: dict[str, dict[str, Any]] = {}
    for mode_table in mode_tables:
        for obsid, row in _parse_mode_table(mode_table).items():
            if obsid in mode_rows:
                raise ComparisonError(
                    f"duplicate mode selection for obsid {obsid} in {mode_table}"
                )
            mode_rows[obsid] = row
    rate_rows: dict[str, dict[str, Any]] = {}
    rate_specs = (
        ("autoswift__xrt_netcountrate.dat", "detection", False),
        ("autoswift__xrt_netcountrate_upperlimits.dat", "upper_limit", True),
    )
    for name, classification, may_be_absent in rate_specs:
        candidates = _candidate_files(root, name)
        if not candidates and may_be_absent:
            continue
        path = _one_file(root, name)
        for obsid, row in _parse_rate_file(path, classification).items():
            if obsid in rate_rows:
                raise ComparisonError(
                    f"obsid {obsid} occurs in both detection and upper-limit files"
                )
            rate_rows[obsid] = row

    if set(mode_rows) != set(rate_rows):
        only_modes = sorted(set(mode_rows) - set(rate_rows))
        only_rates = sorted(set(rate_rows) - set(mode_rows))
        raise ComparisonError(
            "mode/count-rate ObsID sets differ; "
            f"mode-only={only_modes}, count-rate-only={only_rates}"
        )

    return {
        obsid: {**rate_rows[obsid], **mode_rows[obsid]} for obsid in mode_rows
    }


def load_expected(path: Path) -> dict[str, Any]:
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ComparisonError(f"cannot read expected-results file {path}: {exc}") from exc
    if document.get("schema_version") != 1:
        raise ComparisonError("expected-results schema_version must be 1")
    observations = document.get("observations")
    if not isinstance(observations, list) or not observations:
        raise ComparisonError("expected-results observations must be a nonempty list")
    obsids = [row.get("obsid") for row in observations if isinstance(row, dict)]
    if len(obsids) != len(observations) or any(not obsid for obsid in obsids):
        raise ComparisonError("each expected observation must be an object with an obsid")
    if len(set(obsids)) != len(obsids):
        raise ComparisonError("expected-results contains duplicate ObsIDs")
    if not isinstance(document.get("tolerances"), dict):
        raise ComparisonError("expected-results must define tolerances")
    return document


def _within(actual: float, expected: float, tolerance: dict[str, Any]) -> tuple[bool, float]:
    absolute = _finite_float(tolerance.get("absolute", 0.0), "absolute tolerance")
    relative = _finite_float(tolerance.get("relative", 0.0), "relative tolerance")
    allowed = max(absolute, relative * abs(expected))
    return abs(actual - expected) <= allowed, allowed


def compare(
    expected_document: dict[str, Any],
    actual_rows: dict[str, dict[str, Any]],
    require_complete_baseline: bool = False,
) -> tuple[list[str], list[str]]:
    """Return (errors, informational messages) for one comparison."""
    errors: list[str] = []
    notes: list[str] = []
    expected_rows = {row["obsid"]: row for row in expected_document["observations"]}

    missing = sorted(set(expected_rows) - set(actual_rows))
    unexpected = sorted(set(actual_rows) - set(expected_rows))
    if missing:
        errors.append(f"missing expected ObsIDs: {', '.join(missing)}")
    if unexpected:
        errors.append(f"unexpected ObsIDs: {', '.join(unexpected)}")

    tolerances = expected_document["tolerances"]
    for obsid in sorted(set(expected_rows) & set(actual_rows)):
        expected = expected_rows[obsid]
        actual = actual_rows[obsid]

        exact_fields = (
            ("mode", "expected_mode"),
            ("classification", "classification"),
            ("grade", "grade"),
        )
        for actual_key, expected_key in exact_fields:
            wanted = expected.get(expected_key)
            if wanted is not None and str(actual.get(actual_key)) != str(wanted):
                errors.append(
                    f"{obsid} {actual_key}: got {actual.get(actual_key)!r}, "
                    f"expected {wanted!r}"
                )

        suffix = expected.get("event_file_suffix")
        if suffix and not actual.get("event_file", "").endswith(suffix):
            errors.append(
                f"{obsid} event_file: got {actual.get('event_file')!r}, "
                f"expected suffix {suffix!r}"
            )

        numerical_fields = (
            ("exposure_s", "exposure_s", "exposure_s"),
            ("jd", "jd", "jd"),
            ("count_rate", "count_rate", "count_rate"),
            ("count_rate_error", "count_rate_error", "count_rate_error"),
        )
        for actual_key, expected_key, tolerance_key in numerical_fields:
            wanted = expected.get(expected_key)
            if wanted is None:
                if require_complete_baseline:
                    errors.append(
                        f"{obsid} {expected_key}: complete baseline requires a value"
                    )
                if expected.get("baseline_status") == "pending":
                    notes.append(
                        f"{obsid} {expected_key}: pending baseline; actual={actual.get(actual_key)!r}"
                    )
                continue
            actual_value = _finite_float(actual.get(actual_key), f"{obsid} {actual_key}")
            expected_value = _finite_float(wanted, f"{obsid} expected {expected_key}")
            effective_tolerance_key = tolerance_key
            if (
                tolerance_key == "count_rate"
                and expected.get("classification") == "upper_limit"
                and "upper_limit_count_rate" in tolerances
            ):
                effective_tolerance_key = "upper_limit_count_rate"
            tolerance = tolerances.get(effective_tolerance_key)
            if not isinstance(tolerance, dict):
                raise ComparisonError(f"missing tolerance for {effective_tolerance_key}")
            passed, allowed = _within(actual_value, expected_value, tolerance)
            if not passed:
                errors.append(
                    f"{obsid} {actual_key}: got {actual_value:.12g}, "
                    f"expected {expected_value:.12g} +/- {allowed:.3g}"
                )

        if (
            require_complete_baseline
            and expected.get("baseline_status") != "reviewed"
        ):
            errors.append(
                f"{obsid} baseline_status must be 'reviewed' for release comparison"
            )

    return errors, notes


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("expected", type=Path, help="expected-results JSON")
    parser.add_argument("results", type=Path, help="autoswift work/results directory")
    parser.add_argument(
        "--require-complete-baseline",
        action="store_true",
        help="fail if any observation is marked as pending",
    )
    args = parser.parse_args(argv)

    try:
        expected = load_expected(args.expected)
        actual = load_actual_results(args.results)
        errors, notes = compare(expected, actual, args.require_complete_baseline)
    except ComparisonError as exc:
        print(f"comparison input error: {exc}", file=sys.stderr)
        return 2

    for note in notes:
        print(f"NOTE: {note}")
    if errors:
        for error in errors:
            print(f"FAIL: {error}", file=sys.stderr)
        return 1
    print(f"PASS: {len(actual)} XRT observations match the numerical baseline")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
