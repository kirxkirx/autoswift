# Changelog

All notable changes to AutoSwift will be documented in this file. The format is
based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and releases
use [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-08-17

### Added

- Initial public-release documentation and configuration reference.
- GNU GPL v3-or-later licensing and citation metadata.
- Explicit PC, WT, and mixed/AUTO mode support for multi-visit XRT analysis.
- Non-interactive, XRT-only, offline, strict, mode-selection, and stacking
  controls for repeatable batch runs.
- A four-visit V1674 Her XRT fixture and tolerance-based regression design.

### Changed

- Mode selection in AUTO observations uses the longer usable pointed cleaned
  PC or WT exposure.
- PC and WT processing use independent mode-appropriate grade settings.
- The existing count-rate and upper-limit methodology remains unchanged and is
  now documented explicitly.

### Removed

- The private legacy target database from the public distribution.

No regression result is asserted by this changelog; release status is defined
by the current CI result and tagged release notes.

[Unreleased]: https://github.com/kirxkirx/autoswift/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/kirxkirx/autoswift/releases/tag/v0.1.0
