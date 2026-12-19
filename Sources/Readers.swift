import Darwin
import Foundation
import IOKit

// MARK: - ps: every process, including system ones (ps is allowed to read them all)

struct PsRow {
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let nice: Int32
    let rssKB: UInt64
    let cpuSeconds: Double
    let command: String
}

enum PsReader {
    static func read() -> [PsRow] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Config.psPath)
        task.arguments = ["-axww", "-o", "pid=,ppid=,uid=,nice=,rss=,time=,command="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            Log.error("could not run ps: \(error)")
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n").compactMap(parse)
    }

    /// Splits "  123   1  501  0  2048  0:01.37 /path/to/thing --arg" into its seven columns.
    static func parse(_ line: Substring) -> PsRow? {
        var fields: [Substring] = []
        var rest = line[...]
        for index in 0..<6 {
            rest = rest.drop(while: { $0 == " " })
            if let end = rest.firstIndex(of: " ") {
                fields.append(rest[..<end])
                rest = rest[end...]
            } else if index == 5 {
                fields.append(rest)
                rest = ""
            } else {
                return nil
            }
        }
        guard let pid = Int32(fields[0]),
              let ppid = Int32(fields[1]),
              let uid = UInt32(fields[2]),
              let nice = Int32(fields[3]),
              let rss = UInt64(fields[4]) else { return nil }
        let command = String(rest.drop(while: { $0 == " " }))
        return PsRow(pid: pid, ppid: ppid, uid: uid, nice: nice, rssKB: rss,
                     cpuSeconds: parseTime(fields[5]), command: command)
    }

    /// ps prints CPU time as "M:SS.ss", "H:MM:SS" or "D-HH:MM:SS".
    static func parseTime(_ text: Substring) -> Double {
        var days = 0.0
        var body = text
        if let dash = text.firstIndex(of: "-") {
            days = Double(text[..<dash]) ?? 0
            body = text[text.index(after: dash)...]
        }
        var total = 0.0
        for part in body.split(separator: ":") {
            total = total * 60 + (Double(part) ?? 0)
        }
        return days * 86_400 + total
    }
}

// MARK: - Program path for each process (cached; checked against the command so a reused pid is caught)

final class ProcPathCache {
    private var cache: [Int32: (command: String, path: String)] = [:]

    func path(pid: Int32, command: String) -> String {
        if let hit = cache[pid], hit.command == command { return hit.path }
        // PROC_PIDPATHINFO_MAXSIZE (a C macro Swift cannot import) is 4 x MAXPATHLEN.
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        let path = length > 0 ? String(cString: buffer) : Self.fallback(command)
        cache[pid] = (command, path)
        return path
    }

    func keepOnly(_ pids: Set<Int32>) {
        cache = cache.filter { pids.contains($0.key) }
    }

    private static func fallback(_ command: String) -> String {
        if command.hasPrefix("(") && command.hasSuffix(")") {
            return String(command.dropFirst().dropLast())
        }
        return String(command.split(separator: " ").first ?? Substring(command))
    }
}

// MARK: - Memory footprint and disk bytes (only for our own processes; macOS hides the rest)

struct RusageSample {
    let footprint: UInt64
    let diskTotalBytes: UInt64
}

enum RusageReader {
    static func read(pid: Int32) -> RusageSample? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        return RusageSample(footprint: info.ri_phys_footprint,
                            diskTotalBytes: info.ri_diskio_bytesread &+ info.ri_diskio_byteswritten)
    }
}

// MARK: - kernel_task: ps does not list it, but top (allowed to read it) does

final class KernelTaskReader {
    private let lock = NSLock()
    private var process: Process?
    private var buffer = ""
    private var latestCpuPerCore = 0.0
    private var latestMemory: UInt64 = 0

    func start(intervalSeconds: Double) {
        guard process == nil else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Config.topPath)
        task.arguments = ["-l", "0", "-s", String(Int(max(1, intervalSeconds))),
                          "-pid", "0", "-stats", "pid,cpu,mem"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.consume(String(decoding: data, as: UTF8.self))
        }
        do {
            try task.run()
            process = task
        } catch {
            Log.error("could not run top for kernel_task: \(error)")
        }
    }

    func stop() {
        process?.terminate()
        process = nil
    }

    /// Latest kernel_task CPU (percent of ONE core, as top reports it) and memory.
    func latest() -> (cpuPerCore: Double, memory: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (latestCpuPerCore, latestMemory)
    }

    private func consume(_ chunk: String) {
        lock.lock()
        defer { lock.unlock() }
        buffer += chunk
        while let newline = buffer.firstIndex(of: "\n") {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            let parts = line.split(separator: " ")
            guard parts.count >= 3, parts[0] == "0", let cpu = Double(parts[1]) else { continue }
            latestCpuPerCore = cpu
            latestMemory = Self.parseTopMemory(parts[2])
        }
    }

    /// top prints memory like "58M", "58M+", "1024K", "1G".
    static func parseTopMemory(_ text: Substring) -> UInt64 {
        let clean = text.filter { $0.isNumber || $0 == "." || $0.isLetter }
        guard let unit = clean.last, unit.isLetter, let value = Double(clean.dropLast()) else {
            return UInt64(Double(clean) ?? 0)
        }
        let multiplier: Double
        switch unit {
        case "K": multiplier = 1024
        case "M": multiplier = 1024 * 1024
        case "G": multiplier = 1024 * 1024 * 1024
        default: multiplier = 1
        }
        return UInt64(value * multiplier)
    }
}

