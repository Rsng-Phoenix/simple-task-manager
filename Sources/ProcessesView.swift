import SwiftUI

private enum Column {
    static let cpu: CGFloat = 84
    static let memory: CGFloat = 104
    static let disk: CGFloat = 96
    static let rowHeight: CGFloat = 26
    /// Left padding: group rows start near the edge, their processes sit under the name.
    static let groupIndent: CGFloat = 8
    static let childIndent: CGFloat = 52
}

enum SortKey { case name, cpu, memory, disk }

enum RowSelection: Hashable {
    case group(String)
    case proc(Int32)
}

private struct EndRequest: Identifiable {
    let id = UUID()
    let title: String
    let procs: [ProcInfo]
}

/// Row places frozen while the mouse is over the list, so rows do not jump under the pointer.
private struct PinnedOrder {
    var groupRank: [String: Int] = [:]
    var procRank: [Int32: Int] = [:]
}

/// Screen state lives in small objects: SwiftUI's @State needs full Xcode on this SDK.
private final class ProcessesState: ObservableObject {
    @Published var sortKey: SortKey = .cpu
    @Published var ascending = false
    @Published var expanded: Set<String> = []
    @Published var selection: RowSelection?
    @Published var pendingEnd: EndRequest?
    @Published var notice: String?
    @Published var pinned: PinnedOrder?
}

/// Each row keeps its own hover flag, so moving the mouse redraws one row, not the whole list.
private final class HoverState: ObservableObject {
    @Published var inside = false
}

struct ProcessesView: View {
    @EnvironmentObject var monitor: Monitor
    let search: String
    @StateObject private var ui = ProcessesState()

