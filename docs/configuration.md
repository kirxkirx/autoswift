# Configuration

AutoSwift separates machine configuration from per-target scientific choices.
Keep target settings with the analysis, but do not commit personal paths or
credentials.

## Precedence

For runtime controls, command-line options take precedence over their
`AUTOSWIFT_*` environment/config equivalents. Per-target science settings come
from `autoswift_target.conf`. Machine paths come from the initialized shell or
the optional `~/.autoswiftrc`.

Both configuration files are sourced by Bash. They are executable shell input,
not a passive data format. Never run AutoSwift with a configuration obtained
from an untrusted source without reviewing it.

## Machine configuration

In most environments it is sufficient to initialize HEASoft and CALDB before
running AutoSwift. `autoswiftrc.example` documents optional path overrides:

| Variable | Purpose |
| --- | --- |
| `HEADAS` | Active HEASoft platform/environment directory. |
| `CALDB` | Local CALDB root or supported remote CALDB URL. |
| `CALDBCONFIG` | Path to `caldb.config`; required for remote CALDB. |
| `CALDBALIAS` | Path to `alias_config.fits`; required for remote CALDB. |
| `SKY2XY` | WCSTools-compatible `sky2xy` executable. |

AutoSwift must respect values already initialized in the environment. It does
not install HEASoft or CALDB and should not rewrite an existing installation.

## Runtime controls

Each command-line control has an environment/config equivalent for automated
runs:

| Command line | Variable | Accepted values |
| --- | --- | --- |
| `--non-interactive` | `AUTOSWIFT_NON_INTERACTIVE` | `yes` or `no` |
| `--xrt-only` | `AUTOSWIFT_XRT_ONLY` | `yes` or `no` |
| `--offline` | `AUTOSWIFT_OFFLINE` | `yes` or `no` |
| `--stack yes|no` | `AUTOSWIFT_STACK` | `yes` or `no` |
| `--mode auto|pc|wt` | `AUTOSWIFT_XRT_MODE` | `auto`, `pc`, or `wt` |
| `--strict` | `AUTOSWIFT_STRICT` | `yes` or `no` |

`--non-interactive` rejects missing decisions instead of waiting on stdin.
Supply `--stack yes|no`, target coordinates, and all required detection answers
for this mode. `--strict` makes a failed requested observation fail the overall
run; without it, failed visits are reported and the remaining visits continue.

`--xrt-only` skips UVOT processing. `--offline` disables optional NED, LAB, and
WebPIMMS calls; it does not disable a configured remote CALDB. Set `LAB_NH` and
any other quantities needed by the selected workflow explicitly.

## Target configuration

Place `autoswift_target.conf` in the working directory that contains the Swift
ObsID directories. A compact reproducible XRT configuration is:

```bash
OBJNAME="ExampleNova"
OBJ_RA="267.0000000"
OBJ_DEC="16.0000000"

JD0="2459000.5"
LAB_NH="0.025"
NH_LEAVE_FREE="no"

XSPEC_STAT="cstat"
XRT_PC_FILTER_GRADE="0-12"
XRT_WT_FILTER_GRADE="0-2"
XSPEC_IGNORE_ENERGY_RANGE="ignore **-0.3 10.0-**"
GRPPHA_FLAG_BAD_CHANNELS="bad 0-29"

MIN_XRT_EXPOSURE_TIME_SEC="100"
XRT_DATAMODE="auto"
```

Keep runtime controls in command-line options, the environment, or
`~/.autoswiftrc`. They are read before the target configuration because they
govern dependency checks and which instrument workflows are initialized.

Coordinates may be decimal degrees or sexagesimal J2000 coordinates. Decimal
degrees avoid an extra coordinate-conversion dependency during setup.

### Target and line of sight

| Key | Meaning |
| --- | --- |
| `OBJNAME` | Required canonical target name; also used in output names. |
| `OBJ_RA` | Required J2000 right ascension. |
| `OBJ_DEC` | Required J2000 declination. |
| `JD0` | Plot reference epoch. Defaults to the first visit's JD. |
| `LAB_NH` | Galactic hydrogen column in units of `10^22 cm^-2`. |
| `EBmV` | Adopted `E(B-V)` for secondary UVOT extinction correction. |
| `REDSHIFT` | Source redshift for optional UVOT/SED reporting. |
| `MAX_POINTING_OFFSET_ARCMIN` | Warning threshold for target-to-pointing separation. |

