<p align="center">
  <img src="docs/icon.png" width="128" alt="MacStats icon">
</p>

<h1 align="center">MacStats</h1>

<p align="center">
  A free, native macOS system monitor for the menu bar, with a dashboard and desktop widgets.<br>
  CPU · memory · GPU · temperatures · fans · network · disk · battery · Bluetooth · processes
</p>

<p align="center">
  <b>macOS 14+ · Apple Silicon · Swift, SwiftUI, Swift Charts, WidgetKit · no dependencies</b>
</p>

<p align="center">
  <img src="docs/screenshots/widgets.png" width="860" alt="MacStats desktop widgets">
</p>

Think iStat Menus or Usage Pro, but free and open source. Everything is read directly from the system: no helper tools, no background daemons, no network access. (The Processes page runs the system's own `ps` while it is open, to list other users' processes.)

## Features

### Menu bar

One fixed-width item per stat, so the menu bar never shifts as values change. Turn each one on or off:

| Item | Shows |
|---|---|
| CPU | total usage % |
| Memory | % and/or used/available GB |
| Fan | fastest fan rpm |
| Temperature | CPU die °C |
| Network | ↓/↑ throughput, stacked on two lines |
| Disk | free space |
| GPU | utilization % |
| Battery | % with a dynamic icon: charging, on AC, or battery level |
| Bluetooth | connected device count |
| Time awake | time since boot spent awake |

Click any item to open the popover. Right-click for a quick menu (Dashboard, Activity Monitor, Settings, Quit).

### Popover

<p align="center">
  <img src="docs/screenshots/popover-light.png" width="300" alt="Popover, light mode">
  &nbsp;&nbsp;
  <img src="docs/screenshots/popover-dark.png" width="300" alt="Popover, dark mode">
</p>

Cards styled like Control Center and System Settings. Each card has a colored icon, a headline value, a live graph and a grid of details. Hover any graph to see the exact value and time at the cursor. Click a card's header to collapse it. Cards for hardware your Mac doesn't have (fans, battery…) hide themselves.

- **CPU**: total and system history; user, system and load average; per-core bars grouped into efficiency and performance clusters; top processes, each with a hover ✕ to quit it
- **Memory**: usage history tinted by memory pressure; app, wired and compressed composition bar; cached files; swap; top memory consumers, each with a hover ✕ to quit it
- **Fans**: rpm per fan against its min/max range, rpm history
- **Temperatures**: CPU and GPU die history on a scale fitted to the data, hottest CPU sensor, battery temperature
- **Network**: download above the axis and upload below, auto-scaled; interface name (Wi-Fi, Ethernet); IP address; totals since launch
- **Disk**: capacity bar; read above the axis and write below
- **GPU**: utilization history, average and peak, GPU temperature (shows "Idle" while the GPU sensors are powered down)
- **Battery**: 1/12/24 h charge graph that survives restarts; state (Charging / Fully charged / Not charging / On battery); power draw in watts; adapter wattage; health; cycles; runtime estimate
- **Bluetooth**: connected devices with battery levels (AirPods show left/right/case); paired devices on demand

### Dashboard

<p align="center">
  <img src="docs/screenshots/dashboard-overview.png" width="860" alt="Dashboard overview">
</p>

A full window with a sidebar. Open it with the window button in the popover, from the right-click menu, or by clicking a widget. The Overview page shows activity rings and every card. Each stat also gets its own page with large charts, time axes and a longer process list. While the window is open, MacStats appears in the Dock and in ⌘-Tab.

#### Processes

<p align="center">
  <img src="docs/screenshots/dashboard-processes.png" width="860" alt="Dashboard Processes page">
</p>

The **Processes** page lists every running process, like a small Activity Monitor. Open it from the sidebar, with **Show All** on the CPU or Memory card (in the popover too), or with `macstats://dashboard/processes`.

- **Columns**: name, PID, user, CPU % (of one core), memory and how long the process has been running. Click a header to sort; hover the running time for the launch date.
- **Find**: search by name, PID or user, and filter by All / Mine / System.
- **Quit**: click the ✕ on a row, use the toolbar button, the right-click menu or ⌫ on the selected row. MacStats always asks first, showing the PID, running time and usage, with **Quit** (asks the process to exit), **Force Quit** (ends it immediately) and **Cancel**. Nothing is ever closed without that confirmation.
- **Limits**: you can quit your own processes only. System processes (root, WindowServer…) are listed but can't be quit, because that needs administrator rights.

<p align="center">
  <img src="docs/screenshots/dashboard-cpu.png" width="860" alt="Dashboard CPU page">
</p>

### Desktop widgets

Right-click the desktop → **Edit Widgets…** → search **MacStats**.

| Widget | Sizes | Shows |
|---|---|---|
| **Overview** | small · medium · large | rings for CPU, memory, GPU and battery (or disk); network and temperature; the large size adds a sparkline per stat |
| **Stat** | small · medium | one stat of your choice with a gauge and its last 10 minutes. Right-click it → *Edit "Stat"* to pick CPU, Memory, GPU, Network, Disk, Temperature or Battery |

The widgets read a snapshot the app writes every few seconds, so MacStats must be running. macOS decides how often widgets redraw: about once a minute while the app is running. A widget whose data is more than 10 minutes old says so. Clicking a widget opens the Dashboard on that stat.

### Settings

<p align="center">
  <img src="docs/screenshots/settings-popover.png" width="420" alt="Popover settings">
  &nbsp;
  <img src="docs/screenshots/settings-widgets.png" width="420" alt="Widget settings">
</p>

A native Settings window with toolbar tabs (⌘, or the gear in the popover):

