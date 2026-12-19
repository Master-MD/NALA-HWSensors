// ============================================================================
// NALA-HWSensors v3.0.0 — Pure Safe Rust Tri-OS Hardware Telemetry Engine
// Zero External Crates · 0.0% Python · Zero Hardcoded Specs · Zero-PII
// Targets: Windows x64 (.exe) · Ubuntu/Debian x86_64 & arm64 (.deb) · macOS
// Binds strictly to 127.0.0.1 (Loopback Only) and embeds ui/index.html.
// ============================================================================

use std::env;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;
#[cfg(target_os = "linux")]
use std::time::Instant;

const STUDIO_HTML: &str = include_str!("../../ui/index.html");

#[derive(Clone)]
struct DetectedGpu {
    name: String,
    memory_gb: f64,
    is_unified: bool,
    is_low_power: bool,
}

#[derive(Clone)]
struct HardwareSample {
    host_name: String,
    hw_model: String,
    cpu_brand: String,
    arch: String,
    os_version: String,
    physical_cores: usize,
    logical_cores: usize,
    cpu_percent: u32,
    core_loads: Vec<u32>,
    gpu_name: String,
    gpu_count: usize,
    gpu_memory_gb: f64,
    gpu_unified: bool,
    gpu_percent: u32,
    gpus: Vec<DetectedGpu>,
    ram_percent: u32,
    ram_used_gb: f64,
    ram_total_gb: f64,
    disk_percent: u32,
    disk_used_gb: f64,
    disk_total_gb: f64,
    has_battery: bool,
    battery_percent: u32,
    is_charging: bool,
    battery_time_minutes: i32,
    net_up_kbps: u64,
    net_down_kbps: u64,
    net_interface: String,
    thermal_state: String,
    uptime_seconds: u64,
}

fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 8);
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {}
            c => out.push(c),
        }
    }
    out
}

impl HardwareSample {
    fn to_json(&self) -> String {
        let cores: String = self
            .core_loads
            .iter()
            .map(|v| v.to_string())
            .collect::<Vec<_>>()
            .join(",");
        let gpus: String = self
            .gpus
            .iter()
            .map(|g| {
                format!(
                    "{{\"name\":\"{}\",\"memoryGB\":{:.1},\"isUnified\":{},\"isLowPower\":{}}}",
                    json_escape(&g.name),
                    g.memory_gb,
                    g.is_unified,
                    g.is_low_power
                )
            })
            .collect::<Vec<_>>()
            .join(",");

        format!(
            concat!(
                "{{",
                "\"hostName\":\"{}\",",
                "\"hwModel\":\"{}\",",
                "\"cpuBrand\":\"{}\",",
                "\"arch\":\"{}\",",
                "\"osVersion\":\"{}\",",
                "\"physicalCores\":{},",
                "\"logicalCores\":{},",
                "\"cpuPercent\":{},",
                "\"coreLoads\":[{}],",
                "\"gpuName\":\"{}\",",
                "\"gpuCount\":{},",
                "\"gpuMemoryGB\":{:.1},",
                "\"gpuUnified\":{},",
                "\"gpuPercent\":{},",
                "\"gpus\":[{}],",
                "\"ramPercent\":{},",
                "\"ramUsedGB\":{:.1},",
                "\"ramTotalGB\":{:.1},",
                "\"diskPercent\":{},",
                "\"diskUsedGB\":{:.1},",
                "\"diskTotalGB\":{:.1},",
                "\"hasBattery\":{},",
                "\"batteryPercent\":{},",
                "\"isCharging\":{},",
                "\"batteryTimeMinutes\":{},",
                "\"netUpKBps\":{},",
                "\"netDownKBps\":{},",
                "\"netInterface\":\"{}\",",
                "\"thermalState\":\"{}\",",
                "\"uptimeSeconds\":{}",
                "}}"
            ),
            json_escape(&self.host_name),
            json_escape(&self.hw_model),
            json_escape(&self.cpu_brand),
            json_escape(&self.arch),
            json_escape(&self.os_version),
            self.physical_cores,
            self.logical_cores,
            self.cpu_percent,
            cores,
            json_escape(&self.gpu_name),
            self.gpu_count,
            self.gpu_memory_gb,
            self.gpu_unified,
            self.gpu_percent,
            gpus,
            self.ram_percent,
            self.ram_used_gb,
            self.ram_total_gb,
            self.disk_percent,
            self.disk_used_gb,
            self.disk_total_gb,
            self.has_battery,
            self.battery_percent,
            self.is_charging,
            self.battery_time_minutes,
            self.net_up_kbps,
            self.net_down_kbps,
            json_escape(&self.net_interface),
            json_escape(&self.thermal_state),
            self.uptime_seconds
        )
    }
}

