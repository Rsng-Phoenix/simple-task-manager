import AppKit
import Combine

/// Everything one refresh produces, published together so the screen redraws once per refresh.
struct Sample {
    var groups: [ProcGroup] = []
    var system = SystemSnapshot()
    var history = History()
}

/// Takes a sample every few seconds on a background queue and publishes it to the screens.
final class Monitor: ObservableObject {
    static let shared = Monitor()

    @Published private(set) var sample = Sample()

    var groups: [ProcGroup] { sample.groups }
    var system: SystemSnapshot { sample.system }
    var history: History { sample.history }

    private let queue = DispatchQueue(label: "simpletaskmanager.sampler", qos: .utility)
    private var timer: Timer?
    private var busy = false
    private var hasFirstSample = false

    /// Running apps change rarely; the list is rebuilt only when an app opens or quits.
    private var apps: [String: RunningAppInfo] = [:]
    private var appObservers: [NSObjectProtocol] = []

    // Only touched on `queue`.
    private let kernel = KernelTaskReader()
    private let systemReader = SystemReader()
    private let paths = ProcPathCache()
    private let grouper = Grouper(book: LabelBook.load())
    private var lastCpuSeconds: [Int32: Double] = [:]
    private var lastDiskBytes: [Int32: UInt64] = [:]
    private var lastSampleAt: Date?
    /// Rows set to low priority. New processes that join them get low priority too.
    private var lowPriorityGroups = Set(
        UserDefaults.standard.stringArray(forKey: Monitor.lowPriorityKey) ?? [])

    private static let lowPriorityKey = "lowPriorityGroups"

    func start() {
        guard timer == nil else { return }
        kernel.start(intervalSeconds: Config.refreshSeconds)
        watchApps()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: Config.refreshSeconds, repeats: true) {
            [weak self] _ in self?.tick()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        kernel.stop()
        appObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        appObservers = []
    }