When `--offline` is active, AutoSwift does not obtain missing `LAB_NH` or
`EBmV` from remote services. For XRT-only runs, set `LAB_NH` explicitly.

### XRT mode and screening

| Key | Meaning |
| --- | --- |
| `XRT_PC_FILTER_GRADE` | PC event grades; default `0-12`. |
| `XRT_WT_FILTER_GRADE` | WT event grades; default `0-2`. |
| `XRT_DATAMODE` | Per-target mode request: `auto`, `pc`, or `wt`. |
| `MIN_XRT_EXPOSURE_TIME_SEC` | Reject candidates not exceeding this cleaned exposure. |
| `XRTPIPELINE_OBSMODE` | Additional `xrtpipeline` observation-mode parameter. |
| `XRTPIPELINE_DATAMODE` | Optional low-level `xrtpipeline` data-mode parameter. |

Prefer `AUTOSWIFT_XRT_MODE` or `--mode` over directly setting
`XRTPIPELINE_DATAMODE`. In `auto`, the script compares the cleaned pointed PC
and WT products and chooses the longer usable exposure. In `pc` or `wt`, the
requested mode must be usable.

`FILTER_GRADE` is a compatibility override that deliberately applies one grade
selection to both modes. Prefer the two mode-specific keys for normal mixed-mode
analysis. Set `FILTER_GRADE="0"` when a controlled all-mode grade-0
optical-loading diagnostic is intended.

### Spectral analysis

| Key | Meaning |
| --- | --- |
| `XSPEC_STAT` | XSPEC fit statistic; default `cstat`. |
| `XSPEC_IGNORE_ENERGY_RANGE` | XSPEC ignore expression; also defines the count-rate band. |
| `GRPPHA_FLAG_BAD_CHANNELS` | `grppha` command used to flag channels. |
| `GROUP_MIN` | Minimum counts/channels per group for individual spectra. |
| `GROUP_MIN_STACKED_SPECTRUM` | Grouping applied to stacked spectra. |
| `NH_LEAVE_FREE` | Set `yes` to fit `n_H`; default is fixed. |

The default ignore expression retains 0.3-10 keV. Changing it also changes the
PHA range used for the main count-rate extraction. Treat this as a scientific
configuration change.

### Detection decisions

| Key/file | Meaning |
| --- | --- |
| `autoswift_obsid_xrt_answers.txt` | Per-ObsID `yes`/`no` classifications. |
| `FORCE_XRT_ANSWER` | Apply one classification to every individual visit. |
| `FORCE_XRT_ANSWER_STACKED` | Classification for stacked products. |

Prefer the per-ObsID answer file for multi-visit work because it preserves each
reviewed decision. `FORCE_XRT_ANSWER` is mainly useful for controlled tests.
The values must be exactly `yes` or `no`.

### Stacked XRT regions

The following values are XRT detector pixels:

| Key | Default | Meaning |
| --- | ---: | --- |
| `XRT_STACKED_SRC_RADIUS_PIX` | `20` | PC/WT source aperture radius. |
| `XRT_STACKED_BKG_INNER_PIX` | `30` | PC background annulus inner radius. |
| `XRT_STACKED_BKG_OUTER_PIX` | `80` | PC background annulus outer radius. |
| `XRT_STACKED_WT_BKG_INNER_PIX` | `70` | WT background interval/annulus inner value. |
| `XRT_STACKED_WT_BKG_OUTER_PIX` | `130` | WT background interval/annulus outer value. |

PC and WT stacks are built separately. Review the resulting regions and
BACKSCAL values before scientific use.

### UVOT settings

These are secondary to the XRT workflow:

| Key | Meaning |
| --- | --- |
| `UVOT_APERTURE` | Source aperture radius in arcsec; default `5`. |
| `FORCE_UVOT_BACKGROUND_INNER_RADIUS` | Background annulus inner radius in arcsec. |
| `FORCE_UVOT_BACKGROUND_OUTER_RADIUS` | Background annulus outer radius in arcsec. |

When UVOT is not needed, use `--xrt-only`. UVOT errors do not define the
validity of the required XRT regression.

## Reproducibility record

For every retained run, archive at least:

- `autoswift_target.conf` and `autoswift_obsid_xrt_answers.txt`;
- the exact AutoSwift version or Git commit;
- selected mode, event file, grade range, and cleaned exposure per ObsID;
- HEASoft release and relevant tool versions;
- CALDB release/calibration filenames and remote endpoint if applicable; and
- the combined numerical XRT tables and the run log.

Do not rely on a generated plot or tar archive as the sole analysis record.
