import Foundation
import EventKit

@MainActor protocol TaskProvider {
    func lists() async throws -> [ListTarget]
    func tasks(_ target: ListTarget) async throws -> [RemoteTask]
    func save(_ fields: TaskFields, marker: UUID, existing: RemoteTask?, target: ListTarget) async throws -> RemoteTask
    func remove(_ remote: RemoteTask, target: ListTarget) async throws
}

@MainActor final class AppleTasks: TaskProvider {
    let store = EKEventStore()
    func enable() async throws {
        guard try await store.requestFullAccessToReminders() else { throw StickitsError.message("Allow Reminders access in System Settings to sync Apple tasks.") }
    }
    func lists() async throws -> [ListTarget] {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [] }
        return store.calendars(for: .reminder).filter(\.allowsContentModifications).map {
            ListTarget(service: .apple, account: "apple", list: $0.calendarIdentifier, name: "\($0.source.title) · \($0.title)")
        }
    }
    private func calendar(_ target: ListTarget) throws -> EKCalendar {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              let calendar = store.calendar(withIdentifier: target.list), calendar.allowsContentModifications else {
            throw StickitsError.message("The Reminders list is unavailable. Check account access in System Settings.")
        }
        return calendar
    }
    private func decode(_ item: EKReminder) -> RemoteTask {
        let due = item.dueDateComponents
        var day: String?
        if let y = due?.year, let m = due?.month, let d = due?.day { day = String(format: "%04d-%02d-%02d", y, m, d) }
        return RemoteTask(id: item.calendarItemIdentifier, fields: .init(title: item.title ?? "", day: day, done: item.isCompleted),
                          marker: item.url?.scheme == "stickits" ? item.url?.lastPathComponent : nil,
                          version: item.lastModifiedDate.map { String($0.timeIntervalSinceReferenceDate) })
    }
    func tasks(_ target: ListTarget) async throws -> [RemoteTask] {
        let predicate = store.predicateForReminders(in: [try calendar(target)])
        return try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { items in
                Task { @MainActor in
                    guard let items else { continuation.resume(throwing: StickitsError.message("Reminders could not read this list.")); return }
                    continuation.resume(returning: items.map(self.decode))
                }
            }
        }
    }
    func save(_ fields: TaskFields, marker: UUID, existing: RemoteTask?, target: ListTarget) async throws -> RemoteTask {
        let list = try calendar(target)
        let item: EKReminder
        if let existing {
            guard let found = store.calendarItem(withIdentifier: existing.id) as? EKReminder, found.calendar.calendarIdentifier == target.list,
                  decode(found).version == existing.version else { throw StickitsError.message("A reminder changed during sync. Stickits will retry.") }
            item = found
        } else {
            item = EKReminder(eventStore: store); item.calendar = list
            item.url = URL(string: "stickits://task/\(marker.uuidString)")
        }
        item.title = fields.title
        if existing == nil || existing?.fields.day != fields.day {
            item.dueDateComponents = Day(wire: fields.day)?.components
            item.startDateComponents = item.dueDateComponents
        }
        item.isCompleted = fields.done
        try store.save(item, commit: true)
        return decode(item)
    }
    func remove(_ remote: RemoteTask, target: ListTarget) async throws {
        _ = try calendar(target)
        if let item = store.calendarItem(withIdentifier: remote.id) as? EKReminder, item.calendar.calendarIdentifier == target.list {
            try store.remove(item, commit: true)
        }
    }
}