    var body: some View {
        let sections = visibleSections()
        return VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.section) { entry in
                        sectionTitle("\(entry.section.rawValue) (\(entry.groups.count))")
                        ForEach(entry.groups) { group in
                            groupRow(group)
                            if ui.expanded.contains(group.id) && group.procs.count > 1 {
                                ForEach(sorted(group.procs)) { proc in procRow(proc, in: group) }
                            }
                        }
                    }
                }
            }
            .background(Color.white)
            .onHover { inside in
                if inside { pinCurrentOrder(sections) } else { ui.pinned = nil }
            }
            Divider()
            footer
        }
        .alert(item: $ui.pendingEnd) { request in
            Alert(title: Text("End \(request.title)?"),
                  message: Text(endSummary(request.procs)),
                  primaryButton: .destructive(Text("End task")) { performEnd(request) },
                  secondaryButton: .cancel())
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            Button { setSort(.name) } label: {
                HStack(spacing: 4) {
                    Text("Name")
                    if ui.sortKey == .name { sortArrow }
                    Spacer()
                }
                .padding(.leading, 30)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            metricHeader(total: Format.percent(monitor.system.cpuPercent), title: "CPU",
                         key: .cpu, width: Column.cpu)
            metricHeader(total: Format.percent(monitor.system.memPercent), title: "Memory",
                         key: .memory, width: Column.memory)
            metricHeader(total: Format.rate(monitor.system.diskReadPerSec
                                            + monitor.system.diskWritePerSec),
                         title: "Disk", key: .disk, width: Column.disk)
        }
        .foregroundColor(Theme.headerText)
        .frame(height: 48)
        .background(Color.white)
    }

    private var sortArrow: some View {
        Image(systemName: ui.ascending ? "chevron.up" : "chevron.down")
            .font(.system(size: 9, weight: .semibold))
    }

    private func metricHeader(total: String, title: String, key: SortKey, width: CGFloat) -> some View {
        Button { setSort(key) } label: {
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 4) {
                    if ui.sortKey == key { sortArrow }
                    Text(total).font(.system(size: 15))
                }
                Text(title).font(.system(size: 11))
            }
            .frame(width: width, alignment: .trailing)
            .padding(.trailing, 8)
            .frame(maxHeight: .infinity)
            .overlay(Rectangle().frame(width: 1).foregroundColor(Color.gray.opacity(0.2)),
                     alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Theme.sectionTitle)
            .padding(.leading, 10)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    // MARK: Rows

    private func groupRow(_ group: ProcGroup) -> some View {
        let key = RowSelection.group(group.id)
        return ProcessRow(
            name: group.procs.count > 1 ? "\(group.name) (\(group.procs.count))" : group.name,
            detail: nil,
            tooltip: group.note ?? group.name,
            isChild: false,
            disclosure: group.procs.count > 1 ? ui.expanded.contains(group.id) : nil,
            icon: group.iconPath.map { .app($0) } ?? .symbol(group.symbol),
            isLow: group.isLowPriority,
            normalLocked: false,
            cpu: group.cpuPercent, memory: group.memoryBytes,
            disk: group.diskBytesPerSec, diskKnown: true,
            isSelected: ui.selection == key,
            onToggle: { toggle(group.id) },
            onSelect: { ui.selection = key },
            onPriority: { low in changePriority(low, procs: group.procs, group: group.id) },
            onEnd: {
                ui.selection = key
                ui.pendingEnd = EndRequest(title: "\"\(group.name)\"", procs: group.procs)
            })
    }

    private func procRow(_ proc: ProcInfo, in group: ProcGroup) -> some View {
        let key = RowSelection.proc(proc.pid)
        return ProcessRow(
            name: proc.part,
            detail: "PID \(proc.pid)",
            tooltip: proc.command.isEmpty ? proc.path : proc.command,
            isChild: true,
            disclosure: nil,
            icon: nil,
            isLow: proc.nice > 0,
            normalLocked: group.isRememberedLow,
            cpu: proc.cpuPercent, memory: proc.memoryBytes,
            disk: proc.diskBytesPerSec ?? 0, diskKnown: proc.diskBytesPerSec != nil,
            isSelected: ui.selection == key,
            onToggle: {},
            onSelect: { ui.selection = key },
            onPriority: { low in changePriority(low, procs: [proc], group: nil) },
            onEnd: {
                ui.selection = key
                ui.pendingEnd = EndRequest(title: "\"\(proc.part)\" (PID \(proc.pid))",
                                           procs: [proc])
            })
    }

    // MARK: Footer, End task and priority

    private var footer: some View {
        HStack {
            Text("Right-click a row to set its priority or end it. Double-click opens a row.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Spacer()
            Button("End task") { askToEndSelection() }
                .disabled(selectedProcs().isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.bar)
        .alert(Config.appName, isPresented: Binding(get: { ui.notice != nil },
                                                           set: { if !$0 { ui.notice = nil } })) {
            Button("OK", role: .cancel) { ui.notice = nil }
        } message: {
            Text(ui.notice ?? "")
        }
    }

    private func selectedProcs() -> [ProcInfo] {
        switch ui.selection {
        case .group(let id):
            return monitor.groups.first { $0.id == id }?.procs ?? []
        case .proc(let pid):
            for group in monitor.groups {
                if let proc = group.procs.first(where: { $0.pid == pid }) { return [proc] }
            }
            return []
        case nil:
            return []
        }
    }

    private func askToEndSelection() {
        let procs = selectedProcs()
        guard !procs.isEmpty else { return }
        switch ui.selection {
        case .group(let id):
            ui.pendingEnd = EndRequest(title: "\"\(id)\"", procs: procs)
        case .proc:
            ui.pendingEnd = EndRequest(title: "\"\(procs[0].part)\" (PID \(procs[0].pid))",
                                       procs: procs)
        case nil:
            return
        }
    }

    private func endSummary(_ procs: [ProcInfo]) -> String {
        var lines = ["This stops \(procs.count) process\(procs.count == 1 ? "" : "es"). "
                     + "Anything unsaved in them will be lost."]
        let shown = procs.prefix(8).map { "• \($0.part) (PID \($0.pid))" }
        lines.append(contentsOf: shown)
        if procs.count > shown.count { lines.append("• and \(procs.count - shown.count) more") }
        lines.append("macOS and other users' processes are skipped.")
        return lines.joined(separator: "\n")
    }

    private func performEnd(_ request: EndRequest) {
        let result = monitor.end(request.procs)
        ui.selection = nil
        if !result.refused.isEmpty {
            ui.notice = "Stopped \(result.done.count). Skipped \(result.refused.count): they "
                + "belong to macOS or another user, or had already closed."
        }
    }

    private func changePriority(_ low: Bool, procs: [ProcInfo], group: String?) {
        let result = monitor.setLowPriority(low, for: procs, rememberGroup: group)
        guard !result.refused.isEmpty else { return }
        ui.notice = "Changed \(result.done.count). Skipped \(result.refused.count): they belong "
            + "to macOS or another user, or had already closed."
    }

    // MARK: Sorting, pinning and search

    private struct SectionEntry {
        let section: ProcSection
        let groups: [ProcGroup]
    }

    private func visibleSections() -> [SectionEntry] {
        ProcSection.allCases.compactMap { section in
            let list = groups(in: section)
            return list.isEmpty ? nil : SectionEntry(section: section, groups: list)
        }
    }

    /// Remembers where every row is right now; used until the mouse leaves the list.
    private func pinCurrentOrder(_ sections: [SectionEntry]) {
        var order = PinnedOrder()
        var rank = 0
        for entry in sections {
            for group in entry.groups {
                order.groupRank[group.id] = rank
                rank += 1
                for (index, proc) in sorted(group.procs).enumerated() {
                    order.procRank[proc.pid] = index
                }
            }
        }
        ui.pinned = order
    }

    private func setSort(_ key: SortKey) {
        if ui.sortKey == key {
            ui.ascending.toggle()
        } else {
            ui.sortKey = key
            ui.ascending = key == .name
        }
    }

    private func toggle(_ id: String) {
        if ui.expanded.contains(id) { ui.expanded.remove(id) } else { ui.expanded.insert(id) }
    }

    private func groups(in section: ProcSection) -> [ProcGroup] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = monitor.groups.filter { group in
            guard group.section == section else { return false }
            guard !needle.isEmpty else { return true }
            if group.name.lowercased().contains(needle) { return true }
            return group.procs.contains {
                $0.part.lowercased().contains(needle) || $0.command.lowercased().contains(needle)
            }
        }
        // Totals are summed once per group here, not on every comparison.
        let keyed = list.map { group -> (group: ProcGroup, value: Double) in
            switch ui.sortKey {
            case .name: return (group, 0)
            case .cpu: return (group, group.cpuPercent)
            case .memory: return (group, Double(group.memoryBytes))
            case .disk: return (group, group.diskBytesPerSec)
            }
        }
        let pinned = ui.pinned?.groupRank
        return keyed.sorted { a, b in
            if let pinned {
                let rankA = pinned[a.group.id] ?? Int.max
                let rankB = pinned[b.group.id] ?? Int.max
                if rankA != rankB { return rankA < rankB }
            }
            return ordered(a.value, b.value, a.group.name, b.group.name)
        }.map(\.group)
    }

    private func sorted(_ procs: [ProcInfo]) -> [ProcInfo] {
        let pinned = ui.pinned?.procRank
        return procs.sorted { a, b in
            if let pinned {
                let rankA = pinned[a.pid] ?? Int.max
                let rankB = pinned[b.pid] ?? Int.max
                if rankA != rankB { return rankA < rankB }
            }
            switch ui.sortKey {
            case .name: return ordered(0, 0, a.part, b.part)
            case .cpu: return ordered(a.cpuPercent, b.cpuPercent, a.part, b.part)
            case .memory:
                return ordered(Double(a.memoryBytes), Double(b.memoryBytes), a.part, b.part)
            case .disk:
                return ordered(a.diskBytesPerSec ?? 0, b.diskBytesPerSec ?? 0, a.part, b.part)
            }
        }
    }

    /// Numbers first; equal numbers (and Name sort) fall back to the name.
    private func ordered(_ a: Double, _ b: Double, _ nameA: String, _ nameB: String) -> Bool {
        if a != b { return ui.ascending ? a < b : a > b }
        let byName = nameA.localizedCaseInsensitiveCompare(nameB) == .orderedAscending
        return ui.sortKey == .name && !ui.ascending ? !byName : byName
    }
}

