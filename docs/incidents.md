# Incidents

What was running when something went wrong: MacPeek notes the busiest apps every 20 seconds and, when memory runs out,
the Mac runs hot, an app crashes or the Mac restarts by itself, keeps those notes from 10 minutes before to 5 minutes
after. MacPeek Remote (Pro and Ultra) shows them on a Mac's History tab and gives them to connected AI assistants.

Recorded by the MacPeek app while Remote management is on, and by `macpeek-agent`. Both have it on by default and work
with no console connected.

## What makes an incident

| Incident | When | Listed again after |
|---|---|---|
| Memory ran out | Memory pressure is critical | 20 min |
| Memory was tight | Memory pressure is at warning or worse for 10 min | 20 min |
| Swap grew quickly | Swap used grew by 2 GB within 10 min | 1 h |
| CPU was flat out | The whole CPU is at 90 % or more for 5 min | 1 h |
| The Mac ran hot | macOS's thermal state is serious or critical | 20 min |
| High power draw | At least 40 W and three times the usual draw of the last 10 min, for 2 min | 1 h |
| *App* crashed | macOS wrote a crash report. The same app within an hour is counted, not listed again | |
| Restarted after a kernel panic | macOS wrote a panic report after the Mac came back | |
| Stopped without shutting down | The Mac started again, but nothing says it was shut down: no stop written by MacPeek, no `shutdown` in macOS's own log, no panic report. A power cut, a flat battery and a held power button look the same | |

These rules are separate from [alerts](alerts-and-history.md): incidents are recorded with alerts off, and an alert's
thresholds don't change them. Things that go wrong together are one incident, named after the worst. An episode ends when
it has been calm for a minute, and goes on if it starts again within five.

## What is recorded

Every 20 seconds: overall CPU, memory used, memory pressure, swap, the hottest CPU/SoC temperature, whole-Mac power, and
for up to 20 apps their name, CPU and memory. **Never** window titles, file names, web addresses, command lines or
anything typed.

- Helper processes count with their app: a browser's tabs with the browser, the compiler inside `Xcode.app` with Xcode.
- macOS's own processes (WindowServer, kernel_task) are included, read with `ps`. For them memory is the resident size and
  CPU a short average; for your own processes both are what Activity Monitor shows.
- Power is for the whole Mac: macOS doesn't measure it per app, so an incident names the busiest app and says so.
- From a crash or panic report: the app, the time and the reason. The report itself stays in macOS's own folder and is
  read only when somebody opens it in MacPeek Remote.

The last sample before a crash can be up to 20 seconds old. Each one is flushed to the disk as it is taken.

## Settings

| | MacPeek (Settings ▸ History ▸ Incidents) | `sudo macpeek-agent set` | Default |
|---|---|---|---|
| Record incidents | **Record incidents** | `incidents on` / `off` | on |
| Reasons from macOS's reports | **Include crash and panic reports** | `crash-reports on` / `off` | on |

**Delete All…** in MacPeek removes every incident. With reports off, no crash is recorded, a restart is recorded without
its reason, and no report can be opened from a console.

Reports are read from `~/Library/Logs/DiagnosticReports` and `/Library/Logs/DiagnosticReports`. The second folder, where
panics are, can be read by administrator accounts only: on a standard account a kernel panic is listed as "Stopped
without shutting down".

## Files

`~/Library/Application Support/MacPeek/incidents/`, or `/Library/Application Support/MacPeek Agent/incidents/` for the
agent, readable only by the user it runs as:

- `recent.jsonl`: the last 10 to 30 minutes, one line per sample;
- `<id>.json`: one incident, usually 50 to 100 KB. Kept for 30 days and at most 200; the oldest spikes go first.

## Protocol

Three reads, for the account's devices only and `unavailable` while incidents are off:

- `incidents.list` (body `IncidentsRequest { since }`): `[Incident]`, newest first, without samples.
- `incidents.get` (body `IncidentRequest { id }`): the `Incident` with its samples.
- `incidents.report` (body `IncidentRequest { id }`): `IncidentReportText`, the full crash or panic report, at most 512 KB.

`Capabilities.services.incidents` says whether they are on. Code: `Sources/VitalsKit/Incidents`,
`Sources/RemoteAgent/IncidentSources.swift`.
