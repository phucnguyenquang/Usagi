<img src="Resources/Usagi.png" width="88" alt="Usagi rabbit icon">

# Usagi

Usagi shows remaining Codex or Antigravity quota and live session activity in the macOS menu bar. Select one provider at a time. The quota arc stays fixed while Aurora moves around it during active work.

[Download Usagi 1.2.2 for Apple silicon](https://github.com/phucnguyenquang/Usagi/releases/download/v1.2.2/Usagi-1.2.2-macOS-arm64.zip) · [Release notes](RELEASE_NOTES.md)

## What’s new in 1.2.2

- **Midnight Monoline (B2)** gives Usagi an ivory rabbit outline and orange gauge on graphite. The new icon appears in Finder and the popover header. The menu bar still displays your selected provider and quota.
- **Amber Glass** pairs a transparent neutral panel with orange controls. Reduce Transparency or Increase Contrast switches to an opaque panel. Orbit Flow retains its synchronized 2.64-second rotation.
- **Activity and quota updates** share fewer reads during bursts. Session counts, percentages, bars and countdowns update in place when the layout stays the same.

## Install

Unzip the download and move Usagi.app to Applications. To upgrade, quit Usagi and replace it in its current location. Your preferences are stored separately from the app. The prebuilt app requires Apple silicon and macOS 26 or later. It is ad hoc signed and has no Apple notarization. macOS may block the downloaded app. You can also build it locally.

Sign in to the provider you want to monitor using its own tools. Usagi uses the Codex CLI (including the bundled ChatGPT CLI) or the Antigravity CLI with support for `agy usage --json`. Quota availability and reset times depend on your account.

## Controls

- Click the menu bar icon to open Amber Glass. The large gauge shows the selected limit. Click another quota row to display it in the gauge and menu bar. Each provider remembers its own selection.
- Switch providers in the popover. Use the gear or right-click the icon to choose the displayed quota window, layout, activity style or launch at login.
- Choose Compact, Numeric, Ring Only or Micro. Activity styles include Orbit Flow, Orbit and Pulse. Usagi respects Reduce Motion.

## Data and limitations

Usagi reads local session events in `~/.codex` and conversation status databases under `~/.gemini`. It invokes the signed-in provider CLI to refresh quota. Those tools may contact their respective services. Usagi has no analytics backend and stores preferences in macOS user defaults.

Activity uses direct file notifications, with an 80 ms batching window. Usagi watches writes to open Codex rollouts and Antigravity summary databases, including SQLite write-ahead logs. It checks for missed changes about every 10 seconds while working and every 30 seconds while idle. Codex recovery checks open files through Darwin process APIs. A bounded `lsof` fallback runs only after two incomplete scans. Detection depends on when each provider writes its data.

Codex quota follows session updates with a 15-minute fallback. Antigravity refreshes about every 5 minutes. Failed requests keep unexpired readings and retry with backoff. Hover over the indicator to check for a cached reading. A dashed ring means quota is unavailable. Readings below 20% turn yellow and those below 10% turn coral. A solid red ring indicates zero.

Local file formats can change. Antigravity returning to idle signals that work stopped, not whether it succeeded. Approval detection is unavailable.

## Build

With the macOS 26 or newer SDK and Swift command-line tools installed, run the following from the repository root.

```sh
./Tests/run.sh
./build.sh
open Usagi.app
```

The build uses system frameworks and SQLite. No third-party runtime dependencies are required.

## Performance and tests

The [1.2.2 audit](docs/performance/1.2.2-performance-audit.md) and [raw samples](docs/performance/1.2.2-samples.csv) separate external idle measurements from synthetic activity replay. The runs did not establish lower wakeups or battery savings.

Run `./Bench/idle.sh > idle.csv` for 90 seconds of external sampling with simulated quota. Run `./Bench/run.sh > results.csv` for an eight-minute offline replay that temporarily shows a menu bar item and popover. Use `ONLY=2346 ./Bench/run.sh > active.csv` for the four active scenarios in the audit.

## Credits

The ChatGPT and Antigravity marks are adapted from [Lobe Icons](https://github.com/lobehub/lobe-icons) under the [MIT license](Resources/LobeHub-LICENSE.txt). The marks belong to their respective owners. Usagi is an independent project.
