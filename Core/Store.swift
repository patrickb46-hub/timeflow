import Foundation

/// 用户设置：作息（可排时间）、周末吃饭、提醒、日历选择
struct AppSettings: Codable, Equatable {
    // 一周三档作息。TimeRange 的 end 可以 > 1440，表示跨到次日。
    var weekdayWindow: TimeRange
    var saturdayWindow: TimeRange
    var sundayWindow: TimeRange
    var weekendMeals: [TimeRange]
    var weekdayMeals: [TimeRange]     // 工作日吃饭（默认空：工作日窗口通常从晚上开始）
    var notificationsEnabled: Bool
    var notifyBeforeMinutes: Int
    var selectedCalendarIDs: [String]   // 空 = 读全部日历
    // 睡眠：几点前睡、睡多久、几点后起（睡眠时段自动从可安排时间里挖掉）
    var bedtimeMinute: Int
    var sleepMinutes: Int
    var earliestWakeMinute: Int
    /// 空闲时继续睡（撑满空档，最多 maxSleepFillMinutes）；关掉就严格按「睡眠时长」
    var sleepStretch: Bool
    // 每天固定的娱乐时段（可多段），在时间表上也能直接拖
    var leisureBlocks: [TimeRange]
    // 学习与娱乐的平衡（保留旧版的娱乐选项）
    var autoLeisureFill: Bool
    var studyRatio: Double
    var minLeisureMinutes: Int

    // 用户指定：工作日 19:45–次日 6:30；周六全天；周日 13:00–次日 6:30
    static let defaultWeekdayWindow = TimeRange(19 * 60 + 45, 6 * 60 + 30 + 1440)
    static let defaultSaturdayWindow = TimeRange(0, 1440)
    static let defaultSundayWindow = TimeRange(13 * 60, 6 * 60 + 30 + 1440)
    // 周六、周日：早饭 9:00–10:00，午饭 11:30–12:45，晚饭 18:30–19:30
    static let defaultWeekendMeals = [
        TimeRange(9 * 60, 10 * 60),
        TimeRange(11 * 60 + 30, 12 * 60 + 45),
        TimeRange(18 * 60 + 30, 19 * 60 + 30),
    ]

    init() {
        weekdayWindow = AppSettings.defaultWeekdayWindow
        saturdayWindow = AppSettings.defaultSaturdayWindow
        sundayWindow = AppSettings.defaultSundayWindow
        weekendMeals = AppSettings.defaultWeekendMeals
        weekdayMeals = []
        notificationsEnabled = true
        notifyBeforeMinutes = 5
        selectedCalendarIDs = []
        bedtimeMinute = 23 * 60
        sleepMinutes = 7 * 60
        earliestWakeMinute = 6 * 60
        sleepStretch = true
        leisureBlocks = []
        autoLeisureFill = true
        studyRatio = 0.6
        minLeisureMinutes = 30
    }

