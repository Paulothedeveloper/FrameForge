<div align="center">

# FRAMEFORGE

**Universal, reversible Windows performance optimizer for creators, streamers, and gamers — measure before changing, roll back in one click.**

[![Version](https://img.shields.io/badge/version-2.10.0-E8B931?style=for-the-badge)](https://github.com/Paulothedeveloper/FrameForge/releases)
[![OS Support](https://img.shields.io/badge/Windows-7%20%7C%2010%20%7C%2011-1C1A17?style=for-the-badge&logo=windows&logoColor=ECE6DA)](https://github.com/Paulothedeveloper/FrameForge)
[![Stack](https://img.shields.io/badge/Stack-Node.js%20%2B%20PowerShell%20%2B%20WPF-4ADE80?style=for-the-badge)](https://github.com/Paulothedeveloper/FrameForge)
[![License](https://img.shields.io/badge/license-MIT-38BDF8?style=for-the-badge)](LICENSE)

*Works on **any Windows PC** (desktop or laptop, Intel/AMD/NVIDIA) with automatic OS-aware module adaptation.*

</div>

---

## Philosophy: Measure Before Touching

Most Windows "tweakers" blindly execute registry scripts with no hardware inspection, no simulation mode, and no reliable undo. **FrameForge** is engineered around three strict principles:

1. **Read-Only Hardware & OS Audit First:** Scans CPU, GPU, RAM, storage, power plan, Windows version (`Win 7 / 10 / 11`), and 30-day stability before proposing a single change.
2. **Dry-Run Simulation:** Preview the exact actions every module will take without modifying a single byte on your system.
3. **Journaled 1-Click Rollback:** Every applied module writes an allowlisted backup entry to the local transaction journal so you can revert individual changes or entire runs cleanly.

---

## Core Features

### 27 Deep Reversible Optimization Modules
Organized into filterable categories with **JSON Profile Export & Import** so you can replicate your exact setup across multiple PCs:
- **Performance & Network:** High-performance power plans, MMCSS scheduling, GPU priority, QoS/P2P/DNS network tuning (`networkpro`).
- **Gaming & Latency:** Input lag reduction (`inputlag`: 1:1 mouse precision, accessibility popups off), Game Mode & HAGS tuning.
- **Privacy & AI:** Telemetry reduction, deep privacy hardening (`privacydeep`), Windows 11 Recall & GPU driver WU blocking (`win11ai`).
- **Explorer & Windows 11:** Clean taskbar/context menu polish (`explorer`), automatically skipped on Windows 7/8.1.
- **Dev & Cleanup:** Safe temporary file cleanup and developer-friendly Windows defaults.

### Safe Debloat v2 & WinGet App Hub
- **24 Safe UWP Debloat Targets:** Category filters + optional **Remove Provisioned Packages** switch (prevents bloatware from returning for new accounts).
- **Curated WinGet Hub:** One-click installation of 16 official creator, dev, gamer, and diagnostic tools plus `winget upgrade --all` with simulation mode.

### Network, Startup & Shader Cache Toolkit
- **Quick DNS Switcher:** Switch active adapters between **DHCP**, **Cloudflare (`1.1.1.1`)**, **Google (`8.8.8.8`)**, and **Quad9 (`9.9.9.9`)**.
- **Reversible Startup Manager:** Safely disable/re-enable user startup apps by moving registry keys between `HKCU\...\Run` and `HKCU\Software\FrameForge\DisabledRun`.
- **Safe Shader Cache Cleaner:** Measures and clears 5 allowlisted GPU/game shader caches (**DirectX `D3DSCache`**, **NVIDIA `DXCache` & `GLCache`**, **AMD `DxCache`**, and **Steam `shadercache`**) with dry-run support.

### Native Anti-Cheat-Safe Gaming FPS Overlay & CSV Benchmarks
- **Zero DLL Injection:** Built directly into the native MIT WPF shell using Windows Kernel ETW (`Microsoft-Windows-DXGI`), safe for competitive anti-cheats.
- **Customizable HUD (`Ctrl+Shift+F`):** Live FPS, 1% Low, Frametime sparkline graph, CPU %, RAM GB/%, and Ping (`1.1.1.1`), with **Gamer Pro** / **Compact Bar**, 5 accents, 3 scales, opacity slider, **Click-Through**, and **1-click corner positioning** (`Top-Left`, `Top-Right`, `Bottom-Left`, `Bottom-Right`) or free drag-and-drop.
- **CSV Benchmark Recorder (`Ctrl+Shift+R`):** Records frame intervals and exports Avg FPS, 1% Low, 0.1% Low, and P99 ms to `Documents\FrameForge\Benchmarks\`.

### Rock-Solid Desktop Shell & Guided Onboarding
- **Resilient WebView2 Host:** Hardened against Windows 11 occlusion and hybrid-GPU black screens (`CalculateNativeWinOcclusion` disabled, automatic `ProcessFailed` & backend crash recovery).
- **Interactive First-Run Tutorial:** 4-step walkthrough on first open, replayable anytime from the sidebar.
- **6 Languages:** Portuguese (BR), English, Spanish, French, German, and Simplified Chinese.

---

## Global Hotkeys

| Shortcut | Action |
| :--- | :--- |
| `Ctrl + Shift + F` | Toggle Gaming FPS Overlay on/off |
| `Ctrl + Shift + R` | Start / Stop FPS Benchmark CSV recording |

---

## Quick Start

### Requirements
- Windows 7, 10, or 11 (x64)
- [Node.js](https://nodejs.org/) (v18+)
- [.NET 8 Desktop Runtime (x64)](https://dotnet.microsoft.com/en-us/download/dotnet/8.0) & WebView2 Runtime (pre-installed on Windows 11)

### Run Locally
```powershell
git clone https://github.com/Paulothedeveloper/FrameForge.git
cd FrameForge
npm install
dotnet build app-shell\FrameForge.csproj -c Release -o app-dist
.\app-dist\FrameForge.exe
```

Or simply double-click **`EXECUTAR AQUI.bat`** to launch the desktop application directly.

---

## Automated Tests

FrameForge ships with unit, server, dry-run, and journal security test suites:

```powershell
node --test tests\model.test.js tests\server.test.js
powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
```

---

## License

FrameForge is open-source software licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
