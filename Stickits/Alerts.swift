import AppKit
import UserNotifications

@MainActor final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var visualTimers = [UUID: Timer]()
    var blink: ((UUID) -> Void)?
    var reveal: ((UUID) -> Void)?
    var report: ((String) -> Void)?
    func configure() { center.delegate = self }
    func authorize() async throws {
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw StickitsError.message("Allow notifications for Stickits in System Settings to receive task alerts.")
        }
    }
    // Local notifications cover delivery after quit. The timer also works when the app is in the background.
    func scheduleBlink(for line: Line) {
        let id = line.id
        visualTimers.removeValue(forKey: id)?.invalidate()
        guard line.isTask, !line.done, let date = line.alert, date > Date() else { return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.visualTimers[id] === fired else { return }
                self.visualTimers.removeValue(forKey: id)
                self.blink?(id)
            }
        }
        visualTimers[id] = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func cancel(_ id: UUID) {
        visualTimers.removeValue(forKey: id)?.invalidate()
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
    static func request(for line: Line, now: Date = Date()) -> UNNotificationRequest? {
        let id = line.id
        guard line.isTask, !line.done, let date = line.alert, date > now else { return nil }
        let content = UNMutableNotificationContent()
        content.title = line.memo?.title ?? "Stickits"
        content.body = line.text.isEmpty ? "Task reminder" : line.text
        content.sound = .default
        let parts = Calendar.gregorianLocal.dateComponents([.year,.month,.day,.hour,.minute,.second,.timeZone], from: date)
        return UNNotificationRequest(identifier: id.uuidString, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }
    func schedule(_ line: Line) {
        guard let request = Self.request(for: line) else { cancel(line.id); return }
        scheduleBlink(for: line)
        center.add(request) { [weak self] error in
            if let error { Task { @MainActor in self?.report?(error.localizedDescription) } }
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                             withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                             withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = UUID(uuidString: response.notification.request.identifier)
        Task { @MainActor in if let id { reveal?(id) }; completionHandler() }
    }
}

