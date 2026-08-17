# Scientific method and limitations

This document describes the behavior intentionally preserved for the initial
public AutoSwift release. It is a statement of the implementation, not a claim
that the method is optimal for every source. Changes to the count-rate or
upper-limit estimator must be reviewed as scientific changes and accompanied
by a new regression baseline.

## Scope

Swift/XRT reduction and multi-visit light curves are the primary supported
workflow. Both Photon Counting (PC) and Windowed Timing (WT) observations are
supported. UVOT photometry is secondary and is not required by the main XRT CI
regression.

The implementation calls HEASoft and Swift mission tools. Users remain
responsible for following current Swift analysis guidance, screening data for
source-specific problems, and reporting the HEASoft and CALDB releases used.

## Per-visit processing

For each selected ObsID, AutoSwift:

1. obtains the canonical target position from `autoswift_target.conf`;
2. runs `xrtpipeline` with exposure-map and PSF handling enabled;
3. examines the pointed cleaned PC and WT event products;
4. selects a usable event mode;
5. uses XSELECT to make an image and extract source spectra;
6. builds an ARF with `xrtmkarf` and obtains the RMF selected from CALDB;
7. reads a count rate and uncertainty from XSPEC;
8. applies the enclosed-fluence correction reported by `xrtmkarf`; and
9. appends the visit to a detection or upper-limit light-curve table according
   to the reviewed source classification.

The default full band is 0.3-10 keV. Additional rates are extracted in
0.3-1 keV and 1-10 keV. The conversion between energy in keV and XRT PHA
channels follows the existing script convention of 100 channels per keV.

## PC, WT, and AUTO observations

In `auto` mode, AutoSwift compares usable pointed cleaned PC and WT event
exposures after `xrtpipeline` and selects the longer exposure. Very short event
fragments below `MIN_XRT_EXPOSURE_TIME_SEC` are rejected. Settling and slew
fragments are not candidates for this comparison.

The default grade filters are:

| XRT mode | Default grades |
| --- | --- |
| PC | `0-12` |
| WT | `0-2` |

These defaults can be overridden independently. Grade 0 is useful as a
diagnostic for possible optical loading from an optically bright source, but a
grade-0 result is not by itself proof that a visit is or is not affected.
Forced `pc` and `wt` modes are intended for controlled comparisons and do not
fall back silently to another mode.

The selected event file, mode, exposure, grade filter, exposure map, ARF, and
RMF form one analysis record. They must not be mixed between PC and WT.

## Source extraction

The target position comes from the per-directory configuration rather than the
Swift pointing position in the FITS header. AutoSwift checks the pointing
offset against a configurable warning threshold.

The default single-visit circular source aperture has a radius of 20 XRT
pixels. The existing two-pass behavior first estimates the rate and expands
the aperture to 40 pixels for very low rates (below `0.0001 count s^-1`).
AutoSwift runs `xrtmkarf` with the corresponding exposure map and multiplies
the XSPEC rate and uncertainty by `100 / f`, where `f` is the percentage of
fluence within the region reported by `xrtmkarf`.

For an individual visit, the quantity historically named a "net count rate"
is the aperture-corrected XSPEC rate from the source-region spectrum. The
single-visit path does not create a separate local-background spectrum for
that rate. It must therefore not be presented as a newly background-subtracted
estimator. This behavior is preserved in the initial release for continuity.

Stacked PC and WT products use source and background regions and attach
background spectra. WT stacking applies the WT-specific BACKSCAL geometry.
PC and WT events are stacked separately.

## Detection classification

Detection versus nondetection is a reviewed input, not an automated
significance test. In an interactive run, the script displays the XRT image in
DS9 and asks whether the source is visible. The answer is recorded by ObsID in
`autoswift_obsid_xrt_answers.txt` and reused. For batch runs, classifications
must be preseeded in that file or provided by an explicit force setting.

This classification controls which combined light-curve table receives the
visit and whether detection-only spectral-fit results are reported. Users
should review images, event grades, detector position, exposure maps, and known
instrumental effects before accepting a classification.

## Count rates and upper-limit proxy

The existing rate/upper-limit methodology is intentionally unchanged:

- XSPEC's reported source-spectrum count rate and uncertainty are parsed from
  the energy-restricted spectrum;
