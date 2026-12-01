# Changelog

## v0.2.0-rc.2

- Prefer standard Windows Driver Kit paths for PoolMon. Require a valid Authenticode signature from an allowlisted Microsoft publisher before launch and report signature failures separately.
- Recompute RAM utilisation from physical memory counters and check UTC and uptime against monotonic elapsed time within schema 2 windows. Retain legacy CSV support.
- Add a read-only live CIM validation procedure, release-readiness reporting and tests for executable trust and corrupted capture data.
- Fix Pester fixture leakage. Teardown now removes the test `Get-CimInstance` function in the module scope that owns it. A regression test checks that the real CIM cmdlet resolves after teardown.
- Independently verified on Windows PowerShell 5.1.26100.9818 with 29 tests passed and zero failures, skips or pending tests. Live CIM passed in the same session with two complete schema 2 captures. Observed intervals were 3.0275 seconds (Before) and 3.014 seconds (Control). PowerShell 7 compatibility remains unverified for this release.

## v0.2.0-rc.1

- Add versioned Windows memory capture windows with physical RAM, utilisation, paged and nonpaged pools, committed memory, commit limit and uptime. Include UTC timestamps, elapsed time, a random capture ID and expected sampling metadata.
- Buffer rows until collection completes. Validate capture structure, metadata, counts and timing before comparison.
- Add descriptive statistics, percentage reduction and time-based nonpaged trend classification. Retain the original comparison summary fields and support legacy collector exports.
- Add a read-only PoolMon snapshot module with tool discovery, exact tag selection, structured counts and bytes, and explicit unavailable statuses.
- Add CLI help, a schema and interpretation guide, and synthetic Pester coverage.

## Initial baseline

- Added read-only nonpaged pool capture, median comparison and the Norton OpenVPN DCO case-study documentation.