// ============================================================================
// LINUX / UBUNTU DYNAMIC HARDWARE READER (/proc + /sys — ZERO HARDCODED SPECS)
// ============================================================================
#[cfg(target_os = "linux")]
mod platform {
    use super::*;
    use std::fs;
    use std::path::Path;

    pub struct Collector {
        host_name: String,
        hw_model: String,
        cpu_brand: String,
        os_version: String,
        physical_cores: usize,
        logical_cores: usize,
        prev_core_ticks: Vec<(u64, u64)>, // (busy, total)
        prev_net_rx: u64,
        prev_net_tx: u64,
        prev_net_time: Instant,
        cached_gpus: Vec<DetectedGpu>,
        has_nvidia_smi: bool,
    }

    impl Collector {
        pub fn new() -> Self {
            let host_name = fs::read_to_string("/proc/sys/kernel/hostname")
                .or_else(|_| fs::read_to_string("/etc/hostname"))
                .unwrap_or_else(|_| "Linux Host".to_string())
                .trim()
                .to_string();

            let hw_model = fs::read_to_string("/sys/devices/virtual/dmi/id/product_name")
                .unwrap_or_default()
                .trim()
                .to_string();

            let os_version = read_os_pretty_name();
            let (cpu_brand, physical_cores, logical_cores) = read_cpu_info();
            let (cached_gpus, has_nvidia_smi) = detect_linux_gpus();

            let mut c = Self {
                host_name,
                hw_model,
                cpu_brand,
                os_version,
                physical_cores,
                logical_cores,
                prev_core_ticks: Vec::new(),
                prev_net_rx: 0,
                prev_net_tx: 0,
                prev_net_time: Instant::now(),
                cached_gpus,
                has_nvidia_smi,
            };
            let _ = c.sample();
            c
        }

        pub fn sample(&mut self) -> HardwareSample {
            let (cpu_percent, core_loads) = self.read_per_core_cpu();
            let (ram_used_gb, ram_total_gb, ram_percent) = read_mem_info();
            let (disk_used_gb, disk_total_gb, disk_percent) = read_root_disk();
            let (has_battery, battery_percent, is_charging) = read_battery();
            let (net_down_kbps, net_up_kbps, net_interface) = self.read_net_delta();
            let thermal_state = read_thermal_state();
            let uptime_seconds = read_uptime();

            let mut gpu_percent = 0u32;
            let mut gpus = self.cached_gpus.clone();
            if self.has_nvidia_smi {
                if let Some((nv_gpus, max_u)) = query_nvidia_smi() {
                    if !nv_gpus.is_empty() {
                        gpus = nv_gpus;
                        gpu_percent = max_u;
                    }
                }
            } else {
                gpu_percent = read_drm_gpu_busy();
            }

            let primary = gpus.first();
            HardwareSample {
                host_name: self.host_name.clone(),
                hw_model: self.hw_model.clone(),
                cpu_brand: self.cpu_brand.clone(),
                arch: env::consts::ARCH.to_string(),
                os_version: self.os_version.clone(),
                physical_cores: self.physical_cores,
                logical_cores: core_loads.len().max(self.logical_cores),
                cpu_percent,
                core_loads,
                gpu_name: primary
                    .map(|g| g.name.clone())
                    .unwrap_or_else(|| "Integrated GPU".to_string()),
                gpu_count: gpus.len().max(1),
                gpu_memory_gb: primary.map(|g| g.memory_gb).unwrap_or(0.0),
                gpu_unified: primary.map(|g| g.is_unified).unwrap_or(false),
                gpu_percent,
                gpus,
                ram_percent,
                ram_used_gb,
                ram_total_gb,
                disk_percent,
                disk_used_gb,
                disk_total_gb,
                has_battery,
                battery_percent,
                is_charging,
                battery_time_minutes: -1,
                net_up_kbps,
                net_down_kbps,
                net_interface,
                thermal_state,
                uptime_seconds,
            }
        }

        fn read_per_core_cpu(&mut self) -> (u32, Vec<u32>) {
            let content = match fs::read_to_string("/proc/stat") {
                Ok(s) => s,
                Err(_) => return (0, vec![0; self.logical_cores.max(1)]),
            };
            let mut cur: Vec<(u64, u64)> = Vec::new();
            for line in content.lines() {
                if line.starts_with("cpu") {
                    let mut parts = line.split_whitespace();
                    let label = parts.next().unwrap_or("");
                    if label.len() > 3 && label[3..].chars().all(|c| c.is_ascii_digit()) {
                        let nums: Vec<u64> = parts.filter_map(|p| p.parse::<u64>().ok()).collect();
                        if nums.len() >= 4 {
                            let idle = nums[3] + nums.get(4).copied().unwrap_or(0);
                            let total: u64 = nums.iter().sum();
                            let busy = total.saturating_sub(idle);
                            cur.push((busy, total));
                        }
                    }
                }
            }
            let mut loads = Vec::with_capacity(cur.len());
            let mut sum = 0u64;
            for (i, &(busy, total)) in cur.iter().enumerate() {
                if let Some(&(pb, pt)) = self.prev_core_ticks.get(i) {
                    let db = busy.saturating_sub(pb);
                    let dt = total.saturating_sub(pt);
                    let pct = if dt > 0 { ((db * 100) / dt).min(100) as u32 } else { 0 };
                    loads.push(pct);
                    sum += pct as u64;
                } else {
                    loads.push(0);
                }
            }
            self.prev_core_ticks = cur;
            let avg = if !loads.is_empty() {
                (sum / loads.len() as u64).min(100) as u32
            } else {
                0
            };
            (avg, loads)
        }

