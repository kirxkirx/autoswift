#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit tests for the numerical XRT regression comparator."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import compare_results


class CompareResultsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.expected = {
            "schema_version": 1,
            "tolerances": {
                "jd": {"absolute": 0.0001, "relative": 0.0},
                "exposure_s": {"absolute": 2.0, "relative": 0.01},
                "count_rate": {"absolute": 0.0005, "relative": 0.05},
                "count_rate_error": {"absolute": 0.0005, "relative": 0.15},
            },
            "observations": [
                {
                    "obsid": "00000000001",
                    "expected_mode": "WT",
                    "classification": "detection",
                    "grade": "0",
                    "event_file_suffix": "xwtw2po_cl.evt",
                    "exposure_s": 100.0,
                    "jd": 2459000.5,
                    "count_rate": 0.1,
                    "count_rate_error": 0.01,
                    "baseline_status": "legacy_candidate",
                }
            ],
        }
        self.actual = {
            "00000000001": {
                "obsid": "00000000001",
                "mode": "WT",
                "classification": "detection",
                "grade": "0",
                "event_file": "/work/sw00000000001xwtw2po_cl.evt",
                "exposure_s": 100.5,
                "jd": 2459000.50005,
                "count_rate": 0.104,
                "count_rate_error": 0.0104,
            }
        }

    def test_close_results_pass(self) -> None:
        errors, notes = compare_results.compare(self.expected, self.actual)
        self.assertEqual(errors, [])
        self.assertEqual(notes, [])

    def test_rate_outside_tolerance_fails(self) -> None:
        self.actual["00000000001"]["count_rate"] = 0.2
        errors, _ = compare_results.compare(self.expected, self.actual)
        self.assertTrue(any("count_rate" in error for error in errors))

    def test_mode_mismatch_fails(self) -> None:
        self.actual["00000000001"]["mode"] = "PC"
        errors, _ = compare_results.compare(self.expected, self.actual)
        self.assertTrue(any("mode" in error for error in errors))

    def test_pending_rate_is_reported_but_not_compared(self) -> None:
        row = self.expected["observations"][0]
        row["count_rate"] = None
        row["count_rate_error"] = None
        row["baseline_status"] = "pending"
        self.actual["00000000001"]["count_rate"] = 42.0
        errors, notes = compare_results.compare(self.expected, self.actual)
        self.assertEqual(errors, [])
        self.assertTrue(any("pending baseline" in note for note in notes))

        errors, _ = compare_results.compare(
            self.expected, self.actual, require_complete_baseline=True
        )
        self.assertTrue(any("complete baseline requires a value" in error for error in errors))
        self.assertTrue(any("baseline_status must be 'reviewed'" in error for error in errors))

    def test_complete_baseline_requires_reviewed_status(self) -> None:
        errors, _ = compare_results.compare(
            self.expected, self.actual, require_complete_baseline=True
        )
        self.assertTrue(any("baseline_status must be 'reviewed'" in error for error in errors))

        self.expected["observations"][0]["baseline_status"] = "reviewed"
        errors, _ = compare_results.compare(
            self.expected, self.actual, require_complete_baseline=True
        )
        self.assertEqual(errors, [])

    def test_legacy_files_and_mode_table_are_joined(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            (root / "xrt_selected_modes.tsv").write_text(
                "obsid\tmode\texposure_s\tevent_file\tgrade\n"
                "00000000001\tWT\t100.5\t/work/sw00000000001xwtw2po_cl.evt\t0\n",
                encoding="utf-8",
            )
            (root / "autoswift__xrt_netcountrate.dat").write_text(
                "2459000.50005 0.104 0.0104 00000000001\n", encoding="utf-8"
            )
            actual = compare_results.load_actual_results(root)
        self.assertEqual(actual, self.actual)

    def test_detection_and_upper_limit_conflict_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            (root / "xrt_selected_modes.tsv").write_text(
                "obsid\tmode\texposure_s\tevent_file\tgrade\n"
                "00000000001\tWT\t100.5\tevent.evt\t0\n",
                encoding="utf-8",
            )
            line = "2459000.5 0.1 0.01 00000000001\n"
            (root / "autoswift__xrt_netcountrate.dat").write_text(
                line, encoding="utf-8"
            )
            (root / "autoswift__xrt_netcountrate_upperlimits.dat").write_text(
                line, encoding="utf-8"
            )
            with self.assertRaises(compare_results.ComparisonError):
                compare_results.load_actual_results(root)

    def test_aggregate_mode_table_is_preferred(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            header = "obsid\tmode\texposure_s\tevent_file\tgrade\n"
            (root / "autoswift__xrt_selected_modes.tsv").write_text(
                header
                + "00000000001\tWT\t100.5\t/work/sw00000000001xwtw2po_cl.evt\t0\n",
                encoding="utf-8",
            )
            visit = root / "00000000001_lev2"
            visit.mkdir()
            (visit / "xrt_selected_modes.tsv").write_text(
                header + "00000000001\tPC\t50\twrong-pc-event.evt\t0\n",
                encoding="utf-8",
            )
            (root / "autoswift__xrt_netcountrate.dat").write_text(
                "2459000.50005 0.104 0.0104 00000000001\n", encoding="utf-8"
            )
            actual = compare_results.load_actual_results(root)
        self.assertEqual(actual, self.actual)

    def test_expected_json_schema_is_checked(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            path = Path(temporary_directory) / "expected.json"
            path.write_text(json.dumps({"schema_version": 2}), encoding="utf-8")
            with self.assertRaises(compare_results.ComparisonError):
                compare_results.load_expected(path)

    def test_committed_mixed_visit_uses_reviewed_wt_rate(self) -> None:
        expected_path = (
            Path(__file__).parent
            / "fixtures"
            / "v1674_her"
            / "expected_results.json"
        )
        document = compare_results.load_expected(expected_path)
        rows = {row["obsid"]: row for row in document["observations"]}
        mixed = rows["00014375019"]
        self.assertEqual(mixed["expected_mode"], "WT")
        self.assertEqual(mixed["baseline_status"], "reviewed")
        self.assertAlmostEqual(mixed["count_rate"], 2.23)
        self.assertAlmostEqual(mixed["count_rate_error"], 0.14)
        self.assertNotAlmostEqual(mixed["count_rate"], 1.21)


if __name__ == "__main__":
    unittest.main()
