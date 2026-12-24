import Foundation
import EventKit
import UserNotifications
import AppKit

// MARK: - 时间换算

func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

/// 把「距 day 00:00 的分钟偏移」换算回真实时间。偏移可以超过 1440（次日）。
func dateAtOffset(_ offset: Int, on day: Date, calendar: Calendar = .current) -> Date {
    let start = calendar.startOfDay(for: day)
    return calendar.date(byAdding: .minute, value: offset, to: start) ?? start
}

// MARK: - 系统日历

struct CalendarEventInfo: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarTitle: String
    let calendarID: String
}

final class CalendarBridge {
    let store = EKEventStore()

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    func requestAccess() async -> Bool {
        let status = authorizationStatus
        if status == .fullAccess { return true }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            store.requestFullAccessToEvents { ok, _ in
                cont.resume(returning: ok)
            }
        }
    }

    func calendars() -> [EKCalendar] {
        store.calendars(for: .event).sorted { $0.title < $1.title }
    }

    /// 读某天开始的一段区间内的日程（学习日会跨到次日，所以调用方可以一次读两天）
    func events(from startDate: Date, days: Int, calendarIDs: [String]) -> [CalendarEventInfo] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: startDate)
        guard let end = cal.date(byAdding: .day, value: max(days, 1), to: start) else { return [] }
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let selected = Set(calendarIDs)
        return store.events(matching: pred)
            .filter { selected.isEmpty || selected.contains($0.calendar.calendarIdentifier) }
            .sorted { $0.startDate < $1.startDate }
            .map {
                CalendarEventInfo(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title ?? "(无标题)",
                    start: $0.startDate,
                    end: $0.endDate,
                    isAllDay: $0.isAllDay,
                    calendarTitle: $0.calendar?.title ?? "?",
                    calendarID: $0.calendar?.calendarIdentifier ?? ""
                )
            }
    }
}

// MARK: - 通知

final class NotifDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

final class NotificationBridge {
    static let shared = NotificationBridge()
    let center = UNUserNotificationCenter.current()
    private let delegate = NotifDelegate()

    init() {
        center.delegate = delegate
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// 重新安排某一天的提醒：每个要动手的块开始前 N 分钟提醒一次。
    /// 只替换这一天的通知（id 带日期前缀），不会把其它日子的提醒一起清掉；
    /// 同一天重复调用、或改完时间后重排，都不会留下旧提醒。
    func reschedule(plan: DayPlan?, for day: Date, settings: AppSettings) {
        let cal = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dayKey = formatter.string(from: day)
        let prefix = "tf-\(dayKey)-"

        center.getPendingNotificationRequests { [weak self] requests in
            guard let self else { return }
            // 旧版本用的 "block-" 前缀也顺手清掉
            let stale = requests.map(\.identifier).filter {
                $0.hasPrefix(prefix) || $0.hasPrefix("block-")
            }
            if !stale.isEmpty {
                self.center.removePendingNotificationRequests(withIdentifiers: stale)
            }
            guard settings.notificationsEnabled, let plan else { return }
            for block in plan.blocks {
                guard block.taskID != nil else { continue }
                // 已经开始的块不补提醒
                let blockStart = dateAtOffset(block.range.start, on: day, calendar: cal)
                guard blockStart > Date() else { continue }
                let fireMinute = block.range.start - settings.notifyBeforeMinutes
                guard fireMinute >= 0 else { continue }
                let fireDate = dateAtOffset(fireMinute, on: day, calendar: cal)
                let content = UNMutableNotificationContent()
                let timeText = block.range.start >= 1440
                    ? "次日 \(clockText(block.range.start))"
                    : clockText(block.range.start)
                content.title = "\(timeText) \(block.title)"
                content.body = "还有 \(settings.notifyBeforeMinutes) 分钟开始，准备一下。"
                content.sound = .default
                let trigger: UNNotificationTrigger
                if fireDate > Date() {
                    trigger = UNCalendarNotificationTrigger(
                        dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                        repeats: false
                    )
                } else {
                    // 临开始才排的计划：提醒时刻已经过了，但块还没开始，2 秒后补一条
                    trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
                }
                let request = UNNotificationRequest(
                    identifier: prefix + block.id.uuidString,
                    content: content,
                    trigger: trigger
                )
                self.center.add(request)
            }
        }
    }
}