// MARK: - Whole-Mac numbers: CPU, memory, swap, disk

final class SystemReader {
    private let host = mach_host_self()
    private var lastTicks: [UInt32]?
    private var lastDisk: (read: UInt64, write: UInt64, at: Date)?
    private var lastSpace: (free: Int64, total: Int64, at: Date)?
    private let temperatures = TemperatureReader()
    let cores = ProcessInfo.processInfo.activeProcessorCount
    lazy var chipName: String = Self.sysctlString("machdep.cpu.brand_string") ?? "CPU"
    lazy var bootTime: Date? = Self.readBootTime()

    func sample() -> SystemSnapshot {
        var snap = SystemSnapshot()
        snap.cores = cores
        snap.chipName = chipName
        snap.bootTime = bootTime
        readCpu(into: &snap)
        readMemory(into: &snap)
        readSwap(into: &snap)
        readDiskSpace(into: &snap)
        readDiskSpeed(into: &snap)
        let temps = temperatures.read()
        snap.chipTemp = temps.chipMax
        snap.chipTempAverage = temps.chipAverage
        snap.batteryTemp = temps.battery
        snap.ssdTemp = temps.ssd
        snap.thermalState = ProcessInfo.processInfo.thermalState
        return snap
    }

    private func readCpu(into snap: inout SystemSnapshot) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        defer { lastTicks = ticks }
        guard let last = lastTicks else { return }
        // Order: user, system, idle, nice. Wrapping subtraction survives counter roll-over.
        let user = Double(ticks[0] &- last[0]) + Double(ticks[3] &- last[3])
        let system = Double(ticks[1] &- last[1])
        let idle = Double(ticks[2] &- last[2])
        let total = user + system + idle
        guard total > 0 else { return }
        snap.cpuUserPercent = user / total * 100
        snap.cpuSystemPercent = system / total * 100
        snap.cpuPercent = (user + system) / total * 100
    }

    private func readMemory(into snap: inout SystemSnapshot) {
        snap.memTotal = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        var pageSize: vm_size_t = 0
        host_page_size(host, &pageSize)
        let page = UInt64(pageSize)
        // Same formula as Activity Monitor's "Memory Used": app + wired + compressed.
        let appPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = appPages > purgeable ? appPages - purgeable : 0
        let wired = UInt64(stats.wire_count)
        let compressed = UInt64(stats.compressor_page_count)
        snap.memUsed = (app + wired + compressed) * page
        snap.memCompressed = compressed * page
        snap.memCached = (UInt64(stats.external_page_count) + purgeable) * page
    }

    private func readSwap(into snap: inout SystemSnapshot) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return }
        snap.swapTotal = usage.xsu_total
        snap.swapUsed = usage.xsu_used
    }

    private func readDiskSpace(into snap: inout SystemSnapshot) {
        if let last = lastSpace,
           Date().timeIntervalSince(last.at) < Config.diskSpaceRefreshSeconds {
            snap.diskFree = last.free
            snap.diskTotal = last.total
            return
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey,
                                         .volumeTotalCapacityKey]
        let values: URLResourceValues
        do {
            values = try URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
        } catch {
            Log.error("could not read free disk space: \(error)")
            return
        }
        snap.diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
        snap.diskTotal = Int64(values.volumeTotalCapacity ?? 0)
        lastSpace = (snap.diskFree, snap.diskTotal, Date())
    }

    private func readDiskSpeed(into snap: inout SystemSnapshot) {
        guard let now = Self.diskBytes() else { return }
        let at = Date()
        defer { lastDisk = (now.read, now.write, at) }
        guard let last = lastDisk else { return }
        let seconds = at.timeIntervalSince(last.at)
        guard seconds > 0 else { return }
        snap.diskReadPerSec = now.read >= last.read ? Double(now.read - last.read) / seconds : 0
        snap.diskWritePerSec = now.write >= last.write ? Double(now.write - last.write) / seconds : 0
    }

    /// Total bytes read/written by every disk since boot (IOKit storage statistics).
    private static func diskBytes() -> (read: UInt64, write: UInt64)? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOBlockStorageDriver")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0
        var write: UInt64 = 0
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["Statistics"] as? [String: Any] {
                read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                write += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return (read, write)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func readBootTime() -> Date? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }
}
