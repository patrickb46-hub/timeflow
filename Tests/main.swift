import Foundation

// 纯断言式测试：swiftc 直接编译运行，不依赖 XCTest / SPM
// 用法：engine-tests <可写的数据目录>

var failures = 0
var passes = 0

func check(_ cond: Bool, _ name: String) {
    if cond {
        passes += 1
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}

func checkEq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
    if a == b {
        passes += 1
    } else {
        failures += 1
        print("FAIL  \(name)（实际 \(a)，期望 \(b)）")
    }
}

// MARK: - 测试数据

func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Date {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = dayOfMonth
    comps.hour = 12
    return Calendar.current.date(from: comps)!
}

func dayTime(_ year: Int, _ month: Int, _ dayOfMonth: Int, _ hour: Int, _ minute: Int) -> Date {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = dayOfMonth
    comps.hour = hour
    comps.minute = minute
    return Calendar.current.date(from: comps)!
}

func task(_ title: String, _ kind: TaskKind, _ minutes: Int, priority: Int = 1) -> TaskItem {
    TaskItem(title: title, kind: kind, estMinutes: minutes, priority: priority)
}

func noOverlap(_ plan: DayPlan) -> Bool {
    let sorted = plan.blocks.sorted { $0.range.start < $1.range.start }
    for i in 1..<max(sorted.count, 1) where sorted[i].range.start < sorted[i - 1].range.end {
        return false
    }
    return true
}

let args = CommandLine.arguments
let dataPath = args.count > 1 ? args[1] : NSTemporaryDirectory() + "timeflow-tests"
let dataURL = URL(fileURLWithPath: dataPath)
try? FileManager.default.removeItem(at: dataURL)

let store = Store(dataDirectory: dataURL)
let scheduler = Scheduler()

// MARK: - 1. 默认作息（用户指定）

let settings = AppSettings()
checkEq(settings.weekdayWindow, TimeRange(1185, 1830), "默认工作日 19:45–次日 06:30")
checkEq(settings.saturdayWindow, TimeRange(0, 1440), "默认周六全天")
checkEq(settings.sundayWindow, TimeRange(780, 1830), "默认周日 13:00–次日 06:30")
checkEq(settings.weekendMeals.count, 3, "默认周末三餐")
checkEq(settings.weekendMeals[0], TimeRange(540, 600), "周末早饭 09:00–10:00")
checkEq(settings.weekendMeals[1], TimeRange(690, 765), "周末午饭 11:30–12:45")
checkEq(settings.weekendMeals[2], TimeRange(1110, 1170), "周末晚饭 18:30–19:30")
checkEq(settings.bedtimeMinute, 1380, "默认 23:00 前睡")
checkEq(settings.sleepMinutes, 420, "默认睡眠 7 小时")
checkEq(settings.earliestWakeMinute, 360, "默认 06:00 后起")
checkEq(settings.sleepEndMinute, 1800, "默认实际睡到 06:00")
checkEq(settings.actualSleepMinutes, 420, "默认实际睡眠 7 小时")

// MARK: - 1b. 现在属于哪一档学习日（凌晨算前一晚）

func studyDayOf(_ date: Date) -> Date { Calendar.current.startOfDay(for: date) }
let morning = settings.activeStudyDate(now: dayTime(2026, 11, 25, 5, 39))   // 周三凌晨
checkEq(studyDayOf(morning), studyDayOf(day(2026, 11, 24)),
        "周三 05:39 还属于周二 19:45–次日 06:30 的学习日")
checkEq(studyDayOf(settings.activeStudyDate(now: dayTime(2026, 11, 25, 19, 45))),
        studyDayOf(day(2026, 11, 25)), "周三 19:45 算周三自己的学习日")
checkEq(studyDayOf(settings.activeStudyDate(now: dayTime(2026, 11, 25, 6, 30))),
        studyDayOf(day(2026, 11, 25)), "周三 06:30 学习日结束，算周三")
checkEq(studyDayOf(settings.activeStudyDate(now: dayTime(2026, 11, 30, 5, 0))),
        studyDayOf(day(2026, 11, 29)), "周一 05:00 仍属于周日 13:00–次日 06:30 的学习日")
checkEq(studyDayOf(settings.activeStudyDate(now: dayTime(2026, 11, 29, 5, 0))),
        studyDayOf(day(2026, 11, 29)), "周日 05:00 周六全天已结束，算周日当天")

// MARK: - 2. 自然日 / 学习日窗口

let monday = day(2026, 11, 23)
let saturday = day(2026, 11, 28)
let sunday = day(2026, 11, 29)

let mondayNatural = store.availability(for: monday, mode: .natural)
checkEq(mondayNatural.windows, [TimeRange(360, 390), TimeRange(1185, 1380)],
        "周一自然日：06:00–06:30 + 19:45–23:00（挖掉睡眠）")
