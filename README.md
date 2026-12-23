# Simple Task Manager (Mac)

**See which app is slowing your Mac down.** A small Mac app in the style of the Windows Task Manager:
one row per app instead of a long list of processes, and the busy ones turn orange.

https://github.com/user-attachments/assets/d26fc79c-683e-490c-aed5-6b68cb998ddb

*Animated demo with sample data. Turn the sound on for the voiceover.*

- **Processes tab:** one row per app or job, CPU / Memory / Disk columns shaded yellow → orange by
  how busy they are, End task, and low priority per row (right-click).
- **Performance tab:** graphs for CPU, memory, disk and temperature (chip, battery, SSD).
- **Settings tab:** turn the floating monitor on or off, pick its style, Open at login.
- **Floating monitor:** a small box that stays on top with CPU, RAM, swap and chip temperature.

No network access, no accounts, no data collected. Everything stays on your Mac.

## ⚠️ Risks and precautions — read before using

This is a hobby project, shared as is, with **no warranty** (see [LICENSE](LICENSE)). Use it at
your own risk.

- **End task can lose unsaved work.** It asks first and lists every process it will stop, then
  sends a normal "please quit" (SIGTERM). Save your work before ending an app. It only works on
  your own processes; macOS and other users' processes are never touched.
- **Low priority slows the chosen programs** when the Mac is busy, and the app keeps that row low
  (also after a restart) until you pick right-click → Set priority → Normal. Only your own
  processes can be changed.
- **Temperature uses hidden Apple sensors.** Apple does not document these calls (the same ones
  other open-source Mac monitors use). They only read values, never write anything, but a future
  macOS may change them; the app then shows "–". Do not rely on these numbers for safety.
- **The screen shows full command lines** of running programs. Some tools put passwords or tokens
  in their command line, so take care when sharing your screen or a screenshot of the app.
- **The app is not signed by a registered developer or notarised by Apple.** Build it yourself
  from this source (below) so you know what you run. macOS may warn you the first time you open it.
- **Open at login** adds the app to System Settings → General → Login Items. Turn it off in the
  app's Settings tab before deleting the app.
- Tested on one Mac (Apple M1 Pro, macOS 27). Intel Macs and other models may show fewer
  temperature sensors.

## Build and install

Needs macOS 14 or newer and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode
is not needed.

```bash
git clone https://github.com/Rsng-Phoenix/simple-task-manager.git
cd simple-task-manager
./build.sh            # build only → build/Simple Task Manager.app
./build.sh --install  # build and copy to /Applications
```

The first time the installed app runs, it turns Open at login on (macOS may ask you to allow it
in System Settings → Login Items). After that it is your switch, in the Settings tab.

## Remove

1. In the app's **Settings** tab, turn off **Open at login**.
2. Quit the app and delete `/Applications/Simple Task Manager.app` and the cloned folder.
3. Optional: delete its saved settings with
   `defaults delete io.github.rsng-phoenix.simpletaskmanager`.

Nothing else is installed and nothing is added to PATH.

## What is where

| Path | What |
| --- | --- |
| `Sources/` | The Swift code (Config, Model, Readers, Temperature, Grouping, Monitor, the tabs, FloatingMonitor, Settings, App) |
| `Resources/labels.json` | Friendly names: which processes form "Jest tests", "Android emulator", … |
| `Resources/labels.local.json` | Optional, your own rules; never committed (see below) |
| `Resources/Info.plist` | App name, id, minimum macOS |
| `tools/MakeIcon.swift` | Draws the app icon |
| `build.sh` | Builds the app; `--install` also copies it to `/Applications` |
| `build/` | Build output (safe to delete) |

Swift 6 from the Command Line Tools, built in Swift 5 language mode. Note: on recent SDKs,
SwiftUI's `@State` is a macro that only full Xcode can expand, so the screens keep their state in
small `ObservableObject` classes with `@StateObject` instead.

## Where the numbers come from