@MainActor final class WebTasks: TaskProvider {
    let account: CloudAccount
    var google: Bool { account.service == .google }
    var root: URL { URL(string: google ? "https://tasks.googleapis.com/tasks/v1" : "https://graph.microsoft.com/v1.0/me/todo")! }
    private let session: URLSession
    private let token: (Bool) async throws -> String
    init(_ account: CloudAccount, session: URLSession = .shared, token: ((Bool) async throws -> String)? = nil) {
        self.account = account
        self.session = session
        self.token = token ?? { try await OAuth.token(account, refresh: $0) }
    }
    private typealias Object = [String: Any]
    private func request(_ url: URL, method: String = "GET", data: Object? = nil, version: String? = nil, retry: Bool = true) async throws -> Object {
        guard url.scheme == "https", url.host == root.host, url.path.hasPrefix(root.path + "/") else {
            throw StickitsError.message("The provider returned an invalid page address.")
        }
        var req = URLRequest(url: url); req.httpMethod = method; req.timeoutInterval = 25
        req.setValue("Bearer \(try await token(!retry))", forHTTPHeaderField: "Authorization")
        if let version { req.setValue(version, forHTTPHeaderField: "If-Match") }
        if let data {
            req.httpBody = try JSONSerialization.data(withJSONObject: data)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (body, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && retry {
            return try await request(url, method: method, data: data, version: version, retry: false)
        }
        if method == "DELETE" && (code == 404 || code == 410) { return [:] }
        guard (200..<300).contains(code) else { throw StickitsError.message("\(account.label): \(account.service.rawValue) returned HTTP \(code). Pending changes are saved.") }
        if body.isEmpty { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: body) as? Object else { throw StickitsError.message("Invalid task service response.") }
        return obj
    }
    private func pages(_ first: URL) async throws -> [Object] {
        var results = [Object](), next: URL? = first
        var visited = Set<URL>()
        while let url = next {
            guard visited.insert(url).inserted else { throw StickitsError.message("The service repeated a page of tasks.") }
            let page = try await request(url)
            results += page[google ? "items" : "value"] as? [Object] ?? []
            next = nil
            if google, let token = page["nextPageToken"] as? String {
                next = first.appending(queryItems: [URLQueryItem(name: "pageToken", value: token)])
            } else if !google, let link = page["@odata.nextLink"] as? String { next = URL(string: link) }
        }
        return results
    }
    func lists() async throws -> [ListTarget] {
        let url = google ? root.appending(path: "users/@me/lists") : root.appending(path: "lists")
        return try await pages(url).compactMap {
            guard let id = $0["id"] as? String, let title = $0[google ? "title" : "displayName"] as? String else { return nil }
            return ListTarget(service: account.service, account: account.id, list: id, name: "\(account.label) · \(title)")
        }
    }
    private func collection(_ target: ListTarget) -> URL {
        root.appending(path: "lists").appending(component: target.list).appending(path: "tasks")
    }
    private func decode(_ obj: Object) throws -> RemoteTask {
        guard let id = obj["id"] as? String, let title = obj["title"] as? String else { throw StickitsError.message("Missing task data from \(account.service.rawValue).") }
        let body = google ? obj["notes"] as? String : (obj["body"] as? Object)?["content"] as? String
        let marker = body?.components(separatedBy: "stickits://task/").dropFirst().first.flatMap { UUID(uuidString: String($0.prefix(36)))?.uuidString }
        let due = google ? obj["due"] as? String : (obj["dueDateTime"] as? Object)?["dateTime"] as? String
        return RemoteTask(id: id, fields: .init(title: title, day: Day(wire: due)?.value, done: obj["status"] as? String == "completed"),
                          marker: marker, version: obj[google ? "etag" : "@odata.etag"] as? String)
    }
    func tasks(_ target: ListTarget) async throws -> [RemoteTask] {
        var url = collection(target)
        if google { url = url.appending(queryItems: [.init(name:"showCompleted",value:"true"),.init(name:"showHidden",value:"true"),.init(name:"maxResults",value:"100")]) }
        return try await pages(url).map(decode)
    }
    func save(_ fields: TaskFields, marker: UUID, existing: RemoteTask?, target: ListTarget) async throws -> RemoteTask {
        let base = collection(target)
        var payload: Object = [:]
        if existing?.fields.title != fields.title { payload["title"] = fields.title }
        if existing?.fields.done != fields.done { payload["status"] = fields.done ? "completed" : (google ? "needsAction" : "notStarted") }
        if existing?.fields.day != fields.day {
            if let day = fields.day {
                if google { payload["due"] = day + "T00:00:00Z" }
                else { payload["dueDateTime"] = ["dateTime":day + "T00:00:00","timeZone":"UTC"] }
            } else { payload[google ? "due" : "dueDateTime"] = NSNull() }
        }
        if existing == nil {
            let tag = "stickits://task/\(marker.uuidString)"
            if google { payload["notes"] = tag } else { payload["body"] = ["contentType":"text","content":tag] }
        }
        let url = existing.map { base.appending(component: $0.id) } ?? base
        let result = try await request(url, method: existing == nil ? "POST" : "PATCH", data: payload, version: existing?.version)
        if result.isEmpty, let existing { return RemoteTask(id: existing.id, fields: fields, marker: existing.marker) }
        return try decode(result)
    }
    func remove(_ remote: RemoteTask, target: ListTarget) async throws {
        _ = try await request(collection(target).appending(component: remote.id), method: "DELETE", version: remote.version)
    }
}

