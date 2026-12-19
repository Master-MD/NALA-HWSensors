import Cocoa
import WebKit
import IOKit
import IOKit.ps
import Metal
import Security
import Darwin

// ============================================================================
// NALA-HWSensors v3.0.0 — 100% Native Universal macOS (arm64 + x86_64) App
// Pure Dynamic Local Hardware Auto-Detection (Zero Hardcoded Specs, Zero PII)
// • Real Per-Core CPU Threads (Mach host_processor_info)
// • Real GPU Auto-Detection (Metal MTLCopyAllDevices + IOKit IOAccelerator)
// • Real Unified / System RAM (host_statistics64 + physicalMemory)
// • Real Root Volume Storage (FileManager volume stats)
// • Real Battery / AC Power Detection (IOPowerSources)
// • Real Network Throughput (getifaddrs delta)
// • Optional User-Configured Remote Nodes (macOS Keychain — Empty by Default)
// • Native macOS Fullscreen Space & 1-Click .saver ScreenSaver Installer
// ============================================================================

struct RemoteNodeConfig: Codable {
    var id: String
    var name: String
    var endpoint: String
    var token: String
}

final class KeychainVault {
    static let service = "org.mastermd.nala-hwsensors.remotes"
    static let account = "user-remote-nodes-v3"

    static func loadRemoteNodes() -> [RemoteNodeConfig] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let nodes = try? JSONDecoder().decode([RemoteNodeConfig].self, from: data) {
            return nodes
        }
        return []
    }

    static func saveRemoteNodes(_ nodes: [RemoteNodeConfig]) -> Bool {
        guard let data = try? JSONEncoder().encode(nodes) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func addOrUpdateNode(name: String, endpoint: String, token: String) -> [RemoteNodeConfig] {
        var nodes = loadRemoteNodes()
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanEndpoint.isEmpty else { return nodes }

        if let idx = nodes.firstIndex(where: { $0.name.lowercased() == cleanName.lowercased() }) {
            nodes[idx].endpoint = cleanEndpoint
            if !cleanToken.isEmpty { nodes[idx].token = cleanToken }
        } else {
            let id = "node-\(UUID().uuidString.prefix(8).lowercased())"
            nodes.append(RemoteNodeConfig(id: id, name: cleanName, endpoint: cleanEndpoint, token: cleanToken))
        }
        _ = saveRemoteNodes(nodes)
        return nodes
    }

    static func removeNode(id: String) -> [RemoteNodeConfig] {
        var nodes = loadRemoteNodes()
        nodes.removeAll { $0.id == id }
        _ = saveRemoteNodes(nodes)
        return nodes
    }
}

struct DetectedGPU: Codable {
    var name: String
    var memoryGB: Double
    var isUnified: Bool
    var isLowPower: Bool
}

struct LocalHardwareSample: Codable {
    var hostName: String
    var hwModel: String
    var cpuBrand: String
    var arch: String
    var osVersion: String
    var physicalCores: Int
    var logicalCores: Int
    var cpuPercent: Int
    var coreLoads: [Int]
    var gpuName: String
    var gpuCount: Int
    var gpuMemoryGB: Double
    var gpuUnified: Bool
    var gpuPercent: Int
    var gpus: [DetectedGPU]
    var ramPercent: Int
    var ramUsedGB: Double
    var ramTotalGB: Double
    var diskPercent: Int
    var diskUsedGB: Double
    var diskTotalGB: Double
    var hasBattery: Bool
    var batteryPercent: Int
    var isCharging: Bool
    var batteryTimeMinutes: Int
    var netUpKBps: Int
    var netDownKBps: Int
    var netInterface: String
    var thermalState: String
    var uptimeSeconds: Int
}

final class LocalMacHardwareReader {
    private var prevNetIn: UInt64 = 0
    private var prevNetOut: UInt64 = 0
    private var prevTime: TimeInterval = Date().timeIntervalSince1970
    private var prevCpuTicks: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []

    private let cachedHostName: String
    private let cachedHwModel: String
    private let cachedCpuBrand: String
    private let cachedPhysicalCores: Int
    private let cachedLogicalCores: Int
    private let cachedArch: String
    private let cachedOsVersion: String
    private let cachedGPUs: [DetectedGPU]