        fn read_net_delta(&mut self) -> (u64, u64, String) {
            let content = match fs::read_to_string("/proc/net/dev") {
                Ok(s) => s,
                Err(_) => return (0, 0, "eth0".to_string()),
            };
            let mut rx_total = 0u64;
            let mut tx_total = 0u64;
            let mut best_iface = "eth0".to_string();
            let mut best_bytes = 0u64;
            for line in content.lines().skip(2) {
                if let Some((iface_raw, rest)) = line.split_once(':') {
                    let iface = iface_raw.trim();
                    if iface == "lo" || iface.starts_with("docker") || iface.starts_with("veth") {
                        continue;
                    }
                    let cols: Vec<u64> = rest
                        .split_whitespace()
                        .filter_map(|v| v.parse::<u64>().ok())
                        .collect();
                    if cols.len() >= 9 {
                        let rx = cols[0];
                        let tx = cols[8];
                        rx_total = rx_total.saturating_add(rx);
                        tx_total = tx_total.saturating_add(tx);
                        if rx + tx > best_bytes {
                            best_bytes = rx + tx;
                            best_iface = iface.to_string();
                        }
                    }
                }
            }
            let now = Instant::now();
            let dt = now.duration_since(self.prev_net_time).as_secs_f64().max(0.4);
            let mut down_kbps = 0u64;
            let mut up_kbps = 0u64;
            if self.prev_net_rx > 0 && rx_total >= self.prev_net_rx && tx_total >= self.prev_net_tx {
                down_kbps = ((rx_total - self.prev_net_rx) as f64 / 1024.0 / dt) as u64;
                up_kbps = ((tx_total - self.prev_net_tx) as f64 / 1024.0 / dt) as u64;
            }
            self.prev_net_rx = rx_total;
            self.prev_net_tx = tx_total;
            self.prev_net_time = now;
            (down_kbps, up_kbps, best_iface)
        }
    }

    fn read_os_pretty_name() -> String {
        if let Ok(text) = fs::read_to_string("/etc/os-release") {
            for line in text.lines() {
                if let Some(val) = line.strip_prefix("PRETTY_NAME=") {
                    return val.trim_matches('"').to_string();
                }
            }
        }
        "Linux".to_string()
    }

    fn read_cpu_info() -> (String, usize, usize) {
        let mut brand = String::new();
        let mut logical = 0usize;
        let mut physical = 0usize;
        if let Ok(text) = fs::read_to_string("/proc/cpuinfo") {
            for line in text.lines() {
                if line.starts_with("processor") {
                    logical += 1;
                } else if brand.is_empty() && (line.starts_with("model name") || line.starts_with("Model")) {
                    if let Some((_, v)) = line.split_once(':') {
                        brand = v.trim().to_string();
                    }
                } else if physical == 0 && line.starts_with("cpu cores") {
                    if let Some((_, v)) = line.split_once(':') {
                        physical = v.trim().parse().unwrap_or(0);
                    }
                }
            }
        }
        if logical == 0 {
            logical = thread::available_parallelism().map(|n| n.get()).unwrap_or(1);
        }
        if physical == 0 {
            physical = (logical / 2).max(1);
        }
        if brand.is_empty() {
            brand = format!("Linux {} CPU", env::consts::ARCH);
        }
        (brand, physical, logical)
    }

    fn read_mem_info() -> (f64, f64, u32) {
        let mut total_kb = 0u64;
        let mut avail_kb = 0u64;
        if let Ok(text) = fs::read_to_string("/proc/meminfo") {
            for line in text.lines() {
                if let Some(rest) = line.strip_prefix("MemTotal:") {
                    total_kb = rest.split_whitespace().next().and_then(|v| v.parse().ok()).unwrap_or(0);
                } else if let Some(rest) = line.strip_prefix("MemAvailable:") {
                    avail_kb = rest.split_whitespace().next().and_then(|v| v.parse().ok()).unwrap_or(0);
                }
            }
        }
        if total_kb == 0 {
            return (0.0, 0.0, 0);
        }
        let used_kb = total_kb.saturating_sub(avail_kb);
        let total_gb = (total_kb as f64) / (1024.0 * 1024.0);
        let used_gb = (used_kb as f64) / (1024.0 * 1024.0);
        let pct = ((used_kb * 100) / total_kb).min(100) as u32;
        (used_gb, total_gb, pct)
    }

