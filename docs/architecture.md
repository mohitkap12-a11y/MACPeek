# Architecture

```text
                         MACPEEK
                            |
            +---------------+----------------+
            |                                |
       Menu Bar Shell                    Shared Core
   (Sources/MacPeek)               (Sources/MacPeekCore)
            |                                |
  Launcher · Router · Manager       ProcessTerminationService
  Settings window · About · SharedUI PermissionService · ShellCommand
            |                       UtilityCatalog · UtilitySelection
            |                       VitalsKit (alerts · history · readout · grouping)
            |                       SensorsKit (temperatures · fans · power)
            |
   Utilities/<Name>  ──uses──▶  Sources/<Name>Kit (models · parsers · services)
```

## Themes
`AppSettings` holds the theme, accent, mode, dark-mode choice, transparency, density and status colours, and publishes
them as a `ThemeConfig` to `ThemeRuntime` (`SharedUI/Theme.swift`). `PeekTheme`'s colours read that config when a view is
built and capture concrete light and dark values, so drawing never touches shared state. `peekThemed(_:behindWindow:)` on
the popover and the Settings window adds the backdrop (blur, the theme's colour wash, the ground colour as solid as
Transparency asks), the colour scheme, the accent, density as control size, and an `.id` that changes with the theme so
the tree is built again with the new colours. The menu-bar renderer takes the accent from the same config, and its
looks (`MenuBarStyle.Look`) live in VitalsKit with the rest of the style, tested on Linux.

## Principles
- **Shell vs utilities.** The shell knows only utility *metadata* (`UtilityInfo`) and a `UtilityModule` interface
  (summary, `didAppear`, `didDisappear`, `makeView`). It never knows how a utility gathers data.
- **UI-free logic.** Everything testable lives in `MacPeekCore` and `<Name>Kit` and builds on Linux CI. SwiftUI/AppKit
  code is `#if os(macOS)` and thin.
- **Discovery behind protocols.** Utilities depend on a protocol (e.g. `PortDiscoveryProtocol`), never on shell output.
  `LsofPortDiscovery` can be replaced by a native implementation without touching the UI.
- **No work when not visible.** Modules start refreshing in `didAppear()` and stop in `didDisappear()`. The router calls
  `didDisappear()` when the user leaves the screen, disables the utility, or the popover closes. The launcher takes one
  cheap, one-shot summary per enabled utility when the popover opens; CPUPeek, GPUPeek, MemoryPeek and DiskPeek also give a
  reading for their ring tiles (`launcherGauge()`, ordered by `gaugeOrder`: CPU, GPU, Memory, Disk; with four rings the
  tiles are compact, 54 pt rings in one row), repeated at the refresh interval only while
  the launcher itself is on screen (`startGaugeUpdates()` / `stopGaugeUpdates()`, driven by the router).
- **Disabled = zero work.** A utility switched off in *Manage utilities* is not summarized, shown or started. The
  *disabled* set is persisted (not the enabled set), so utilities shipped later appear enabled by default.

## Background monitor
Utilities never work in the background. The exception is `VitalsMonitor` (app) with `VitalsKit` (logic) and `SensorsKit`
(temperatures, fans, power), which run only while alerts, the 24-hour history or the menu-bar readout is on: a few cheap
reads every 5 seconds, a per-process scan every 10 seconds for the process alerts, the GPU every 30. See
[alerts-and-history.md](alerts-and-history.md).

## Remote management
`RemoteCrypto` (account certificates, joining an account, handshake, encrypted channel), `RemoteProtocol` (envelopes, operations, framing) and
`RemoteAgent` (settings, account membership, joining and the relay, activity log, request handling, connection state machine) are UI-free and
tested on Linux. Only `BonjourListener` (Network.framework) and `KeychainIdentityStore` are macOS-only. The app's
`RemoteManagementController` creates them only when the person turns Remote management on. See [remote.md](remote.md).

## Navigation
`UtilityRouter` owns a `Route` (`launcher`, `utility(id)`, `manage`, `settings`, `remote`, `about`, `support`) inside the single compact
popover. Every sub-screen has a back button; the popover always reopens on the launcher.

## Safe termination
`ProcessTerminationService` (MacPeekCore) is the only code that signals processes. A utility supplies a
`TerminationResource` describing what the user acted on (PortPeek: one socket = PID + address + port + protocol):

1. `check(pid:)` re-queries the resource: still owned by this PID? gone? changed? unavailable?
2. Process name and **start time** must match what the user saw (PID-reuse guard). A missing timestamp is a refusal.
3. SIGTERM, wait, verify exit, then `releaseState(pid:)`: released, taken over by another process, or still held.
4. SIGKILL only via an explicit second call, which revalidates again.
5. PID 1 and MacPeek itself are never signalled.

## Evaluating a new utility
1. Does macOS already expose the information? 2. Is it hard to reach? 3. Is the problem frequent?
4. One-sentence explanation? 5. Runs locally? 6. Stays lightweight? 7. Needs dangerous permissions?
8. Duplicates an existing excellent utility? Build only if it passes strongly.

## Non-goals
Not Activity Monitor, iStat Menus, a "one-click optimizer" cleaner (CleanPeek explains each item, ticks only what is safe and
sends your own files to the Trash), RAM booster, antivirus, optimizer, MDM or cloud admin tool, AI assistant,
or a cross-platform app.
