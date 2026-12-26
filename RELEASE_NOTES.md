# Usagi 1.2.2 · Build 7

For Apple silicon Macs running macOS 26 or later. This release includes the monitoring changes from the unpublished 1.2.1 candidate.

## Midnight Monoline and Amber Glass

- The new **B2 icon** combines ivory rabbit ears with an orange quota arc on graphite. Look for it in Finder and the popover header.
- Amber Glass uses a neutral translucent panel, warm controls and a synchronized 2.64-second Aurora. Reduce Motion, Increase Contrast and Reduce Transparency are supported.
- Quota bars, percentages, countdowns and session counts update in place when the layout stays the same. All four menu bar layouts and three activity styles remain available.

## Monitoring and refresh

- Codex checks open rollouts with native macOS process inspection. Two incomplete scans can trigger a bounded `lsof` fallback.
- Readers merge overlapping work. Codex caches recent session paths and Antigravity checks changed databases between full reconciliations.
- Quota refresh, retry and visible countdown deadlines share a timer. Activity recovery remains at approximately 10 seconds while working and 30 seconds while idle.

The [performance audit](https://github.com/phucnguyenquang/Usagi/blob/v1.2.2/docs/performance/1.2.2-performance-audit.md) compares local 1.2.1 and 1.2.2 builds. The final idle pass averaged 0.0087% CPU. Wakeups varied and battery consumption was not measured.

## Install or upgrade

Download **Usagi-1.2.2-macOS-arm64.zip** below and unzip it. Quit any running copy, then move Usagi.app to Applications or replace it in its existing location. Settings are stored separately. The app is ad hoc signed and has no Apple notarization. macOS may block the download. [Build from source](https://github.com/phucnguyenquang/Usagi/tree/v1.2.2#build) if preferred.

# Usagi 1.2.1 · Build 6

Local release candidate for Apple silicon and macOS 26 or later.

- Codex checks open sessions natively and retries incomplete snapshots before using a time-limited compatibility fallback.
- Busy readers merge overlapping work. Codex reuses recent session paths and parses complete records directly from read buffers. Antigravity keeps the last successful count for a locked database.
- Quota refreshes, retries and visible countdowns share one deadline timer. Repeated redraws preserve an unchanged popover and its animation layers.
- The menu bar, Lunar Glass, all layouts, Reduce Motion and the synchronized 2.64-second Aurora retain their existing design.

The [offline audit](docs/performance/1.2.1-performance-audit.html) found lower database traffic and faster stress processing after a targeted fix. Interrupt wakeups increased in the full replay. Battery savings remain unverified. No installation, login-item change or publication is part of this build.