checkEq(mondayNatural.meals.count, 0, "工作日不扣吃饭时间")

let mondayStudy = store.availability(for: monday, mode: .study)
checkEq(mondayStudy.windows, [TimeRange(1185, 1380), TimeRange(1800, 1830)],
        "周一学习日：19:45–23:00 + 次日 06:00–06:30")
checkEq(mondayStudy.meals.count, 0, "周一学习日没有吃饭块")
checkEq(mondayStudy.sleep, [TimeRange(1380, 1800)], "周一学习日睡眠块 23:00–06:00")
checkEq(mondayStudy.displayStart, 1185, "周一学习日时间轴从 19:45 开始")
checkEq(mondayStudy.displayEnd, 1830, "周一学习日时间轴到次日 06:30 结束")

let saturdayStudy = store.availability(for: saturday, mode: .study)
checkEq(saturdayStudy.windows, [TimeRange(360, 1380)], "周六学习日：06:00–23:00（挖掉睡眠）")
checkEq(saturdayStudy.meals.count, 3, "周六扣三餐")
checkEq(saturdayStudy.sleep, [TimeRange(0, 360), TimeRange(1380, 1800)],
        "周六：窗口两端的睡眠也画出来（00:00–06:00、23:00–次日 06:00）")
checkEq(saturdayStudy.displayStart, 0, "周六时间轴从 00:00 开始")
checkEq(saturdayStudy.displayEnd, 1800, "周六学习日时间轴跟着睡眠延到次日 06:00")

let sundayStudy = store.availability(for: sunday, mode: .study)
checkEq(sundayStudy.windows, [TimeRange(780, 1380), TimeRange(1800, 1830)],
        "周日学习日：13:00–23:00 + 次日 06:00–06:30")
checkEq(sundayStudy.meals, [TimeRange(1110, 1170)], "周日学习日只保留窗口内的晚饭（09:00/11:30 在窗口外）")

let sundayNatural = store.availability(for: sunday, mode: .natural)
checkEq(sundayNatural.windows, [TimeRange(780, 1380)], "周日自然日：13:00–23:00")

// MARK: - 3. 时间窗计算

let satFree = scheduler.freeIntervals(day: saturdayStudy, fixed: [])
let satFreeMinutes = satFree.reduce(0) { $0 + $1.minutes }
checkEq(satFreeMinutes, 1020 - 195, "周六可安排 1020 分钟，扣三餐（60+75+60）= 825 分钟")
check(!satFree.contains { free in satFree.contains { $0 != free && $0.overlaps(free) } }, "空档之间不重叠")

let subtracted = scheduler.subtract([TimeRange(720, 750)], from: TimeRange(450, 1350))
checkEq(subtracted, [TimeRange(450, 720), TimeRange(750, 1350)], "时间窗相减：中午吃饭挖掉一段")

// MARK: - 4. 按清单顺序排程

let tasksA = [
    task("数学作业", .study, 60),
    task("看剧", .leisure, 45),
    task("跑步", .sport, 30),
]
let planA = scheduler.makePlan(tasks: tasksA, fixed: [], day: mondayStudy)
check(noOverlap(planA), "顺序排程：时间块不重叠")
checkEq(planA.blocks.first { $0.taskID == tasksA[0].id }?.range, TimeRange(1185, 1245), "第一项从 19:45 开始")
checkEq(planA.blocks.first { $0.taskID == tasksA[1].id }?.range, TimeRange(1245, 1290), "第二项紧接第一项")
checkEq(planA.blocks.first { $0.taskID == tasksA[2].id }?.range, TimeRange(1290, 1320), "第三项紧接第二项")
checkEq(planA.usedMinutes, 135, "已排 135 分钟")
checkEq(planA.unscheduled.count, 0, "全部排下")

// MARK: - 5. 周六跨三餐自动跳开

let satTasks = [
    task("数学", .study, 120),
    task("语文", .study, 90),
    task("英语", .study, 90),
]
let planSat = scheduler.makePlan(tasks: satTasks, fixed: [], day: saturdayStudy)
check(noOverlap(planSat), "周六：块之间不重叠")
let mealRanges = saturdayStudy.meals
let overlapsMeal = planSat.blocks.contains { block in
    block.taskID != nil && mealRanges.contains { $0.overlaps(block.range) }
}
check(!overlapsMeal, "周六：任务不压吃饭时间")
checkEq(planSat.blocks.first { $0.taskID == satTasks[0].id }?.range, TimeRange(360, 480), "周六：第一项从 06:00 开始")

// MARK: - 6. 固定日程不可覆盖

