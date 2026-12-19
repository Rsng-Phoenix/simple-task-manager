import AppKit
import SwiftUI

enum Theme {
    static let selected = Color(red: 0.80, green: 0.91, blue: 1.00)
    static let hover = Color(red: 0.90, green: 0.95, blue: 1.00)
    static let sectionTitle = Color(red: 0.10, green: 0.24, blue: 0.55)
    static let headerText = Color(red: 0.30, green: 0.30, blue: 0.30)
    static let bar = Color(red: 0.96, green: 0.96, blue: 0.96)
    static let cpu = Color(red: 0.07, green: 0.49, blue: 0.73)
    static let memory = Color(red: 0.55, green: 0.07, blue: 0.68)
    static let disk = Color(red: 0.30, green: 0.65, blue: 0.05)
    static let temperature = Color(red: 0.85, green: 0.33, blue: 0.10)
    static let warning = Color(red: 0.95, green: 0.35, blue: 0.20)

    /// Pale yellow at rest, deep orange when busy.
    static func heat(_ fraction: Double) -> Color {
        let f = min(max(fraction, 0), 1)
        let low = (r: 1.00, g: 0.97, b: 0.86)
        let high = (r: 0.99, g: 0.62, b: 0.20)
        return Color(red: low.r + (high.r - low.r) * f,
                     green: low.g + (high.g - low.g) * f,
                     blue: low.b + (high.b - low.b) * f)
    }
}

/// Writes to the system log with the app's prefix.
enum Log {
    static func error(_ message: String) {
        NSLog("SimpleTaskManager: %@", message)
    }
}

enum Format {
    /// Shown where macOS gives no number.
    static let missing = "–"

    static func percent(_ value: Double) -> String {
        value < 0.05 ? "0%" : String(format: "%.1f%%", value)
    }

    static func bytes(_ value: UInt64) -> String {
        let mb = Double(value) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }

    static func bytes(_ value: Int64) -> String { bytes(UInt64(max(0, value))) }

    static func rate(_ bytesPerSec: Double) -> String {
        let mb = bytesPerSec / 1_048_576
        return mb < 0.05 ? "0 MB/s" : String(format: "%.1f MB/s", mb)
    }

    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return missing }
        return String(format: "%.0f °C", celsius)
    }

    /// macOS's own heat level (ProcessInfo.thermalState).
    static func thermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot — slowing down"
        case .critical: return "Critical — slowing down"
        @unknown default: return missing
        }
    }

    static func uptime(since boot: Date?) -> String {
        guard let boot else { return missing }
        let total = Int(Date().timeIntervalSince(boot))
        return String(format: "%d:%02d:%02d:%02d", total / 86_400, (total % 86_400) / 3600,
                      (total % 3600) / 60, total % 60)
    }
}

/// App icons are looked up once per bundle and kept.
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}

/// The area-under-a-line graph used on the Performance tab.
struct LineChart: View {
    let values: [Double]
    let maxValue: Double
    let color: Color
    var showGrid = true
    /// false = no white box and border (used in the floating monitor).
    var framed = true

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if showGrid {
                    grid(in: geo.size).stroke(color.opacity(0.15), lineWidth: 1)
                }
                area(in: geo.size, closed: true).fill(color.opacity(0.12))
                area(in: geo.size, closed: false).stroke(color, lineWidth: 1.3)
            }
        }
        .background(framed ? Color.white : Color.clear)
        .overlay(Rectangle().stroke(framed ? color.opacity(0.8) : Color.clear, lineWidth: 1))
        .clipped()
    }

    private func point(_ index: Int, _ size: CGSize) -> CGPoint {
        let capacity = max(Config.historyPoints - 1, 1)
        let offset = Config.historyPoints - values.count
        let x = size.width * CGFloat(offset + index) / CGFloat(capacity)
        let fraction = maxValue > 0 ? min(values[index] / maxValue, 1) : 0
        return CGPoint(x: x, y: size.height * (1 - CGFloat(fraction)))
    }

    private func area(in size: CGSize, closed: Bool) -> Path {
        Path { path in
            guard !values.isEmpty else { return }
            let first = point(0, size)
            if closed {
                path.move(to: CGPoint(x: first.x, y: size.height))
                path.addLine(to: first)
            } else {
                path.move(to: first)
            }
            for index in values.indices.dropFirst() { path.addLine(to: point(index, size)) }
            if closed {
                path.addLine(to: CGPoint(x: point(values.count - 1, size).x, y: size.height))
                path.closeSubpath()
            }
        }
    }

    private func grid(in size: CGSize) -> Path {
        Path { path in
            for row in 1..<10 {
                let y = size.height * CGFloat(row) / 10
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            for column in 1..<20 {
                let x = size.width * CGFloat(column) / 20
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
    }
}
