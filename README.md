# STALKR

A lightweight, free security monitor for macOS — menu bar network activity, known-malware detection, and startup-persistence watching, with no Full Disk Access required.

![STALKR main window](docs/screenshots/main-window.jpg)

## Why

Windows already has mature built-in (Defender) and third-party security tooling with deep OS-level hooks. macOS doesn't — Apple locks that level of access down hard, and most of what exists either costs money or demands Full Disk Access and an admin password just to install. STALKR is the opposite: a small, honest, free tool that watches what it reasonably can without asking for blanket access to your whole disk.

The menu bar popover is where alerts actually show up — a tap/click opens it from anywhere:

![STALKR alerts popover](docs/screenshots/alerts-popover.png)

The dots next to Network/DNS/Files/Behavior are live status for each monitor. The alerts shown here are from testing the detections themselves, not real threats — "New module dropped into app bundle" and "Possible hardware fingerprinting" are this project's own verification tests firing correctly against deliberately-made test files and processes.

## What it actually does

- **Live network connections** — every outbound connection on the Mac, by process, with a running per-app data-usage total.
- **Known-malicious IP/domain matching** — checks every connection against [KRYPTIK](https://github.com/areeebs/kryptik), a live threat-intelligence feed (thousands of reported malicious IPs, CIDR ranges, hashes and domains), and flags a match as **Threat** in real time.
- **Downloaded-file malware scanning** — watches `~/Downloads`, SHA-256-hashes new quarantined files, and checks them against the same feed.
- **First-time connection alerts** — flags the first time any process on your Mac talks to a new host, after a short grace window at launch.
- **Startup-persistence watching** — watches the handful of places software registers itself to run automatically at login or boot, and alerts the moment something new shows up there.
- **App-bundle tampering alerts** — flags a new file dropped into an already-installed app's `Frameworks`/`PlugIns`/`XPCServices` folder after the fact — the exact shape of a real disclosed incident where a scanner was quietly added inside an already-trusted app.
- **Hardware-fingerprinting heuristic** — flags a process that repeatedly queries device/hardware info (`ioreg`, `system_profiler`), a common fingerprinting pattern.
- **Microphone-activation alerts** — tells you when the mic turns on and makes a best-effort guess at which app did it.
- **Optional real-domain visibility** — a local DNS proxy you can turn on if you want tracker-domain flagging and real hostnames instead of raw IPs (off by default).

## What it deliberately doesn't do

No Full Disk Access, no root daemon, no kernel extension, no background process you didn't ask to start. That's a real tradeoff, not an oversight: the two behavior rules that would benefit most from deep exec-level visibility (true hardware-fingerprinting detection, catching code injected into an already-running trusted process) need `eslogger`, which needs root and Full Disk Access — access this project intentionally doesn't ask for. STALKR trades some detection depth for staying something you can install and trust without handing over your whole disk.

## Requirements

macOS 26 (Tahoe) or later.

## Building

```bash
swift build
cp .build/debug/Sentinel STALKR.app/Contents/MacOS/STALKR
codesign --force --deep -s - STALKR.app
open STALKR.app
```

## Contributors

- [Ahmed Areeb](https://github.com/areeebs)

## License

Personal project, no license file yet — ask before reusing.
