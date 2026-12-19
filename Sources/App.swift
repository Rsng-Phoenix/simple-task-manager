import AppKit
import Combine
import SwiftUI

@main
struct SimpleTaskManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // Windows are made in AppDelegate (so the app can start with only the floating monitor);
    // the SwiftUI scene here is just the Settings window (⌘,) and the menu items.
    var body: some Scene {
        Settings {
            SettingsView(settings: AppSettings.shared)
        }
        .commands {
            CommandGroup(before: .windowList) {
                Button(Config.appName) { delegate.showMainWindow() }
                    .keyboardShortcut("1")
                Button("Floating Monitor") { AppSettings.shared.floatingShown.toggle() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let mainWindow = MainWindowController()
    private let floating = FloatingMonitorController()
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Monitor.shared.start()
        let settings = AppSettings.shared
        settings.$floatingShown
            .combineLatest(settings.$floatingStyle)
            .sink { [weak self] shown, style in self?.updateFloating(shown: shown, style: style) }
            .store(in: &subscriptions)

        // "Open at login" shows only the floating monitor; any other launch opens the window.
        if !(LoginLaunch.isLoginLaunch() && settings.floatingShown) || settings.isTestRun {
            showMainWindow()
        }
        settings.registerLoginItemOnFirstRun()
        runSnapshotSwitches()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Monitor.shared.stop()
    }

    /// Closing the main window keeps the app running while the floating monitor is on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppSettings.shared.floatingShown
    }

    /// Clicking the Dock icon brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func showMainWindow() {
        mainWindow.show()
    }

    private func updateFloating(shown: Bool, style: AppSettings.FloatingStyle) {
        if shown {
            floating.show { [weak self] in self?.showMainWindow() }
            floating.apply(style: style)
        } else {
            floating.hide()
        }
    }

    /// Test switches (no Screen Recording permission needed): after a few samples, save a
    /// picture of the main window (STM_SNAPSHOT=/path.png) and/or the floating monitor
    /// (STM_FLOATING_SNAPSHOT=/path.png), then quit. STM_FLOATING_STYLE=light|dark picks its look.
    private func runSnapshotSwitches() {
        let env = ProcessInfo.processInfo.environment
        let mainOutput = env["STM_SNAPSHOT"]
        let floatingOutput = env["STM_FLOATING_SNAPSHOT"]
        guard mainOutput != nil || floatingOutput != nil else { return }
        if floatingOutput != nil {
            AppSettings.shared.floatingShown = true
            if let style = AppSettings.FloatingStyle(rawValue: env["STM_FLOATING_STYLE"] ?? "") {
                AppSettings.shared.floatingStyle = style
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Config.refreshSeconds * 4) {
            if let path = mainOutput { Self.savePicture(of: self.mainWindow.contentView, to: path) }
            if let path = floatingOutput { Self.savePicture(of: self.floating.contentView, to: path) }
            NSApp.terminate(nil)
        }
    }

    private static func savePicture(of view: NSView?, to path: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            Log.error("no window to snapshot for \(path)")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            Log.error("could not turn the snapshot into a PNG for \(path)")
            return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            Log.error("snapshot failed: \(error)")
        }
    }
}

/// The main window. Closing it only hides it, so it opens again instantly.
final class MainWindowController {
    private var window: NSWindow?

    var contentView: NSView? { window?.contentView }

    func show() {
        if window == nil { window = makeWindow() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = Config.appName
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentMinSize = NSSize(width: 640, height: 460)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(Monitor.shared))
        window.center()
        window.setFrameAutosaveName("MainWindow")
        return window
    }
}

private enum Tab: String, CaseIterable {
    case processes = "Processes"
    case performance = "Performance"
    case settings = "Settings"
}

/// Screen state lives in a small object: SwiftUI's @State needs full Xcode on this SDK.
private final class ContentState: ObservableObject {
    @Published var tab: Tab = .processes
    @Published var search = ""

    init() {
        // Test switch: STM_TAB=performance opens on that tab.
        if let start = ProcessInfo.processInfo.environment["STM_TAB"],
           let match = Tab.allCases.first(where: { $0.rawValue.lowercased() == start }) {
            tab = match
        }
        // Test switch: STM_SEARCH=text opens with that search typed in.
        if let text = ProcessInfo.processInfo.environment["STM_SEARCH"] { search = text }
    }
}

struct ContentView: View {
    @EnvironmentObject var monitor: Monitor
    @StateObject private var ui = ContentState()

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            switch ui.tab {
            case .processes: ProcessesView(search: ui.search)
            case .performance: PerformanceView()
            case .settings: SettingsControls(settings: AppSettings.shared)
            }
            Divider()
            statusBar
        }
        .background(Color.white)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { entry in
                Button { ui.tab = entry } label: {
                    VStack(spacing: 4) {
                        Text(entry.rawValue)
                            .font(.system(size: 13))
                            .foregroundColor(ui.tab == entry ? .primary : .secondary)
                        Rectangle()
                            .fill(ui.tab == entry ? Theme.cpu : Color.clear)
                            .frame(height: 2)
                    }
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if ui.tab == .processes {
                TextField("Search by name", text: $ui.search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .padding(.trailing, 12)
            }
        }
        .padding(.leading, 6)
        .background(Theme.bar)
    }

    private var statusBar: some View {
        let s = monitor.system
        return HStack(spacing: 18) {
            Text("Processes: \(s.processCount)")
            Text("CPU: \(Format.percent(s.cpuPercent))")
            Text("Memory: \(Int(s.memPercent.rounded()))%")
            Text("Swap used: \(Format.bytes(s.swapUsed)) of \(Format.bytes(s.swapTotal))")
                .foregroundColor(s.swapIsHigh ? .red : .primary)
                .help("Disk used as extra memory. When it is nearly full, the Mac slows down.")
            Text("Chip: \(Format.temperature(s.chipTemp))")
                .foregroundColor(s.chipIsHot ? .red : .primary)
                .help("Hottest chip sensor. macOS heat level: \(Format.thermal(s.thermalState))")
            Spacer()
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Theme.bar)
    }
}