- both are multiplied by the `xrtmkarf` enclosed-fluence correction;
- a visit classified `yes` is written to the detection table;
- a visit classified `no` is written to the upper-limit table with the rate
  and uncertainty fields retained; and
- for nondetection WebPIMMS conversion, the larger of the corrected rate and
  its uncertainty is used as the count-rate limit proxy.

The historical narrative output follows a different display rule: it prints
`rate +/- uncertainty` when the rate exceeds twice the uncertainty, and
otherwise prints the uncertainty alone. This presentation does not alter the
two numerical fields retained in the upper-limit table.

For a sub-band with no positive XSPEC uncertainty, the existing fallback uses
`1.1479 / exposure`, followed by the same aperture correction. The constant is
`-ln(1 - 0.6827)`, the one-sided Poisson expectation used by the historical
implementation for zero events.

These values are **not formal confidence upper limits from a dedicated
background-aware Poisson method**. No confidence level should be attached to
the general upper-limit table without separately validating the statistical
interpretation for the observation. The terms `rate`, `uncertainty`, and
`upper-limit proxy` should be used accurately in downstream work.

Optional WebPIMMS conversions use this count-rate proxy and model assumptions
to estimate flux. They depend on an external service and are disabled by
`--offline`; they are not part of the required numerical regression. The
preserved legacy request identifies the input as an XRT/PC count rate, so its
conversion has not been validated for WT-selected observations. Treat WT flux
limits from this optional path as unsupported; the retained WT count-rate row
is the regression-tested output.

## Spectral fits

For visits classified as detections, the existing primary XSPEC model is an
absorbed power law (`tbabs*pow`) using Asplund abundances. The Galactic column
is taken from `LAB_NH` and is fixed unless `NH_LEAVE_FREE=yes`. The default fit
statistic is C-statistic. An absorbed APEC fit is also produced by the
historical reporting workflow.

The fitted flux and model parameters are more sensitive than count rates to
HEASoft, CALDB, grouping, and model choices. The initial required CI comparison
therefore focuses on XRT mode selection, exposures, and count rates.

## Time stamps

Light-curve times are mid-exposure Julian Dates computed from the cleaned event
file's observation start and end information. `JD0` affects plot axes only; it
does not change the absolute times written to the data tables.

## Optical loading

Bright optical sources can contaminate XRT PC-mode events. AutoSwift exposes
the information needed for a controlled comparison, but does not make the
scientific decision automatically. A useful assessment includes:

- contemporaneous optical brightness and filter information;
- PC versus WT availability and exposure;
- the event grade distribution and a grade-0 reprocessing comparison;
- image morphology and detector position;
- soft-band versus hard-band behavior; and
- consistency with adjacent Swift visits.

The preferred AUTO mode is based on usable exposure, not on optical brightness
or optical-loading risk. Override the mode or grades only as part of a recorded
analysis choice.

## Regression policy

The XRT integration fixture contains four V1674 Her observations:
`00014375003`, `00014375008`, `00014375013`, and `00014375019`. Together they
exercise WT detection, WT nondetection, PC detection, mixed-mode selection, and
one multi-visit combined light curve.

Regression comparisons are keyed by ObsID and require exact agreement for
categorical fields such as selected mode and grade. Julian Dates, exposures,
rates, and uncertainties are compared numerically with documented tolerances.
FITS files, plots, logs, compressed archives, timestamps, and checksums of
generated products are not expected to be byte-identical.

Remote CALDB is deliberately used in CI to reduce runner storage and transfer.
Because the remote archive is mutable, CI records the HEASoft environment,
remote-CALDB configuration hashes, APEC model-data hashes, and staged response
file hashes, and uses tolerance-based comparisons. A baseline update requires
a reviewed explanation of the HEASoft, CALDB, algorithm, or fixture change; it
must not be accepted solely to make CI pass.

## References

- [Swift/XRT data analysis guide](https://www.swift.ac.uk/analysis/xrt/)
- [Swift/XRT event selection and grades](https://www.swift.ac.uk/analysis/xrt/xselect.php)
- [Swift/XRT WT BACKSCAL guidance](https://www.swift.ac.uk/analysis/xrt/backscal.php)
- [HEASoft documentation](https://heasarc.gsfc.nasa.gov/docs/software/lheasoft/)
- [Swift CALDB](https://swift.gsfc.nasa.gov/caldb/)
