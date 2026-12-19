import Foundation

enum ProcSection: String, CaseIterable {
    case apps = "Apps"
    case background = "Background processes"
    case system = "macOS processes"

    init?(key: String) {
        switch key {
        case "apps": self = .apps
        case "background": self = .background
        case "system": self = .system
        default: return nil
        }
    }

    var defaultSymbol: String {
        switch self {
        case .apps: return "app"
        case .background: return "terminal"
        case .system: return "gearshape"
        }
    }
}

/// One running process, after one sample.
struct ProcInfo: Identifiable {
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    /// Unix priority: 0 = normal, above 0 = gives way to other programs.
    let nice: Int32
    let name: String
    let path: String
    let command: String
    /// Share of the whole Mac (all cores together), 0-100.
    let cpuPercent: Double
    let memoryBytes: UInt64
    /// nil when macOS does not let a normal app read it (system processes).
    let diskBytesPerSec: Double?
    /// Friendly label inside its group ("Test worker", "Dev server"...).
    var part: String = ""

    var id: Int32 { pid }
}

/// One row in the Processes tab: an app or a named set of processes.
struct ProcGroup: Identifiable {
    let id: String
    let name: String
    let note: String?
    let section: ProcSection
    let iconPath: String?
    let symbol: String
    let procs: [ProcInfo]
    /// The whole row was set to Low and is kept low; single processes in it cannot go Normal.
    var isRememberedLow = false

    var cpuPercent: Double { procs.reduce(0) { $0 + $1.cpuPercent } }
    var memoryBytes: UInt64 { procs.reduce(0) { $0 + $1.memoryBytes } }
    var diskBytesPerSec: Double { procs.reduce(0) { $0 + ($1.diskBytesPerSec ?? 0) } }
    var isLowPriority: Bool { procs.contains { $0.nice > 0 } }
}

struct SystemSnapshot {
    var cpuPercent = 0.0
    var cpuUserPercent = 0.0
    var cpuSystemPercent = 0.0
    var memTotal: UInt64 = 0
    var memUsed: UInt64 = 0
    var memCompressed: UInt64 = 0
    var memCached: UInt64 = 0
    var swapTotal: UInt64 = 0
    var swapUsed: UInt64 = 0
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var diskReadPerSec = 0.0
    var diskWritePerSec = 0.0
    var bootTime: Date?
    var cores = 0
    var chipName = ""
    var processCount = 0
    var chipTemp: Double?
    var chipTempAverage: Double?
    var batteryTemp: Double?
    var ssdTemp: Double?
    var thermalState: ProcessInfo.ThermalState = .nominal

    var memPercent: Double { memTotal == 0 ? 0 : Double(memUsed) / Double(memTotal) * 100 }

    var swapIsHigh: Bool {
        swapTotal > 0 && Double(swapUsed) / Double(swapTotal) > Config.warnSwapFraction
    }

    /// Hot = the chip is past the warning line, or macOS says it is slowing the Mac down.
    var chipIsHot: Bool {
        (chipTemp ?? 0) > Config.warnChipCelsius
            || thermalState == .serious || thermalState == .critical
    }
}

struct History {
    var cpu: [Double] = []
    var memory: [Double] = []
    var disk: [Double] = []
    var chipTemp: [Double] = []

    mutating func add(_ s: SystemSnapshot) {
        append(&cpu, s.cpuPercent)
        append(&memory, s.memPercent)
        append(&disk, s.diskReadPerSec + s.diskWritePerSec)
        if let temp = s.chipTemp { append(&chipTemp, temp) }
    }

    private func append(_ list: inout [Double], _ value: Double) {
        list.append(value)
        if list.count > Config.historyPoints { list.removeFirst(list.count - Config.historyPoints) }
    }
}