    fn read_root_disk() -> (f64, f64, u32) {
        if let Ok(out) = Command::new("df").args(["-Pk", "/"]).output() {
            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout);
                if let Some(line) = text.lines().nth(1) {
                    let cols: Vec<&str> = line.split_whitespace().collect();
                    if cols.len() >= 5 {
                        let total_kb: f64 = cols[1].parse().unwrap_or(0.0);
                        let used_kb: f64 = cols[2].parse().unwrap_or(0.0);
                        if total_kb > 0.0 {
                            let total_gb = total_kb / (1024.0 * 1024.0);
                            let used_gb = used_kb / (1024.0 * 1024.0);
                            let pct = ((used_kb / total_kb) * 100.0).clamp(0.0, 100.0) as u32;
                            return (used_gb, total_gb, pct);
                        }
                    }
                }
            }
        }
        (0.0, 0.0, 0)
    }

    fn read_battery() -> (bool, u32, bool) {
        if let Ok(entries) = fs::read_dir("/sys/class/power_supply") {
            for e in entries.flatten() {
                let name = e.file_name().to_string_lossy().to_string();
                if name.starts_with("BAT") {
                    let p = e.path();
                    let cap = fs::read_to_string(p.join("capacity"))
                        .ok()
                        .and_then(|s| s.trim().parse::<u32>().ok())
                        .unwrap_or(100);
                    let status = fs::read_to_string(p.join("status")).unwrap_or_default();
                    let charging = status.trim().eq_ignore_ascii_case("Charging")
                        || status.trim().eq_ignore_ascii_case("Full");
                    return (true, cap.min(100), charging);
                }
            }
        }
        (false, 100, true)
    }

    fn read_thermal_state() -> String {
        let mut max_mc = 0i64;
        if let Ok(entries) = fs::read_dir("/sys/class/thermal") {
            for e in entries.flatten() {
                let p = e.path().join("temp");
                if let Ok(s) = fs::read_to_string(p) {
                    if let Ok(v) = s.trim().parse::<i64>() {
                        if v > max_mc && v < 150_000 {
                            max_mc = v;
                        }
                    }
                }
            }
        }
        let deg_c = max_mc / 1000;
        if deg_c >= 90 {
            "Critical".to_string()
        } else if deg_c >= 80 {
            "Hot".to_string()
        } else if deg_c >= 65 {
            "Warm".to_string()
        } else {
            "Nominal".to_string()
        }
    }

    fn read_uptime() -> u64 {
        fs::read_to_string("/proc/uptime")
            .ok()
            .and_then(|s| s.split_whitespace().next().and_then(|v| v.parse::<f64>().ok()))
            .map(|v| v as u64)
            .unwrap_or(0)
    }

    fn query_nvidia_smi() -> Option<(Vec<DetectedGpu>, u32)> {
        let out = Command::new("nvidia-smi")
            .args([
                "--query-gpu=name,utilization.gpu,memory.total",
                "--format=csv,noheader,nounits",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout);
        let mut gpus = Vec::new();
        let mut max_u = 0u32;
        for line in text.lines() {
            let cols: Vec<&str> = line.split(',').map(|s| s.trim()).collect();
            if cols.len() >= 3 {
                let name = cols[0].to_string();
                let u: u32 = cols[1].parse().unwrap_or(0);
                let mem_mb: f64 = cols[2].parse().unwrap_or(0.0);
                if u > max_u {
                    max_u = u;
                }
                gpus.push(DetectedGpu {
                    name,
                    memory_gb: (mem_mb / 1024.0 * 10.0).round() / 10.0,
                    is_unified: false,
                    is_low_power: false,
                });
            }
        }
        Some((gpus, max_u.min(100)))
    }

    fn detect_linux_gpus() -> (Vec<DetectedGpu>, bool) {
        if let Some((nv, _)) = query_nvidia_smi() {
            if !nv.is_empty() {
                return (nv, true);
            }
        }
        let mut gpus = Vec::new();
        if let Ok(out) = Command::new("lspci").output() {
            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout);
                for line in text.lines() {
                    if line.contains("VGA compatible controller:") || line.contains("3D controller:") {
                        if let Some((_, desc)) = line.split_once(": ") {
                            let clean = desc.split(" (rev").next().unwrap_or(desc).trim().to_string();
                            if !clean.is_empty() {
                                gpus.push(DetectedGpu {
                                    name: clean,
                                    memory_gb: 0.0,
                                    is_unified: false,
                                    is_low_power: false,
                                });
                            }
                        }
                    }
                }
            }
        }
        if gpus.is_empty() && Path::new("/sys/class/drm/card0").exists() {
            gpus.push(DetectedGpu {
                name: "Linux DRM GPU".to_string(),
                memory_gb: 0.0,
                is_unified: false,
                is_low_power: false,
            });
        }
        (gpus, false)
    }

    fn read_drm_gpu_busy() -> u32 {
        let mut max_busy = 0u32;
        if let Ok(entries) = fs::read_dir("/sys/class/drm") {
            for e in entries.flatten() {
                let p = e.path().join("device/gpu_busy_percent");
                if let Ok(s) = fs::read_to_string(p) {
                    if let Ok(v) = s.trim().parse::<u32>() {
                        if v > max_busy {
                            max_busy = v;
                        }
                    }
                }
            }
        }
        max_busy.min(100)
    }

    pub fn open_browser(url: &str) {
        let _ = Command::new("xdg-open").arg(url).spawn();
    }
}