    /// 逐字段容错解码：旧数据缺新字段时用新的默认作息，不会整份设置解码失败
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekdayWindow = (try? c.decode(TimeRange.self, forKey: .weekdayWindow))
            ?? AppSettings.defaultWeekdayWindow
        saturdayWindow = (try? c.decode(TimeRange.self, forKey: .saturdayWindow))
            ?? AppSettings.defaultSaturdayWindow
        sundayWindow = (try? c.decode(TimeRange.self, forKey: .sundayWindow))
            ?? AppSettings.defaultSundayWindow
        weekendMeals = (try? c.decode([TimeRange].self, forKey: .weekendMeals))
            ?? AppSettings.defaultWeekendMeals
        weekdayMeals = (try? c.decode([TimeRange].self, forKey: .weekdayMeals)) ?? []
        notificationsEnabled = (try? c.decode(Bool.self, forKey: .notificationsEnabled)) ?? true
        notifyBeforeMinutes = (try? c.decode(Int.self, forKey: .notifyBeforeMinutes)) ?? 5
        selectedCalendarIDs = (try? c.decode([String].self, forKey: .selectedCalendarIDs)) ?? []
        bedtimeMinute = (try? c.decode(Int.self, forKey: .bedtimeMinute)) ?? 23 * 60
        sleepMinutes = (try? c.decode(Int.self, forKey: .sleepMinutes)) ?? 7 * 60
        earliestWakeMinute = (try? c.decode(Int.self, forKey: .earliestWakeMinute)) ?? 6 * 60
        sleepStretch = (try? c.decode(Bool.self, forKey: .sleepStretch)) ?? true
        leisureBlocks = (try? c.decode([TimeRange].self, forKey: .leisureBlocks)) ?? []
        autoLeisureFill = (try? c.decode(Bool.self, forKey: .autoLeisureFill)) ?? true
        studyRatio = (try? c.decode(Double.self, forKey: .studyRatio)) ?? 0.6
        minLeisureMinutes = (try? c.decode(Int.self, forKey: .minLeisureMinutes)) ?? 30
    }

    func window(for date: Date, calendar: Calendar = .current) -> TimeRange {
        switch calendar.component(.weekday, from: date) {
        case 1: return sundayWindow
        case 7: return saturdayWindow
        default: return weekdayWindow
        }
    }

    func isWeekend(_ date: Date, calendar: Calendar = .current) -> Bool {
        let wd = calendar.component(.weekday, from: date)
        return wd == 1 || wd == 7
    }

    /// 现在属于哪一档「学习日」：凌晨还没到当天学习日起点、但昨晚那档作息还没结束时，仍算昨天。
    /// 例：周三 05:39 还在周二 19:45–次日 06:30 的学习日里，应继续看周二那天。
    func activeStudyDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let minuteNow = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today) {
            let window = window(for: yesterday, calendar: calendar)
            let offset = minuteNow + 1440
            if window.start <= offset && offset < window.end { return yesterday }
        }
        return today
    }

    /// 吃饭时间：周末用「周末用餐」，工作日用「工作日用餐」（默认空）
    func meals(for date: Date, calendar: Calendar = .current) -> [TimeRange] {
        isWeekend(date, calendar: calendar) ? weekendMeals : weekdayMeals
    }

    /// 实际睡眠结束时刻。
    /// 撑满模式：睡到「几点后起」为止，实际睡着多长由排程器往空档里再撑（最多 10 小时）；
    /// 固定模式：严格「睡前 + 睡眠时长」，不再自动多睡。
    /// 「几点前睡」和「几点后起」填成同一时刻时，按「正常睡最少时长」处理，
    /// 不能把起床底线推到次日同一时刻（那样睡眠会变成 24 小时，整天都排不了任务）。
    var sleepEndMinute: Int {
        let minimum = max(5, sleepMinutes)
        guard sleepStretch else {
            return bedtimeMinute + min(minimum, 1440)
        }
        let wakeFloor = earliestWakeMinute < bedtimeMinute
            ? earliestWakeMinute + 1440
            : earliestWakeMinute
        let raw = max(bedtimeMinute + minimum, wakeFloor)
        return min(raw, bedtimeMinute + maxSleepFillMinutes)
    }

    var actualSleepMinutes: Int { max(0, sleepEndMinute - bedtimeMinute) }

    /// 撑满上限：最多睡 10 小时；设定本身超过 10 小时的，以设定为准
    var maxSleepFillMinutes: Int { max(600, sleepMinutes) }

    /// 睡眠时段的显示文字，例如「23:00–次日 06:00」
    var sleepWindowText: String {
        TimeRange(bedtimeMinute, sleepEndMinute).text
    }

    func schedulerSettings() -> SchedulerSettings {
        SchedulerSettings(
            autoLeisureFill: autoLeisureFill,
            studyRatio: studyRatio,
            minLeisureMinutes: minLeisureMinutes,
            maxLeisureMinutes: 120,
            leisureBeforeMinute: bedtimeMinute,
            minSleepMinutes: sleepMinutes,
            maxSleepMinutes: maxSleepFillMinutes,
            allowSleepFill: sleepStretch
        )
    }
}

