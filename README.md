# AutoSwift

AutoSwift is a Bash pipeline for reducing multiple NASA Swift observations of
one target and assembling Swift/XRT light-curve products. It runs the HEASoft
Swift tools, extracts XRT spectra and count rates, supports Photon Counting
(PC) and Windowed Timing (WT) data, and can optionally process Swift/UVOT
images. The XRT workflow is the supported and tested priority; UVOT processing
is secondary.

This is research software. Inspect the selected event mode, extraction region,
calibration files, and diagnostic products before using its results in a
publication. In particular, read [the scientific-method notes](docs/scientific-method.md)
before interpreting the count-rate and upper-limit columns.

## What it does

- runs `xrtpipeline` on every Swift observation directory in a working folder;
- handles PC-only, WT-only, and mixed/AUTO observations;
- in automatic mode, selects the longer usable pointed PC or WT exposure;
- applies mode-appropriate default XRT grades (`0-12` for PC and `0-2` for WT);
- extracts full-band, 0.3-1 keV, and 1-10 keV count rates;
- performs XSPEC spectral fits for visits classified as detections;
- writes per-visit and combined XRT light-curve tables;
- can create separate stacked PC and WT products; and
- can run a secondary UVOT photometry workflow when UVOT data and its
  dependencies are available.

The script does not automatically determine whether an apparent source is a
real detection or whether a bright optical source has caused optical loading.
Detection decisions are supplied interactively or through a reviewed answer
file. Grade-0 reprocessing can help diagnose optical loading, but it is not an
automatic optical-loading classifier.

## Requirements

AutoSwift is intended for GNU/Linux and is developed on Gentoo Linux. It does
not install or modify HEASoft, CALDB, or system packages. A user supplies an
already initialized analysis environment.

The XRT workflow requires:

- Bash and standard GNU command-line utilities;
- HEASoft with the Swift/XRT tools, XSELECT, XSPEC, and CFITSIO utilities;
- access to the Swift XRT CALDB, either locally or through remote CALDB;
- `bc`, `gnuplot`, ImageMagick, and the PostScript/PDF utilities used for
  reports and plots.

The script uses CFITSIO's `listhead` when available and otherwise uses the
HEASoft `ftlist` task. WCSTools `skycoor` is needed for sexagesimal target
coordinates, and its `sky2xy` is needed for stacking. `curl` is needed only
for optional online catalogue/WebPIMMS queries or for manually downloading
the small remote-CALDB configuration files.

DS9 is needed for interactive source checks. It is not needed for a fully
preseeded non-interactive run. UVOT processing additionally requires the UVOT
HEASoft tools, Swift UVOT CALDB, and a C compiler for the small flux-conversion
helper built at runtime.