| Number | Source |
| --- | --- |
| Process list, CPU time, memory (system processes) | `/bin/ps` every 2 s |
| Memory and disk of your own processes | `proc_pid_rusage` (the "memory footprint" Activity Monitor shows) |
| `kernel_task` | one long-running `top -pid 0` (ps does not list it) |
| Whole-Mac CPU | `host_statistics` CPU ticks |
| Memory used | Activity Monitor's formula: app + wired + compressed pages |
| Swap | `sysctl vm.swapusage` |
| Disk speed | IOKit disk statistics; free space from the main volume (every 30 s) |
| Temperature | IOKit HID temperature sensors (undocumented) — chip = "PMU tdie*" sensors, battery, SSD; macOS heat level from `ProcessInfo.thermalState` |

CPU % is a share of the WHOLE Mac (all cores together), like Windows, not per core like Activity
Monitor (which can show 158% for one process = about 20% of 8 cores).

Disk shows "–" for system processes: macOS does not share that with normal apps.
Finished processes still waiting to be collected (`<defunct>`) are hidden; they use no CPU or memory.

## Floating monitor

- Stays on top on every desktop: CPU (with a 2-minute line), RAM, swap and chip temperature.
  Values turn red-orange above the limits in `Config.swift` (CPU 80%, swap 80% full, chip 85 °C
  or macOS saying it is slowing down).
- Drag it anywhere (the place is remembered). Double-click opens the main window. Right-click:
  open, style (Dark see-through / Light), hide.
- Turn it on or off in the **Settings** tab, the ⌘, window, or with ⌘⇧F.
- While it is on, closing the main window keeps the app running; click the Dock icon to bring the
  window back. A launch at login shows only the floating monitor.

## End task

Sends SIGTERM (a polite "please quit") to the selected process or every process in the selected
row, after a confirmation that lists them.

## Priority (right-click a row → Set priority)

- **Low** sets every process in the row to Unix nice 10. They still use every core nobody else
  wants (a test run still finishes fast when the Mac is idle), but give way at once when another
  app needs the CPU. A green turtle marks low rows.
- A row set to Low is remembered (also after a restart): new processes that join it, such as new
  test workers, are set low on the next refresh.
- **Normal** puts them back to nice 0 and forgets the row. Inside a row kept at Low, Normal is
  greyed out on single processes (the row would set them low again); set the whole row instead.
- Priority shares CPU, not memory. For memory, run fewer workers (e.g. `npx jest --maxWorkers=3`).
- Without the app: `taskpolicy -c utility <command>` starts a command at low priority.

## Changing names and groups

- Shared rules: `Resources/labels.json` (the rules are explained in its `_about` line).
- Your own rules: create `Resources/labels.local.json` in the same format. It is checked first and
  is git-ignored, so paths and tool names from your machine never get committed.
- Then run `./build.sh --install`. Tunable numbers (refresh speed, graph length, heat colours,
  warning limits) are in `Sources/Config.swift`.

## Test switches (check the screens without clicking)

```bash
BIN="build/Simple Task Manager.app/Contents/MacOS/SimpleTaskManager"
STM_SNAPSHOT=/tmp/shot.png "$BIN"                      # saves a picture of the window, then quits
STM_TAB=performance STM_SNAPSHOT=/tmp/perf.png "$BIN"  # same, on the Performance tab
STM_TAB=settings STM_SNAPSHOT=/tmp/set.png "$BIN"      # same, on the Settings tab
STM_SEARCH=node STM_SNAPSHOT=/tmp/n.png "$BIN"         # same, with a search typed in
STM_TAB=performance STM_PERF=temperature STM_SNAPSHOT=/tmp/t.png "$BIN"   # the Temperature panel
STM_FLOATING_SNAPSHOT=/tmp/f.png STM_FLOATING_STYLE=light "$BIN"          # the floating monitor
```

Any `STM_*` switch makes it a test run: it never changes saved settings or the login item.

## Licence

MIT — see [LICENSE](LICENSE).