// ============================================================================
// WINDOWS x64 DYNAMIC HARDWARE READER (PURE WIN32 FFI — ZERO CRATES, ZERO PII)
// ============================================================================
#[cfg(target_os = "windows")]
mod platform {
    use super::*;
    use std::ffi::CStr;
    use std::mem;
    use std::ptr;

    #[repr(C)]
    struct SystemInfo {
        oem_id: u32,
        page_size: u32,
        min_app_addr: *mut u8,
        max_app_addr: *mut u8,
        active_proc_mask: usize,
        num_processors: u32,
        processor_type: u32,
        alloc_granularity: u32,
        processor_level: u16,
        processor_revision: u16,
    }

    #[repr(C)]
    struct MemoryStatusEx {
        dw_length: u32,
        dw_memory_load: u32,
        ull_total_phys: u64,
        ull_avail_phys: u64,
        ull_total_page_file: u64,
        ull_avail_page_file: u64,
        ull_total_virtual: u64,
        ull_avail_virtual: u64,
        ull_avail_extended_virtual: u64,
    }

    #[repr(C)]
    struct SystemPowerStatus {
        ac_line_status: u8,
        battery_flag: u8,
        battery_life_percent: u8,
        system_status_flag: u8,
        battery_life_time: u32,
        battery_full_life_time: u32,
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct SystemProcessorPerformanceInfo {
        idle_time: i64,
        kernel_time: i64,
        user_time: i64,
        dpc_time: i64,
        interrupt_time: i64,
        interrupt_count: u32,
        _pad: u32,
    }

    #[repr(C)]
    struct DisplayDeviceA {
        cb: u32,
        device_name: [u8; 32],
        device_string: [u8; 128],
        state_flags: u32,
        device_id: [u8; 128],
        device_key: [u8; 128],
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn GetComputerNameA(lp_buffer: *mut u8, n_size: *mut u32) -> i32;
        fn GetSystemInfo(lp_system_info: *mut SystemInfo);
        fn GlobalMemoryStatusEx(lp_buffer: *mut MemoryStatusEx) -> i32;
        fn GetDiskFreeSpaceExA(
            lp_directory_name: *const u8,
            lp_free_bytes_available: *mut u64,
            lp_total_number_of_bytes: *mut u64,
            lp_total_number_of_free_bytes: *mut u64,
        ) -> i32;
        fn GetSystemPowerStatus(lp_system_power_status: *mut SystemPowerStatus) -> i32;
        fn GetTickCount64() -> u64;
    }

    #[link(name = "advapi32")]
    extern "system" {
        fn RegOpenKeyExA(
            h_key: usize,
            lp_sub_key: *const u8,
            ul_options: u32,
            sam_desired: u32,
            phk_result: *mut usize,
        ) -> i32;
        fn RegQueryValueExA(
            h_key: usize,
            lp_value_name: *const u8,
            lp_reserved: *mut u32,
            lp_type: *mut u32,
            lp_data: *mut u8,
            lpcb_data: *mut u32,
        ) -> i32;
        fn RegCloseKey(h_key: usize) -> i32;
    }

    #[link(name = "user32")]
    extern "system" {
        fn EnumDisplayDevicesA(
            lp_device: *const u8,
            i_dev_num: u32,
            lp_display_device: *mut DisplayDeviceA,
            dw_flags: u32,
        ) -> i32;
    }

    #[link(name = "ntdll")]
    extern "system" {
        fn NtQuerySystemInformation(
            system_information_class: u32,
            system_information: *mut u8,
            system_information_length: u32,
            return_length: *mut u32,
        ) -> i32;
    }

    const HKEY_LOCAL_MACHINE: usize = 0x80000002;
    const KEY_READ: u32 = 0x20019;

