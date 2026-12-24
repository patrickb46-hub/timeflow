import Foundation
import SwiftUI
import EventKit
import AppKit
import UniformTypeIdentifiers

struct CalendarInfo: Identifiable {
    let id: String
    let title: String
    let readonly: Bool
}

@MainActor
final class AppState: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case timeline = "时间表"
        case pomodoro = "番茄钟"
        var id: String { rawValue }
        var englishName: String {
            switch self {
            case .timeline: return "timeline"
            case .pomodoro: return "pomodoro"
            }
        }
    }

    @Published var tab: Tab = .timeline
    @Published var dayMode: DayMode = .study
    @Published var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @Published var tasks: [TaskItem] = []
    @Published var plan: DayPlan?
    @Published var fixedBlocks: [FixedBlock] = []
    @Published var calendars: [CalendarInfo] = []
    @Published var message: String? {
        didSet {
            guard let value = message else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if self.message == value { self.message = nil }
            }
        }
    }
    @Published var templates: [TaskTemplate] = []
    @Published var calendarAuthorized = false
    @Published var notificationAuthorized = false
    @Published var busy = false
    @Published var needsPlan = false
    @Published var showPlanSheet = false
    @Published var showSettings = false
    @Published var showEndDayConfirm = false
    @Published var lastAddedTaskID: UUID?
    /// 每分钟更新一次，用来驱动时间轴「现在」线和番茄钟自动选项目
    @Published var now: Date = Date()
    var suppressNotifications = false
    /// 上一次认定的「当前日期」，用来判断学习日是否已经跨过去
    private var lastActiveDate: Date?
    private var clockTimer: Timer?

    let store: Store
    let calendarBridge = CalendarBridge()

    init() {
        let base: URL
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--data-dir"), idx + 1 < args.count {
            base = URL(fileURLWithPath: args[idx + 1])
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("TimeFlow", isDirectory: true)
        }
        store = Store(dataDirectory: base)
        templates = store.templates
        // 凌晨启动时学习日还没过完：默认接着看昨晚开始的那一档
        selectedDate = activeDateForCurrentMode()
        lastActiveDate = selectedDate
        loadDay()
    }

    // MARK: 启动

    func onAppear() {
        startClock()
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--tab"), idx + 1 < args.count {
            let name = args[idx + 1]
            if let target = Tab.allCases.first(where: { $0.rawValue == name || $0.englishName == name }) {
                tab = target
            }
        }
        if let idx = args.firstIndex(of: "--mode"), idx + 1 < args.count {
            if let mode = DayMode(rawValue: args[idx + 1]) { dayMode = mode }
        }
        if let idx = args.firstIndex(of: "--date"), idx + 1 < args.count {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            if let date = f.date(from: args[idx + 1]) {
                selectedDate = Calendar.current.startOfDay(for: date)
                loadDay()
            }
        }
        if args.contains("--plan") { showPlanSheet = true }
        if args.contains("--settings") { showSettings = true }

        Task {
            await requestCalendarIfNeeded()
            await checkNotificationAuth()
            loadEvents()
            refreshNotifications()
            if args.contains("--generate") { generatePlan() }
            if args.contains("--end-day") { endDay() }
            if let idx = args.firstIndex(of: "--export"), idx + 1 < args.count {
                exportExcel(to: URL(fileURLWithPath: args[idx + 1]))
            }
            if plan == nil && !args.contains("--no-plan-sheet") && !args.contains("--generate") {
                showPlanSheet = true
            }
        }
    }

    func loadDay() {
        tasks = store.ensureTasks(for: selectedDate)
        plan = store.plan(for: selectedDate, mode: dayMode)
        needsPlan = (plan == nil)
        // 旧计划（结构版本 < 3，或没有「睡觉」块）：睡眠算法变了，提示重排一次
        if let existing = plan {
            if (existing.planVersion ?? 1) < 3 { needsPlan = true }
            if !existing.blocks.contains(where: { $0.kind == .sleep }),
               !store.availability(for: selectedDate, mode: dayMode).sleep.isEmpty {
                needsPlan = true
            }
            // 计划存下来之后任务又被加/删/改过：不能靠内存里的 needsPlan，重开 App / 换日期回来也要提示
            if planIsStale(existing) { needsPlan = true }
        }
        loadEvents()
        debugLog("loadDay date=\(store.dayKey(selectedDate)) mode=\(dayMode.rawValue) tasks=\(tasks.count) plan=\(plan == nil ? "nil" : "ok") needsPlan=\(needsPlan)")
    }

    /// 时间表和今天的任务对不上：有没排进去的未婚任务、或排进去的任务时长/标题变了
    private func planIsStale(_ existing: DayPlan) -> Bool {
        let scheduledIDs = Set(existing.blocks.compactMap(\.taskID))
        let unscheduledIDs = Set(existing.unscheduled.map(\.id))
        for task in tasks where !task.isFinished {
            if scheduledIDs.contains(task.id) || unscheduledIDs.contains(task.id) { continue }
            return true
        }
        for block in existing.blocks {
            guard let id = block.taskID,
                  let task = tasks.first(where: { $0.id == id }),
                  !task.isFinished else { continue }
            if block.range.minutes != task.estMinutes { return true }
            if block.title != task.title { return true }
        }
        return false
    }

    // MARK: 日期与模式

    func selectDate(_ date: Date) {
        selectedDate = Calendar.current.startOfDay(for: date)
        loadDay()
    }

    func shiftDate(_ days: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: days, to: selectedDate) else { return }
        selectDate(date)
    }

    func setDayMode(_ mode: DayMode) {
        guard mode != dayMode else { return }
        // 正看着当前日的话，切模式后也跟着当前日走（学习日凌晨切自然日 = 当天）
        let wasCurrent = isToday
        dayMode = mode
        if wasCurrent {
            selectedDate = activeDateForCurrentMode()
            lastActiveDate = selectedDate
        }
        loadDay()
    }

    /// 是不是「当前」那一天：学习日凌晨算昨晚开始的那一档，不算日历上的今天
    var isToday: Bool {
        Calendar.current.isDate(selectedDate, inSameDayAs: activeDateForCurrentMode())
    }

    /// 相对 selectedDate 00:00 的「现在」分钟数（学习日跨午夜时 > 1440）
    var nowOffset: Int {
        let cal = Calendar.current
        return cal.dateComponents([.minute], from: cal.startOfDay(for: selectedDate), to: now).minute ?? 0
    }

    /// 当前模式下的「今天」：学习日凌晨还属于昨天开始的那一档
    private func activeDateForCurrentMode(now: Date = Date()) -> Date {
        switch dayMode {
        case .study: return store.settings.activeStudyDate(now: now)
        case .natural: return Calendar.current.startOfDay(for: now)
        }
    }

    /// 选回当前日；offsetDays = 1 就是当前日的「明天」
    func selectActiveDate(offsetDays: Int = 0) {
        let active = activeDateForCurrentMode()
        lastActiveDate = active
        guard let target = Calendar.current.date(byAdding: .day, value: offsetDays, to: active) else { return }
        selectDate(target)
    }

    /// 每 60 秒检查一次学习日边界；只在正看着刚结束的那一天时才自动跟过去
    func refreshActiveDayIfNeeded() {
        let cal = Calendar.current
        let active = activeDateForCurrentMode()
        guard let last = lastActiveDate else { lastActiveDate = active; return }
        guard !cal.isDate(last, inSameDayAs: active) else { return }
        lastActiveDate = active
        if cal.isDate(selectedDate, inSameDayAs: last) {
            selectedDate = active
            loadDay()
            message = "学习日已跨过早上，自动切到新的当前日"
        }
    }

    func refresh() {
        refreshActiveDayIfNeeded()
        loadDay()
    }

    func startClock() {
        guard clockTimer == nil else { return }
        clockTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    /// 每分钟一次：刷新「现在」并检查学习日是否翻篇
    private func tick() {
        now = Date()
        refreshActiveDayIfNeeded()
    }

    var dateTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M 月 d 日 EEE"
        return f.string(from: selectedDate)
    }

    var modeWindowTitle: String {
        let window = store.availability(for: selectedDate, mode: dayMode).windows
        if window.isEmpty { return "无可安排时间" }
        if window.count == 1 { return window[0].text }
        return window.map(\.text).joined(separator: " / ")
    }

    // MARK: 日历

    func loadEvents() {
        guard calendarAuthorized else {
            fixedBlocks = []
            return
        }
        let events = calendarBridge.events(
            from: selectedDate, days: 2,
            calendarIDs: store.settings.selectedCalendarIDs
        )
        let cal = Calendar.current
        let base = cal.startOfDay(for: selectedDate)
        var blocks: [FixedBlock] = []
        for event in events where !event.isAllDay {
            let startDiff = cal.dateComponents([.day], from: base, to: cal.startOfDay(for: event.start)).day ?? 0
            let endDiff = cal.dateComponents([.day], from: base, to: cal.startOfDay(for: event.end)).day ?? startDiff
            guard startDiff >= 0, startDiff <= 1 else { continue }
            let start = startDiff * 1440 + minuteOfDay(event.start)
            var end = endDiff * 1440 + minuteOfDay(event.end)
            if end <= start { end = start + 30 }
            blocks.append(FixedBlock(title: event.title, kind: .fixed,
                                     range: TimeRange(start, end)))
        }
        fixedBlocks = blocks
    }

    func requestCalendarIfNeeded() async {
        calendarAuthorized = await calendarBridge.requestAccess()
        if calendarAuthorized {
            calendars = calendarBridge.calendars().map {
                CalendarInfo(id: $0.calendarIdentifier, title: $0.title,
                             readonly: !$0.allowsContentModifications)
            }
            loadEvents()
        }
    }

    func checkNotificationAuth() async {
        let status = await NotificationBridge.shared.authorizationStatus()
        notificationAuthorized = (status == .authorized || status == .provisional)
        if !notificationAuthorized {
            notificationAuthorized = await NotificationBridge.shared.requestAuthorization()
        }
    }

    // MARK: 排程

    func generatePlan() {
        let notBefore = isToday ? max(0, nowOffset) + 1 : 0
        buildPlan(notBefore: notBefore)
        showPlanSheet = false
        tab = .timeline
    }

    /// 番茄钟结束没做完时用：只排现在之后的空档
    func replanFromNow() {
        buildPlan(notBefore: max(0, nowOffset) + 1)
    }

    private func buildPlan(notBefore: Int) {
        busy = true
        defer { busy = false }
        let availability = store.availability(for: selectedDate, mode: dayMode, fixed: fixedBlocks)
        // 用显示范围（含两端睡眠）过滤，别把凌晨/清早的日历事件当范围外的丢掉
        let lower = min(availability.startBound, availability.displayStart)
        let upper = max(availability.endBound, availability.displayEnd)
        let relevantFixed = fixedBlocks.filter {
            $0.range.end > lower && $0.range.start < upper
        }
        let scheduler = Scheduler(settings: store.settings.schedulerSettings())
        // 手动调过时间的块（作息块、或右键「排到早上/晚上」钉住的任务）：重排时当障碍用，排完再原样放回去
        let manualBlocks = blocksToKeep
        var result = scheduler.makePlan(
            tasks: tasks, fixed: relevantFixed, day: availability,
            notBefore: notBefore, manualBlocks: manualBlocks
        )
        let scheduledIDs = Set(result.blocks.compactMap { $0.taskID })
        for i in tasks.indices {
            if scheduledIDs.contains(tasks[i].id) {
                tasks[i].status = .scheduled
            } else if tasks[i].status == .scheduled {
                tasks[i].status = .pending
            }
        }
        recalculate(&result)
        store.setTasks(tasks, for: selectedDate)
        store.setPlan(result, for: selectedDate, mode: dayMode)
        plan = result
        needsPlan = false
        refreshNotifications()
        let placed = result.blocks.filter { $0.taskID != nil }.count
        message = "已排好\(dayMode.displayName)：\(placed) 项，共 \(result.usedMinutes) 分钟"
    }

    private func recalculate(_ plan: inout DayPlan) {
        let counted = plan.blocks.filter {
            $0.taskID != nil || $0.kind == .leisureFill || $0.kind == .leisurePlan
        }
        plan.usedMinutes = counted.reduce(0) { $0 + $1.range.minutes }
        plan.studyMinutes = counted.filter { $0.kind.isStudyLike }.reduce(0) { $0 + $1.range.minutes }
        plan.leisureMinutes = counted.filter { $0.kind.isLeisureLike }.reduce(0) { $0 + $1.range.minutes }
    }

    // MARK: 任务编辑

    @discardableResult
    func addTask(title: String, kind: TaskKind, minutes: Int, priority: Int = 1) -> UUID? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let task = TaskItem(title: trimmed, kind: kind, estMinutes: max(5, minutes), priority: priority)
        tasks.append(task)
        lastAddedTaskID = task.id
        store.setTasks(tasks, for: selectedDate)
        invalidatePlan("加了一项，记得重新排一下")
        return task.id
    }

    @discardableResult
    func addTask(from preset: TaskTemplate) -> UUID? {
        let task = TaskItem(templateID: preset.id, title: preset.title, kind: preset.kind,
                            estMinutes: max(5, preset.estMinutes), priority: preset.priority)
        tasks.append(task)
        lastAddedTaskID = task.id
        store.setTasks(tasks, for: selectedDate)
        invalidatePlan("已加入「\(preset.title)」，记得重新排一下")
        return task.id
    }

    func removeTask(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        store.setTasks(tasks, for: selectedDate)
        if var p = plan {
            p.blocks.removeAll { $0.taskID == id }
            recalculate(&p)
            store.setPlan(p, for: selectedDate, mode: dayMode)
            plan = p
        }
        reconcileUnscheduled()
        refreshNotifications()
        invalidatePlan("删了一项，记得重新排一下")
    }

    func toggleDone(_ id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        if tasks[idx].status == .done {
            tasks[idx].status = .pending
            tasks[idx].actualMinutes = nil
        } else {
            tasks[idx].status = .done
            tasks[idx].actualMinutes = tasks[idx].estMinutes
        }
        store.setTasks(tasks, for: selectedDate)
        reconcileUnscheduled()
        // 已完成的项目不再提醒
        refreshNotifications()
    }

    /// 标完成（不切换，重复调用无副作用）
    func markDone(_ id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[idx].status != .done else { return }
        tasks[idx].status = .done
        tasks[idx].actualMinutes = tasks[idx].estMinutes
        store.setTasks(tasks, for: selectedDate)
        reconcileUnscheduled()
        refreshNotifications()
    }

    /// 标完成指定日期的任务（番茄钟跨日时用）
    func markDone(_ id: UUID, on day: Date) {
        if Calendar.current.isDate(day, inSameDayAs: selectedDate) {
            markDone(id)
            return
        }
        var list = store.tasks(for: day)
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        guard list[idx].status != .done else { return }
        list[idx].status = .done
        list[idx].actualMinutes = list[idx].estMinutes
        store.setTasks(list, for: day)
        message = "已把 \(store.dayKey(day)) 的「\(list[idx].title)」标完成"
    }

    func setMinutes(_ id: UUID, _ minutes: Int) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let value = max(5, minutes)
        guard tasks[idx].estMinutes != value else { return }
        tasks[idx].estMinutes = value
        store.setTasks(tasks, for: selectedDate)
        reconcileUnscheduled()
        invalidatePlan("时长改了，记得重新排一下")
    }

    func setPriority(_ id: UUID, _ priority: Int) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let value = min(3, max(0, priority))
        guard tasks[idx].priority != value else { return }
        tasks[idx].priority = value
        store.setTasks(tasks, for: selectedDate)
        invalidatePlan("优先级改了")
    }

    func setKind(_ id: UUID, _ kind: TaskKind) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[idx].kind != kind else { return }
        tasks[idx].kind = kind
        store.setTasks(tasks, for: selectedDate)
        if var p = plan {
            for i in p.blocks.indices where p.blocks[i].taskID == id {
                p.blocks[i].kind = Scheduler().blockKind(for: tasks[idx])
            }
            recalculate(&p)
            store.setPlan(p, for: selectedDate, mode: dayMode)
            plan = p
        }
        reconcileUnscheduled()
    }

    func renameTask(_ id: UUID, _ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].title = trimmed
        store.setTasks(tasks, for: selectedDate)
        if var p = plan {
            for i in p.blocks.indices where p.blocks[i].taskID == id {
                p.blocks[i].title = trimmed
            }
            store.setPlan(p, for: selectedDate, mode: dayMode)
            plan = p
        }
        reconcileUnscheduled()
        refreshNotifications()
    }

    /// 拖拽调整清单顺序（顺序决定稍后生成时间表的先后）
    func moveTask(from source: Int, to destination: Int) {
        guard tasks.indices.contains(source), destination >= 0, destination <= tasks.count else { return }
        var list = tasks
        let item = list.remove(at: source)
        let target = min(destination, list.count)
        list.insert(item, at: target)
        guard list.map(\.id) != tasks.map(\.id) else { return }
        tasks = list
        store.setTasks(tasks, for: selectedDate)
        invalidatePlan("顺序改了，记得重新排一下")
    }

    /// 把「已顺延」的任务取回当天
    func takeBackToToday(_ id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[idx].status == .rolledOver else { return }
        tasks[idx].status = .pending
        store.setTasks(tasks, for: selectedDate)
        invalidatePlan("已取回今天，记得重新排一下")
    }

    func hasUnfinishedToday() -> Bool {
        tasks.contains { $0.status == .pending || $0.status == .scheduled }
    }

    func invalidatePlan(_ reason: String) {
        if plan != nil {
            needsPlan = true
            debugLog("invalidatePlan: \(reason)")
            message = reason
        }
    }

    /// 有的任务已经不在计划里了（被删/被改/已完成）：同步「未排下的任务」，
    /// 避免时间表顶部计数和导出的 Excel 表尾出现幽灵行。
    private func reconcileUnscheduled() {
        guard var p = plan else { return }
        let scheduledIDs = Set(p.blocks.compactMap(\.taskID))
        let currentByID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var changed = false
        let updated: [TaskItem] = p.unscheduled.compactMap { old in
            guard var current = currentByID[old.id],
                  !current.isFinished,
                  !scheduledIDs.contains(current.id) else {
                changed = true
                return nil
            }
            current.status = old.status
            if current != old { changed = true }
            return current
        }
        if changed || updated.count != p.unscheduled.count {
            p.unscheduled = updated
            plan = p
            store.setPlan(p, for: selectedDate, mode: dayMode)
        }
    }

    /// 按「当前选中的这一天」重排系统提醒：已完成的任务不再提醒；
    /// 只动这一天的通知，不会把别的日子的提醒一起清掉。
    private func refreshNotifications() {
        guard !suppressNotifications else { return }
        let finishedIDs = Set(tasks.filter { $0.isFinished }.map(\.id))
        var snapshot = plan
        if var copy = snapshot {
            copy.blocks = copy.blocks.filter { block in
                guard let id = block.taskID else { return true }
                return !finishedIDs.contains(id)
            }
            snapshot = copy
        }
        NotificationBridge.shared.reschedule(plan: snapshot, for: selectedDate, settings: store.settings)
    }

    func debugLog(_ text: String) {
        guard CommandLine.arguments.contains("--debug-log") else { return }
        FileHandle.standardError.write(Data(("[TimeFlow] " + text + "\n").utf8))
    }

    // MARK: 时间表拖拽/右键

    /// 手动调过时间的块（睡觉/吃饭/娱乐，或右键钉住的任务）：重排时保留，排任务时当障碍
    private var manualBlocks: [PlanBlock] {
        (plan?.blocks ?? []).filter { $0.manual }
    }

    /// 重排时要保留的手动块：任务块还得确认任务在、没完成、时长没被改过，
    /// 否则松开它交回排程器（不然会留下一个和任务对不上的旧块）
    private var blocksToKeep: [PlanBlock] {
        manualBlocks.filter { block in
            guard let id = block.taskID else { return true }
            guard let task = tasks.first(where: { $0.id == id }) else { return false }
            return !task.isFinished && task.estMinutes == block.range.minutes
        }
    }

    /// 这个块能不能在时间表上拖：任务块、以及睡觉/吃饭/娱乐块；系统日历的固定日程不行
    func isAdjustable(_ block: PlanBlock) -> Bool {
        if block.taskID != nil { return true }
        switch block.kind {
        case .sleep, .meal, .leisurePlan, .leisureFill: return true
        default: return false
        }
    }

    /// 拉拉链式缩短时的下限：睡觉最少 30 分钟，其它最少 5 分钟
    private func minMinutes(for block: PlanBlock) -> Int {
        block.kind == .sleep ? 30 : 5
    }

    /// 可安排空档：手动块当障碍。拖拽/改时长时要把「自己这块」排除掉，
    /// 否则它会把自己所在的位置也挖空，一拖就报「不在可安排时段里」。
    private func availabilityFreeRanges(excluding blockID: UUID? = nil) -> (DayAvailability, [TimeRange]) {
        let availability = store.availability(for: selectedDate, mode: dayMode, fixed: fixedBlocks)
        let scheduler = Scheduler()
        let relevantFixed = fixedBlocks.filter {
            $0.range.end > availability.startBound && $0.range.start < availability.endBound
        }
        let holes = manualBlocks.filter { $0.id != blockID }.map(\.range)
        let free = scheduler.freeIntervals(day: availability, fixed: relevantFixed,
                                           extraHoles: holes)
        return (availability, free)
    }

    /// 拖动整块：按时长平移，保持时长不变
    func moveBlock(_ blockID: UUID, deltaMinutes: Int) {
        guard var p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let block = p.blocks[idx]
        guard isAdjustable(block) else {
            message = "系统日历里的日程不能移动，要改请到日历里改"
            return
        }
        let length = block.range.minutes
        var newStart = max(0, ((block.range.start + deltaMinutes) / 5) * 5)

        if block.taskID != nil {
            let (_, free) = availabilityFreeRanges(excluding: blockID)
            let maxStart = free.map(\.end).max() ?? newStart
            newStart = min(newStart, maxStart - length)
            let newRange = TimeRange(newStart, newStart + length)
            guard free.contains(where: { $0.start <= newRange.start && $0.end >= newRange.end }) else {
                message = "这个位置不在可安排时段里"
                return
            }
            guard !p.blocks.contains(where: { $0.id != blockID && $0.range.overlaps(newRange) }) else {
                message = "和别的安排重叠了，换个位置"
                return
            }
            p.blocks[idx].range = newRange
            p.blocks.sort { $0.range.start < $1.range.start }
            recalculate(&p)
            plan = p
            store.setPlan(p, for: selectedDate, mode: dayMode)
            refreshNotifications()
            message = "已挪到 \(blockStartLabel(newStart))"
            return
        }

        // 睡觉 / 吃饭 / 娱乐：不要求落在「排任务用的空档」里（睡觉本来就在空档外），
        // 只要求还在一天之内、不压到别的块。允许比作息窗口多伸出去一点，
        // 比如把睡觉拖到 07:00，时间轴会跟着延长。
        let floorStart = 0
        let ceilEnd = 1440 + 720
        let newRange = TimeRange(newStart, newStart + length)
        guard newRange.start >= floorStart, newRange.end <= ceilEnd else {
            message = "拖出这一天的时间轴范围了"
            return
        }
        guard !p.blocks.contains(where: { $0.id != blockID && $0.range.overlaps(newRange) }) else {
            message = "和别的安排重叠了，换个位置"
            return
        }
        p.blocks[idx].range = newRange
        p.blocks[idx].manual = true
        p.blocks.sort { $0.range.start < $1.range.start }
        recalculate(&p)
        plan = p
        store.setPlan(p, for: selectedDate, mode: dayMode)
        refreshNotifications()
        message = "「\(block.title)」已挪到 \(newRange.text)"
    }

    /// 拖动块的下边缘：改变时长
    func resizeBlock(_ blockID: UUID, deltaMinutes: Int) {
        guard var p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let block = p.blocks[idx]
        guard isAdjustable(block) else {
            message = "系统日历里的日程不能调整时长"
            return
        }
        let floor = minMinutes(for: block)
        var newEnd = max(block.range.start + floor, ((block.range.end + deltaMinutes + 2) / 5) * 5)
        if block.taskID != nil {
            let (_, free) = availabilityFreeRanges(excluding: blockID)
            // 不允许超出所在的可安排段
            guard let segment = free.first(where: { $0.start <= block.range.start && $0.end >= block.range.end }) else {
                return
            }
            newEnd = min(newEnd, segment.end)
        } else {
            newEnd = min(newEnd, 1440 + 720)
        }
        // 不允许压到下一块
        let nextStart = p.blocks
            .filter { $0.id != blockID && $0.range.start >= block.range.end }
            .map(\.range.start)
            .min() ?? newEnd
        newEnd = min(newEnd, nextStart)
        guard newEnd >= block.range.start + floor else {
            message = block.kind == .sleep ? "睡觉最少留 30 分钟" : "再短就放不下了"
            return
        }
        p.blocks[idx].range = TimeRange(block.range.start, newEnd)
        if block.taskID == nil { p.blocks[idx].manual = true }
        recalculate(&p)
        plan = p
        store.setPlan(p, for: selectedDate, mode: dayMode)
        if let taskID = block.taskID, let taskIdx = tasks.firstIndex(where: { $0.id == taskID }) {
            tasks[taskIdx].estMinutes = max(5, p.blocks[idx].range.minutes)
            store.setTasks(tasks, for: selectedDate)
        }
        refreshNotifications()
        message = "「\(block.title)」时长改为 \(p.blocks[idx].range.minutes) 分钟"
    }

    /// 编辑块时长（右键菜单用）
    func setBlockMinutes(_ blockID: UUID, minutes: Int) {
        guard let p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let delta = max(5, minutes) - p.blocks[idx].range.minutes
        resizeBlock(blockID, deltaMinutes: delta)
    }

    /// 恢复自动：把这个块上面的「手动」去掉，按设置重新排一遍
    func resetBlockToAuto(_ blockID: UUID) {
        guard var p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        guard p.blocks[idx].manual else { return }
        let wasTask = p.blocks[idx].taskID != nil
        p.blocks.remove(at: idx)
        recalculate(&p)
        plan = p
        store.setPlan(p, for: selectedDate, mode: dayMode)
        buildPlan(notBefore: 0)
        message = wasTask
            ? "已恢复自动安排，这项回到清单顺序里重排"
            : "已恢复自动作息，任务也重新排了一遍"
    }

    // MARK: 排到早上 / 晚上

    enum ScheduleTarget {
        case morning
        case evening

        var displayName: String {
            switch self {
            case .morning: return "早上"
            case .evening: return "晚上"
            }
        }
    }

    /// 右键「排到早上 / 排到晚上」：把任务钉到这一天最早 / 最晚的空档，
    /// 其余任务重新排一遍，把它原来占的位置补上。
    /// 钉住的任务会标「手动」，以后「重新排」也留在这个位置，右键可「恢复自动安排」。
    func scheduleTask(_ blockID: UUID, to target: ScheduleTarget) {
        guard let p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }),
              let taskID = p.blocks[idx].taskID,
              let task = tasks.first(where: { $0.id == taskID }) else { return }
        guard !task.isFinished else {
            message = "「\(task.title)」已经完成，先取消完成再改时段"
            return
        }
        let duration = max(5, task.estMinutes)
        let notBefore = isToday ? max(0, nowOffset) + 1 : 0
        let (_, rawFree) = availabilityFreeRanges(excluding: blockID)
        var free = rawFree
        if notBefore > 0 {
            // 今天只从「现在」往后排，已经过去的时段不再放任务
            free = free.compactMap { range in
                let start = max(range.start, notBefore)
                return start < range.end ? TimeRange(start, range.end) : nil
            }
        }
        let slots = free.filter { $0.minutes >= duration }
        var targetRange: TimeRange?
        if target == .morning {
            for slot in slots {
                if let range = morningRange(in: slot, duration: duration) {
                    targetRange = range
                    break
                }
            }
        } else {
            for slot in slots.reversed() {
                if let range = eveningRange(in: slot, duration: duration) {
                    targetRange = range
                    break
                }
            }
        }
        guard let targetRange else {
            let windowText = store.settings.window(for: selectedDate).text
            message = target == .morning
                ? "作息是 \(windowText)，早上没有能放下 \(duration) 分钟的空档"
                : "作息是 \(windowText)，晚上没有能放下 \(duration) 分钟的空档"
            return
        }
        // 先把它钉在新位置，再整份重排：其它任务会重新填满所有空档（包括它刚腾出来的）
        var pinned = p
        pinned.blocks[idx].range = targetRange
        pinned.blocks[idx].manual = true
        pinned.blocks[idx].reason = "你把它排到了\(target.displayName)，其它任务绕开这里"
        recalculate(&pinned)
        plan = pinned
        store.setPlan(pinned, for: selectedDate, mode: dayMode)
        buildPlan(notBefore: notBefore)
        message = "「\(task.title)」已排到\(target.displayName) \(targetRange.text)，其它任务已补上空出来的位置"
    }

    /// 「早上」的落点：空档里 05:00–12:00 之间最早的起点，放得下才要
    private func morningRange(in slot: TimeRange, duration: Int) -> TimeRange? {
        let bandStart = 5 * 60
        let bandEnd = 12 * 60
        let clockStart = slot.start % 1440
        let start: Int
        if clockStart >= bandStart && clockStart < bandEnd {
            start = slot.start
        } else {
            start = slot.start + (bandStart - clockStart + 1440) % 1440
        }
        guard start + duration <= slot.end else { return nil }
        return TimeRange(start, start + duration)
    }

    /// 「晚上」的落点：空档尾部，且任务要在 17:00 之后才开始
    private func eveningRange(in slot: TimeRange, duration: Int) -> TimeRange? {
        guard slot.minutes >= duration else { return nil }
        let start = slot.end - duration
        guard start % 1440 >= 17 * 60 else { return nil }
        return TimeRange(start, start + duration)
    }

    func removeBlockTask(_ blockID: UUID) {
        guard let p = plan, let idx = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        if let taskID = p.blocks[idx].taskID {
            removeTask(taskID)
        }
    }

    private func blockStartLabel(_ minute: Int) -> String {
        minute >= 1440 ? "次日 " + clockText(minute) : clockText(minute)
    }

    // MARK: 番茄钟配合

    func task(for id: UUID?) -> TaskItem? {
        guard let id else { return nil }
        return tasks.first { $0.id == id }
    }

    /// 指定日期的任务（番茄钟跨日时用）
    func task(for id: UUID?, on day: Date) -> TaskItem? {
        if Calendar.current.isDate(day, inSameDayAs: selectedDate) { return task(for: id) }
        guard let id else { return nil }
        return store.tasks(for: day).first { $0.id == id }
    }

    func tasks(on day: Date) -> [TaskItem] {
        Calendar.current.isDate(day, inSameDayAs: selectedDate) ? tasks : store.tasks(for: day)
    }

    /// 当前正在做的项目；没有就选下一个要做的；再没有就取清单里第一项。
    /// 已完成的项目不再被选中（否则番茄钟会给刚做完的事重新计时）。
    func pomodoroSuggestion() -> (taskID: UUID?, minutes: Int) {
        let nowMinute: Int? = isToday ? max(0, nowOffset) : nil
        if let plan {
            let active = plan.blocks.compactMap { block -> (PlanBlock, TaskItem)? in
                guard block.taskID != nil,
                      let task = task(for: block.taskID),
                      !task.isFinished else { return nil }
                return (block, task)
            }
            if let nowMinute = nowMinute {
                if let pair = active.first(where: { $0.0.range.contains(nowMinute) }) {
                    return (pair.1.id, pair.1.estMinutes)
                }
                if let pair = active.first(where: { $0.0.range.start > nowMinute }) {
                    return (pair.1.id, pair.1.estMinutes)
                }
            } else if let pair = active.first {
                return (pair.1.id, pair.1.estMinutes)
            }
        }
        if let task = tasks.first(where: { $0.status == .pending || $0.status == .scheduled }) {
            return (task.id, task.estMinutes)
        }
        return (nil, 25)
    }

    /// 番茄钟没做完：把剩余时长写回任务，并从「现在」重排。
    /// day 是开始专注那一天；专注期间切了日期也要重排对的那一天，不能改到你正在浏览的别的日期。
    func handlePomodoroUnfinished(taskID: UUID?, extraMinutes: Int, day: Date) {
        if !Calendar.current.isDate(day, inSameDayAs: selectedDate) {
            selectDate(day)
        }
        if let id = taskID, let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].estMinutes = max(5, extraMinutes)
            store.setTasks(tasks, for: selectedDate)
        }
        buildPlan(notBefore: isToday ? max(0, nowOffset) + 1 : 0)
    }

    // MARK: 结束今日

    func endDay() {
        let cal = Calendar.current
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: selectedDate)) else { return }
        let unfinished = tasks.filter { $0.status == .pending || $0.status == .scheduled }
        var tomorrowTasks = store.ensureTasks(for: tomorrow)
        var moved = 0
        for var task in unfinished {
            if let idx = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[idx].status = .rolledOver
            }
            if !tomorrowTasks.contains(where: { $0.title == task.title && $0.kind == task.kind }) {
                task.id = UUID()
                task.status = .pending
                task.actualMinutes = nil
                tomorrowTasks.append(task)
                moved += 1
            }
        }
        store.setTasks(tasks, for: selectedDate)
        store.setTasks(tomorrowTasks, for: tomorrow)
        // 今天的时间表重排一次，把顺延的块拿掉
        buildPlan(notBefore: 0)

        selectedDate = tomorrow
        loadDay()
        generatePlan()
        message = moved > 0 ? "今日已结束：\(moved) 项留到明天" : "今日已结束，没有未完成的事"
        tab = .timeline
        showPlanSheet = false
    }

    // MARK: 设置与预设

    func updateSettings(_ newValue: AppSettings) {
        debugLog("updateSettings")
        let old = store.settings
        store.settings = newValue
        // 设置里的默认作息改了，今天手动拖过的同类块就按新设置来，避免两边打架
        if var p = plan {
            var dropped = 0
            let sleepChanged = old.bedtimeMinute != newValue.bedtimeMinute
                || old.sleepMinutes != newValue.sleepMinutes
                || old.earliestWakeMinute != newValue.earliestWakeMinute
                || old.sleepStretch != newValue.sleepStretch
            let mealChanged = old.weekendMeals != newValue.weekendMeals
                || old.weekdayMeals != newValue.weekdayMeals
            let leisureChanged = old.leisureBlocks != newValue.leisureBlocks
                || old.autoLeisureFill != newValue.autoLeisureFill
            for i in p.blocks.indices where p.blocks[i].manual && p.blocks[i].taskID == nil {
                let block = p.blocks[i]
                let affected = (sleepChanged && block.kind == .sleep)
                    || (mealChanged && block.kind == .meal)
                    || (leisureChanged && (block.kind == .leisurePlan || block.kind == .leisureFill))
                if affected {
                    p.blocks[i].manual = false
                    dropped += 1
                }
            }
            if dropped > 0 {
                plan = p
                store.setPlan(p, for: selectedDate, mode: dayMode)
            }
        }
        loadEvents()
        if plan != nil { needsPlan = true }
        message = "设置已保存"
        refreshNotifications()
    }

    func addTemplate(_ template: TaskTemplate) {
        store.templates.append(template)
        templates = store.templates
    }

    func updateTemplate(_ template: TaskTemplate) {
        if let idx = store.templates.firstIndex(where: { $0.id == template.id }) {
            store.templates[idx] = template
        }
        templates = store.templates
    }

    func deleteTemplate(_ id: UUID) {
        store.templates.removeAll { $0.id == id }
        templates = store.templates
    }

    func resetData() {
        // 必须在同一个 Store 实例上重置：旧实例内存里还留着 tasksByDay/plans，
        // 只换一个新 Store 的话它的 setter 会把旧数据整份写回文件。
        store.reset()
        templates = store.templates
        selectedDate = activeDateForCurrentMode()
        lastActiveDate = selectedDate
        now = Date()
        loadDay()
        refreshNotifications()
        message = "数据已重置"
    }

    func openDataFolder() {
        NSWorkspace.shared.open(store.dir)
    }

    // MARK: 导出 Excel

    func exportExcel(to url: URL? = nil) {
        guard let plan else {
            message = "先排好时间表再导出"
            return
        }
        let data = XLSXWriter.build(sheetName: "时间表", rows: excelRows(plan))
        let target: URL
        if let url {
            target = url
        } else {
            let panel = NSSavePanel()
            panel.title = "导出为 Excel"
            panel.nameFieldStringValue = "时间表-\(store.dayKey(selectedDate))-\(dayMode.displayName).xlsx"
            if let type = UTType(filenameExtension: "xlsx") {
                panel.allowedContentTypes = [type]
            }
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            target = chosen
        }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: target)
            message = "已导出 Excel：\(target.lastPathComponent)"
            if url == nil {
                NSWorkspace.shared.activateFileViewerSelecting([target])
            }
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func excelRows(_ plan: DayPlan) -> [[XLSXCell]] {
        var rows: [[XLSXCell]] = []
        rows.append([
            .text("开始"), .text("结束"), .text("时长(分钟)"), .text("类别"),
            .text("任务"), .text("状态"), .text("说明"),
        ])
        for block in plan.blocks.sorted(by: { $0.range.start < $1.range.start }) {
            let task = task(for: block.taskID)
            let statusText: String
            switch task?.status {
            case .done: statusText = "已完成"
            case .scheduled, .pending: statusText = "未完成"
            case .skipped: statusText = "跳过"
            case .rolledOver: statusText = "已顺延"
            case .none:
                switch block.kind {
                case .fixed: statusText = "固定日程"
                case .meal: statusText = "吃饭"
                case .sleep: statusText = "睡眠"
                case .leisureFill: statusText = "自动娱乐"
                case .leisurePlan: statusText = "娱乐"
                default: statusText = "—"
                }
            }
            rows.append([
                .text(blockStartLabel(block.range.start)),
                .text(clockEndLabel(block.range.end)),
                .number(Double(block.range.minutes)),
                .text(block.kind.displayName),
                .text(block.title),
                .text(statusText),
                .text(block.reason),
            ])
        }
        if !plan.unscheduled.isEmpty {
            rows.append([])
            rows.append([.text("未排下的任务")])
            for task in plan.unscheduled {
                rows.append([
                    .blank, .blank, .number(Double(task.estMinutes)),
                    .text(task.kind.displayName), .text(task.title), .text("未排"), .text("今日空档不够"),
                ])
            }
        }
        return rows
    }
}
