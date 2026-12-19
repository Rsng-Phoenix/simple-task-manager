import AppKit
import ServiceManagement
import SwiftUI

/// The app's own choices, saved in its settings (UserDefaults).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum FloatingStyle: String, CaseIterable {
        case dark
        case light

        var title: String { self == .dark ? "Dark, see-through" : "Light" }
    }

    @Published var floatingShown: Bool {
        didSet { save(floatingShown, Key.floatingShown) }
    }
    @Published var floatingStyle: FloatingStyle {
        didSet { save(floatingStyle.rawValue, Key.floatingStyle) }
    }
    @Published var openAtLogin: Bool {
        didSet { if openAtLogin != oldValue { applyLoginItem() } }
    }
    /// Shown under the "Open at login" switch when macOS needs something from the user.
    @Published private(set) var loginNote: String?

    /// Test runs (the STM_* switches) never change saved settings or the login item.
    let isTestRun = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("STM_") }

    private enum Key {
        static let floatingShown = "floatingShown"
        static let floatingStyle = "floatingStyle"
        static let loginItemChosen = "loginItemChosen"
    }

    private init() {
        let defaults = UserDefaults.standard
        floatingShown = defaults.object(forKey: Key.floatingShown) as? Bool ?? true
        floatingStyle = FloatingStyle(rawValue: defaults.string(forKey: Key.floatingStyle) ?? "")
            ?? .dark
        openAtLogin = SMAppService.mainApp.status == .enabled
        refreshLoginNote()
    }

    /// First run of the installed app: turn on "Open at login" once. After that it is the
    /// user's switch. Copies outside /Applications (the build folder) never register.
    func registerLoginItemOnFirstRun() {
        guard !isTestRun, Bundle.main.bundlePath.hasPrefix(Config.installFolder),
              !UserDefaults.standard.bool(forKey: Key.loginItemChosen) else { return }
        UserDefaults.standard.set(true, forKey: Key.loginItemChosen)
        openAtLogin = true
    }

    private func applyLoginItem() {
        guard !isTestRun else { return }
        UserDefaults.standard.set(true, forKey: Key.loginItemChosen)
        do {
            if openAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.error("login item change failed: \(error)")
            loginNote = "macOS refused: \(error.localizedDescription)"
            return
        }
        refreshLoginNote()
    }

    private func refreshLoginNote() {
        switch SMAppService.mainApp.status {
        case .requiresApproval:
            loginNote = "Turn it on in System Settings → General → Login Items."
        case .notFound where openAtLogin:
            loginNote = "macOS could not find the app. Install it with ./build.sh --install."
        default:
            loginNote = nil
        }
    }

    private func save(_ value: Any, _ key: String) {
        guard !isTestRun else { return }
        UserDefaults.standard.set(value, forKey: key)
    }
}

/// The ⌘, window.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsControls(settings: settings)
            .frame(width: 480, height: 320)
    }
}

/// The switches, shared by the Settings tab and the ⌘, window so both always show the same.
struct SettingsControls: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Floating monitor") {
                Toggle("Show floating monitor", isOn: $settings.floatingShown)
                Picker("Style", selection: $settings.floatingStyle) {
                    ForEach(AppSettings.FloatingStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!settings.floatingShown)
                hint("A small box that stays on top: CPU, memory, swap and chip temperature. "
                     + "Drag it anywhere; double-click it to open this window. Shortcut: ⌘⇧F.")
            }
            Section("Start-up") {
                Toggle("Open at login", isOn: $settings.openAtLogin)
                hint("At login the app starts with only the floating monitor "
                     + "(or this window when the floating monitor is off).")
                if let note = settings.loginNote {
                    Text(note).font(.system(size: 11)).foregroundColor(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundColor(.secondary)
    }
}

/// True when this launch came from "Open at login": loginwindow starts when the user logs in,
/// so a launch within a couple of minutes of it is the login launch.
enum LoginLaunch {
    /// Room for the process list; macOS's default limit per Mac is far below this.
    private static let maxProcesses = 8192

    static func isLoginLaunch() -> Bool {
        guard let loginTime = loginwindowStart() else { return false }
        return Date().timeIntervalSince(loginTime) < Config.loginLaunchWindowSeconds
    }

    private static func loginwindowStart() -> Date? {
        var pids = [pid_t](repeating: 0, count: Self.maxProcesses)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return nil }
        for pid in pids.prefix(Int(count)) {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_uid == getuid() else { continue }
            let name = withUnsafeBytes(of: info.pbi_comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name == "loginwindow" {
                return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
            }
        }
        return nil
    }
}