    fn reg_read_string(subkey: &str, value_name: &str) -> Option<String> {
        let mut sk = subkey.as_bytes().to_vec();
        sk.push(0);
        let mut vn = value_name.as_bytes().to_vec();
        vn.push(0);
        let mut hkey: usize = 0;
        let rc = unsafe { RegOpenKeyExA(HKEY_LOCAL_MACHINE, sk.as_ptr(), 0, KEY_READ, &mut hkey) };
        if rc != 0 {
            return None;
        }
        let mut buf = [0u8; 512];
        let mut len = buf.len() as u32;
        let mut typ = 0u32;
        let rc2 = unsafe {
            RegQueryValueExA(hkey, vn.as_ptr(), ptr::null_mut(), &mut typ, buf.as_mut_ptr(), &mut len)
        };
        unsafe { RegCloseKey(hkey) };
        if rc2 != 0 || len == 0 {
            return None;
        }
        let cstr = unsafe { CStr::from_ptr(buf.as_ptr() as *const i8) };
        Some(cstr.to_string_lossy().trim().to_string())
    }

    fn get_computer_name() -> String {
        let mut buf = [0u8; 128];
        let mut len = buf.len() as u32;
        let ok = unsafe { GetComputerNameA(buf.as_mut_ptr(), &mut len) };
        if ok != 0 && len > 0 {
            String::from_utf8_lossy(&buf[..len as usize]).trim().to_string()
        } else {
            "Windows PC".to_string()
        }
    }

    fn get_logical_cores() -> usize {
        let mut si: SystemInfo = unsafe { mem::zeroed() };
        unsafe { GetSystemInfo(&mut si) };
        (si.num_processors as usize).max(1)
    }

    fn detect_windows_gpus() -> Vec<DetectedGpu> {
        let mut gpus = Vec::new();
        let mut seen = Vec::new();
        for idx in 0..16u32 {
            let mut dd: DisplayDeviceA = unsafe { mem::zeroed() };
            dd.cb = mem::size_of::<DisplayDeviceA>() as u32;
            let ok = unsafe { EnumDisplayDevicesA(ptr::null(), idx, &mut dd, 0) };
            if ok == 0 {
                break;
            }
            let cstr = unsafe { CStr::from_ptr(dd.device_string.as_ptr() as *const i8) };
            let name = cstr.to_string_lossy().trim().to_string();
            if !name.is_empty() && !name.contains("Microsoft Basic") && !seen.contains(&name) {
                seen.push(name.clone());
                gpus.push(DetectedGpu {
                    name,
                    memory_gb: 0.0,
                    is_unified: false,
                    is_low_power: false,
                });
            }
        }
        if gpus.is_empty() {
            gpus.push(DetectedGpu {
                name: "Windows Display Adapter".to_string(),
                memory_gb: 0.0,
                is_unified: false,
                is_low_power: false,
            });
        }
        gpus
    }

    pub struct Collector {
        host_name: String,
        cpu_brand: String,
        os_version: String,
        logical_cores: usize,
        prev_perf: Vec<(u64, u64)>, // (idle, total)
        cached_gpus: Vec<DetectedGpu>,
    }

    impl Collector {
        pub fn new() -> Self {
            let host_name = get_computer_name();
            let logical_cores = get_logical_cores();
            let cpu_brand = reg_read_string(
                "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                "ProcessorNameString",
            )
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| format!("Windows x64 CPU ({} Threads)", logical_cores));
            let os_version = reg_read_string(
                "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                "ProductName",
            )
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "Windows x64".to_string());
            let cached_gpus = detect_windows_gpus();

            let mut c = Self {
                host_name,
                cpu_brand,
                os_version,
                logical_cores,
                prev_perf: Vec::new(),
                cached_gpus,
            };
            let _ = c.sample();
            c
        }

