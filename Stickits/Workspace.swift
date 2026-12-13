import AppKit
import SwiftData
import SwiftUI
import EventKit

@MainActor final class Workspace: ObservableObject {
    private let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let alerts: Alerts
    let apple = AppleTasks()
    @Published var lists: [ListTarget]
    @Published var accounts: [CloudAccount]
    @Published var defaultTarget: ListTarget?
    @Published var status = ""
    @Published var syncing = false
    @Published var problem: String?
    @Published var accountBusy = false
    @Published var collapseToIcon: Bool {
        didSet {
            guard oldValue != collapseToIcon else { return }
            defaults.set(collapseToIcon, forKey: "collapseToIcon")
            collapseStyleChanged?()
        }
    }
    private var work: Task<Void, Never>?
    private var timer: Timer?
    private var again = false
    private var observers: [NSObjectProtocol] = []
    var collapseStyleChanged: (() -> Void)?
    var notesChanged: (() -> Void)?
    var createNote: (() -> Void)?
    var windowChanged: ((Memo) -> Void)?
    var showSettings: (() -> Void)?
    var deleteNote: ((Memo) -> Void)?
    private let defaults: UserDefaults
    init(container: ModelContainer, defaults: UserDefaults = .standard, alerts: Alerts) {
        self.container = container; self.defaults = defaults; self.alerts = alerts
        collapseToIcon = defaults.object(forKey: "collapseToIcon") as? Bool ?? true
        func read<T: Decodable>(_ key: String, _: T.Type) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        accounts = read("accounts", [CloudAccount].self) ?? []
        lists = read("lists", [ListTarget].self) ?? []
        defaultTarget = read("defaultList", ListTarget.self)
    }
    func persistSettings() {
        defaults.set(try? JSONEncoder().encode(accounts), forKey: "accounts")
        defaults.set(try? JSONEncoder().encode(lists), forKey: "lists")
        defaults.set(defaultTarget.flatMap { try? JSONEncoder().encode($0) }, forKey: "defaultList")
        queueSync()
    }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in Task { @MainActor in self?.queueSync() } }
        for name in [Notification.Name.EKEventStoreChanged, NSApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.queueSync() }
            })
        }
        queueSync()
    }
    func save(sync: Bool = true) {
        do { try context.save() } catch { problem = "Could not save notes: \(error.localizedDescription)"; return }
        if sync { queueSync() }
    }
    func queueSync() {
        work?.cancel()
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            work = nil
            await sync()
        }
    }
    func newMemo() -> Memo {
        let memo = Memo()
        context.insert(memo)
        let line = Line(); context.insert(line); line.memo = memo
        save(); notesChanged?(); return memo
    }
    func insert(after line: Line?, in memo: Memo, task: Bool) -> Line {
        var order = memo.ordered
        let index = line.flatMap { l in order.firstIndex { $0.id == l.id } }.map { $0 + 1 } ?? order.count
        let new = Line(task: task); context.insert(new); new.memo = memo
        order.insert(new, at: index)
        for (i, item) in order.enumerated() { item.position = i }
        save(); return new
    }
    func remove(_ line: Line) {
        let memo = line.memo
        alerts.cancel(line.id); context.delete(line)
        if let memo, memo.lines.allSatisfy({ $0.id == line.id || $0.isDeleted }) { _ = insert(after: nil, in: memo, task: false) }
        save()
    }
    func toggle(_ line: Line) {
        line.done.toggle()
        if line.done { alerts.cancel(line.id) } else if line.alert != nil { alerts.schedule(line) }
        save()
    }
    func provider(_ target: ListTarget) throws -> TaskProvider {
        if target.service == .apple { return apple }
        guard let account = accounts.first(where: { $0.id == target.account }) else { throw StickitsError.message("Reconnect \(target.service.rawValue) to resume sync.") }
        return WebTasks(account)
    }
    func refreshLists() async {
        var latest = lists
        do {
            let local = try await apple.lists()
            latest.removeAll { $0.service == .apple }; latest += local
        } catch { problem = error.localizedDescription }
        for account in accounts {
            do {
                let found = try await WebTasks(account).lists()
                latest.removeAll { $0.account == account.id }; latest += found
            } catch { problem = error.localizedDescription }
        }
        lists = latest.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }; persistSettings()
    }
    func connect(_ account: CloudAccount, desktopKey: String?) async {
        guard !accountBusy else { return }; accountBusy = true
        defer { accountBusy = false }
        do {
            try await OAuth.connect(account, desktopKey: desktopKey)
            if !accounts.contains(where: { $0.id == account.id }) { accounts.append(account) }
            persistSettings(); await refreshLists()
        } catch { problem = error.localizedDescription }
    }

    // A pass operates on complete provider lists, including completed items.
    // Store a durable intent before the first remote POST. An orphan created by
    // a lost response is recovered by its marker on the following pass.
    func sync() async {
        if syncing { again = true; return }
        syncing = true
        defer { syncing = false; if again { again = false; queueSync() } }
        var failures = [String]()
        do {
            let lines = try context.fetch(FetchDescriptor<Line>())
            var links = try context.fetch(FetchDescriptor<TaskLink>())
            let known = Set(links.map(\.lineID))
            for line in lines where line.isTask && line.due != nil && !line.text.isEmpty && !known.contains(line.id) {
                guard let target = line.memo?.target ?? defaultTarget else { continue }
                let link = try TaskLink(line.id, target: target); context.insert(link); links.append(link)
            }
            try context.save()
            let groups = try Dictionary(grouping: links) { try $0.target.id }
            for group in groups.values {
                do {
                    let target = try group[0].target, adapter = try provider(target)
                    let all = try await adapter.tasks(target)
                    for link in group {
                        do { try await reconcile(link, target: target, all: all, adapter: adapter) }
                        catch { failures.append(error.localizedDescription) }
                    }
                } catch { failures.append(error.localizedDescription) }
            }
            status = failures.first ?? (links.isEmpty ? "" : "Last synced at \(Date.now.formatted(date: .omitted, time: .shortened))")
        } catch { status = error.localizedDescription }
    }
    func reconcile(_ link: TaskLink, target: ListTarget, all: [RemoteTask], adapter: TaskProvider) async throws {
        let key = link.lineID
        let lookup = FetchDescriptor<Line>(predicate: #Predicate { $0.id == key })
        let line = try context.fetch(lookup).first
        let remote = all.first { $0.id == link.remoteID } ?? all.first { $0.marker == key.uuidString }
        let base = try link.baseline.map { try JSONDecoder().decode(TaskFields.self, from: $0) }
        guard let line, line.isTask, line.due != nil || (base != nil && base?.day == nil) else {
            if let remote { try await adapter.remove(remote, target: target) }
            context.delete(link); try context.save(); return
        }
        if remote == nil && link.remoteID != nil {
            // A provider-side deletion unlinks the checkbox; keep its text locally.
            line.due = nil; context.delete(link); try context.save(); return
        }
        let snapshot = line.fields
        let merged = base.flatMap { b in remote.map { TaskFields.merge(base: b, local: snapshot, remote: $0.fields) } } ?? snapshot
        let result: RemoteTask
        if let remote, remote.fields == merged { result = remote }
        else {
            guard !merged.title.isEmpty else { return }
            result = try await adapter.save(merged, marker: key, existing: remote, target: target)
        }
        link.remoteID = result.id; link.baseline = try JSONEncoder().encode(result.fields)
        if line.modelContext != nil, !line.isDeleted {
            let current = TaskFields.merge(base: snapshot, local: line.fields, remote: result.fields)
            if line.text != current.title { line.text = current.title; line.rich = nil }
            if line.due != current.day { line.due = current.day }
            if line.done != current.done { line.done = current.done; alerts.schedule(line) }
        }
        try context.save()
    }
}