/// 落盘的状态
struct StoredState: Codable {
    var settings: AppSettings = AppSettings()
    var templates: [TaskTemplate] = []
    var tasksByDay: [String: [TaskItem]] = [:]
    var plans: [String: DayPlan] = [:]
    /// 解码时有没有跳过坏记录（不写进 JSON，只用来提示/备份）
    var decodeIssues = false

    private enum CodingKeys: String, CodingKey {
        case settings, templates, tasksByDay, plans
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = (try? c.decode(AppSettings.self, forKey: .settings)) ?? AppSettings()

        // 逐条容错：一条坏记录只丢它自己，不把整类数据（所有任务/所有计划/所有预设）一起清空
        let lossyTemplates = (try? c.decode([Lossy<TaskTemplate>].self, forKey: .templates)) ?? []
        templates = lossyTemplates.compactMap(\.value)
        let lossyTasks = (try? c.decode([String: [Lossy<TaskItem>]].self, forKey: .tasksByDay)) ?? [:]
        tasksByDay = lossyTasks.mapValues { $0.compactMap(\.value) }
        let lossyPlans = (try? c.decode([String: Lossy<DayPlan>].self, forKey: .plans)) ?? [:]
        plans = lossyPlans.compactMapValues(\.value)

        let lostTemplates = lossyTemplates.count - templates.count
        let lostTasks = lossyTasks.values.reduce(0) { $0 + $1.count } - tasksByDay.values.reduce(0) { $0 + $1.count }
        let lostPlans = lossyPlans.count - plans.count
        decodeIssues = lostTemplates + lostTasks + lostPlans > 0
    }
}

/// 逐条容错解码：单条坏数据只丢自己
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// 本地存储：一个 JSON 文件，放 Application Support/TimeFlow/state.json
final class Store {
    let dir: URL
    private var state: StoredState
    private let calendar = Calendar.current

    init(dataDirectory: URL) {
        self.dir = dataDirectory
        try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let stateURL = dataDirectory.appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(StoredState.self, from: data) {
            state = decoded
            // 部分记录解码失败：先把原始文件另存一份，用户还能从里面手工救数据
            if decoded.decodeIssues {
                let stamp = Int(Date().timeIntervalSince1970)
                let backup = dataDirectory.appendingPathComponent("state.partial-\(stamp).json")
                try? data.write(to: backup)
            }
        } else {
            // 有旧文件但读不出来时，先备份再重建，别静默覆盖用户数据
            if FileManager.default.fileExists(atPath: stateURL.path) {
                let stamp = Int(Date().timeIntervalSince1970)
                let backup = dataDirectory.appendingPathComponent("state.unreadable-\(stamp).json")
                try? FileManager.default.moveItem(at: stateURL, to: backup)
            }
            state = StoredState()
            state.templates = Store.seedTemplates
            save()
        }
        // 旧版按自然日存的时间表已被新作息取代，丢弃；任务清单保留
        state.plans = state.plans.filter { $0.key.contains("#") }
    }

    var settings: AppSettings {
        get { state.settings }
        set { state.settings = newValue; save() }
    }

    var templates: [TaskTemplate] {
        get { state.templates }
        set { state.templates = newValue; save() }
    }