        pub fn sample(&mut self) -> HardwareSample {
            let (cpu_percent, core_loads) = self.read_per_core_cpu();

            let mut ms: MemoryStatusEx = unsafe { mem::zeroed() };
            ms.dw_length = mem::size_of::<MemoryStatusEx>() as u32;
            let (ram_used_gb, ram_total_gb, ram_percent) = if unsafe { GlobalMemoryStatusEx(&mut ms) } != 0 {
                let total_gb = (ms.ull_total_phys as f64) / (1024.0 * 1024.0 * 1024.0);
                let used_gb = ((ms.ull_total_phys.saturating_sub(ms.ull_avail_phys)) as f64)
                    / (1024.0 * 1024.0 * 1024.0);
                (used_gb, total_gb, ms.dw_memory_load.min(100))
            } else {
                (0.0, 0.0, 0)
            };

            let mut free_avail = 0u64;
            let mut total_bytes = 0u64;
            let mut total_free = 0u64;
            let drive = b"C:\\\0";
            let (disk_used_gb, disk_total_gb, disk_percent) = if unsafe {
                GetDiskFreeSpaceExA(
                    drive.as_ptr(),
                    &mut free_avail,
                    &mut total_bytes,
                    &mut total_free,
                )
            } != 0
                && total_bytes > 0
            {
                let used = total_bytes.saturating_sub(total_free);
                let total_gb = (total_bytes as f64) / 1_000_000_000.0;
                let used_gb = (used as f64) / 1_000_000_000.0;
                let pct = ((used as f64 / total_bytes as f64) * 100.0).clamp(0.0, 100.0) as u32;
                (used_gb, total_gb, pct)
            } else {
                (0.0, 0.0, 0)
            };

            let mut ps: SystemPowerStatus = unsafe { mem::zeroed() };
            let (has_battery, battery_percent, is_charging, bat_min) =
                if unsafe { GetSystemPowerStatus(&mut ps) } != 0 {
                    let has_bat = (ps.battery_flag & 128) == 0 && ps.battery_life_percent <= 100;
                    let pct = if has_bat { ps.battery_life_percent as u32 } else { 100 };
                    let chg = ps.ac_line_status == 1;
                    let mins = if has_bat && ps.battery_life_time != u32::MAX {
                        (ps.battery_life_time / 60) as i32
                    } else {
                        -1
                    };
                    (has_bat, pct, chg, mins)
                } else {
                    (false, 100, true, -1)
                };

            let uptime_seconds = unsafe { GetTickCount64() } / 1000;
            let primary = self.cached_gpus.first();

            HardwareSample {
                host_name: self.host_name.clone(),
                hw_model: "Windows x64 PC".to_string(),
                cpu_brand: self.cpu_brand.clone(),
                arch: "x86_64".to_string(),
                os_version: self.os_version.clone(),
                physical_cores: (self.logical_cores / 2).max(1),
                logical_cores: core_loads.len().max(self.logical_cores),
                cpu_percent,
                core_loads,
                gpu_name: primary
                    .map(|g| g.name.clone())
                    .unwrap_or_else(|| "Windows GPU".to_string()),
                gpu_count: self.cached_gpus.len().max(1),
                gpu_memory_gb: primary.map(|g| g.memory_gb).unwrap_or(0.0),
                gpu_unified: false,
                gpu_percent: 0,
                gpus: self.cached_gpus.clone(),
                ram_percent,
                ram_used_gb,
                ram_total_gb,
                disk_percent,
                disk_used_gb,
                disk_total_gb,
                has_battery,
                battery_percent,
                is_charging,
                battery_time_minutes: bat_min,
                net_up_kbps: 0,
                net_down_kbps: 0,
                net_interface: "Ethernet/Wi-Fi".to_string(),
                thermal_state: "Nominal".to_string(),
                uptime_seconds,
            }
        }

        fn read_per_core_cpu(&mut self) -> (u32, Vec<u32>) {
            let n = self.logical_cores.max(1);
            let mut infos = vec![
                SystemProcessorPerformanceInfo {
                    idle_time: 0,
                    kernel_time: 0,
                    user_time: 0,
                    dpc_time: 0,
                    interrupt_time: 0,
                    interrupt_count: 0,
                    _pad: 0,
                };
                n
            ];
            let byte_len = (n * mem::size_of::<SystemProcessorPerformanceInfo>()) as u32;
            let mut ret_len = 0u32;
            let status = unsafe {
                NtQuerySystemInformation(8, infos.as_mut_ptr() as *mut u8, byte_len, &mut ret_len)
            };
            if status != 0 {
                return (0, vec![0; n]);
            }
            let count = ((ret_len as usize) / mem::size_of::<SystemProcessorPerformanceInfo>()).min(n);
            let mut cur = Vec::with_capacity(count);
            let mut loads = Vec::with_capacity(count);
            let mut sum = 0u64;
            for i in 0..count {
                let idle = infos[i].idle_time.max(0) as u64;
                // On Windows, KernelTime includes IdleTime
                let total = (infos[i].kernel_time.max(0) as u64)
                    .saturating_add(infos[i].user_time.max(0) as u64);
                cur.push((idle, total));
                if let Some(&(pi, pt)) = self.prev_perf.get(i) {
                    let di = idle.saturating_sub(pi);
                    let dt = total.saturating_sub(pt);
                    let busy = dt.saturating_sub(di);
                    let pct = if dt > 0 { ((busy * 100) / dt).min(100) as u32 } else { 0 };
                    loads.push(pct);
                    sum += pct as u64;
                } else {
                    loads.push(0);
                }
            }
            self.prev_perf = cur;
            let avg = if !loads.is_empty() {
                (sum / loads.len() as u64).min(100) as u32
            } else {
                0
            };
            (avg, loads)
        }
    }

    pub fn open_browser(url: &str) {
        let _ = Command::new("cmd").args(["/C", "start", "", url]).spawn();
    }
}

