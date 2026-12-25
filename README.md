<img src="Resources/Usagi.png" width="88" alt="Usagi rabbit icon">

# Usagi

A native macOS menu bar app for tracking remaining Codex and Antigravity quota and live activity. Pick one provider at a time. The default Numeric layout shows the remaining percentage without a percent sign, and Orbit Flow moves a mint and violet Aurora highlight around the whole ring while the agent works, even when very little quota remains. The quota arc stays fixed.

## Install

Download the [latest release](https://github.com/phucnguyenquang/Usagi/releases/latest), unzip it, and move Usagi.app to Applications. The prebuilt app requires Apple silicon and macOS 26 or later. It is ad hoc signed and has no Apple notarization. macOS may block the downloaded app. You can also build it locally.

Sign in to the provider you want to monitor using its own tools. Usagi uses the Codex CLI (including the bundled ChatGPT CLI) or the Antigravity CLI with support for `agy usage --json`. Quota availability and reset times depend on your account.

## Controls

- Click the menu bar icon to open Lunar Glass. The large gauge shows the selected limit. Click another quota row to display it in the gauge and menu bar. Each provider remembers its own selection.
- Switch providers in the popover. Use the gear or right-click the icon to choose the displayed quota window, layout, activity style or launch at login.
- Choose Compact, Numeric, Ring Only or Micro. Activity styles include Orbit Flow, Orbit and Pulse. Usagi respects Reduce Motion.

## Data and limitations

Usagi reads local session events in `~/.codex` and conversation status databases under `~/.gemini`. It invokes the signed-in provider CLI to refresh quota. Those tools may contact their respective services. Usagi has no analytics backend and stores preferences in macOS user defaults.

Activity uses direct file notifications, with an 80 ms batching window. Usagi watches writes to open Codex rollouts and Antigravity summary databases, including SQLite write-ahead logs. It checks for missed changes about every 10 seconds while working and every 30 seconds while idle. Codex recovery uses the macOS `lsof` utility to identify rollouts still open in Codex. Detection depends on when each provider writes its data.

Codex quota follows session updates with a 15-minute fallback. Antigravity refreshes about every 5 minutes. Failed requests keep unexpired readings and retry with backoff. Hover over the indicator to check for a cached reading. A dashed ring means quota is unavailable. A solid red ring with no remaining quota indicates zero.

Local file formats can change. Antigravity returning to idle signals that work stopped, not whether it succeeded. Approval detection is unavailable.

## Build

With the macOS 26 or newer SDK and Swift command-line tools installed, run the following from the repository root.

```sh
./Tests/run.sh
./build.sh
open Usagi.app
```

The build uses system frameworks and SQLite. No third-party runtime dependencies are required.

## Credits

The ChatGPT and Antigravity marks are adapted from [Lobe Icons](https://github.com/lobehub/lobe-icons) under the [MIT license](Resources/LobeHub-LICENSE.txt). The marks belong to their respective owners. Usagi is an independent project.
