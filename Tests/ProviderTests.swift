import XCTest
import AppKit
import SwiftData
import UserNotifications
@testable import Stickits

private final class StubHTTP: URLProtocol {
    static var reply: ((URLRequest) throws -> (Int, [String: Any]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, json) = try Self.reply!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: json))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
final class ProviderTests: XCTestCase {
    @MainActor func testGoogleAndOutlookTaskRequests() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubHTTP.self]
        let session = URLSession(configuration: config)
        defer { StubHTTP.reply = nil; session.invalidateAndCancel() }
        for service in [Service.google, .microsoft] {
            let google = service == .google
            let adapter = WebTasks(.init(id: "test", service: service, label: "Test", clientID: "test"), session: session) { _ in "test-token" }
            let list = ListTarget(service: service, account: "test", list: "my-list", name: "Print")
            let id = UUID(), fields = TaskFields(title: "Order paper", day: "2026-10-25", done: false)
            let marker = "stickits://task/\(id.uuidString)"
            let expectedPath = google ? "/tasks/v1/lists/my-list/tasks" : "/v1.0/me/todo/lists/my-list/tasks"
            StubHTTP.reply = { req in
                XCTAssertEqual(req.url?.path, expectedPath)
                XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
                XCTAssertEqual(req.httpMethod, "POST")
                var data = req.httpBody ?? Data()
                if let stream = req.httpBodyStream {
                    stream.open(); defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    var count = stream.read(&buffer, maxLength: buffer.count)
                    while count > 0 { data.append(buffer, count: count); count = stream.read(&buffer, maxLength: buffer.count) }
                }
                var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(obj["title"] as? String, fields.title)
                if google {
                    XCTAssertEqual(obj["due"] as? String, "2026-10-25T00:00:00Z")
                    XCTAssertEqual(obj["notes"] as? String, marker)
                } else {
                    XCTAssertEqual((obj["dueDateTime"] as? [String: String])?["dateTime"], "2026-10-25T00:00:00")
                    XCTAssertEqual((obj["body"] as? [String: String])?["content"], marker)
                }
                obj["id"] = "abc"; return (201, obj)
            }
            let result = try await adapter.save(fields, marker: id, existing: nil, target: list)
            XCTAssertEqual(result.fields, fields); XCTAssertEqual(result.marker, id.uuidString)
            var pages = 0
            StubHTTP.reply = { req in
                pages += 1; XCTAssertEqual(req.httpMethod, "GET")
                if google { XCTAssertTrue(req.url!.query!.contains("showHidden=true")) }
                let key = google ? "items" : "value"
                if pages == 1 {
                    let link = google ? "next" : "https://graph.microsoft.com\(expectedPath)?next=2"
                    return (200, [key: [], google ? "nextPageToken" : "@odata.nextLink":link])
                }
                return (200, [key:[["id":"abc", "title":"Order paper", "status":"completed"]]])
            }
            let rows = try await adapter.tasks(list)
            XCTAssertEqual(pages, 2); XCTAssertEqual(rows.first?.fields.done, true)
        }
    }
    @MainActor func testTaskReminderBlinksOnlyItsNoteAndRespectsChanges() throws {
        let box = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let alerts = Alerts()
        let workspace = Workspace(container: box, defaults: UserDefaults(suiteName: UUID().uuidString)!, alerts: alerts)
        let memo = workspace.newMemo()
        memo.collapsed = true
        let panel = NoteWindow(memo: memo, workspace: workspace, offset: 0)
        defer { panel.detach() }
        var fired = [UUID]()
        alerts.blink = { id in fired.append(id); panel.blink() }
        let line = try XCTUnwrap(memo.lines.first)
        line.isTask = true
        line.alert = Date().addingTimeInterval(60)
        alerts.scheduleBlink(for: line)
        line.alert = Date().addingTimeInterval(0.15)
        alerts.scheduleBlink(for: line)
        let cancelled = workspace.insert(after: line, in: memo, task: true)
        cancelled.alert = line.alert
        alerts.scheduleBlink(for: cancelled)
        alerts.cancel(cancelled.id)
        let finished = workspace.insert(after: cancelled, in: memo, task: true)
        finished.alert = line.alert
        alerts.scheduleBlink(for: finished)
        workspace.toggle(finished)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(fired, [line.id])
        XCTAssertNotNil(panel.window.contentView?.layer?.animation(forKey: "taskReminder"))
        XCTAssertEqual(panel.window.frame.size, NoteWindow.iconSize)
        XCTAssertTrue(memo.collapsed)
    }

    @MainActor func testNotificationIdentityReschedulingAndCancellation() throws {
        let box = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let note = Memo(title: "Friday"), task = Line(text: "Pick up prints", task: true)
        box.mainContext.insert(note); box.mainContext.insert(task); task.memo = note
        let now = Date(), first = now.addingTimeInterval(3600), later = first.addingTimeInterval(7200)
        task.alert = first
        let initial = try XCTUnwrap(Alerts.request(for: task, now: now))
        XCTAssertEqual(initial.content.title, "Friday"); XCTAssertEqual(initial.content.body, task.text)
        task.alert = later
        let updated = try XCTUnwrap(Alerts.request(for: task, now: now))
        XCTAssertEqual(initial.identifier, updated.identifier)
        let date = try XCTUnwrap((updated.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate())
        XCTAssertEqual(date.timeIntervalSince(later), 0, accuracy: 1)
        task.done = true; XCTAssertNil(Alerts.request(for: task, now: now))
        task.done = false; XCTAssertNil(Alerts.request(for: task, now: later.addingTimeInterval(10)))
    }
}