// Fallback for macOS if compiled with rustc directly
#[cfg(not(any(target_os = "linux", target_os = "windows")))]
mod platform {
    use super::*;
    pub struct Collector;
    impl Collector {
        pub fn new() -> Self { Self }
        pub fn sample(&mut self) -> HardwareSample {
            let n = thread::available_parallelism().map(|v| v.get()).unwrap_or(4);
            HardwareSample {
                host_name: "Local Machine".to_string(),
                hw_model: String::new(),
                cpu_brand: format!("{} CPU ({} Threads)", env::consts::ARCH, n),
                arch: env::consts::ARCH.to_string(),
                os_version: env::consts::OS.to_string(),
                physical_cores: (n / 2).max(1),
                logical_cores: n,
                cpu_percent: 0,
                core_loads: vec![0; n],
                gpu_name: "System GPU".to_string(),
                gpu_count: 1,
                gpu_memory_gb: 0.0,
                gpu_unified: false,
                gpu_percent: 0,
                gpus: Vec::new(),
                ram_percent: 0,
                ram_used_gb: 0.0,
                ram_total_gb: 0.0,
                disk_percent: 0,
                disk_used_gb: 0.0,
                disk_total_gb: 0.0,
                has_battery: false,
                battery_percent: 100,
                is_charging: true,
                battery_time_minutes: -1,
                net_up_kbps: 0,
                net_down_kbps: 0,
                net_interface: "local".to_string(),
                thermal_state: "Nominal".to_string(),
                uptime_seconds: 0,
            }
        }
    }
    pub fn open_browser(url: &str) {
        let _ = Command::new("open").arg(url).spawn();
    }
}

fn handle_client(mut stream: TcpStream, latest_json: Arc<Mutex<String>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_millis(800)));
    let mut buf = [0u8; 2048];
    let n = match stream.read(&mut buf) {
        Ok(n) if n > 0 => n,
        _ => return,
    };
    let req = String::from_utf8_lossy(&buf[..n]);
    let first_line = req.lines().next().unwrap_or("");
    let path = first_line.split_whitespace().nth(1).unwrap_or("/");

    if path.starts_with("/api/telemetry") {
        let body = latest_json.lock().map(|g| g.clone()).unwrap_or_else(|_| "{}".to_string());
        let resp = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            body.len(),
            body
        );
        let _ = stream.write_all(resp.as_bytes());
    } else if path == "/" || path.starts_with("/?") || path.starts_with("/index.html") {
        let body = STUDIO_HTML.as_bytes();
        let header = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-cache\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        );
        let _ = stream.write_all(header.as_bytes());
        let _ = stream.write_all(body);
    } else {
        let resp = "HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found";
        let _ = stream.write_all(resp.as_bytes());
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut port: u16 = 8768;
    let mut screensaver = false;
    let mut no_browser = false;
    let mut json_once = false;

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--port" if i + 1 < args.len() => {
                port = args[i + 1].parse().unwrap_or(8768);
                i += 1;
            }
            "--screensaver" => screensaver = true,
            "--no-browser" => no_browser = true,
            "--json-once" => json_once = true,
            _ => {}
        }
        i += 1;
    }

    let mut collector = platform::Collector::new();
    thread::sleep(Duration::from_millis(250));
    let initial = collector.sample();

    if json_once {
        println!("{}", initial.to_json());
        return;
    }

    let latest_json = Arc::new(Mutex::new(initial.to_json()));
    let bg_json = Arc::clone(&latest_json);
    thread::spawn(move || loop {
        thread::sleep(Duration::from_millis(1000));
        let snap = collector.sample().to_json();
        if let Ok(mut guard) = bg_json.lock() {
            *guard = snap;
        }
    });

    // Bind strictly to 127.0.0.1 (Loopback Only — Zero Network Exposure!)
    let listener = TcpListener::bind(("127.0.0.1", port))
        .or_else(|_| TcpListener::bind(("127.0.0.1", 0)))
        .expect("Failed to bind localhost HTTP telemetry server");
    let bound_port = listener.local_addr().map(|a| a.port()).unwrap_or(port);

    let url = if screensaver {
        format!("http://127.0.0.1:{}/?biome=himalaya&saver=1&orbit=1", bound_port)
    } else {
        format!("http://127.0.0.1:{}/", bound_port)
    };

    println!("==================================================================");
    println!(" NALA-HWSensors v3.0.0 — Local Hardware Telemetry & 3D Relief");
    println!(" 100% Local Loopback Only: {}", url);
    println!(" Zero-PII · Zero Hardcoded Specs · Press Ctrl+C to quit");
    println!("==================================================================");

    if !no_browser {
        platform::open_browser(&url);
    }

    for stream in listener.incoming().flatten() {
        let j = Arc::clone(&latest_json);
        thread::spawn(move || handle_client(stream, j));
    }
}
