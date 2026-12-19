import Foundation

/// Every tunable number lives here, so nothing is hidden inside a view.
enum Config {
    /// Shown in the window title, menus and alerts.
    static let appName = "Simple Task Manager"

    /// Only the installed copy (not the one in ./build) registers itself to open at login.
    static let installFolder = "/Applications/"

    /// The macOS tools the app reads process numbers from.
    static let psPath = "/bin/ps"
    static let topPath = "/usr/bin/top"

    /// How often the lists and graphs refresh, in seconds.
    static let refreshSeconds: Double = 2

    /// How many samples the Performance graphs keep (60 x 2 s = 2 minutes).
    static let historyPoints = 60

    /// Heat shading: a cell reaches its darkest colour at these values.
    static let heatCpuFullAtPercent: Double = 50
    static let heatMemoryFullAtBytes: Double = 2 * 1024 * 1024 * 1024
    static let heatDiskFullAtBytesPerSec: Double = 20 * 1024 * 1024

    /// The Disk graph never scales below this, so idle noise stays flat.
    static let diskGraphMinScaleBytesPerSec: Double = 1024 * 1024

    /// Free disk space changes slowly and is costly to ask for, so it is read less often.
    static let diskSpaceRefreshSeconds: Double = 30

    /// "Low priority" = this Unix nice value (0 is normal, 20 the lowest).
    static let lowPriorityNice: Int32 = 10

    /// Temperature sensors, by the start of their name (Apple silicon names).
    /// "PMU tdie" = the chip's die (CPU/GPU); "gas gauge battery" = battery; "NAND" = the SSD.
    static let chipSensorPrefixes = ["PMU tdie"]
    static let batterySensorPrefixes = ["gas gauge battery"]
    static let ssdSensorPrefixes = ["NAND"]
    /// Readings outside this range are sensor glitches and are ignored.
    static let validTemperatureRange: ClosedRange<Double> = 1...150
    static let temperatureGraphMaxCelsius: Double = 110

    /// The floating monitor turns a value red-orange above these.
    static let warnCpuPercent: Double = 80
    static let warnSwapFraction: Double = 0.8
    static let warnChipCelsius: Double = 85

    /// A launch this soon after the user logged in is treated as the "open at login" launch,
    /// which shows only the floating monitor.
    static let loginLaunchWindowSeconds: Double = 120

    /// How far up the parent chain a process looks for a group that adopts it.
    static let adoptMaxDepth = 15

    /// Programs under these folders belong to macOS (except the user's own /usr/local).
    static let systemPathPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/"]
    static let nonSystemPathPrefixes = ["/usr/local/"]

    /// Files (inside the app's Resources) that hold the friendly-name rules. The local file is
    /// optional and never committed: your own rules, checked before the shared ones.
    static let labelsResources = ["labels.local", "labels"]
}
