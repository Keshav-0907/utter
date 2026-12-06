import Darwin
import Foundation
import IOKit
import MLX

/// What this Mac is: read once, it does not change while the app runs.
struct MacSpecs {
    let chip: String
    let performanceCores: Int
    let efficiencyCores: Int
    let totalCores: Int
    /// nil when the GPU does not report it.
    let gpuCores: Int?
    let memoryBytes: UInt64
    let macOS: String

    static let current = MacSpecs()

    private init() {
        chip = Self.sysctlString("machdep.cpu.brand_string") ?? "Unknown chip"
        performanceCores = Self.sysctlInt("hw.perflevel0.physicalcpu") ?? 0
        efficiencyCores = Self.sysctlInt("hw.perflevel1.physicalcpu") ?? 0
        totalCores = Self.sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount
        gpuCores = Self.gpuCoreCount()
        memoryBytes = ProcessInfo.processInfo.physicalMemory
        let version = ProcessInfo.processInfo.operatingSystemVersion
        macOS = "macOS \(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
    }

    var memoryGB: Double { Double(memoryBytes) / 1_073_741_824 }

    /// "4 performance + 6 efficiency", or just the count on a chip without the split.
    var coreDescription: String {
        guard performanceCores > 0, efficiencyCores > 0 else { return "\(totalCores) cores" }
        return "\(performanceCores) performance + \(efficiencyCores) efficiency"
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    /// Apple GPUs publish their core count on the AGXAccelerator service.
    private static func gpuCoreCount() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let property = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)
        return (property?.takeRetainedValue() as? NSNumber)?.intValue
    }
}

/// Samples Utter's own memory and CPU use and the Mac's memory, for the System page.
/// Runs only while that page is on screen.
@MainActor
final class SystemMonitor: ObservableObject {
    enum Pressure {
        case normal, warning, critical

        var title: String {
            switch self {
            case .normal: "Normal"
            case .warning: "Elevated"
            case .critical: "High"
            }
        }
    }

    struct Sample: Equatable {
        /// Utter's memory as Activity Monitor's "Memory" column counts it.
        var appFootprint: UInt64
        /// Percent of one core, as Activity Monitor shows it (can exceed 100).
        var appCPUPercent: Double
        var systemUsed: UInt64
        var systemTotal: UInt64
        var swapUsed: UInt64
        var pressure: Pressure
        /// MLX GPU memory in use by loaded models and their working buffers.
        var mlxActive: Int
        /// Freed MLX buffers kept for reuse.
        var mlxCache: Int
    }

    @Published private(set) var sample: Sample?

    private var timer: Timer?
    private var lastCPU: (seconds: Double, at: Date)?

    func start() {
        guard timer == nil else { return }
        lastCPU = nil
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let (used, total) = Self.systemMemory()
        sample = Sample(
            appFootprint: Self.footprint(),
            appCPUPercent: cpuPercent(),
            systemUsed: used,
            systemTotal: total,
            swapUsed: Self.swapUsed(),
            pressure: Self.pressure(),
            mlxActive: Memory.activeMemory,
            mlxCache: Memory.cacheMemory
        )
    }

    // MARK: Readings

    /// phys_footprint: the number Activity Monitor shows in its Memory column.
    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// CPU time used by all of Utter's threads since the last sample, over the time that passed.
    private func cpuPercent() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        let now = (seconds: seconds(usage.ru_utime) + seconds(usage.ru_stime), at: Date())
        defer { lastCPU = now }
        guard let last = lastCPU else { return 0 }
        let wall = now.at.timeIntervalSince(last.at)
        guard wall > 0 else { return 0 }
        return max(0, (now.seconds - last.seconds) / wall * 100)
    }

    /// Memory in use the way Activity Monitor's "Memory Used" counts it: app memory
    /// (anonymous pages that cannot simply be dropped) plus wired plus compressed.
    static func systemMemory() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(vm_kernel_page_size)
        let appPages = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        let used = (appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    static func swapUsed() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return 0 }
        return swap.xsu_used
    }

    static func pressure() -> Pressure {
        switch MacSpecs.sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1 {
        case 4: .critical
        case 2: .warning
        default: .normal
        }
    }
}