let fixedEvent = FixedBlock(title: "物理课", kind: .fixed, range: TimeRange(1170, 1230))
let planFixed = scheduler.makePlan(tasks: [task("写作业", .study, 120)], fixed: [fixedEvent], day: mondayStudy)
check(planFixed.blocks.contains { $0.title == "物理课" }, "固定日程出现在时间表里")
let overlapsFixed = planFixed.blocks.contains { block in
    block.taskID != nil && block.range.overlaps(TimeRange(1170, 1230))
}
check(!overlapsFixed, "任务不压固定日程")
checkEq(planFixed.blocks.first { $0.taskID != nil }?.range, TimeRange(1230, 1350), "任务从固定日程结束后开始")

// MARK: - 7. 只排某个时刻之后

let planLate = scheduler.makePlan(tasks: [task("刷题", .study, 60)], fixed: [],
                                  day: mondayStudy, notBefore: 1300)
check(planLate.blocks.filter { $0.taskID != nil }.allSatisfy { $0.range.start >= 1300 },
      "从 21:40 之后重排：块都在该时刻之后")
check(planLate.blocks.contains { $0.taskID != nil }, "从某个时刻之后重排：任务仍排进去了")

// MARK: - 8. 排不下进未排列表

let many = (0..<20).map { task("任务\($0)", .study, 60) }
let planMany = scheduler.makePlan(tasks: many, fixed: [], day: mondayStudy)
check(!planMany.unscheduled.isEmpty, "排不下：进入未排列表")
check(planMany.usedMinutes <= mondayStudy.totalMinutes, "排不下：不会超过可安排总时长")
check(noOverlap(planMany), "排不下：已完成部分不重叠")

// MARK: - 9. 完成/顺延的任务不参与排程

var doneTask = task("已做完", .study, 60)
doneTask.status = .done
var rolledTask = task("已顺延", .study, 60)
rolledTask.status = .rolledOver
let planSkip = scheduler.makePlan(tasks: [doneTask, rolledTask, task("待做", .study, 30)],
                                  fixed: [], day: mondayStudy)
checkEq(planSkip.blocks.filter { $0.taskID != nil }.count, 1, "完成/顺延的任务不参与排程")

// MARK: - 10. 显示格式

checkEq(clockText(1830), "06:30", "1830 分钟显示成 06:30")
checkEq(clockEndLabel(1440), "24:00", "1440 显示成 24:00")
checkEq(TimeRange(1185, 1830).text, "19:45–次日 06:30", "跨午夜区间显示正确")
checkEq(TimeRange(0, 1440).text, "00:00–24:00", "全天显示 00:00–24:00")
checkEq(TimeRange(1800, 1830).text, "次日 06:00–06:30", "次日凌晨区间显示正确")
checkEq(TimeRange(1380, 1800).text, "23:00–次日 06:00", "睡眠区间显示正确")

// MARK: - 11. 存储与会话隔离

store.settings = settings
store.setTasks(tasksA, for: monday)
store.setPlan(planA, for: monday, mode: .study)
let reopened = Store(dataDirectory: dataURL)
checkEq(reopened.tasks(for: monday).count, 3, "重开存储后任务还在")
checkEq(reopened.plan(for: monday, mode: .study)?.blocks.count, planA.blocks.count,
        "学习日计划按模式分别存储")
check(reopened.plan(for: monday, mode: .natural) == nil, "自然日与学习日互不覆盖")
checkEq(reopened.templates.count, 6, "首次启动写入 6 个默认预设")

// MARK: - 12. 面板文字

let emptyPlan = scheduler.makePlan(tasks: [], fixed: [], day: mondayStudy)
check(emptyPlan.blocks.filter { $0.taskID != nil }.isEmpty, "没有任务时时间表里没有任务块")
check(emptyPlan.notes.contains { $0.contains("可安排") }, "没有任务时也给出可安排分钟数")

// MARK: - 13. 睡眠：不排到凌晨、早上也能排

let planSleep = scheduler.makePlan(tasks: [task("夜里不干", .study, 60)], fixed: [], day: mondayStudy)
check(planSleep.blocks.contains { $0.kind == .sleep }, "时间表里画出了睡觉块")
check(!planSleep.blocks.contains { $0.taskID != nil && $0.range.overlaps(TimeRange(1380, 1800)) },
      "任务不会排到 23:00–06:00 的睡眠时间")

// 晚上排不下的任务进早上 06:00–06:30
let morningTasks = [
    task("A", .study, 60), task("B", .study, 60), task("C", .study, 60), task("D", .study, 30),
]
let planMorning = scheduler.makePlan(tasks: morningTasks, fixed: [], day: mondayStudy)
let morningBlock = planMorning.blocks.first { $0.taskID == morningTasks[3].id }
checkEq(morningBlock?.range, TimeRange(1800, 1830), "晚上排不下时，小任务排进早上 06:00–06:30")
check(!planMorning.blocks.contains { $0.taskID != nil && $0.range.overlaps(TimeRange(1380, 1800)) },
      "早上补排也不会占用睡眠时间")

