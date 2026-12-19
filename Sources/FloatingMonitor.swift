import AppKit
import SwiftUI

/// The small always-on-top window: CPU, memory, swap and chip temperature.
final class FloatingMonitorController {
    private var panel: NSPanel?

    func show(onOpenMain: @escaping () -> Void) {
        if panel == nil { panel = makePanel(onOpenMain: onOpenMain) }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func apply(style: AppSettings.FloatingStyle) {
        panel?.appearance = NSAppearance(named: style == .dark ? .darkAqua : .aqua)
    }

    /// For the STM_FLOATING_SNAPSHOT test switch.
    var contentView: NSView? { panel?.contentView }

    private func makePanel(onOpenMain: @escaping () -> Void) -> NSPanel {
        let root = FloatingView(settings: AppSettings.shared, onOpenMain: onOpenMain)
            .environmentObject(Monitor.shared)
        let host = DraggableHostingView(rootView: root)
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        if !panel.setFrameUsingName(Self.frameName), let screen = NSScreen.main {
            // First time: top-right corner, clear of the menu bar.
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.maxX - size.width - 20,
                                         y: area.maxY - size.height - 20))
        }
        panel.setFrameAutosaveName(Self.frameName)
        return panel
    }

    private static let frameName = "FloatingMonitor"
}

/// Lets the user drag the floating monitor by any part of it.
private final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

private struct FloatingView: View {
    @EnvironmentObject var monitor: Monitor
    @ObservedObject var settings: AppSettings
    let onOpenMain: () -> Void

    var body: some View {
        let s = monitor.system
        let dark = settings.floatingStyle == .dark
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                label("CPU")
                value(Format.percent(s.cpuPercent), warn: s.cpuPercent > Config.warnCpuPercent)
                    .frame(width: 50, alignment: .trailing)
                LineChart(values: monitor.history.cpu, maxValue: 100, color: Theme.cpu,
                          showGrid: false, framed: false)
                    .frame(width: 58, height: 14)
                Spacer(minLength: 4)
                label("Chip")
                value(Format.temperature(s.chipTemp),
                      warn: s.chipIsHot)
            }
            HStack(spacing: 6) {
                label("RAM")
                value("\(Int(s.memPercent.rounded()))%", warn: false)
                    .frame(width: 50, alignment: .trailing)
                Spacer(minLength: 4)
                label("Swap")
                value(Format.bytes(s.swapUsed), warn: s.swapIsHigh)
            }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(dark ? Color.black.opacity(0.70) : Color.white.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.35), lineWidth: 0.5))
        .environment(\.colorScheme, dark ? .dark : .light)
        .help("Double-click to open \(Config.appName). Drag to move. Right-click for options.")
        .onTapGesture(count: 2, perform: onOpenMain)
        .contextMenu {
            Button("Open \(Config.appName)", action: onOpenMain)
            Menu("Style") {
                ForEach(AppSettings.FloatingStyle.allCases, id: \.self) { style in
                    Button((settings.floatingStyle == style ? "✓ " : "") + style.title) {
                        settings.floatingStyle = style
                    }
                }
            }
            Divider()
            Button("Hide floating monitor") { settings.floatingShown = false }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundColor(.secondary)
    }

    private func value(_ text: String, warn: Bool) -> some View {
        Text(text).foregroundColor(warn ? Theme.warning : .primary)
    }
}
