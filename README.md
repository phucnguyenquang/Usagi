<img src="Resources/Usagi.png" width="80" alt="Usagi Tandem Instrument rabbit quota icon">

# Usagi

Monitor Codex and Antigravity together or individually in the macOS menu bar. See how many sessions are working, how much quota remains and when it resets.

[Latest published release](https://github.com/phucnguyenquang/Usagi/releases/latest) · [Build 1.5.2 from source](#build) · [Release notes](RELEASE_NOTES.md)

## Amber Glass 4.0

<img src="docs/images/tandem-light.png" width="336" alt="Tandem showing Codex working with 82% of its five-hour quota left, alongside idle Antigravity with 48% left"> <img src="docs/images/tandem-dark.png" width="336" alt="Dark Tandem with Antigravity working and both providers’ five-hour reset times on the expanded timeline">

Open the provider menu and choose **Both Providers** to enable Tandem. Your existing single-provider choice stays in place until you switch. The previews use sample readings and solid backdrops. On your desktop, native glass picks up the background.

- **Tandem** keeps Codex on the left and Antigravity on the right. Click a gauge for its model groups, pins and forecast. Use the back arrow to return. Both monitors keep running while you inspect one provider.
- **Adaptive Dual Ring** follows the working provider. If both are busy, the current provider keeps the menu bar until its work stops. When both are idle the last one stays visible. The other menu bar layouts follow the same rule. Inspecting a gauge leaves the menu bar alone.
- **5-hour resets** expands a shared timeline of confirmed upcoming resets. Separate rows keep simultaneous resets readable. The comparison uses the percentage of each selected model group’s five-hour allowance left. In this example, Codex has 82% left and Antigravity has 48%, a difference of 34 percentage points. The two services may allow very different numbers of requests.
- **Refresh** checks both providers in Tandem and only the open provider in detail view. A failed refresh keeps unexpired readings marked as cached. Comparisons require two fresh readings. The timeline omits unknown or stale reset times.

### Focus and Dual Ring

<img src="docs/images/halo.png" width="800" alt="Halo in light mode with 82% remaining and a 62% forecast, alongside the expanded graph and daily budget in dark mode">

**Dual Ring** fits two ordinary readings in 70 points. It expands when a reading reaches 100%. The outer ring and first number show the five-hour percentage remaining. The inner ring and second number show the weekly percentage for the same model group. In the example, `82 · 64` means 82% and 64% remaining. The lower available percentage appears in bold when both values are present and differ. A dashed ring and a dash in the menu bar mean a reading is unavailable. A solid red ring means zero.

Choose **Codex** or **Antigravity** for single-provider Focus mode. Click the indicator to open **Halo**. The five-hour percentage sits to the left of the gauge and the weekly percentage to the right. Hover over either ring to see its local reset day and time. Use the provider name in the header to switch between Codex and Antigravity. Hover over the menu bar for individual limits, reset times, the session count and the last update.

### Read the forecast

Click the insight below the rings when a chevron appears. The solid line shows observed five-hour readings. The dashed line projects the recent pace to the next reset or the point where quota could run out. Click again to collapse the chart.

For example, a fall from 90% to 82% in an hour uses eight percentage points. With 2½ hours until reset, continuing at that pace would leave about **62%**. The rings, menu bar, pinned quota and alerts always use provider readings.

- **Learning your pace** appears until Usagi has at least three samples spanning 15 minutes with a drop of at least two percentage points. A known reset time is required. A failed refresh pauses estimates.
- **Weekly budget** divides the remaining weekly percentage by the days left. With 64% left for 3 days and 6 hours, that averages **19.7% of the full weekly allowance per day**. During the final day, Usagi shows what remains until reset.
- **Working time** starts when Usagi first sees activity. It covers overlapping sessions until the last one stops. Disabling a monitor or putting the Mac to sleep ends its observation. Moving between Tandem and a detail view preserves the observed duration.

Usagi keeps up to one hour of five-hour samples in memory, grouped by provider and model. A new reset, an increase in quota or a gap over 30 minutes restarts the series. Quitting clears it. Forecasts use existing readings and make no extra requests. Usage can change suddenly, so treat the projection as an estimate.

## Make it yours

<img src="docs/images/layouts.png" width="800" alt="The five layouts, Dual Ring, Compact, Numeric, Ring Only and Micro">

Right-click the indicator or open the gear menu. New installs use Dual Ring. If you already picked a layout, choose **Menu Bar Layout → Dual Ring** to try the new one.

- **Pin a quota** by clicking its ring, percentage or model row. Each provider remembers your choice. The four single-ring layouts show that window. Dual Ring shows the pair for its model group.
- **Automatically Select Lowest Quota** follows the lowest available reading. It holds near ties within one percentage point unless a warning boundary is crossed. Picking a row returns to manual selection.
- **Appearance** follows macOS or sets the popover to Light or Dark. **Reset Display** shows a countdown, local time or day and time.
- **Notifications** offers separate alerts at 20%, 10% and 5% remaining, after a reset and when activity finishes. Quota alerts require a known reset time. Usagi sends the most urgent enabled threshold reached on a refresh and remembers it for that window. It confirms resets on a subsequent provider reading.
- **Toggle Usagi with ⌥⌘U** registers one global shortcut. The shortcut, automatic selection and alerts are optional.
- **Launch at Login** starts the installed copy when you sign in. Use the gear menu to turn it on or off. If macOS asks for approval, allow Usagi in System Settings.

<img align="right" src="docs/images/aurora.png" width="144" alt="Aurora rotating along the outer quota ring">

### Activity

**Orbit Flow** sends a warm trail around the outer ring once every 2.64 seconds. The menu bar, gauge and activity badge share a clock. The rings keep showing the quota while the trail moves. **Orbit** and **Pulse** are also available. A final Codex completion shows a checkmark for five seconds. An explicit cancellation shows **Interrupted**. Antigravity reports **Stopped** when activity returns to idle.

Reduce Motion keeps the activity indicator static. Reduce Transparency or Increase Contrast gives the panel an opaque background.

<br clear="right">

### Desktop Activity Assist

With Codex enabled, right-click the menu bar item and choose **Desktop Activity Assist**. This optional feature starts off. macOS may ask you to allow Accessibility access for Usagi. If the menu says **Needs Access**, check System Settings → Privacy & Security → Accessibility. Turn the option off to stop observing Desktop.

When the Codex sidebar exposes a **Working** badge, Usagi can keep the activity indicator on even if it sees no local task. Halo shows **Desktop activity detected** and Tandem shows **Desktop activity**. Session counts, elapsed time and completion alerts still come from local activity. A single session can appear in several places and a badge alone cannot tell local work from cloud work.

This is a best-effort hint. Keep the sidebar available. Hidden rows, other languages, layout changes or missing permissions can prevent detection. Desktop can also stop exposing its window in the background. Bring it to the foreground to trigger another check. A missing badge never sends a completion alert. Changes may take until the next activity check to appear. Quitting Desktop leaves local monitoring running. Usagi reads sidebar status via macOS Accessibility, keeps only temporary UI references and does not save conversation titles or text. The feature adds no provider requests or recurring timer.

## Install

[Download Usagi 1.5.2](https://github.com/phucnguyenquang/Usagi/releases/download/v1.5.2/Usagi-1.5.2-macOS-arm64.zip) for Apple silicon and macOS 26 or later. Releases are ad hoc signed without Apple notarization. macOS may block the download. You can also [build locally](#build).

1. Quit Usagi if it’s running. Unzip the release.
2. Move Usagi.app to Applications. For an upgrade, replace the existing copy at the same path. Settings are stored separately.
3. Open the installed app once before enabling **Launch at Login**.

Starting with 1.4.1, Usagi checks both Service Management and the Open at Login list. On launch, it can repair a missing target when the entry matches the saved item ID, app name and installation path. Removing the entry in System Settings leaves it off.

Usagi supports Codex, including the CLI bundled with ChatGPT, and Antigravity versions that support `agy usage --json`. Sign in to each CLI you want to monitor.

## Privacy and troubleshooting

Usagi reads local session events under `~/.codex` and conversation status databases under `~/.gemini`. It invokes the signed-in provider CLI for quota updates. The CLI may contact its service. Usagi has no analytics backend and does not read credential files. It stores preferences, notification deduplication state and its verified login item’s ID and path in macOS user defaults. Notifications can reveal the provider, model group, quota and activity status on your screen. They omit conversation text.

- **Quota unavailable or cached** — Check the CLI installation and sign-in, then click refresh. Failed requests retain unexpired readings and retry with backoff. Codex follows session updates with a 15-minute fallback. Antigravity refreshes about every five minutes. Some accounts only expose one window.
- **Activity looks delayed** — Detection depends on local writes. Usagi batches events for 80 ms and checks for missed changes about every 10 seconds while active and 30 seconds while idle. It follows open Codex rollouts and Antigravity SQLite databases and write-ahead logs. Two incomplete native Codex scans can trigger a bounded `lsof` fallback. Antigravity returning to idle indicates work stopped. Success and approval status are unknown.
- **No alerts or shortcut** — Check macOS notification permissions and Focus, or check for another app using ⌥⌘U. Alerts run independently for each enabled provider and do not schedule extra quota requests.
- **Login item needs attention** — Check System Settings → General → Login Items & Extensions. Approve Usagi there if prompted. If an older entry points to a deleted build and Usagi cannot verify its identity, remove only that stale entry and enable Launch at Login from the installed app.

## Build

Use the macOS 26 or newer SDK and Swift command-line tools. The app uses Swift, system frameworks and SQLite with no third-party runtime dependencies.

```sh
./Tests/run.sh
./build.sh
open Usagi.app
```

## Performance checks

Run `./Bench/idle.sh > idle.csv` for 90 seconds of external sampling with simulated quota. Run `./Bench/run.sh > results.csv` for an eight-minute offline replay that temporarily shows a menu bar item and popover. Use `ONLY=2346 ./Bench/run.sh > active.csv` for the four active scenarios. Replay CPU includes fixture writes and run-loop overhead. Use `ONLY=4 ./Bench/run.sh > halo.csv` for the 45-second open Halo check with simulated quota history in the [1.4.0 release notes](https://github.com/phucnguyenquang/Usagi/releases/tag/v1.4.0). Use `TANDEM=1 ONLY=4 ./Bench/run.sh > tandem.csv` for a 45-second replay with both providers working and the timeline expanded. The `writerThreadCPUms` column isolates the calling thread’s CPU time around fixture writes. See the [1.2.2 audit](docs/performance/1.2.2-performance-audit.md) for the earlier methodology and results.

For an optional live check run `ASSIST=1 ONLY=0 ./Bench/run.sh > desktop.csv` with an existing Desktop task. This requires existing Accessibility access and never requests it. Local data stays simulated. The benchmark prints the initial and final Desktop hint to standard error. The CSV count remains the local count.

## Credits

The ChatGPT and Antigravity marks are adapted from [Lobe Icons](https://github.com/lobehub/lobe-icons) under the [MIT license](Resources/LobeHub-LICENSE.txt). The marks belong to their respective owners. Usagi is an independent project.