// 「几点后起」把起床时间往后顶
var lateWake = settings
lateWake.sleepMinutes = 300           // 只睡 5 小时也不早起
lateWake.earliestWakeMinute = 360     // 但 06:00 前不起
checkEq(lateWake.sleepEndMinute, 1800, "睡 5 小时但不愿 06:00 前起：最少睡到 06:00")
checkEq(lateWake.actualSleepMinutes, 420, "最少睡眠按 06:00 起算 = 7 小时")

// MARK: - 13b. 睡眠：最少时长 + 撑满

let fillSleepPlan = scheduler.makePlan(tasks: [task("背单词", .study, 60)], fixed: [], day: mondayStudy)
let filledSleep = fillSleepPlan.blocks.first { $0.kind == .sleep }
checkEq(filledSleep?.range, TimeRange(1245, 1830), "睡眠撑满：20:45 做完就睡，睡到次日 06:30")
checkEq(fillSleepPlan.blocks.first { $0.taskID != nil }?.range, TimeRange(1185, 1245),
        "睡眠撑满不会挤掉已有任务")
checkEq(fillSleepPlan.planVersion, 3, "新计划带结构版本 3，旧计划会提示重排")

// 上限 10 小时：没有任务也不会一直睡
let cappedSleepPlan = scheduler.makePlan(tasks: [], fixed: [], day: mondayStudy)
let cappedSleep = cappedSleepPlan.blocks.first { $0.kind == .sleep }
checkEq(cappedSleep?.range.minutes, 600, "没任务时睡眠撑到 10 小时上限")
checkEq(cappedSleep?.range, TimeRange(1200, 1800), "没任务时 20:00–06:00，正好 10 小时")

// 从现在重排：不往已经过去的时间撑
let fromNowPlan = scheduler.makePlan(tasks: [], fixed: [], day: mondayStudy, notBefore: 1260)
checkEq(fromNowPlan.blocks.first { $0.kind == .sleep }?.range.start, 1260,
        "从 21:00 重排：睡眠不早于 21:00")

// 睡不够时给提醒
var shortSettings = settings
shortSettings.sleepMinutes = 720        // 最少 12 小时，一晚上根本不够
let shortSchedule = Scheduler(settings: shortSettings.schedulerSettings())
let shortPlan = shortSchedule.makePlan(tasks: [], fixed: [], day: mondayStudy)
check(shortPlan.notes.contains { $0.contains("比设定的最少") }, "睡眠撑满也不够时给出提醒")

// MARK: - 14. 娱乐选项（自动补娱乐）

let fillSettings = SchedulerSettings(autoLeisureFill: true, studyRatio: 0.6,
                                     minLeisureMinutes: 30, maxLeisureMinutes: 120,
                                     leisureBeforeMinute: 1380)
let fillScheduler = Scheduler(settings: fillSettings)
let fillPlan = fillScheduler.makePlan(tasks: [task("刷题", .study, 60)], fixed: [], day: mondayStudy)
let fillBlock = fillPlan.blocks.first { $0.kind == .leisureFill }
check(fillBlock != nil, "自动补娱乐：生成了自由娱乐块")
if let fillBlock {
    check(fillBlock.range.end <= 1380, "自动补娱乐：排在睡前")
    check(!fillBlock.range.overlaps(TimeRange(1380, 1800)), "自动补娱乐：不占睡眠")
}
check(fillPlan.leisureMinutes >= 30, "自动补娱乐：至少补到 30 分钟（实际 \(fillPlan.leisureMinutes)）")
let noFillPlan = scheduler.makePlan(tasks: [task("刷题", .study, 60)], fixed: [], day: mondayStudy)
check(!noFillPlan.blocks.contains { $0.kind == .leisureFill }, "关闭自动补娱乐后不生成娱乐块")

// MARK: - 15. Excel

let rows: [[XLSXCell]] = [
    [.text("开始"), .text("结束"), .text("时长(分钟)"), .text("类别"), .text("任务")],
    [.text("19:45"), .text("次日 06:30"), .number(645), .text("学习"), .text("数学 & <测验>")],
]
let xlsx = XLSXWriter.build(sheetName: "时间表", rows: rows)
check(xlsx.count > 800, "Excel：文件大小合理（\(xlsx.count) 字节）")
check(xlsx.prefix(2) == Data([0x50, 0x4B]), "Excel：文件头是 ZIP 的 PK")
check(xlsx.range(of: Data("xl/worksheets/sheet1.xml".utf8)) != nil, "Excel：包含工作表")
check(xlsx.range(of: Data("数学 &amp; &lt;测验&gt;".utf8)) != nil, "Excel：XML 特殊字符已转义")
try? xlsx.write(to: dataURL.appendingPathComponent("test.xlsx"))

// MARK: - 16. 今日清单拖拽排序（纯几何计算）

