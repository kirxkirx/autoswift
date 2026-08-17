# Test harness

The fast tests do not initialize HEASoft or access CALDB:

```bash
bash tests/unit/test_xrt_mode.sh
python3 -m unittest discover -s tests -p 'test_*.py' -v
python3 tests/generate_fixture_manifest.py tests/data/v1674_her \
  --check tests/data/v1674_her/SHA256SUMS
```

`stage_fixture.sh` verifies every committed fixture file and copies the four
observations plus their deterministic configuration into an empty temporary
directory. `run_fixture.sh` then runs this command in that copy:

```text
autoswift.sh --xrt-only --offline --non-interactive \
  --stack no --mode auto --strict
```

The runner deliberately changes `HOME` inside the disposable workspace so it
cannot load a developer's `~/.autoswiftrc`. It expects the caller to initialize
the desired HEASoft and CALDB environment. The GitHub Actions integration job
creates a separate pinned HEASoft 6.37 Conda environment and configures the
official remote AWS CALDB. It does not install or alter software on a local
development host.

The numerical comparator joins the full-band detection and upper-limit tables
to `autoswift__xrt_selected_modes.tsv`. It requires exact ObsIDs, PC/WT modes,
grades, classifications, and selected event-file suffixes. JD, exposure, count
rate, and count-rate error use the tolerances in `expected_results.json`.
Generated FITS files, plots, logs, and archives are not byte-compared.

Every released numerical row must have `baseline_status` set to `reviewed` and
all numerical values populated. The integration runner uses
`--require-complete-baseline` to enforce that rule. The
earlier PC result for mixed observation `00014375019` must never be used as its
WT baseline. The heavy integration job runs on pushes to `main`, weekly, or by
an explicitly enabled manual dispatch; pull requests run the fast test suite.

After intentionally changing fixture files, regenerate `SHA256SUMS` with
`generate_fixture_manifest.py`, review the diff, and commit the data and
manifest together. The manifest generator excludes the manifest itself.
