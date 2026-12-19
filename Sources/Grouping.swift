import AppKit

// MARK: - Friendly-name rules, read from Resources/labels.local.json (optional) + labels.json

struct LabelRule: Decodable {
    /// Exact process name, e.g. "node".
    let name: String?
    /// Text found in the program path or command line (case ignored).
    let contains: String?
    let group: String
    let part: String?
    let note: String?
    /// "apps", "background" or "system". Empty = decided automatically.
    let section: String?
    /// SF Symbol shown when the group has no app icon.
    let symbol: String?
    /// Programs this one starts join its group (e.g. commands a test runner starts).
    let adoptChildren: Bool?
}

struct LabelBook: Decodable {
    let rules: [LabelRule]

    /// All rule files in order; the first matching rule wins, so local rules come first.
    static func load() -> LabelBook {
        LabelBook(rules: Config.labelsResources.flatMap(rules(in:)))
    }

    private static func rules(in resource: String) -> [LabelRule] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json") else {
            return []
        }
        do {
            return try JSONDecoder().decode(LabelBook.self, from: Data(contentsOf: url)).rules
        } catch {
            Log.error("\(resource).json could not be read: \(error)")
            return []
        }
    }

    /// Index of the first rule that fits, or nil.
    func match(name: String, haystack: String) -> Int? {
        rules.firstIndex { rule in
            if let exact = rule.name, exact == name { return true }
            if let text = rule.contains?.lowercased(), !text.isEmpty, haystack.contains(text) {
                return true
            }
            return false
        }
    }
}

// MARK: - Running apps (the ones with a Dock icon count as "Apps")

struct RunningAppInfo {
    let name: String
    let isRegular: Bool
}

enum RunningApps {
    /// Bundle path -> app info. Call on the main thread.
    static func snapshot() -> [String: RunningAppInfo] {
        var map: [String: RunningAppInfo] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let path = app.bundleURL?.path else { continue }
            let name = app.localizedName ?? (path as NSString).lastPathComponent
            let regular = app.activationPolicy == .regular
            if let existing = map[path], existing.isRegular { continue }
            map[path] = RunningAppInfo(name: name, isRegular: regular)
        }
        return map
    }
}

// MARK: - Turning ~800 processes into a short list of named rows

final class Grouper {
    let book: LabelBook

    /// Rule matching is the costly part (command lines can be thousands of characters), and a
    /// process never changes its command, so the answer is kept per pid + command.
    private var ruleCache: [Int32: (command: String, rule: Int?)] = [:]

    init(book: LabelBook) {
        self.book = book
    }

    private func cachedRule(_ proc: ProcInfo) -> LabelRule? {
        let index: Int?
        if let hit = ruleCache[proc.pid], hit.command == proc.command {
            index = hit.rule
        } else {
            index = book.match(name: proc.name, haystack: (proc.path + " " + proc.command).lowercased())
            ruleCache[proc.pid] = (proc.command, index)
        }
        return index.map { book.rules[$0] }
    }

    private struct Assignment {
        var group: String
        var part: String
        var note: String?
        var section: ProcSection?
        var iconPath: String?
        var symbol: String?
        var adopt: Bool
    }

    func group(_ procs: [ProcInfo], apps: [String: RunningAppInfo]) -> [ProcGroup] {
        var byPid: [Int32: ProcInfo] = [:]
        for proc in procs { byPid[proc.pid] = proc }
        ruleCache = ruleCache.filter { byPid[$0.key] != nil }

        var assigned: [Int32: Assignment] = [:]
        for proc in procs {
            if let direct = directAssignment(proc, apps: apps) { assigned[proc.pid] = direct }
        }
        // Unnamed processes started (directly or further down) by an "adopting" process join it.
        for proc in procs where assigned[proc.pid] == nil {
            var parentPid = proc.ppid
            var hops = 0
            while hops < Config.adoptMaxDepth, parentPid > 1, let parent = byPid[parentPid] {
                if let owner = assigned[parent.pid], owner.adopt {
                    assigned[proc.pid] = Assignment(group: owner.group, part: proc.name,
                                                    note: owner.note, section: owner.section,
                                                    iconPath: owner.iconPath, symbol: owner.symbol,
                                                    adopt: false)
                    break
                }
                parentPid = parent.ppid
                hops += 1
            }
        }

        var members: [String: [ProcInfo]] = [:]
        var firstAssignment: [String: Assignment] = [:]
        var order: [String] = []
        for var proc in procs {
            let assignment = assigned[proc.pid]
                ?? Assignment(group: proc.name, part: proc.name, adopt: false)
            proc.part = assignment.part
            if members[assignment.group] == nil {
                order.append(assignment.group)
                firstAssignment[assignment.group] = assignment
            } else if firstAssignment[assignment.group]?.iconPath == nil,
                      assignment.iconPath != nil {
                // A stray process can share an app's name (e.g. Chrome's updater); the app's
                // own process decides the icon and section. A note already found is kept.
                var replacement = assignment
                replacement.note = assignment.note ?? firstAssignment[assignment.group]?.note
                firstAssignment[assignment.group] = replacement
            }
            members[assignment.group, default: []].append(proc)
            if firstAssignment[assignment.group]?.note == nil, let note = assignment.note {
                firstAssignment[assignment.group]?.note = note
            }
        }

        return order.compactMap { name in
            guard let list = members[name], let first = firstAssignment[name] else { return nil }
            let section = first.section ?? Self.autoSection(list, firstIsApp: first.iconPath.flatMap {
                apps[$0]?.isRegular } ?? false)
            return ProcGroup(id: name, name: name, note: first.note, section: section,
                             iconPath: first.iconPath,
                             symbol: first.symbol ?? section.defaultSymbol, procs: list)
        }
    }

    private func directAssignment(_ proc: ProcInfo, apps: [String: RunningAppInfo]) -> Assignment? {
        if let rule = cachedRule(proc) {
            return Assignment(group: rule.group, part: rule.part ?? proc.name, note: rule.note,
                              section: rule.section.flatMap(ProcSection.init(key:)),
                              iconPath: nil, symbol: rule.symbol,
                              adopt: rule.adoptChildren ?? false)
        }
        if let range = proc.path.range(of: ".app/") {
            let bundle = String(proc.path[..<range.lowerBound]) + ".app"
            let name = apps[bundle]?.name
                ?? ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return Assignment(group: name, part: proc.name, iconPath: bundle, adopt: false)
        }
        return nil
    }

    private static func autoSection(_ procs: [ProcInfo], firstIsApp: Bool) -> ProcSection {
        if firstIsApp { return .apps }
        return procs.allSatisfy { isSystemPath($0.path) || $0.pid == 0 } ? .system : .background
    }

    private static func isSystemPath(_ path: String) -> Bool {
        if Config.nonSystemPathPrefixes.contains(where: path.hasPrefix) { return false }
        return Config.systemPathPrefixes.contains(where: path.hasPrefix)
    }
}