let rh: CGFloat = 66
checkEq(ReorderMath.targetIndex(start: 0, translation: 0, rowHeight: rh, count: 7), 0,
        "拖拽落点：没动 = 原位")
checkEq(ReorderMath.targetIndex(start: 0, translation: 65, rowHeight: rh, count: 7), 1,
        "拖拽落点：往下不到一行算一行")
checkEq(ReorderMath.targetIndex(start: 0, translation: 132, rowHeight: rh, count: 7), 2,
        "拖拽落点：往下 2 行（不再按错的行高算）")
checkEq(ReorderMath.targetIndex(start: 6, translation: -132, rowHeight: rh, count: 7), 4,
        "拖拽落点：往上 2 行")
checkEq(ReorderMath.targetIndex(start: 0, translation: 1000, rowHeight: rh, count: 7), 6,
        "拖拽落点：越界夹到最后")
checkEq(ReorderMath.targetIndex(start: 6, translation: -1000, rowHeight: rh, count: 7), 0,
        "拖拽落点：越界夹到最前")
checkEq(ReorderMath.targetIndex(start: 0, translation: 100, rowHeight: rh, count: 1), 0,
        "拖拽落点：只有一项不动")
checkEq(ReorderMath.targetIndex(start: 2, translation: 32, rowHeight: rh, count: 5), 2,
        "拖拽落点：不到半行不换位")
checkEq(ReorderMath.targetIndex(start: 2, translation: -32, rowHeight: rh, count: 5), 2,
        "拖拽落点：不到半行不换位（向上）")

checkEq(ReorderMath.rowOffset(index: 0, start: 0, target: 2, translation: 130, rowHeight: rh),
        CGFloat(130), "让位：被拖的行跟手")
checkEq(ReorderMath.rowOffset(index: 1, start: 0, target: 2, translation: 130, rowHeight: rh),
        CGFloat(-66), "让位：中间行上移")
checkEq(ReorderMath.rowOffset(index: 2, start: 0, target: 2, translation: 130, rowHeight: rh),
        CGFloat(-66), "让位：目标行上移")
checkEq(ReorderMath.rowOffset(index: 3, start: 0, target: 2, translation: 130, rowHeight: rh),
        CGFloat(0), "让位：范围外不动")
checkEq(ReorderMath.rowOffset(index: 3, start: 5, target: 3, translation: -130, rowHeight: rh),
        CGFloat(66), "让位：往上拖时中间行下移")
checkEq(ReorderMath.rowOffset(index: 1, start: 5, target: 5, translation: -10, rowHeight: rh),
        CGFloat(0), "让位：没换位时其它行不动")

checkEq(ReorderMath.clampTranslation(1000, start: 3, rowHeight: rh, count: 7),
        CGFloat(198), "拖动夹紧：往下最多到最后一行")
checkEq(ReorderMath.clampTranslation(-1000, start: 3, rowHeight: rh, count: 7),
        CGFloat(-198), "拖动夹紧：往上最多到第一行")
checkEq(ReorderMath.clampTranslation(20, start: 3, rowHeight: rh, count: 7),
        CGFloat(20), "拖动夹紧：范围内原样返回")
checkEq(ReorderMath.clampTranslation(50, start: 0, rowHeight: rh, count: 1),
        CGFloat(0), "拖动夹紧：只有一项时不动")

// MARK: - 17. 回归：睡眠边界、吃饭裁剪、窗口合并、坏数据容错

// 「几点前睡 == 几点后起」不能把睡眠算成 24 小时
var equalSettings = AppSettings()
equalSettings.bedtimeMinute = 23 * 60
equalSettings.earliestWakeMinute = 23 * 60
check(equalSettings.actualSleepMinutes <= equalSettings.maxSleepFillMinutes,
      "起床=睡前：睡眠不超过上限")
let equalStore = Store(dataDirectory: dataURL.appendingPathComponent("equal-sleep"))
equalStore.settings = equalSettings
let equalDay = equalStore.availability(for: sunday, mode: .study)
check(!equalDay.windows.isEmpty, "起床=睡前：仍有可安排窗口")

// 吃饭块必须落在可安排窗口内
check(sundayStudy.meals.allSatisfy { meal in
    sundayStudy.windows.contains { $0.start <= meal.start && $0.end >= meal.end }
}, "吃饭块都在可安排窗口内")
check(saturdayStudy.meals.allSatisfy { meal in
    saturdayStudy.windows.contains { $0.start <= meal.start && $0.end >= meal.end }
}, "周六三餐都在可安排窗口内")

// 周六自然日：前一天尾巴和当天窗口要合并，不能重复计数
let saturdayNatural = store.availability(for: saturday, mode: .natural)
checkEq(saturdayNatural.windows.count, 1, "周六自然日：窗口已合并")
checkEq(saturdayNatural.totalMinutes, 1020, "周六自然日：总分钟不重复计数")