    func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.tick() }
    }

    private func watchApps() {
        apps = RunningApps.snapshot()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            appObservers.append(center.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in self?.apps = RunningApps.snapshot()
            })
        }
    }

    // MARK: End task

    struct ActionResult {
        var done: [ProcInfo] = []
        var refused: [ProcInfo] = []
    }

    /// Sends a polite "please quit" (SIGTERM) to each process the user owns.
    /// System and other users' processes are never touched.
    func end(_ procs: [ProcInfo]) -> ActionResult {
        var result = ActionResult()
        for proc in procs {
            if !Self.isMine(proc) {
                result.refused.append(proc)
            } else if kill(proc.pid, SIGTERM) == 0 {
                result.done.append(proc)
            } else {
                result.refused.append(proc)
            }
        }
        refreshSoon()
        return result
    }

    // MARK: Priority

    /// Low priority: the processes still use every core nobody else wants, but give way at once
    /// when another program needs the CPU. `rememberGroup` keeps the row low for processes
    /// that start later (new Jest workers, the next test run) and across app restarts.
    func setLowPriority(_ low: Bool, for procs: [ProcInfo], rememberGroup: String?) -> ActionResult {
        var result = ActionResult()
        let value = low ? Config.lowPriorityNice : 0
        for proc in procs {
            if Self.isMine(proc), setpriority(PRIO_PROCESS, id_t(proc.pid), value) == 0 {
                result.done.append(proc)
            } else {
                result.refused.append(proc)
            }
        }
        if let group = rememberGroup {
            queue.async {
                if low {
                    self.lowPriorityGroups.insert(group)
                } else {
                    self.lowPriorityGroups.remove(group)
                }
                UserDefaults.standard.set(Array(self.lowPriorityGroups).sorted(),
                                          forKey: Self.lowPriorityKey)
            }
        }
        refreshSoon()
        return result
    }

    static func isMine(_ proc: ProcInfo) -> Bool {
        proc.uid == getuid() && proc.pid > 1 && proc.pid != getpid()
    }

    // MARK: Sampling

    private func tick() {
        guard !busy else { return }
        busy = true
        let apps = self.apps
        queue.async { [weak self] in
            guard let self else { return }
            let (groups, system) = self.collect(apps: apps)
            DispatchQueue.main.async {
                var next = self.sample
                next.groups = groups
                next.system = system
                // The very first sample has nothing to compare with, so it is not graphed.
                if self.hasFirstSample { next.history.add(system) }
                self.hasFirstSample = true
                self.sample = next
                self.busy = false
            }
        }
    }

    /// Some command-line tools live in a file named after their version (".../versions/2.1.3").
    /// For those, the name the program was started with ("mytool") reads better.
    static func displayName(path: String, command: String) -> String {
        let fileName = (path as NSString).lastPathComponent
        let looksLikeVersion = !fileName.isEmpty
            && fileName.allSatisfy { $0.isNumber || $0 == "." }
        guard looksLikeVersion, let first = command.split(separator: " ").first else { return fileName }
        let started = (String(first) as NSString).lastPathComponent
        return started.isEmpty ? fileName : started
    }

    private func collect(apps: [String: RunningAppInfo]) -> ([ProcGroup], SystemSnapshot) {
        let now = Date()
        let interval = lastSampleAt.map { now.timeIntervalSince($0) } ?? 0
        lastSampleAt = now
        let cores = Double(max(1, systemReader.cores))

        var procs: [ProcInfo] = []
        var cpuSeconds: [Int32: Double] = [:]
        var diskBytes: [Int32: UInt64] = [:]
        let rows = PsReader.read()
        // Finished processes waiting for their parent to collect them ("<defunct>") use no CPU
        // or memory; Task Manager does not list them either.
        for row in rows where !row.command.contains("<defunct>") {
            let path = paths.path(pid: row.pid, command: row.command)
            let name = Self.displayName(path: path, command: row.command)

            var cpu = 0.0
            if interval > 0, let previous = lastCpuSeconds[row.pid], row.cpuSeconds >= previous {
                cpu = (row.cpuSeconds - previous) / (interval * cores) * 100
            }
            cpuSeconds[row.pid] = row.cpuSeconds

            var memory = row.rssKB * 1024
            var disk: Double?
            if let usage = RusageReader.read(pid: row.pid) {
                memory = usage.footprint
                diskBytes[row.pid] = usage.diskTotalBytes
                if interval > 0, let previous = lastDiskBytes[row.pid],
                   usage.diskTotalBytes >= previous {
                    disk = Double(usage.diskTotalBytes - previous) / interval
                } else {
                    disk = 0
                }
            }
            procs.append(ProcInfo(pid: row.pid, ppid: row.ppid, uid: row.uid, nice: row.nice,
                                  name: name, path: path, command: row.command, cpuPercent: cpu,
                                  memoryBytes: memory, diskBytesPerSec: disk))
        }

        let kernelNow = kernel.latest()
        procs.append(ProcInfo(pid: 0, ppid: 0, uid: 0, nice: 0, name: "kernel_task",
                              path: "kernel_task", command: "kernel_task",
                              cpuPercent: kernelNow.cpuPerCore / cores,
                              memoryBytes: kernelNow.memory, diskBytesPerSec: nil))

        lastCpuSeconds = cpuSeconds
        lastDiskBytes = diskBytes
        paths.keepOnly(Set(rows.map(\.pid)))

        var groups = grouper.group(procs, apps: apps)
        keepRememberedGroupsLow(groups)
        for index in groups.indices where lowPriorityGroups.contains(groups[index].id) {
            groups[index].isRememberedLow = true
        }

        var system = systemReader.sample()
        system.processCount = procs.count
        return (groups, system)
    }

    /// New members of a low-priority row (a new Jest worker, the next test run) are set low too.
    /// They show the turtle from the next refresh.
    private func keepRememberedGroupsLow(_ groups: [ProcGroup]) {
        guard !lowPriorityGroups.isEmpty else { return }
        for group in groups where lowPriorityGroups.contains(group.id) {
            for proc in group.procs where proc.nice < Config.lowPriorityNice && Self.isMine(proc) {
                if setpriority(PRIO_PROCESS, id_t(proc.pid), Config.lowPriorityNice) != 0 {
                    Log.error("could not lower priority of pid \(proc.pid)")
                }
            }
        }
    }
}
