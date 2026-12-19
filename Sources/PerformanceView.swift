import SwiftUI

private enum PerfItem: CaseIterable {
    case cpu, memory, disk, temperature
}

private final class PerformanceState: ObservableObject {
    @Published var item: PerfItem = .cpu

    init() {
        // Test switch: STM_PERF=temperature opens that item.
        if let start = ProcessInfo.processInfo.environment["STM_PERF"],
           let match = PerfItem.allCases.first(where: { "\($0)" == start }) {
            item = match
        }
    }
}

struct PerformanceView: View {
    @EnvironmentObject var monitor: Monitor
    @StateObject private var ui = PerformanceState()

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(PerfItem.allCases, id: \.self) { sidebarRow($0) }
                Spacer()
            }
            .frame(width: 240)
            .background(Color.white)
            Divider()
            detail
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
        }
    }

    // MARK: Left list

    private func sidebarRow(_ entry: PerfItem) -> some View {
        let info = describe(entry)
        return HStack(spacing: 10) {
            LineChart(values: info.values, maxValue: info.maxValue, color: info.color,
                      showGrid: false)
                .frame(width: 72, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 15))
                Text(info.subtitle).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(ui.item == entry ? Theme.selected : Color.white)
        .contentShape(Rectangle())
        .onTapGesture { ui.item = entry }
    }

    // MARK: Right panel

    private var detail: some View {
        let info = describe(ui.item)
        let seconds = Int(Double(Config.historyPoints) * Config.refreshSeconds)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(info.title).font(.system(size: 28, weight: .light))
                Spacer()
                Text(info.headline).font(.system(size: 15)).foregroundColor(.secondary)
            }
            HStack {
                Text(info.axisLabel)
                Spacer()
                Text(info.axisMax)
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            LineChart(values: info.values, maxValue: info.maxValue, color: info.color)
                .frame(minHeight: 200)
            HStack {
                Text("\(seconds) seconds")
                Spacer()
                Text("0")
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                      alignment: .leading, spacing: 14) {
                ForEach(info.stats, id: \.label) { stat in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stat.label).font(.system(size: 11)).foregroundColor(.secondary)
                        Text(stat.value).font(.system(size: 17))
                    }
                    .help(stat.help)
                }
            }
            .padding(.top, 12)
        }
    }

    // MARK: Numbers for each item

    private struct Stat {
        let label: String
        let value: String
        let help: String
    }

    private struct ItemInfo {
        let title: String
        let subtitle: String
        let headline: String
        let axisLabel: String
        let axisMax: String
        let values: [Double]
        let maxValue: Double
        let color: Color
        let stats: [Stat]
    }

    private func describe(_ entry: PerfItem) -> ItemInfo {
        let s = monitor.system
        let h = monitor.history
        switch entry {
        case .cpu:
            return ItemInfo(
                title: "CPU",
                subtitle: Format.percent(s.cpuPercent),
                headline: s.chipName,
                axisLabel: "% Utilization",
                axisMax: "100%",
                values: h.cpu, maxValue: 100, color: Theme.cpu,
                stats: [
                    Stat(label: "Utilization", value: Format.percent(s.cpuPercent),
                         help: "Share of all cores in use"),
                    Stat(label: "Apps (user)", value: Format.percent(s.cpuUserPercent),
                         help: "Time spent running programs"),
                    Stat(label: "macOS (system)", value: Format.percent(s.cpuSystemPercent),
                         help: "Time spent inside macOS itself; high when memory is short"),
                    Stat(label: "Processes", value: "\(s.processCount)", help: "Running processes"),
                    Stat(label: "Cores", value: "\(s.cores)", help: "CPU cores"),
                    Stat(label: "Up time", value: Format.uptime(since: s.bootTime),
                         help: "Days:hours:minutes:seconds since the Mac started"),
                ])
        case .memory:
            let available = s.memTotal > s.memUsed ? s.memTotal - s.memUsed : 0
            return ItemInfo(
                title: "Memory",
                subtitle: "\(Format.bytes(s.memUsed)) / \(Format.bytes(s.memTotal)) "
                    + "(\(Int(s.memPercent.rounded()))%)",
                headline: "\(Format.bytes(s.memTotal)) RAM",
                axisLabel: "Memory usage",
                axisMax: Format.bytes(s.memTotal),
                values: h.memory, maxValue: 100, color: Theme.memory,
                stats: [
                    Stat(label: "In use", value: Format.bytes(s.memUsed),
                         help: "Apps + macOS + compressed, as Activity Monitor counts it"),
                    Stat(label: "Available", value: Format.bytes(available),
                         help: "RAM not in use"),
                    Stat(label: "Compressed", value: Format.bytes(s.memCompressed),
                         help: "Memory squeezed to fit; grows when RAM is short"),
                    Stat(label: "Cached files", value: Format.bytes(s.memCached),
                         help: "Recently used files kept in RAM; freed when needed"),
                    Stat(label: "Swap used", value: "\(Format.bytes(s.swapUsed)) of "
                            + Format.bytes(s.swapTotal),
                         help: "Disk used as extra memory. High swap = the Mac feels slow"),
                    Stat(label: "Total", value: Format.bytes(s.memTotal), help: "Installed RAM"),
                ])
        case .temperature:
            return ItemInfo(
                title: "Temperature",
                subtitle: "Chip \(Format.temperature(s.chipTemp))",
                headline: Format.thermal(s.thermalState),
                axisLabel: "Chip temperature (hottest sensor)",
                axisMax: Format.temperature(Config.temperatureGraphMaxCelsius),
                values: h.chipTemp, maxValue: Config.temperatureGraphMaxCelsius,
                color: Theme.temperature,
                stats: [
                    Stat(label: "Chip (hottest)", value: Format.temperature(s.chipTemp),
                         help: "Hottest sensor on the chip (CPU and GPU)"),
                    Stat(label: "Chip (average)", value: Format.temperature(s.chipTempAverage),
                         help: "Average of all chip sensors"),
                    Stat(label: "macOS heat level", value: Format.thermal(s.thermalState),
                         help: "macOS's own reading. \"Slowing down\" means it is cutting "
                            + "speed to cool the Mac"),
                    Stat(label: "Battery", value: Format.temperature(s.batteryTemp),
                         help: "Battery temperature"),
                    Stat(label: "SSD", value: Format.temperature(s.ssdTemp),
                         help: "Internal disk temperature"),
                ])
        case .disk:
            let speed = s.diskReadPerSec + s.diskWritePerSec
            let peak = max(h.disk.max() ?? 0, Config.diskGraphMinScaleBytesPerSec)
            return ItemInfo(
                title: "Disk",
                subtitle: Format.rate(speed),
                headline: "\(Format.bytes(s.diskFree)) free",
                axisLabel: "Transfer rate",
                axisMax: Format.rate(peak),
                values: h.disk, maxValue: peak, color: Theme.disk,
                stats: [
                    Stat(label: "Read speed", value: Format.rate(s.diskReadPerSec),
                         help: "Data read from disk per second"),
                    Stat(label: "Write speed", value: Format.rate(s.diskWritePerSec),
                         help: "Data written to disk per second (swap writes count here)"),
                    Stat(label: "Free space", value: Format.bytes(s.diskFree),
                         help: "Space free on the main disk"),
                    Stat(label: "Total size", value: Format.bytes(s.diskTotal),
                         help: "Size of the main disk"),
                ])
        }
    }
}
