# Usagi 1.5.2 · Build 15

## Tandem Instrument icon

- New app icon combines Usagi’s rabbit ears with two stylized quota gauges, in graphite, ivory and amber. The artwork is static and does not display your actual quota.
- Existing live menu bar indicators, provider monitoring, settings and behavior are unchanged.

# Usagi 1.5.1 · Build 14

## Desktop Activity Assist

- Turn on **Desktop Activity Assist** from the right-click menu with Codex enabled. It starts off and requires macOS Accessibility access.
- A **Working** badge in the Codex sidebar can keep Aurora, Orbit or Pulse active for work that produces no local session events. Aurora keeps its synchronized 2.64-second rotation.
- Local sessions still determine counts, elapsed time and completion alerts. Desktop badges cannot identify cloud sessions reliably. Missing or hidden badges can delay or prevent detection.
- Usagi reuses its existing activity checks, reads UI status off the main thread and drops the observer on sleep, provider disablement or Desktop exit.

# Usagi 1.5.0 · Build 13

## Amber Glass 4.0

Select **Both Providers** in the provider menu to monitor Codex and Antigravity together. Upgrades keep the existing single-provider selection.

- Tandem places both gauges side by side. Select either gauge to inspect its forecast, pin a model or see more quota windows. Use the back arrow to return.
- The menu bar follows active work and stays steady when sessions overlap. Dual Ring keeps the five-hour quota outside and the weekly quota inside.
- Expand **5-hour resets** to see the next known reset for each provider in local time. The comparison shows the difference in remaining quota shares, in percentage points. It pauses when either reading is unavailable or stale.
- Single-provider Focus keeps the existing Halo layout and forecast. The B2 icon, Orbit, Pulse and synchronized 2.64-second Aurora rotation are unchanged.

Only enabled providers are monitored. Each keeps its own alerts, pins, activity state, cache and retry schedule. Codex still uses session events with a 15-minute fallback. Antigravity refreshes about every five minutes. Comparisons and the timeline use those readings without extra provider requests.

### Install or upgrade

Download **Usagi-1.5.0-macOS-arm64.zip** for Apple silicon and macOS 26 or later. Quit Usagi, unzip the download and move Usagi.app to Applications. When upgrading, replace the app at its current path and open the installed copy once. Your settings carry over.