- **General**: launch at login, refresh interval (1/2/5 s), graph history (5/10/30/60 min), battery graph window
- **Menu Bar**: choose the items, with a live preview of each; memory display options
- **Popover**: drag to reorder sections, toggle each one, show or hide top processes
- **Widgets**: live widget previews and how to add them
- **About**

## Install

There are no prebuilt binaries yet. Building takes a minute and only needs Xcode:

```sh
git clone https://github.com/fschifone/MacStats.git
cd MacStats
xcodebuild -project MacStats.xcodeproj -scheme MacStats -configuration Release -derivedDataPath build build
cp -R build/Build/Products/Release/MacStats.app /Applications/
open /Applications/MacStats.app
```

On first launch:

- macOS asks for **Bluetooth** permission. Allow it to see device battery levels; everything else works if you deny.
- The app lives in the **menu bar only**, with no Dock icon. Click any of its items to open the popover.
- To add **desktop widgets**, right-click the desktop → *Edit Widgets…* and search for MacStats. Run the app from `/Applications` at least once first.
- Turn on **Launch at login** in Settings → General to keep it always running.

If you run a copy downloaded from the internet instead of building it, Gatekeeper will block the unsigned app. Right-click → Open once, or run `xattr -dr com.apple.quarantine /Applications/MacStats.app`.

### Signing (needed to choose what the Stat widget shows)

Builds are **ad-hoc signed** by default, so you don't need an Apple account. Everything works, with one exception: without a Team ID, macOS can't pass your choice to the **Stat** widget, so it always shows CPU. To fix that, create `Config/Signing.local.xcconfig` (it's git-ignored):

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <your team id>
```

A free Apple ID's personal team works (add it in Xcode → Settings → Accounts). Then rebuild and reinstall.

## Building

Requires Xcode 15+. The project file is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`. A generated `MacStats.xcodeproj` is committed, so either works:

```sh
# straight build
xcodebuild -project MacStats.xcodeproj -scheme MacStats -configuration Release build

# or regenerate the project after changing project.yml
xcodegen generate
```

Code layout:

| Folder | Contents |
|---|---|
| `MacStats/Sampling/` | one small sampler per stat, plus `StatsStore` (history, persistence, widget export) |
| `MacStats/UI/` | popover cards, Dashboard, Settings |
| `MacStats/Shared/` | formatting, theme, charts and the widget snapshot model, compiled into both the app and the widget extension |
| `MacStatsWidgets/` | the WidgetKit extension |

**Screenshots.** The images in this README are rendered by the app itself. Run it with `MACSTATS_SNAPSHOT_DIR=/some/folder` to write the popover, the Dashboard pages, the Settings panes and every widget, in light and dark, as PNG files.

> **Sandboxing.** The app isn't sandboxed: reading fan speeds and temperatures requires direct access to the SMC (the `AppleSMC` IOKit user client), which the App Store sandbox forbids. That's also why MacStats can't ship on the App Store. The widget extension *is* sandboxed, as WidgetKit requires. It reads the snapshot through a read-only file exception for `~/Library/Application Support/MacStats/`, so locally signed builds work without a provisioned App Group.

## How it reads the stats

| Stat | Source |
|---|---|
| CPU | `host_processor_info` tick deltas; efficiency/performance cores from the device tree's `cluster-type` |
| Memory | `host_statistics64` (app memory = anonymous − purgeable, like Activity Monitor); pressure via `kern.memorystatus_vm_pressure_level`; swap via `vm.swapusage` |
| CPU temperature | IOHID "PMU tdie" die sensors (average and hottest), falling back to the average of the SMC `Tp*` keys |
| GPU temperature, fans | `AppleSMC` user client: `Tg*`, `F*Ac` / `F*Mn` / `F*Mx` |
| GPU | `IOAccelerator` → `PerformanceStatistics` → `Device Utilization %` |
| Network | `getifaddrs` byte counters over the physical `en*` interfaces only (VPN tunnels would double-count); default route and interface names from SystemConfiguration |
| Disk | `URLResourceValues` for capacity (the "available" figure Finder shows), refreshed every 10 s off the main thread because it is slow to compute; `IOBlockStorageDriver` statistics for throughput |
| Battery | `IOPSCopyPowerSourcesInfo` + the `AppleSmartBattery` registry (health, cycles, voltage × amperage, temperature); adapter via `IOPSCopyExternalPowerAdapterDetails` |
| Processes | `proc_listallpids` + `proc_pid_rusage` (CPU-time deltas, physical footprint) and `proc_pidinfo` (launch time, owner), sampled only while a process list is visible. Other users' processes aren't readable that way without root, so the Processes page adds them from `/bin/ps` (resident size, CPU-time deltas) while it is open |
| Bluetooth | `IOBluetoothDevice` paired list; battery via the GATT Battery Service (0x180F), the HID registry and the system profiler cache |
| Uptime | `kern.boottime` + `ProcessInfo.systemUptime` |

**Accuracy.** Values were cross-checked against macOS's own tools on an M4 Pro: CPU (`top`), memory (`vm_stat`), memory pressure (`sysctl`), battery (`pmset`), network (`netstat`), disk (`diskutil`), GPU usage (`ioreg`) and CPU temperature (the IOHID die sensors). Temperature keys on Apple Silicon are model-specific and undocumented. On recent chips the SMC `Tp*` keys mix per-core hotspot readings with keys that aren't temperatures at all, and averaging them overstated CPU temperature by 15–25 °C. MacStats therefore reads the die sensors directly, which matched within 1 °C.

## License

MIT. Do whatever you like with it.