// 日历事件优先：睡觉 / 吃饭块要让开
let sleepEvent = [FixedBlock(title: "晚课", kind: .fixed, range: TimeRange(1380, 1410))]
let sundaySleepEvent = store.availability(for: sunday, mode: .study, fixed: sleepEvent)
check(!sundaySleepEvent.sleep.contains { $0.overlaps(TimeRange(1380, 1410)) },
      "睡觉块避开日历事件")
let dinnerEvent = [FixedBlock(title: "聚餐", kind: .fixed, range: TimeRange(1110, 1140))]
let sundayDinnerEvent = store.availability(for: sunday, mode: .study, fixed: dinnerEvent)
check(!sundayDinnerEvent.meals.contains { $0.overlaps(TimeRange(1110, 1140)) },
      "吃饭块避开日历事件")

// 睡前时间设在 01:00（跨过午夜坐标）也要能补娱乐
let lateScheduler = Scheduler(settings: SchedulerSettings(
    autoLeisureFill: true, studyRatio: 0.6, minLeisureMinutes: 30,
    maxLeisureMinutes: 120, leisureBeforeMinute: 60))
let lateDay = DayAvailability(windows: [TimeRange(1185, 1500)], meals: [], sleep: [])
let latePlan = lateScheduler.makePlan(tasks: [task("刷题", .study, 60)], fixed: [], day: lateDay)
check(latePlan.blocks.contains { $0.kind == .leisureFill },
      "睡前 01:00：自动补娱乐仍然生效")
check(latePlan.leisureMinutes >= 30, "睡前 01:00：至少补到 30 分钟")

// Excel：XML 非法控制字符必须清掉，否则整份文件打不开
let dirtyXLSX = XLSXWriter.build(sheetName: "时间表", rows: [[.text("a\u{1}b")]])
check(dirtyXLSX.range(of: Data("a\u{1}b".utf8)) == nil, "Excel：控制字符已清除")
check(dirtyXLSX.range(of: Data("a\u{FFFD}b".utf8)) != nil, "Excel：控制字符替换为 U+FFFD")

// Store 容错：一条坏记录只丢自己，其它日期的数据保留，并留一份备份
let corruptDir = dataURL.appendingPathComponent("corrupt-state")
try? FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
let goodID = UUID().uuidString
let rawState = """
{"settings":{},"templates":[],"plans":{},"tasksByDay":{
 "2026-11-23":[{"id":"\(goodID)","title":"重要任务","kind":"study","estMinutes":30,"priority":1,"status":"pending"}],
 "2026-11-24":[{"id":"\(UUID().uuidString)","title":"缺字段的坏数据","kind":"study"}]
}}
"""
try? rawState.data(using: .utf8)?.write(to: corruptDir.appendingPathComponent("state.json"))
let corruptStore = Store(dataDirectory: corruptDir)
let preserved = corruptStore.tasks(for: day(2026, 11, 23))
checkEq(preserved.count, 1, "坏数据容错：好日期的任务保留")
checkEq(preserved.first?.title, "重要任务", "坏数据容错：保留的任务内容正确")
checkEq(corruptStore.tasks(for: day(2026, 11, 24)).count, 0, "坏数据容错：坏记录只丢自己")
let partialBackups = (try? FileManager.default.contentsOfDirectory(atPath: corruptDir.path))?
    .filter { $0.hasPrefix("state.partial-") } ?? []
check(!partialBackups.isEmpty, "坏数据容错：原始文件已另存备份")

// TimeRange 解码归一化
let rawRange = "{\"start\":1500,\"end\":1200}".data(using: .utf8)!
if let badRange = try? JSONDecoder().decode(TimeRange.self, from: rawRange) {
    checkEq(badRange, TimeRange(1200, 1500), "TimeRange 解码：start>end 自动归一化")
} else {
    check(false, "TimeRange 解码：start>end 自动归一化")
}

// MARK: - 18. V12：睡觉 / 吃饭 / 娱乐可以自己调时间与时长

// 新字段的默认值不改变旧行为
let v12 = AppSettings()
check(v12.leisureBlocks.isEmpty, "默认没有固定娱乐时段")
check(v12.weekdayMeals.isEmpty, "默认工作日不扣吃饭时间")
check(v12.sleepStretch, "默认睡眠撑满空档")

// 固定睡眠：严格按「睡前 + 时长」，不再自动多睡
var fixedSleepSettings = AppSettings()
fixedSleepSettings.sleepStretch = false
fixedSleepSettings.sleepMinutes = 480        // 8 小时
fixedSleepSettings.bedtimeMinute = 23 * 60
fixedSleepSettings.earliestWakeMinute = 8 * 60
checkEq(fixedSleepSettings.sleepEndMinute, 1860, "固定睡眠：23:00 + 8h = 07:00")
checkEq(fixedSleepSettings.actualSleepMinutes, 480, "固定睡眠：就是 8 小时")
checkEq(fixedSleepSettings.sleepEndMinute, 1860, "固定睡眠：不受「几点后起」影响")
check(!fixedSleepSettings.schedulerSettings().allowSleepFill, "固定睡眠：排程器不再撑满")

