# Test-data notice

The files under `tests/data/v1674_her/` are a compact integration-test fixture
derived from public NASA Swift observations of the nova V1674 Her. They were
obtained from the [NASA HEASARC Swift archive](https://heasarc.gsfc.nasa.gov/cgi-bin/W3Browse/swift.pl)
and retain the scientific FITS metadata needed by the Swift/XRT pipeline.

The fixture contains data from these observations:

| Swift ObsID | Regression role |
| --- | --- |
| `00014375003` | WT detection |
| `00014375008` | WT nondetection/upper-limit path |
| `00014375013` | PC detection |
| `00014375019` | mixed PC/WT visit; WT is the longer usable exposure |

Only the `auxil/` and XRT files required for reduction are included. BAT,
archive-generated products, logs, and UVOT data are outside the required XRT
fixture. The fixture-local `v1674_her/SHA256SUMS` manifest defines the exact
retained files and their SHA-256 checksums.

The GNU GPL in the repository root applies to AutoSwift source code and
documentation. It does **not** relicense NASA mission data. The test data remain
subject to the applicable NASA and HEASARC data policies. No ownership claim is
made over the Swift data by the AutoSwift author or contributors.

Publications or derived scientific results should acknowledge the Swift
mission and cite the Swift/XRT, HEASoft, and calibration references appropriate
to the analysis. Do not cite the fixture as an independently calibrated data
release; use the original HEASARC observations identified by the ObsIDs above.

The fixture exists only to exercise software behavior. Its baseline count
rates are compared numerically with tolerances because HEASoft and the remote
CALDB may produce small changes. Generated FITS files and plots are not expected
to be byte-identical.