The app is ad hoc signed without Apple notarization. macOS may block the download. You can also [build from source](https://github.com/phucnguyenquang/Usagi/tree/v1.5.0#build).

SHA-256 `621bf713e2d294e90b7363695d3b3860373e2a3172111c5db260c279bf41bdfa`

### Verification

All 29 offline test groups passed. The arm64 app passed strict signature checks before and after ZIP extraction. Both appearances were checked with sample readings.

In separate 45-second open-popover replays, 1.4.1 averaged 0.22% CPU and 1.5.0 averaged 0.25% with the same single-provider fixture. With both providers working and the timeline open, 1.5.0 averaged 0.28%. The dual-provider run peaked at 53.8 MB in the first sample and ended at 32.6 MB. These short runs include the replay harness and do not measure battery life or long-term memory use.

# Usagi 1.4.1 · Build 12

## Launch at Login

Usagi now checks both macOS Service Management and the Open at Login list. The menu can recognize an existing entry for the installed app even when Service Management reports it as unregistered. After you change the toggle, Usagi checks the result once macOS has had time to update the list.

When Usagi starts after an in-place update, it can repair a broken link if the saved item ID, app name and installation path match and macOS reports the target is missing. Temporary lookup errors and permission failures leave the entry alone. If you remove the item in System Settings, Usagi leaves it off.

## Install or upgrade

For Apple silicon Macs running macOS 26 or later. Quit Usagi, unzip **Usagi-1.4.1-macOS-arm64.zip** and replace Usagi.app in its existing Applications folder. Open the installed copy once. Your saved settings carry over.

For a first install, move the app to Applications before enabling **Launch at Login** in the gear menu. If an old entry points to a deleted project build and Usagi cannot verify ownership, remove only that stale entry in **System Settings → General → Login Items & Extensions**, then enable the toggle in the installed copy.

The app is ad hoc signed and has no Apple notarization. macOS may block the download. You can also [build from source](https://github.com/phucnguyenquang/Usagi/tree/v1.4.1#build).

SHA-256 `588e65628433f0892c1ebfdb6f549c252b60223dcc9e960c08ecaf8b7d485e59`

## Verification

All 24 offline regression groups passed. Simulated checks covered delayed registration, rapid toggles, repair, external removal and approval. The extracted app passed strict signature and arm64 checks.

The preceding local build passed a live off/on test and launched through its saved entry. The 1.4.1 check read that entry without changing login settings. A full macOS sign-out and sign-in was not tested.

# Usagi 1.4.0 · Build 10

## Amber Glass 3.0

Halo now estimates how much five-hour quota you’ll have at reset. If your current pace would use it up sooner, Halo estimates when. Click the summary when a chevron appears to see the forecast. The solid line shows recent readings and the dashed line shows the projection.

- **Weekly budget** spreads the remaining weekly allowance over the time left. For example, 64% over 3 days and 6 hours works out to about 19.7% of the full weekly allowance per day.
- **Working time** shows how long Usagi has continuously observed activity across sessions. Switching providers or waking from sleep starts a new observation.
- **Dual Ring and Aurora** keep the existing menu bar, glow and synchronized 2.64-second rotation. Expanding the chart leaves the active animation layers in place.

Usagi needs a known five-hour reset and at least three readings spanning 15 minutes with a drop of two percentage points or more. It keeps up to one hour of samples in memory for each provider and model group. A changed reset, rising balance or gap over 30 minutes starts a new series. Failed refreshes pause forecasts. Estimates assume the recent pace continues. They never change provider readings, alerts or request frequency.

## Install or upgrade

For Apple silicon Macs running macOS 26 or later. Quit Usagi, unzip **Usagi-1.4.0-macOS-arm64.zip** and replace Usagi.app in its existing location. Saved settings carry over. The app is ad hoc signed and has no Apple notarization, so macOS may block the download. You can also [build from source](https://github.com/phucnguyenquang/Usagi/tree/v1.4.0#build).

SHA-256 `edb9e7f9d2ba4c5106306f411699940f5727e8d8190a78b08ef4a3477500ca76`

## Local verification

All 22 offline regression groups passed. A native popover test checked four chart toggles, retained Aurora phase and the return to the provider deadline on close. The extracted ZIP passed strict signature and arm64 checks. The GitHub workflow now supplies the executable before the architecture flag in the packaging check.

| Halo open with Aurora | 1.3.1 | 1.4.0 |
|---|---:|---:|
| Mean CPU, one core | 0.238% | 0.260% |
| P95 CPU, one-second samples | 0.327% | 0.372% |
| Peak sampled footprint | 36.19 MB | 37.18 MB |
| Interrupt wakeups | 852 | 866 |
| lsof calls | 0 | 0 |

[Raw samples](https://github.com/phucnguyenquang/Usagi/blob/v1.4.0/docs/performance/1.4.0-samples.csv) cover two 45-second optimized offline replays on the same Apple silicon Mac running macOS 27.3.1. Each had two seconds of warm-up, one active session, the same quota history and Dual Ring. The forecast was collapsed in 1.4.0. CPU includes the replay driver. An initial baseline run was discarded because the simulated process had not opened its files in time. The replay now checks readiness and verifies activity throughout.

The new summary cost about 0.02 percentage points of mean CPU and 1 MB of peak footprint in this comparison. These short runs do not measure battery life, long-term memory use or forecast accuracy on live accounts.

# Usagi 1.3.1 · Build 9

For Apple silicon Macs running macOS 26 or later. This release includes the features from the unpublished 1.3.0 build.

## Upgrading from 1.2.2

Quit Usagi, unzip **Usagi-1.3.1-macOS-arm64.zip** and replace the app in its current location. Your saved layout carries forward. Right-click the menu bar icon and choose **Menu Bar Layout → Dual Ring** to see both quota windows.

Usagi is ad hoc signed and has no Apple notarization. macOS may block the download. You can also [build from source](https://github.com/phucnguyenquang/Usagi/tree/v1.3.1#build).

The ZIP’s SHA-256 checksum is `f5f79c40f483bb2f36d880e645248a957df71ae3fa03e35ffb148ce1c65aedbc`.

## Amber Glass 2.1

- **Halo** centers the two quota rings between their percentages. Click the provider name in the header to switch providers. Hover over a ring to see the reset day and time. Click the ring or its percentage to pin that window.
- **Dual Ring** now uses 70 points for two ordinary readings, down from 83. Each 100% value adds eight points. When both readings are known, the lower one gets stronger emphasis. Missing and expired values remain distinct from zero.
- **Activity** distinguishes a completed Codex task, an explicit interruption and Antigravity returning to idle. Only a confirmed completion gets a checkmark. The status lasts five seconds.
- **Aurora** keeps the synchronized 2.64-second rotation, glow and system frame rate. Starting or pausing Aurora can reuse the status image. Existing layout choices, provider pins, appearance settings, alerts and shortcuts carry forward.
- **Personalization** adds light, dark and automatic appearances, three reset formats and optional selection of the lowest remaining quota.
- **Optional alerts** cover 20%, 10% and 5% remaining, quota resets and activity completion. Enable **⌥⌘U** to toggle the popover from the keyboard.

## Local verification

Matched offline Release replays on Apple silicon running macOS 27.3.1 used two seconds of warm-up per scenario. Each version replayed 60 seconds of Antigravity WAL transitions and 45 seconds with the Codex popover open. Both used the same two limits, active style and provider fixtures. Total measured time was 210.01 seconds.

| Measurement | 1.3.0 | 1.3.1 |
|---|---:|---:|
| Mean Antigravity CPU | 1.490% | 1.403% |
| Antigravity writer thread CPU during fixture writes | 0.042% | 0.039% |
| Antigravity submission latency P95 | 96.2 ms | 94.6 ms |
| Mean CPU with Aurora popover open | 0.453% | 0.411% |
| Peak sampled footprint | 37.41 MB | 37.29 MB |
| Interrupt wakeups across both scenarios | 2,181 | 2,193 |
| Package-idle wakeups across both scenarios | 25 | 44 |

[Raw samples](docs/performance/1.3.1-samples.csv) include the write loop and run-loop driver. CPU is a percentage of one core. The writer contribution uses thread CPU time divided by elapsed time. Direct writes explain little of Antigravity’s CPU use. Both versions made 60 summary queries, matched all 105 expected counts and recorded zero lsof calls. P95 uses nearest rank from write start to UI submission for 60 transitions per version. No latency was measured in the popover scenario.

These short runs show slightly lower mean CPU and higher combined wakeups. They do not establish a sustained improvement or battery savings. Idle and continuous Codex were outside this targeted comparison.

All 19 regression groups passed. The menu bar, gauge and badge shared the same rotation angle at five samples across a 2.64-second cycle. Local checks covered light and dark appearances, missing and zero readings, shortcut conflicts, re-registration and strict ad hoc signature verification after ZIP extraction. Live provider traffic, system notification delivery and physical shortcut invocation were not tested. The app has no Apple notarization.

# Usagi 1.3.0 · Build 8

Local release candidate for Apple silicon and macOS 26 or later.

## Amber Glass 2.0

- **Dual Ring** shows the five-hour and weekly percentages together. The outer ring matches the first number. The inner ring matches the second. The new [Twin Orbit](docs/images/twin-orbit.png) popover keeps both windows in the same positions, even if one reading is missing.
- New installs use Dual Ring. Saved layouts are respected. Right-click the indicator and choose **Menu Bar Layout → Dual Ring** to switch.
- Choose Automatic, Light or Dark for the popover. The header shows when the reading was updated. Reset times can use countdowns, local time or day and time. Hover over the menu bar to see all limits.
- Aurora keeps its synchronized 2.64-second Core Animation rotation. Quota changes animate independently. Existing activity styles, accessibility options and the B2 icon remain available.

## Optional controls

- Follow the lowest remaining quota or pin a row per provider. Near ties stay stable. Antigravity rings always come from one model group.
- Turn on individual 20%, 10%, 5%, reset and activity alerts in **Notifications**. Usagi requests permission when you enable an alert. It remembers the most urgent threshold already reported for each window. Reset alerts require a new reading after the previous reset time.
- Enable **⌥⌘U** to toggle the popover. The shortcut uses macOS hotkey registration. Alerts and the shortcut are off by default.

## Local verification

All 17 fixture test groups passed. The optimized arm64 app passed strict ad hoc signature verification before and after ZIP extraction. It has no Apple notarization.

| Scenario | Measured seconds | Mean CPU | Peak footprint | Event latency P95 |
|---|---:|---:|---:|---:|
| External idle probe | 90.05 | 0.0158% | 15.86 MB | — |
| Codex (2) | 90.00 | 0.681% | 16.04 MB | — |
| Antigravity (3) | 60.01 | 1.685% | 16.32 MB | 96.5 ms |
| Aurora popover (4) | 45.00 | 0.555% | 37.50 MB | — |
| 16-file stress (6) | 60.00 | 2.563% | 29.38 MB | 107.5 ms |

[Samples](docs/performance/1.3.0-samples.csv) cover 345.06 seconds on Apple silicon with macOS 27.3.1. The idle sampler measured nine interrupt wakeups and zero package-idle wakeups. All 255 replay counts matched, with zero observed lsof calls. Latency measures fixture write start to UI submission across 120 timed transitions. Active CPU includes fixture writes and a run-loop driver. The earlier 1.2.2 results used a different layout and quota fixture.

The replay preceded a final change to skip redundant redraws for identical quota events in the same minute. The new regression test verifies that these events still advance refresh deadlines. No live provider requests, notification delivery, global shortcut activation, GPU load or battery savings were tested. These short runs do not establish long-term memory stability.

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