let fixedSleepStore = Store(dataDirectory: dataURL.appendingPathComponent("v12-fixed-sleep"))
fixedSleepStore.settings = fixedSleepSettings
let fixedSleepDay = fixedSleepStore.availability(for: monday, mode: .study)
checkEq(fixedSleepDay.sleep, [TimeRange(1380, 1860)], "固定睡眠：睡眠块 23:00–07:00")
checkEq(fixedSleepDay.displayEnd, 1860, "固定睡眠：时间轴跟着延到次日 07:00")
let fixedSleepPlan = Scheduler(settings: fixedSleepSettings.schedulerSettings())
    .makePlan(tasks: [task("运动", .sport, 45)], fixed: [], day: fixedSleepDay)
checkEq(fixedSleepPlan.blocks.first { $0.kind == .sleep }?.range, TimeRange(1380, 1860),
        "固定睡眠：重排后仍是 8 小时，没有被撑回去")
checkEq(fixedSleepPlan.blocks.first { $0.kind == .sleep }?.range.minutes, 480,
        "固定睡眠：睡眠时长正好 480 分钟")

// 固定娱乐时段：跟着设置生成块，任务绕着走
var leisureSettings = AppSettings()
leisureSettings.autoLeisureFill = false
leisureSettings.leisureBlocks = [TimeRange(1260, 1320)]   // 21:00–22:00
checkEq(
    try? JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(leisureSettings)),
    leisureSettings, "设置往返：固定娱乐时段能存能读"
)

let leisureStore = Store(dataDirectory: dataURL.appendingPathComponent("v12-leisure"))
leisureStore.settings = leisureSettings
let saturdayLeisureDay = leisureStore.availability(for: saturday, mode: .study)
checkEq(saturdayLeisureDay.leisures, [TimeRange(1260, 1320)], "固定娱乐：窗口内那段保留")
let saturdayLeisurePlan = Scheduler(settings: leisureSettings.schedulerSettings())
    .makePlan(tasks: [task("数学", .study, 90)], fixed: [], day: saturdayLeisureDay)
check(saturdayLeisurePlan.blocks.contains { $0.kind == .leisurePlan && $0.range == TimeRange(1260, 1320) },
      "固定娱乐：时间表里生成了娱乐块")
check(noOverlap(saturdayLeisurePlan), "固定娱乐：不和任务块重叠")
checkEq(saturdayLeisurePlan.leisureMinutes, 60, "固定娱乐：计入当日娱乐时长")

// 周日 13:00 才开始：上午的娱乐时段整段在窗口外，裁掉
leisureSettings.leisureBlocks = [TimeRange(9 * 60, 10 * 60)]
leisureStore.settings = leisureSettings
let sundayLeisureDay = leisureStore.availability(for: sunday, mode: .study)
check(sundayLeisureDay.leisures.isEmpty, "固定娱乐：窗口外的时段不生成")
let sundayLeisurePlan = Scheduler(settings: leisureSettings.schedulerSettings())
    .makePlan(tasks: [task("数学", .study, 60)], fixed: [], day: sundayLeisureDay)
check(!sundayLeisurePlan.blocks.contains { $0.kind == .leisurePlan }, "固定娱乐：窗口外不生成块")

// 娱乐时段压在吃饭上：被吃饭块裁掉
leisureSettings.leisureBlocks = [TimeRange(11 * 60 + 45, 12 * 60 + 15)]
leisureStore.settings = leisureSettings
let clippedLeisureDay = leisureStore.availability(for: saturday, mode: .study)
check(clippedLeisureDay.leisures.isEmpty, "固定娱乐：压在吃饭上会被裁掉")

// 手动调整过的作息块：重排时保留，自动块让位
let manualSleepBlock = PlanBlock(range: TimeRange(1400, 1800), kind: .sleep, title: "睡觉",
                                 taskID: nil, reason: "手动调过", manual: true, origin: "sleep-0")
let manualDay = DayAvailability(windows: [TimeRange(1185, 1500)], meals: [],
                                sleep: [TimeRange(1380, 1800)], leisures: [])
let manualPlan = Scheduler().makePlan(tasks: [task("背单词", .study, 60)], fixed: [],
                                      day: manualDay, manualBlocks: [manualSleepBlock])
check(manualPlan.blocks.contains { $0.id == manualSleepBlock.id && $0.manual },
      "手动睡眠块：重排后原样保留")
check(!manualPlan.blocks.contains { $0.kind == .sleep && $0.id != manualSleepBlock.id },
      "手动睡眠块：自动睡眠块让位，不重复")