    init() {
        self.cachedHostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        self.cachedHwModel = LocalMacHardwareReader.sysctlString("hw.model") ?? "Mac"
        let brand = LocalMacHardwareReader.sysctlString("machdep.cpu.brand_string") ?? ""
        #if arch(arm64)
        self.cachedArch = "arm64"
        self.cachedCpuBrand = brand.isEmpty ? "Apple Silicon" : brand
        #elseif arch(x86_64)
        self.cachedArch = "x86_64"
        self.cachedCpuBrand = brand.isEmpty ? "Intel x86_64" : brand
        #else
        self.cachedArch = "Universal"
        self.cachedCpuBrand = brand.isEmpty ? "Mac CPU" : brand
        #endif

        let phys = LocalMacHardwareReader.sysctlInt("hw.physicalcpu")
        let logi = ProcessInfo.processInfo.activeProcessorCount
        self.cachedLogicalCores = max(1, logi)
        self.cachedPhysicalCores = phys > 0 ? phys : max(1, logi)
        self.cachedOsVersion = ProcessInfo.processInfo.operatingSystemVersionString
        self.cachedGPUs = LocalMacHardwareReader.detectMetalGPUs()
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sysctlInt(_ name: String) -> Int {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return 0 }
        return Int(val)
    }

    private static func detectMetalGPUs() -> [DetectedGPU] {
        let devices = MTLCopyAllDevices()
        if devices.isEmpty {
            if let def = MTLCreateSystemDefaultDevice() {
                let memGB = Double(def.recommendedMaxWorkingSetSize) / (1024.0 * 1024.0 * 1024.0)
                return [DetectedGPU(name: def.name, memoryGB: (memGB * 10).rounded() / 10, isUnified: def.hasUnifiedMemory, isLowPower: def.isLowPower)]
            }
            return []
        }
        // Prefer discrete / high-performance GPUs first if multiple exist
        let sorted = devices.sorted { a, b in
            if a.isLowPower != b.isLowPower { return !a.isLowPower }
            return a.recommendedMaxWorkingSetSize > b.recommendedMaxWorkingSetSize
        }
        return sorted.map { dev in
            let memGB = Double(dev.recommendedMaxWorkingSetSize) / (1024.0 * 1024.0 * 1024.0)
            return DetectedGPU(
                name: dev.name,
                memoryGB: (memGB * 10).rounded() / 10,
                isUnified: dev.hasUnifiedMemory,
                isLowPower: dev.isLowPower
            )
        }
    }

    private func readGPUUtilizationPercent() -> Int {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        let kr = IOServiceGetMatchingServices(mach_port_t(0), matching, &iterator)
        guard kr == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }

        var maxUtil = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = propsRef?.takeRetainedValue() as? [String: Any],
               let perf = dict["PerformanceStatistics"] as? [String: Any] {
                for key in ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %", "GPU Activity(%)"] {
                    if let v = perf[key] as? Int, v > maxUtil {
                        maxUtil = v
                    } else if let v = perf[key] as? NSNumber, v.intValue > maxUtil {
                        maxUtil = v.intValue
                    }
                }
            }
        }
        return min(100, max(0, maxUtil))
    }

    func sample() -> LocalHardwareSample {
        // 1. Real Per-Core CPU Utilization via Mach host_processor_info
        var numCPUsU: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        var loads: [Int] = []
        var avgCpu = 0

        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUsU, &cpuInfo, &numCpuInfo)
        if kr == KERN_SUCCESS, let info = cpuInfo {
            let n = Int(numCPUsU)
            var currentTicks: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []
            currentTicks.reserveCapacity(n)
            loads.reserveCapacity(n)
            var sumLoad = 0

            for i in 0..<n {
                let base = i * Int(CPU_STATE_MAX)
                let user = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
                let sys  = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
                let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
                let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
                currentTicks.append((user, sys, idle, nice))

                if i < prevCpuTicks.count {
                    let p = prevCpuTicks[i]
                    let dUser = user &- p.user
                    let dSys  = sys  &- p.sys
                    let dIdle = idle &- p.idle
                    let dNice = nice &- p.nice
                    let total = dUser &+ dSys &+ dIdle &+ dNice
                    let busy  = dUser &+ dSys &+ dNice
                    let pct   = total > 0 ? Int((Double(busy) / Double(total)) * 100.0) : 0
                    let clamped = min(100, max(0, pct))
                    loads.append(clamped)
                    sumLoad += clamped
                } else {
                    loads.append(0)
                }
            }
            prevCpuTicks = currentTicks
            if n > 0 {
                avgCpu = min(100, max(0, sumLoad / n))
            }
            let deallocSize = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), deallocSize)
        }
        if loads.isEmpty {
            loads = Array(repeating: 0, count: cachedLogicalCores)
        }

        // 2. Real Memory via physicalMemory + host_statistics64
        let totalMemBytes = ProcessInfo.processInfo.physicalMemory
        let ramTotalGB = Double(totalMemBytes) / (1024.0 * 1024.0 * 1024.0)
        var ramUsedGB = 0.0
        var ramPercent = 0
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let vmKr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if vmKr == KERN_SUCCESS {
            let pageSize = UInt64(vm_kernel_page_size)
            let usedBytes = UInt64(vmStats.active_count + vmStats.wire_count + vmStats.compressor_page_count) * pageSize
            ramUsedGB = Double(usedBytes) / (1024.0 * 1024.0 * 1024.0)
            ramPercent = min(100, max(0, Int((Double(usedBytes) / Double(max(1, totalMemBytes))) * 100.0)))
        }

        // 3. Real Root Disk Volume Capacity
        var diskTotalGB = 0.0
        var diskUsedGB = 0.0
        var diskPercent = 0
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let totalNum = attrs[.systemSize] as? NSNumber,
           let freeNum = attrs[.systemFreeSize] as? NSNumber {
            let totalD = totalNum.doubleValue
            let freeD = freeNum.doubleValue
            let usedD = max(0.0, totalD - freeD)
            diskTotalGB = totalD / 1_000_000_000.0
            diskUsedGB = usedD / 1_000_000_000.0
            diskPercent = totalD > 0 ? min(100, max(0, Int((usedD / totalD) * 100.0))) : 0
        }

        // 4. Real Battery / AC Power Detection
        var hasBattery = false
        var batteryPercent = 100
        var isCharging = true
        var batteryTimeMin = -1
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
           !list.isEmpty {
            for src in list {
                if let desc = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
                   let type = desc[kIOPSTypeKey as String] as? String,
                   type == kIOPSInternalBatteryType {
                    hasBattery = true
                    if let cap = desc[kIOPSCurrentCapacityKey as String] as? Int {
                        batteryPercent = cap
                    }
                    if let state = desc[kIOPSPowerSourceStateKey as String] as? String {
                        isCharging = (state == kIOPSACPowerValue)
                    }
                    if let tRem = desc[kIOPSTimeToEmptyKey as String] as? Int, tRem > 0 {
                        batteryTimeMin = tRem
                    } else if let tFull = desc[kIOPSTimeToFullChargeKey as String] as? Int, tFull > 0 {
                        batteryTimeMin = tFull
                    }
                    break
                }
            }
        }

        // 5. Real Network Throughput (getifaddrs)
        var netUpKBps = 0
        var netDownKBps = 0
        var activeIface = "en0"
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr {
            var totalIn: UInt64 = 0
            var totalOut: UInt64 = 0
            var maxIfaceBytes: UInt64 = 0
            var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
            while let current = ptr {
                let name = String(cString: current.pointee.ifa_name)
                let flags = Int32(current.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                if isUp && !isLoopback && name.hasPrefix("en"),
                   current.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                   let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    let ib = UInt64(data.pointee.ifi_ibytes)
                    let ob = UInt64(data.pointee.ifi_obytes)
                    totalIn &+= ib
                    totalOut &+= ob
                    if (ib &+ ob) > maxIfaceBytes {
                        maxIfaceBytes = ib &+ ob
                        activeIface = name
                    }
                }
                ptr = current.pointee.ifa_next
            }
            freeifaddrs(firstAddr)
            let now = Date().timeIntervalSince1970
            let dt = max(0.4, now - prevTime)
            if prevNetIn > 0 && totalIn >= prevNetIn && totalOut >= prevNetOut {
                netDownKBps = Int(Double(totalIn - prevNetIn) / 1024.0 / dt)
                netUpKBps = Int(Double(totalOut - prevNetOut) / 1024.0 / dt)
            }
            prevNetIn = totalIn
            prevNetOut = totalOut
            prevTime = now
        }

        // 6. Real Thermal State
        let thermalState: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:  thermalState = "Nominal"
        case .fair:     thermalState = "Warm"
        case .serious:  thermalState = "Hot"
        case .critical: thermalState = "Critical"
        @unknown default: thermalState = "Nominal"
        }

        // 7. Real GPU Metrics
        let primaryGPU = cachedGPUs.first
        let gpuPercent = readGPUUtilizationPercent()

        return LocalHardwareSample(
            hostName: cachedHostName,
            hwModel: cachedHwModel,
            cpuBrand: cachedCpuBrand,
            arch: cachedArch,
            osVersion: cachedOsVersion,
            physicalCores: cachedPhysicalCores,
            logicalCores: cachedLogicalCores,
            cpuPercent: avgCpu,
            coreLoads: loads,
            gpuName: primaryGPU?.name ?? "Integrated GPU",
            gpuCount: cachedGPUs.count,
            gpuMemoryGB: primaryGPU?.memoryGB ?? 0.0,
            gpuUnified: primaryGPU?.isUnified ?? false,
            gpuPercent: gpuPercent,
            gpus: cachedGPUs,
            ramPercent: ramPercent,
            ramUsedGB: (ramUsedGB * 10).rounded() / 10,
            ramTotalGB: (ramTotalGB * 10).rounded() / 10,
            diskPercent: diskPercent,
            diskUsedGB: (diskUsedGB * 10).rounded() / 10,
            diskTotalGB: (diskTotalGB * 10).rounded() / 10,
            hasBattery: hasBattery,
            batteryPercent: batteryPercent,
            isCharging: isCharging,
            batteryTimeMinutes: batteryTimeMin,
            netUpKBps: netUpKBps,
            netDownKBps: netDownKBps,
            netInterface: activeIface,
            thermalState: thermalState,
            uptimeSeconds: Int(ProcessInfo.processInfo.systemUptime)
        )
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var studioWindow: NSWindow?
    private var webView: WKWebView?
    private var timer: Timer?
    private let reader = LocalMacHardwareReader()
    private var compactMenuMode = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "NALAHWSensorsV3StatusItem"
        updateStatusBarAndWebView()

        let menu = NSMenu()
        let headerItem = NSMenuItem(title: "NALA-HWSensors v3.0 · Local Hardware Monitor", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem(title: "Dashboard & 3D Relief öffnen", action: #selector(openStudioWindow), keyEquivalent: "d"))
        menu.addItem(NSMenuItem(title: "360° 3D Performance Screensaver", action: #selector(startScreensaverMode), keyEquivalent: "s"))
        menu.addItem(NSMenuItem(title: "Echtes macOS Vollbild umschalten", action: #selector(toggleWindowFullscreen), keyEquivalent: "f"))
        menu.addItem(NSMenuItem(title: "macOS .saver Bildschirmschoner installieren", action: #selector(installSaverBundle), keyEquivalent: "i"))
        menu.addItem(NSMenuItem(title: "Menüleisten-Ansicht (Standard ↔ Kompakt)", action: #selector(toggleMenuStyle), keyEquivalent: "m"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Beenden", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu

        timer = Timer.scheduledTimer(withTimeInterval: 1.25, repeats: true) { [weak self] _ in
            self?.updateStatusBarAndWebView()
        }

        openStudioWindow()
    }

    private func formatRate(_ kbps: Int) -> String {
        if kbps >= 1024 {
            return String(format: "%.1fM", Double(kbps) / 1024.0)
        }
        return "\(kbps)K"
    }

    private func updateStatusBarAndWebView() {
        let s = reader.sample()
        if let btn = statusItem.button {
            let pwr = s.hasBattery ? (s.isCharging ? "⚡\(s.batteryPercent)%" : "🔋\(s.batteryPercent)%") : "🔌AC"
            if compactMenuMode {
                btn.title = "CPU \(s.cpuPercent)% · RAM \(s.ramPercent)% · \(pwr)"
            } else {
                btn.title = "CPU \(s.cpuPercent)% | GPU \(s.gpuPercent)% | RAM \(s.ramPercent)% | \(pwr) | ↑\(formatRate(s.netUpKBps)) ↓\(formatRate(s.netDownKBps))"
            }
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        }

        if let wv = webView,
           let jsonData = try? JSONEncoder().encode(s),
           let jsonStr = String(data: jsonData, encoding: .utf8) {
            let js = "if (window.updateNativeTelemetry) { window.updateNativeTelemetry(\(jsonStr)); }"
            wv.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func pushSavedRemoteNodesToUI() {
        guard let wv = webView else { return }
        // Only send non-secret metadata (id, name, masked host) to the WebView UI!
        let nodes = KeychainVault.loadRemoteNodes().map { node -> [String: String] in
            let hostOnly = URL(string: node.endpoint)?.host ?? "Keychain Endpoint"
            return ["id": node.id, "name": node.name, "host": hostOnly]
        }
        if let data = try? JSONSerialization.data(withJSONObject: nodes),
           let jsonStr = String(data: data, encoding: .utf8) {
            wv.evaluateJavaScript("if (window.updateSavedRemoteNodes) { window.updateSavedRemoteNodes(\(jsonStr)); }", completionHandler: nil)
        }
    }

    @objc private func toggleMenuStyle() {
        compactMenuMode.toggle()
        updateStatusBarAndWebView()
    }

    @objc private func openStudioWindow() {
        ensureStudioWindowLoaded()
        NSApp.setActivationPolicy(.regular)
        studioWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func startScreensaverMode() {
        openStudioWindow()
        webView?.evaluateJavaScript("if (window.openScreensaver) window.openScreensaver(true);", completionHandler: nil)
    }

    @objc private func toggleWindowFullscreen() {
        ensureStudioWindowLoaded()
        guard let win = studioWindow else { return }
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        win.toggleFullScreen(nil)
    }

    private func enterWindowFullscreen() {
        ensureStudioWindowLoaded()
        guard let win = studioWindow else { return }
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        }
    }

    private func exitWindowFullscreen() {
        guard let win = studioWindow else { return }
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        }
    }

    @objc private func installSaverBundle() {
        let fm = FileManager.default
        let userSaversDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Screen Savers", isDirectory: true)
        try? fm.createDirectory(at: userSaversDir, withIntermediateDirectories: true)
        let destURL = userSaversDir.appendingPathComponent("NALA-HWSensors.saver", isDirectory: true)

        if let bundledSaver = Bundle.main.url(forResource: "NALA-HWSensors", withExtension: "saver") {
            try? fm.removeItem(at: destURL)
            try? fm.copyItem(at: bundledSaver, to: destURL)
        }
        NSWorkspace.shared.activateFileViewerSelecting([destURL])
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nalaNative",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "toggleFullscreen":
            toggleWindowFullscreen()
        case "enterFullscreen":
            enterWindowFullscreen()
        case "exitFullscreen":
            exitWindowFullscreen()
        case "installScreenSaver":
            installSaverBundle()
        case "requestInitialSync":
            updateStatusBarAndWebView()
            pushSavedRemoteNodesToUI()
        case "addRemoteNode":
            let name = (body["name"] as? String) ?? ""
            let endpoint = (body["endpoint"] as? String) ?? ""
            let token = (body["token"] as? String) ?? ""
            _ = KeychainVault.addOrUpdateNode(name: name, endpoint: endpoint, token: token)
            pushSavedRemoteNodesToUI()
        case "removeRemoteNode":
            if let id = body["id"] as? String {
                _ = KeychainVault.removeNode(id: id)
                pushSavedRemoteNodesToUI()
            }
        default:
            break
        }
    }

    private func ensureStudioWindowLoaded() {
        if studioWindow != nil { return }
        let rect = NSRect(x: 0, y: 0, width: 1520, height: 940)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "NALA-HWSensors v3.0 — Native macOS Hardware Monitor & 3D Relief"
        win.collectionBehavior = [.fullScreenPrimary, .managed, .fullScreenAllowsTiling]
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "nalaNative")
        cfg.preferences.setValue(true, forKey: "fullScreenEnabled")
        if #available(macOS 12.3, *) {
            cfg.preferences.isElementFullscreenEnabled = true
        }

        let wv = WKWebView(frame: rect, configuration: cfg)
        wv.autoresizingMask = [.width, .height]

        if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ui") {
            wv.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        }
        win.contentView = wv
        self.webView = wv
        self.studioWindow = win
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
