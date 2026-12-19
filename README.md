# 🏔️ NALA-HWSensors v3.0.0

**Native Tri-OS Hardware Monitor (`macOS Universal .dmg` · `Windows x64 .exe` · `Ubuntu / Debian .deb`) & 60 FPS 3D Performance Relief ScreenSaver**

- **100% Dynamic Local Hardware Auto-Detection:** Automatically reads the exact CPU model, physical/logical core count, real per-thread utilization, GPU(s), system memory, root disk capacity, battery / AC power state, network throughput, and thermal state of **the machine it runs on** — with **0% hardcoded hardware specs**.
- **0.0% Python · Zero Kernel Extensions (`.kext`) · Zero Root Daemons:** Pure Swift on macOS (`arm64` + `x86_64`), Pure Safe Rust (0 external crates) on Windows x64 & Ubuntu/Debian (`amd64` + `arm64`).
- **Zero-PII & Keychain-Only Optional Remote Nodes:** Starts purely local (`This Machine`). Optional user-added remote nodes are stored exclusively in the encrypted macOS Keychain (`org.mastermd.nala-hwsensors.remotes`).
- **True-3D Performance Relief & Native `.saver` ScreenSaver:** Real-time 60 FPS triangulated 3D relief (`Himalaya`, `Matterhorn Snow Peaks`, `Alpine Forest`, `Hyper-Magma`, `NALA Aurora`, `Alpine Gold`, `Vulkan Lava`, `Emerald`, `Ice`) with smooth `360° Planetary Orbit`, native Fullscreen, and macOS `.saver` ScreenSaver bundle.

---

## 📦 Prebuilt Tri-OS Installers (GitHub Releases `v3.0.0`)

| Platform | Package | Architecture | Architecture Details |
| :--- | :--- | :--- | :--- |
| **🍎 macOS 11+** | `NALA-HWSensors-v3.0.0-macOS-Universal.dmg` | Universal 2 (`arm64` + `x86_64`) | Drag & drop `NALA-HWSensors.app` to `Applications` + included `NALA-HWSensors.saver` ScreenSaver (`Mach`, `Metal`, `IOKit`, `Keychain`) |
| **🪟 Windows 10/11** | `NALA-HWSensors-v3.0.0-Windows-x64.exe` | `x86_64` | Single-file standalone Rust + Win32 FFI executable (`NtQuerySystemInformation`, `GlobalMemoryStatusEx`, `EnumDisplayDevicesA`, loopback `127.0.0.1`) |
| **🐧 Ubuntu / Debian** | `nala-hwsensors_3.0.0_amd64.deb` | `amd64` (`x86_64`) | Static `musl` Rust binary (`/usr/bin/nala-hwsensors`, `/proc/stat`, `/sys/class/drm`, `nvidia-smi`, desktop + 360° screensaver `.desktop` launchers) |
| **🐧 Ubuntu / Debian ARM** | `nala-hwsensors_3.0.0_arm64.deb` | `arm64` (`aarch64`) | Static `musl` Rust binary for ARM64 Linux workstations / SBCs |

```bash
# Ubuntu / Debian quick install:
sudo dpkg -i nala-hwsensors_3.0.0_amd64.deb
nala-hwsensors                # Launch Dashboard & 3D Relief
nala-hwsensors --screensaver  # Launch 360° 3D Fullscreen Relief
```

---

## 🛠️ Build All Platforms From Source (0% Python)

```bash
# 1. Run Zero-PII & Zero-Secrets Security Audit
bash scripts/sheriff_audit.sh

# 2. Build macOS Universal .dmg, Windows x64 .exe, and Ubuntu amd64 + arm64 .deb + SHA256SUMS.txt
bash scripts/build_tri_os_release.sh
```

---

## 📁 Clean Repository Structure

```text
NALA-HWSensors/
├── macos-native/
│   ├── NALAHWSensorsApp.swift          # Native Universal macOS App (Mach, Metal, IOKit, Keychain)
│   ├── NALAHWSensorsScreenSaver.swift  # Native macOS ScreenSaverView (.saver bundle)
│   ├── build_macos_app.sh              # Universal 2 (.app + .saver) macOS bundler
│   └── AppIcon.icns                    # Official multi-resolution macOS App Icon
├── rust-engine/
│   └── src/main.rs                     # Pure Rust (0 crates) Windows x64 & Ubuntu/Debian engine
├── ui/
│   ├── index.html                      # Single unified offline Studio UI & 3D Relief Engine
│   └── NALA-HWSensors(FINAL).png       # Brand artwork / Linux icon
├── skins/
│   └── skins_manifest.json             # SHA-256 declarative skin token manifest
├── scripts/
│   ├── sheriff_audit.sh                # 0% Python Zero-PII & Zero-Secrets gate (source + binaries)
│   └── build_tri_os_release.sh         # Tri-OS Release Factory (.dmg, .exe, .deb, SHA256SUMS)
├── Start_NALA_HWSensors_Mac.command    # 1-Click macOS launcher
├── CAVEMAN_GUIDE_5LANG.md              # 5-Language Quickstart (DE / EN / FR / IT / RM)
├── LICENSE                             # Open-Source License
└── LICENSE_CHARITYWARE.md              # Optional Commercial Charityware Dual-License
```

---

## 🙏 Credits & Upstream Pioneers

Inspired by the original open-source **HWSensors / HWMonitor** community (`kozlek / Natan Zalkin`, `netkas`, `slice`, `usr-sse2`, `RehabMan`, `Michael Möller / OpenHardwareMonitor`, `Oliver Bolton / OBMenuBarWindow`, and `Bruce Allen / smartmontools`). Legacy kernel extensions (`FakeSMC.kext`) are completely decoupled and unused; `v3.0` uses only safe user-space APIs.

---

## 📜 License

- **Personal, Education, Research & Non-Profit:** Free & Open Source (`LICENSE`).
- **Commercial Use:** Fair-Use Charityware Dual-License (`LICENSE_CHARITYWARE.md`).