check(noOverlap(manualPlan), "手动睡眠块：任务绕着排，不重叠")

// 工作日用餐
var weekdayMealSettings = AppSettings()
weekdayMealSettings.weekdayMeals = [TimeRange(1200, 1230)]
weekdayMealSettings.autoLeisureFill = false
let weekdayMealStore = Store(dataDirectory: dataURL.appendingPathComponent("v12-weekday-meals"))
weekdayMealStore.settings = weekdayMealSettings
let mondayMealDay = weekdayMealStore.availability(for: monday, mode: .study)
checkEq(mondayMealDay.meals, [TimeRange(1200, 1230)], "工作日用餐：按设置扣出来")

// 旧计划块没有 manual / origin 字段也能读
let oldBlockJSON = """
{"id":"\(UUID().uuidString)","range":{"start":1200,"end":1260},"kind":"sleep","title":"睡觉","reason":""}
""".data(using: .utf8)!
if let oldBlock = try? JSONDecoder().decode(PlanBlock.self, from: oldBlockJSON) {
    check(!oldBlock.manual, "旧计划块：没有 manual 字段读成 false")
    check(oldBlock.origin == nil, "旧计划块：没有 origin 字段读成 nil")
} else {
    check(false, "旧计划块：没有 manual / origin 字段也能解码")
}

// 新类别的名字与统计口径
checkEq(BlockKind.leisurePlan.displayName, "娱乐", "固定娱乐块的类别名")
check(BlockKind.leisurePlan.isLeisureLike, "固定娱乐计入娱乐时长")
checkEq(BlockKind.leisurePlan.rawValue, "leisurePlan", "固定娱乐块的存储值")

// MARK: - 19. V13：手动钉住任务（右键「排到早上 / 晚上」）

// 周六 06:00–23:00 可安排；把一个任务钉在 06:00，其它任务从它后面补上来
var pinSettings = AppSettings()
pinSettings.autoLeisureFill = false
pinSettings.sleepStretch = false
let pinStore = Store(dataDirectory: dataURL.appendingPathComponent("v13-pin"))
pinStore.settings = pinSettings
let pinAvailability = pinStore.availability(for: saturday, mode: .study)
checkEq(pinAvailability.windows, [TimeRange(360, 1380)], "V13：周六可安排 06:00–23:00")

let pinTaskA = task("早上背单词", .study, 90)
let pinTaskB = task("数学", .study, 60)
let pinBlock = PlanBlock(range: TimeRange(360, 450), kind: .study, title: pinTaskA.title,
                         taskID: pinTaskA.id, reason: "手动排到早上", manual: true)
let pinnedPlan = Scheduler(settings: pinSettings.schedulerSettings())
    .makePlan(tasks: [pinTaskA, pinTaskB], fixed: [], day: pinAvailability,
              manualBlocks: [pinBlock])
checkEq(pinnedPlan.blocks.first { $0.taskID == pinTaskA.id }?.range, TimeRange(360, 450),
        "V13：钉住的任务留在 06:00–07:30")
checkEq(pinnedPlan.blocks.first { $0.taskID == pinTaskA.id }?.manual, true,
        "V13：钉住的任务标成手动")
checkEq(pinnedPlan.blocks.first { $0.taskID == pinTaskB.id }?.range, TimeRange(450, 510),
        "V13：其它任务从钉住块后面补上（07:30–08:30）")
check(noOverlap(pinnedPlan), "V13：钉住后不重叠")
checkEq(pinnedPlan.studyMinutes, 150, "V13：钉住的任务也计入学习时长")
checkEq(pinnedPlan.usedMinutes, 150, "V13：钉住的任务也计入总时长")
checkEq(pinnedPlan.blocks.filter { $0.taskID == pinTaskA.id }.count, 1,
        "V13：钉住的任务不会重复生成自动块")

// 钉住的位置不在空档里（比如压在早饭上）：松开手动，交回自动排序
let staleBlock = PlanBlock(range: TimeRange(540, 630), kind: .study, title: pinTaskA.title,
                           taskID: pinTaskA.id, reason: "手动排到早上", manual: true)
let droppedPlan = Scheduler(settings: pinSettings.schedulerSettings())
    .makePlan(tasks: [pinTaskA, pinTaskB], fixed: [], day: pinAvailability,
              manualBlocks: [staleBlock])
checkEq(droppedPlan.blocks.first { $0.taskID == pinTaskA.id }?.range, TimeRange(360, 450),
        "V13：不合法的钉住位置被放开，任务回到自动排序")
check(droppedPlan.notes.contains { $0.contains("交回自动排序") },
      "V13：不合法的钉住位置在备注里说明")

// MARK: - 汇总

print("\n通过 \(passes) 项，失败 \(failures) 项")
exit(failures == 0 ? 0 : 1)