    func save() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: dir.appendingPathComponent("state.json"), options: .atomic)
        }
    }

    /// 重置所有数据：任务、历史时间表、预设、设置全部回到初始状态。
    /// 必须在同一个 Store 实例上做——只删目录再 new 一个 Store 的话，
    /// 旧实例内存里的 tasksByDay/plans 会被它的 setter 写回文件，看起来像「重置没生效」。
    func reset() {
        state = StoredState()
        state.templates = Store.seedTemplates
        save()
    }

    // MARK: 日期与任务

    func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func date(fromKey key: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    func tasks(for date: Date) -> [TaskItem] {
        state.tasksByDay[dayKey(date)] ?? []
    }

    func setTasks(_ tasks: [TaskItem], for date: Date) {
        state.tasksByDay[dayKey(date)] = tasks
        save()
    }

    /// 只读回已有任务；不再自动从模板生成（预设改成手点添加）
    func ensureTasks(for date: Date) -> [TaskItem] {
        state.tasksByDay[dayKey(date)] ?? []
    }

    // MARK: 计划（自然日 / 学习日各存一份）

    func planKey(_ date: Date, _ mode: DayMode) -> String {
        "\(dayKey(date))#\(mode.rawValue)"
    }

    func plan(for date: Date, mode: DayMode) -> DayPlan? {
        state.plans[planKey(date, mode)]
    }

    func setPlan(_ plan: DayPlan?, for date: Date, mode: DayMode) {
        state.plans[planKey(date, mode)] = plan
        save()
    }

    // MARK: 可安排时间

    func availability(for date: Date, mode: DayMode, calendar: Calendar? = nil,
                      fixed: [FixedBlock] = []) -> DayAvailability {
        let cal = calendar ?? self.calendar
        let own = settings.window(for: date, calendar: cal)

        var windows: [TimeRange] = []
        var meals: [TimeRange] = []
        var leisures: [TimeRange] = []

        if mode == .study {
            // 学习日：直接用当天这一档作息，可能跨到次日（end > 1440）
            windows = [own]
            if own.start < 1440 {
                meals += settings.meals(for: date, calendar: cal)
                leisures += settings.leisureBlocks
            }
            if own.end > 1440, let next = cal.date(byAdding: .day, value: 1, to: date) {
                meals += settings.meals(for: next, calendar: cal)
                    .map { TimeRange($0.start + 1440, $0.end + 1440) }
                // 凌晨那段（次日 00:00–06:30）也可能安排娱乐，比如 01:00 睡前玩一会儿
                leisures += settings.leisureBlocks
                    .map { TimeRange($0.start + 1440, $0.end + 1440) }
            }
        } else {
            // 自然日：当天 00:00–24:00 里，属于「自己这一档 + 前一天跨过来的尾巴」的部分
            if let prev = cal.date(byAdding: .day, value: -1, to: date) {
                let prevWindow = settings.window(for: prev, calendar: cal)
                if prevWindow.end > 1440 {
                    windows.append(TimeRange(0, min(prevWindow.end - 1440, 1440)))
                }
            }
            let ownEnd = min(own.end, 1440)
            if own.start < 1440, ownEnd > own.start {
                windows.append(TimeRange(own.start, ownEnd))
            }
            windows = mergeRanges(windows.sorted { $0.start < $1.start })
            meals = settings.meals(for: date, calendar: cal)
            leisures = settings.leisureBlocks
        }
        // 吃饭 / 娱乐时间只保留落在可安排窗口里的部分：周日学习日 13:00 才开始，
        // 09:00 / 11:30 的饭不该生成计划块（否则时间轴看不到、Excel 却多两行）。
        meals = meals.flatMap { meal in
            windows.compactMap { window -> TimeRange? in
                let start = max(meal.start, window.start)
                let end = min(meal.end, window.end)
                return end > start ? TimeRange(start, end) : nil
            }
        }
        leisures = leisures.flatMap { leisure in
            windows.compactMap { window -> TimeRange? in
                let start = max(leisure.start, window.start)
                let end = min(leisure.end, window.end)
                return end > start ? TimeRange(start, end) : nil
            }
        }

        // 睡眠时段从可安排时间里挖掉：学习日不再排到凌晨
        let baseLower = windows.map(\.start).min() ?? 0
        let baseUpper = windows.map(\.end).max() ?? 1440
        let sleepRanges = sleepIntervals(lower: baseLower, upper: baseUpper)

        var carved: [TimeRange] = []
        for window in windows {
            var pieces = [window]
            for sleep in sleepRanges {
                pieces = pieces.flatMap { subtractRange(sleep, from: $0) }
            }
            carved += pieces
        }
        carved = carved.filter { $0.minutes >= 1 }.sorted { $0.start < $1.start }

        // 时间轴上把睡眠 / 吃饭 / 娱乐画出来：显示范围按「可排窗口」本身算，
        // 这样窗口两端（周六 00:00–06:00、23:00–24:00）的睡眠也画得出来。
        // 学习日（19:45–次日 06:30）不裁结束：睡眠调长到 07:00 时时间轴要跟着往下延；
        // 自然日就是 00:00–24:00 那一天，跨到第二天早上那段留给第二天的自然日视图。
        var displaySleep = sleepRanges.compactMap { range -> TimeRange? in
            let start = max(range.start, baseLower)
            let end = mode == .natural ? min(range.end, baseUpper) : range.end
            return end > start ? TimeRange(start, end) : nil
        }
        var displayMeals = meals
        // 娱乐块不能压到睡觉或吃饭上（否则时间轴看起来是两层块叠着）
        var displayLeisures = leisures
            .flatMap { subtractAll(sleepRanges, from: $0) }
            .flatMap { subtractAll(meals, from: $0) }
            .filter { $0.minutes >= 5 }
        // 日历事件优先：睡觉块 / 吃饭块 / 娱乐块遇到固定日程要让开，不能相互盖住
        if !fixed.isEmpty {
            let holes = fixed.map(\.range)
            displaySleep = displaySleep
                .flatMap { subtractAll(holes, from: $0) }
                .filter { $0.minutes >= 1 }
            displayMeals = displayMeals
                .flatMap { subtractAll(holes, from: $0) }
                .filter { $0.minutes >= 1 }
            displayLeisures = displayLeisures
                .flatMap { subtractAll(holes, from: $0) }
                .filter { $0.minutes >= 5 }
        }
        return DayAvailability(windows: carved, meals: displayMeals, sleep: displaySleep,
                               leisures: displayLeisures)
    }

    /// 与这段范围相交的所有「睡眠」区段（按天重复）。
    /// 只裁开始、不裁结束：睡眠时长调长后可以越过窗口结尾，时间轴要能画全。
    func sleepIntervals(lower: Int, upper: Int) -> [TimeRange] {
        let bedtime = settings.bedtimeMinute
        let sleepEnd = settings.sleepEndMinute
        guard sleepEnd > bedtime else { return [] }
        var result: [TimeRange] = []
        var k = Int(floor(Double(lower - sleepEnd) / 1440.0)) - 1
        let kEnd = Int(ceil(Double(upper - bedtime) / 1440.0)) + 1
        while k <= kEnd {
            let start = bedtime + 1440 * k
            let end = sleepEnd + 1440 * k
            if end > lower && start < upper {
                result.append(TimeRange(max(start, lower), end))
            }
            k += 1
        }
        return result
    }

    private func subtractAll(_ holes: [TimeRange], from range: TimeRange) -> [TimeRange] {
        var pieces = [range]
        for hole in holes {
            pieces = pieces.flatMap { subtractRange(hole, from: $0) }
        }
        return pieces
    }

    private func mergeRanges(_ ranges: [TimeRange]) -> [TimeRange] {
        var out: [TimeRange] = []
        for range in ranges {
            if let last = out.last, range.start <= last.end {
                out[out.count - 1] = TimeRange(last.start, max(last.end, range.end))
            } else {
                out.append(range)
            }
        }
        return out
    }

    private func subtractRange(_ hole: TimeRange, from window: TimeRange) -> [TimeRange] {
        if hole.end <= window.start || hole.start >= window.end { return [window] }
        var result: [TimeRange] = []
        if hole.start > window.start { result.append(TimeRange(window.start, hole.start)) }
        if hole.end < window.end { result.append(TimeRange(hole.end, window.end)) }
        return result
    }

    // MARK: 默认预设

    static var seedTemplates: [TaskTemplate] {
        [
            TaskTemplate(title: "背单词", kind: .habit, estMinutes: 30, priority: 2),
            TaskTemplate(title: "数学作业", kind: .study, estMinutes: 60, priority: 2),
            TaskTemplate(title: "语文阅读", kind: .study, estMinutes: 30, priority: 1),
            TaskTemplate(title: "跑步", kind: .sport, estMinutes: 30, priority: 1),
            TaskTemplate(title: "看剧放松", kind: .leisure, estMinutes: 45, priority: 0),
            TaskTemplate(title: "整理房间", kind: .chore, estMinutes: 30, priority: 0),
        ]
    }
}