HEASoft is distributed separately by HEASARC. Follow the
[official HEASoft installation instructions](https://heasarc.gsfc.nasa.gov/docs/software/lheasoft/)
or use the [official HEASARC Conda channel](https://heasarc.gsfc.nasa.gov/docs/software/conda.html).
For example, a disposable Conda environment can be created with:

```bash
mamba create -n autoswift \
  -c https://heasarc.gsfc.nasa.gov/FTP/software/conda/ \
  -c conda-forge heasoft=6.37
mamba activate autoswift
```

Conda activation normally initializes HEASoft. If manual initialization is
needed, first set `HEADAS="$CONDA_PREFIX/heasoft"`, then source the initializer
shipped by that package. HEASoft 6.37 uses `$HEADAS/headas-init.sh`, while some
installations provide `$HEADAS/headas.sh`.

Fresh HEASoft 6.37 environments do not bundle the APEC atomic model data used
by AutoSwift's detection-reporting path. Install those files by following the
[`ftgetmodeldata` documentation](https://heasarc.gsfc.nasa.gov/docs/software/lheasoft/help/ftgetmodeldata.html).
That task writes into the selected HEASoft environment, so run it only for a
new environment you intend to populate; AutoSwift never invokes it or changes
an existing installation. The CI workflow shows the non-interactive command it
uses in its own disposable environment.

Pin a specific HEASoft version when reproducibility matters. The repository's
CI workflow is the reference for the version used by its regression test.

## CALDB

A normal local CALDB initialized according to HEASARC instructions is
supported. Remote CALDB avoids downloading the complete Swift calibration
archive and is used by CI. Follow the
[HEASARC remote CALDB instructions](https://heasarc.gsfc.nasa.gov/docs/heasarc/caldb/caldb_remote_access.html),
download `caldb.config` and `alias_config.fits` into a temporary directory,
and initialize these variables before invoking AutoSwift:

```bash
export CALDB=https://nasa-heasarc.s3.us-east-1.amazonaws.com/caldb
export CALDBCONFIG=/path/to/remote-caldb/caldb.config
export CALDBALIAS=/path/to/remote-caldb/alias_config.fits
caldbinfo INST SWIFT XRT
```

Remote CALDB follows the current HEASARC archive and may change independently
of this repository. The working directories retain the calibration-task
outputs; archive them with scientific results. The regression test compares
scientific numbers with tolerances rather than requiring byte-identical output.

## Installation

Clone the repository and keep the script at a stable path:

```bash
git clone https://github.com/kirxkirx/autoswift.git
cd autoswift
./autoswift.sh --help
```

There is no system-wide installation step. Initialize HEASoft and CALDB in the
shell used for the run. Machine-specific paths may be set in the environment or
in `~/.autoswiftrc`; use `autoswiftrc.example` as a template. AutoSwift respects
an existing HEASoft/CALDB environment and must not be used to replace a working
installation.

## Input layout

Run the script from a dedicated working directory containing one or more
unpacked Swift observation directories. A minimal XRT layout is:

```text
target-work/
  00012345001/
    auxil/
    xrt/
      event/
      hk/
  00012345002/
    auxil/
    xrt/
      event/
      hk/
  autoswift_target.conf
  autoswift_obsid_xrt_answers.txt
```

Observation directory names must be Swift ObsIDs beginning with `0`. For UVOT
processing, retain the observation's `uvot/image/` tree as well.

`autoswift_target.conf` contains the canonical target name, coordinates, and
analysis settings. If it is absent, AutoSwift scans FITS headers and proposes a
file, but a reviewed, committed-to-the-analysis configuration is preferable for
reproducible work. Configuration files are sourced as Bash and must be treated
as trusted input. See [configuration](docs/configuration.md).

The historical private target database, `autoswift_legacy_targets.sh`, is not
part of the public distribution. Public analyses must state their target and
science settings in `autoswift_target.conf`.

The optional answer file has one reviewed classification per observation:

```text
00012345001 yes
00012345002 no
```

## Running

From the observation working directory, invoke the script by its full path:

```bash
/path/to/autoswift/autoswift.sh --mode auto
```

For a reproducible XRT-only batch run:

```bash
/path/to/autoswift/autoswift.sh \
  --xrt-only \
  --non-interactive \
  --offline \
  --stack no \
  --mode auto \
  --strict
```

The command-line controls are:

| Option | Meaning |
| --- | --- |
| `--mode auto|pc|wt` | Select the longer usable mode or require PC/WT. |
| `--stack yes|no` | Enable or disable separate PC and WT stacking. |
| `--xrt-only` | Skip the secondary UVOT workflow. |
| `--offline` | Disable optional NED, LAB, and WebPIMMS requests (not remote CALDB). |
| `--non-interactive` | Require all decisions to be supplied in advance. |
| `--strict` | Return failure if any requested visit cannot be processed. |
| `--help` | Show command help. |
| `--version` | Show the AutoSwift version. |

Use `--mode auto` for mixed visits unless there is a scientific reason to
force one data mode. A forced mode does not silently fall back to the other
mode. Use mode-appropriate grades; grade 0 is a deliberate diagnostic choice,
not the general default.

## Outputs and overwrite behavior

AutoSwift creates `<OBSID>_lev2/` beside each input observation, combined
`autoswift__xrt_*.dat` tables, optional stacked directories, plots, reports,
and a final `autoswift_results__<target>/` directory.

**Run it only in a dedicated analysis working copy.** When an observation is
reprocessed, its existing `<OBSID>_lev2/` directory is removed and recreated.
An existing final results directory is moved to an `_autobackup` directory,
and an older `_autobackup` is removed. Existing generated top-level tables and
stacked products can also be replaced. The original Swift observation
directories are inputs and are not intentionally modified, but they should be
recoverable from the archive.

The principal XRT tables distinguish visits classified as detections from
visits classified as upper limits. They contain mid-exposure Julian Date,
aperture-corrected count rate and uncertainty/proxy, and ObsID. Mode, grade,
exposure, and selected product names are recorded per visit in
`<OBSID>_lev2/xrt_selected_modes.tsv` and in the packaged aggregate
`autoswift__xrt_selected_modes.tsv`.
Calibration provenance should be retained with every scientific result; see
the detailed method notes for interpretation.

## Tests

The repository contains a four-visit, multi-mode V1674 Her fixture made from
public NASA Swift archive data:

| ObsID | Intended test case |
| --- | --- |
| `00014375003` | WT detection |
| `00014375008` | WT nondetection/upper-limit path |
| `00014375013` | PC detection |
| `00014375019` | mixed/AUTO visit in which WT has the longer usable exposure |

The integration test processes all four visits in one invocation and compares
derived XRT count rates with a numerical baseline using documented tolerances.
It does not compare FITS files, plots, archives, logs, or other generated
products byte-for-byte. It runs automatically on pushes to `main`, weekly, and
on an explicitly enabled manual dispatch; pull requests run the fast tests.
The current integration test runs with stacking disabled, so stacking still
requires a separate reviewed smoke test. UVOT is not part of the required XRT
regression.

The fixture provenance and licensing boundary are documented in
[`tests/data/NOTICE.md`](tests/data/NOTICE.md). No successful test run is
asserted by this documentation; consult the current CI result for validation.

## Citation

When using AutoSwift, cite the archived software release identified by its DOI
or version tag and cite the Swift mission, HEASoft, and the calibration/method
references appropriate to the products used. Citation metadata are provided in
`CITATION.cff`.

## License

AutoSwift code and documentation are licensed under the GNU General Public
License, version 3 or (at your option) any later version. See `LICENSE`.
The NASA Swift test data are not relicensed under the GPL; see their notice.

New source files should carry a concise notice such as:

```text
SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
SPDX-License-Identifier: GPL-3.0-or-later
```
