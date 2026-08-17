# V1674 Her Swift/XRT test fixture

This directory contains a reduced subset of public NASA Swift archive data for
four visits to V1674 Her:

- `00014375003`: WT detection
- `00014375008`: WT upper limit
- `00014375013`: PC detection
- `00014375019`: mixed PC/WT visit; WT has the longer pointed exposure

Only the `auxil/`, `xrt/event/`, and `xrt/hk/` files required by the XRT
integration test are retained. BAT, UVOT, logs, and generated archive products
are deliberately omitted. The subset was assembled on 2026-08-14 from the
public Swift data mirrored by NASA HEASARC. File integrity is recorded in
`SHA256SUMS`.

Data source: <https://heasarc.gsfc.nasa.gov/docs/archive.html>

Swift mission: <https://swift.gsfc.nasa.gov/>

The repository's GPL-3.0-or-later license covers the autoswift source code and
test code. It does not relicense these NASA observation files. Preserve this
provenance notice when redistributing the fixture, and follow the current Swift
acknowledgement and citation guidance when publishing scientific results.