// MARK: - One row (group or single process)

private enum RowIcon {
    case app(String)
    case symbol(String)
}

private struct ProcessRow: View {
    let name: String
    let detail: String?
    let tooltip: String
    let isChild: Bool
    /// nil = no arrow; true/false = open/closed.
    let disclosure: Bool?
    let icon: RowIcon?
    let isLow: Bool
    /// Inside a row kept at Low: the row would set this process low again, so only the whole
    /// row can go back to Normal.
    let normalLocked: Bool
    let cpu: Double
    let memory: UInt64
    let disk: Double
    let diskKnown: Bool
    let isSelected: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void
    let onPriority: (Bool) -> Void
    let onEnd: () -> Void

    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if !isChild {
                    Button(action: onToggle) {
                        Image(systemName: disclosure == true ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(disclosure == nil ? 0 : 1)
                    .disabled(disclosure == nil)
                }
                iconView
                Text(name).lineLimit(1).truncationMode(.tail)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundColor(.secondary)
                }
                if isLow {
                    Image(systemName: "tortoise.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Color(red: 0.15, green: 0.55, blue: 0.25))
                        .help("Low priority: uses spare CPU and gives way to your other apps")
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, isChild ? Column.childIndent : Column.groupIndent)
            .help(tooltip)
            heatCell(Format.percent(cpu), cpu / Config.heatCpuFullAtPercent, Column.cpu)
            heatCell(Format.bytes(memory), Double(memory) / Config.heatMemoryFullAtBytes,
                     Column.memory)
            heatCell(diskKnown ? Format.rate(disk) : Format.missing, disk / Config.heatDiskFullAtBytesPerSec,
                     Column.disk)
                .help(diskKnown ? "" : "macOS does not share disk use of system processes")
        }
        .frame(height: Column.rowHeight)
        .background(isSelected ? Theme.selected : (hover.inside ? Theme.hover : Color.white))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if disclosure != nil { onToggle() } }
        .onTapGesture { onSelect() }
        .onHover { hover.inside = $0 }
        .contextMenu {
            Menu("Set priority") {
                Button(isLow ? "✓ Low — uses spare CPU, gives way to other apps"
                             : "Low — uses spare CPU, gives way to other apps") { onPriority(true) }
                if normalLocked {
                    Button("Normal — set the whole row to Normal") {}
                        .disabled(true)
                } else {
                    Button(isLow ? "Normal" : "✓ Normal") { onPriority(false) }
                }
            }
            Divider()
            Button("End task…", action: onEnd)
        }
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .app(let path):
            Image(nsImage: IconCache.icon(for: path)).resizable().frame(width: 16, height: 16)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 12))
                .foregroundColor(Theme.sectionTitle)
                .frame(width: 16, height: 16)
        case nil:
            EmptyView()
        }
    }

    private func heatCell(_ text: String, _ fraction: Double, _ width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12).monospacedDigit())
            .frame(width: width, alignment: .trailing)
            .padding(.trailing, 8)
            .frame(maxHeight: .infinity)
            .background(isSelected ? Theme.selected : Theme.heat(fraction))
            .overlay(Rectangle().frame(width: 1).foregroundColor(Color.white), alignment: .leading)
    }
}
