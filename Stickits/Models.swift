import Foundation
import SwiftData

enum Service: String, Codable, CaseIterable {
    case apple = "Apple Reminders"
    case google = "Google Tasks"
    case microsoft = "Microsoft To Do"
}

struct ListTarget: Codable, Hashable, Identifiable {
    var service: Service
    var account: String
    var list: String
    var name: String
    var id: String { "\(service.rawValue)/\(account)/\(list)" }
}

// Store calendar days as civil dates. A Google due date must never cross
// midnight when a UTC timestamp is converted back to the user's time zone.
struct Day: Codable, Equatable {
    let value: String
    init(_ date: Date, calendar: Calendar = .gregorianLocal) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        value = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    init?(wire: String?) {
        guard let wire else { return nil }
        let day = String(wire.prefix(10))
        guard day.count == 10, day.split(separator: "-").count == 3 else { return nil }
        value = day
        guard let date, Day(date).value == day else { return nil }
    }
    var components: DateComponents {
        let p = value.split(separator: "-").map { Int($0) }
        return DateComponents(year: p[0], month: p[1], day: p[2])
    }
    var date: Date? { Calendar.gregorianLocal.date(from: components) }
}
extension Calendar {
    static var gregorianLocal: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

struct TaskFields: Codable, Equatable {
    var title: String
    var day: String?
    var done: Bool

    // Three-way merge per field. A pending local edit wins a same-field tie.
    static func merge(base: Self, local: Self, remote: Self) -> Self {
        Self(title: local.title == base.title ? remote.title : local.title,
             day: local.day == base.day ? remote.day : local.day,
             done: local.done == base.done ? remote.done : local.done)
    }
}

@Model final class Memo {
    @Attribute(.unique) var id: UUID
    var title: String
    var paper: String
    var pinned = false
    var collapsed = false
    var showDone = false
    var frame = ""
    var created: Date
    var targetData: Data?
    @Attribute(.externalStorage) var desktopIconData: Data?
    @Attribute(.externalStorage) var doneMarkData: Data?
    @Relationship(deleteRule: .cascade, inverse: \Line.memo) var lines: [Line] = []
    init(title: String = "Untitled note", paper: String = Paper.graphite.rawValue) {
        id = UUID(); self.title = title; self.paper = paper; created = .now
    }
    var target: ListTarget? {
        get { targetData.flatMap { try? JSONDecoder().decode(ListTarget.self, from: $0) } }
        set { targetData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var ordered: [Line] { lines.sorted { $0.position < $1.position } }
}

@Model final class Line {
    @Attribute(.unique) var id: UUID
    var memo: Memo?
    var position: Int
    var text: String
    var rich: Data?
    var isTask: Bool
    var done = false
    var due: String?
    var alert: Date?
    init(text: String = "", position: Int = 0, task: Bool = false) {
        id = UUID(); self.text = text; self.position = position; isTask = task
    }
    var fields: TaskFields { .init(title: text, day: due, done: done) }
}

// Independent of the note so offline deletions survive a quit or a crash.
@Model final class TaskLink {
    @Attribute(.unique) var lineID: UUID
    var targetData: Data
    var remoteID: String?
    var baseline: Data?
    init(_ id: UUID, target: ListTarget) throws {
        lineID = id; targetData = try JSONEncoder().encode(target)
    }
    var target: ListTarget { get throws { try JSONDecoder().decode(ListTarget.self, from: targetData) } }
}

struct RemoteTask {
    var id: String
    var fields: TaskFields
    var marker: String?
    var version: String?
}

enum StickitsError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}

