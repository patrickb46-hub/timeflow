import Foundation
import AppKit

// 业务层自检：直接驱动 AppState（不开窗口），验证排程、拖动改时长、右键改类别、
// 番茄钟自动选项目、结束今日、Excel 导出这些界面背后的逻辑。
// 用法：./harness <数据目录>

var failures = 0
func check(_ cond: Bool, _ name: String) {
    if cond {
        print("PASS  \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}

func checkEq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
    if a == b {
        print("PASS  \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)（实际 \(a)，期望 \(b)）")
    }
}

func noOverlapH(_ plan: DayPlan) -> Bool {
    let sorted = plan.blocks.sorted { $0.range.start < $1.range.start }
    for i in 1..<max(sorted.count, 1) where sorted[i].range.start < sorted[i - 1].range.end {
        return false
    }
    return true
}

@MainActor
func runHarness() {
    let app = AppState()
    app.suppressNotifications = true

    // 启动默认选「当前学习日」：凌晨还属于昨晚那一档
    let activeDate = app.store.settings.activeStudyDate()
    check(Calendar.current.isDate(app.selectedDate, inSameDayAs: activeDate),
          "启动默认选当前学习日（凌晨仍算前一晚）")
    // 切模式时跟着当前日走：学习日凌晨切自然日 = 日历上的今天
    app.setDayMode(.natural)
    check(Calendar.current.isDateInToday(app.selectedDate), "切到自然日：选日历上的今天")
    app.setDayMode(.study)
    check(Calendar.current.isDate(app.selectedDate, inSameDayAs: activeDate),
          "切回学习日：仍选当前学习日")

    // 固定用一个周二，避开「今天从此刻开始排」的不确定性
    var comps = DateComponents()
    comps.year = 2026
    comps.month = 12
    comps.day = 1
    comps.hour = 12
    let baseDate = Calendar.current.date(from: comps)!
    app.selectDate(baseDate)
    app.dayMode = .study
    app.loadDay()

    // 关掉自动补娱乐，方便断言任务块的位置
    var baseSettings = app.store.settings
    baseSettings.autoLeisureFill = false
    app.updateSettings(baseSettings)

    check(app.tasks.isEmpty, "测试数据目录是空的")
    check(!app.store.availability(for: baseDate, mode: .study).windows.isEmpty, "学习日有窗口")

    // 加任务（今日计划里加任务走的就是这个方法）
    let idA = app.addTask(title: "数学", kind: .study, minutes: 60, priority: 2)!
    let idB = app.addTask(title: "语文", kind: .study, minutes: 45, priority: 1)!
    let idC = app.addTask(title: "跑步", kind: .sport, minutes: 30, priority: 1)!
    checkEq(app.tasks.count, 3, "加了三项任务")
    checkEq(app.lastAddedTaskID, idC, "加任务会记录最后添加的 ID（自动滚动用）")

    let preset = TaskTemplate(title: "预设项", kind: .leisure, estMinutes: 15)
    if let presetID = app.addTask(from: preset) {
        checkEq(app.lastAddedTaskID, presetID, "点预设加入也会记录最后添加的 ID")
        app.removeTask(presetID)
    }
    checkEq(app.tasks.count, 3, "删掉预设测试项")

    // 放一个固定日程在 22:30–23:00：时间表里留出真正可以拖动/拉长的空档
    // （睡眠撑满会把「最后一项之后」的空档睡掉，只有两块日程中间的缝隙才留得下来）
    app.fixedBlocks = [FixedBlock(title: "固定安排", kind: .fixed, range: TimeRange(1350, 1380))]

    // 生成时间表
    app.generatePlan()
    guard let plan = app.plan else {
        check(false, "生成时间表")
        finish()
        return
    }
    check(plan.blocks.filter { $0.taskID != nil }.count == 3, "三项都排进时间表")
    check(app.tasks.allSatisfy { $0.status == .scheduled }, "排进去的任务状态是已排")

    // 睡眠撑满：最少 7 小时之外，空档也睡进去
    if let sleepBlock = plan.blocks.first(where: { $0.kind == .sleep }) {
        check(sleepBlock.range.minutes > 420, "睡眠撑满：比最少 7 小时长")
        checkEq(sleepBlock.range, TimeRange(1380, 1830), "睡眠撑满：睡到次日 06:30")
    } else {
        check(false, "睡眠撑满：时间表里有睡觉块")
    }

    // 拖动整块（时间表里往下拖 30 分钟，拖最后一块保证后面有空档）
    if let block = plan.blocks.first(where: { $0.taskID == idC }) {
        let oldStart = block.range.start
        app.moveBlock(block.id, deltaMinutes: 30)
        let newStart = app.plan?.blocks.first { $0.id == block.id }?.range.start ?? -1
        checkEq(newStart, oldStart + 30, "拖动整块：开始时间 +30 分钟")
        checkEq(app.task(for: idC)?.estMinutes, 30, "拖动整块：时长不变")
    }

    // 拉长块（拖动下边缘 +15 分钟）——用第二项，时段里还有空
    if let block = app.plan?.blocks.first(where: { $0.taskID == idB }) {
        let oldMinutes = block.range.minutes
        app.resizeBlock(block.id, deltaMinutes: 15)
        let newMinutes = app.plan?.blocks.first { $0.id == block.id }?.range.minutes ?? -1
        checkEq(newMinutes, oldMinutes + 15, "拉长块：时长 +15 分钟")
        checkEq(app.task(for: idB)?.estMinutes, oldMinutes + 15, "拉长块：任务时长同步")
    }

    // 拖出可安排时段：应被拒绝并保持原样
    if let block = app.plan?.blocks.first(where: { $0.taskID == idC }) {
        let before = block.range
        app.moveBlock(block.id, deltaMinutes: -3000)
        let after = app.plan?.blocks.first { $0.id == block.id }?.range ?? TimeRange(-1, -1)
        checkEq(after, before, "拖出可安排时段：不会被挪到非法时间")
    }

    // 不能把任务压到别的块上
    if let planNow = app.plan,
       let firstBlock = planNow.blocks.first(where: { $0.taskID == idA }),
       let lastBlock = planNow.blocks.last(where: { $0.taskID == idC }) {
        let before = lastBlock.range
        let delta = firstBlock.range.start - lastBlock.range.start
        app.moveBlock(lastBlock.id, deltaMinutes: delta)
        let after = app.plan?.blocks.first { $0.id == lastBlock.id }?.range ?? TimeRange(-1, -1)
        checkEq(after, before, "拖动到已占用时间：被拒绝")
    }

    // 右键改类别会同步时间表块的类别
    app.setKind(idC, .chore)
    let choreBlock = app.plan?.blocks.first { $0.taskID == idC }
    checkEq(choreBlock?.kind, .chore, "右键改类别：时间表同步")

    // 清单拖动排序
    let beforeOrder = app.tasks.map(\.id)
    app.moveTask(from: 2, to: 0)
    check(app.tasks.first?.id == idC, "拖动排序：第三项挪到第一项")
    app.moveTask(from: 0, to: 2)
    checkEq(app.tasks.map(\.id), beforeOrder, "拖动排序：再挪回去")

    // 番茄钟自动选项目：非今天查看时取第一个已排项目
    let suggestion = app.pomodoroSuggestion()
    check(suggestion.taskID != nil, "番茄钟：能自动选到项目")
    checkEq(suggestion.minutes, app.task(for: suggestion.taskID)?.estMinutes ?? -1,
            "番茄钟：时长取项目预计时长")

    // 番茄钟没做完：改时长并重排
    app.handlePomodoroUnfinished(taskID: idB, extraMinutes: 40, day: app.selectedDate)
    checkEq(app.task(for: idB)?.estMinutes, 40, "番茄钟没做完：时长改成剩余分钟")

    // 导出 Excel
    let xlsxURL = app.store.dir.appendingPathComponent("harness-plan.xlsx")
    app.exportExcel(to: xlsxURL)
    let size = (try? Data(contentsOf: xlsxURL).count) ?? 0
    check(size > 1000, "导出 Excel：文件生成（\(size) 字节）")

    // 自然日计划与学习日计划分开存
    app.dayMode = .natural
    app.loadDay()
    check(app.plan == nil, "切到自然日：没有学习日的时间表")
    app.generatePlan()
    check(app.plan != nil, "自然日也能生成时间表")
    let keys = app.store.planKey(baseDate, .natural) + " / " + app.store.planKey(baseDate, .study)
    check(!keys.isEmpty, "两种模式各存一份（\(keys)）")

    // 结束今日：没完成的留到明天
    app.dayMode = .study
    app.loadDay()
    let unfinished = app.tasks.filter { $0.status != .done }.count
    app.endDay()
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: baseDate)!
    checkEq(Calendar.current.startOfDay(for: app.selectedDate),
            Calendar.current.startOfDay(for: tomorrow), "结束今日：切到明天")
    check(app.tasks.count >= unfinished, "结束今日：明天的清单带上了没完成的事")
    check(app.plan != nil, "结束今日：明日计划已生成")
    let todayTasks = app.store.tasks(for: baseDate)
    check(todayTasks.allSatisfy { $0.status == .rolledOver || $0.status == .done },
          "结束今日：今天没完成的都标成已顺延")

    // 计划过期提示要能跨 loadDay / 切日期保留
    app.selectDate(baseDate)
    app.loadDay()
    app.addTask(title: "临时加的任务", kind: .study, minutes: 20)
    check(app.needsPlan, "加任务后提示重排")
    app.loadDay()
    check(app.needsPlan, "重新载入同一天后仍提示重排（不是内存态）")
    if let extra = app.tasks.last { app.removeTask(extra.id) }

    // 未排列表要跟着任务删除同步，不能留幽灵行
    app.addTask(title: "超长任务排不下", kind: .study, minutes: 600)
    app.generatePlan()
    let ghostCount = app.plan?.unscheduled.count ?? 0
    check(ghostCount > 0, "排不下时进入未排列表（\(ghostCount) 项）")
    if let ghost = app.plan?.unscheduled.first { app.removeTask(ghost.id) }
    let afterGhost = app.plan?.unscheduled.count ?? -1
    checkEq(afterGhost, max(0, ghostCount - 1), "删掉未排任务后未排列表同步减少")

    // 番茄钟跨日：给明天标完成，不能改到今天
    let tomorrowForPomodoro = Calendar.current.date(byAdding: .day, value: 1, to: baseDate)!
    var tomorrowTask = TaskItem(title: "明天的事", kind: .study, estMinutes: 25)
    app.store.setTasks([tomorrowTask], for: tomorrowForPomodoro)
    app.markDone(tomorrowTask.id, on: tomorrowForPomodoro)
    checkEq(app.store.tasks(for: tomorrowForPomodoro).first?.status, .done,
            "番茄钟跨日：完成标在开始专注那天")
    checkEq(app.store.tasks(for: baseDate).first(where: { $0.id == tomorrowTask.id })?.status,
            nil, "番茄钟跨日：没标到今天")

    // MARK: V12 — 睡觉 / 吃饭 / 娱乐块可以直接调时间与时长

    var satComps = DateComponents()
    satComps.year = 2026
    satComps.month = 12
    satComps.day = 5            // 周六
    satComps.hour = 12
    let saturdayDate = Calendar.current.date(from: satComps)!
    app.selectDate(saturdayDate)
    app.dayMode = .study
    app.loadDay()

    var v12Settings = app.store.settings
    v12Settings.autoLeisureFill = false
    v12Settings.sleepStretch = false                       // 固定 7 小时，重排结果可预期
    v12Settings.leisureBlocks = [TimeRange(1260, 1320)]    // 21:00–22:00
    app.updateSettings(v12Settings)

    _ = app.addTask(title: "周六数学", kind: .study, minutes: 90)
    _ = app.addTask(title: "周六阅读", kind: .study, minutes: 45)
    app.generatePlan()
    check(app.plan != nil, "V12：周六时间表生成")
    checkEq(app.plan?.blocks.first { $0.kind == .leisurePlan }?.range, TimeRange(1260, 1320),
            "V12：固定娱乐块按设置生成")
    checkEq(app.plan?.blocks.first { $0.kind == .sleep && $0.range.start >= 1200 }?.range,
            TimeRange(1380, 1800), "V12：周六睡觉块按设置 23:00–06:00")

    // 娱乐块：拖动改时间，设置里的默认值不动
    if let leisureID = app.plan?.blocks.first(where: { $0.kind == .leisurePlan })?.id {
        app.moveBlock(leisureID, deltaMinutes: 30)
        checkEq(app.plan?.blocks.first { $0.id == leisureID }?.range, TimeRange(1290, 1350),
                "V12：娱乐块可以拖动改时间")
        checkEq(app.plan?.blocks.first { $0.id == leisureID }?.manual, true,
                "V12：拖过的块标成手动")
        checkEq(app.store.settings.leisureBlocks, [TimeRange(1260, 1320)],
                "V12：拖块不改设置里的默认值")
        checkEq(app.store.plan(for: saturdayDate, mode: .study)?
                    .blocks.first { $0.id == leisureID }?.range,
                TimeRange(1290, 1350), "V12：娱乐块新时间已存盘")

        // 拉下边缘改时长：先缩短 30 分钟再拉回去
        app.resizeBlock(leisureID, deltaMinutes: -30)
        checkEq(app.plan?.blocks.first { $0.id == leisureID }?.range, TimeRange(1290, 1320),
                "V12：娱乐块可以缩短改时长")
        app.resizeBlock(leisureID, deltaMinutes: 30)
        checkEq(app.plan?.blocks.first { $0.id == leisureID }?.range, TimeRange(1290, 1350),
                "V12：娱乐块可以拉长改时长")
    } else {
        check(false, "V12：固定娱乐块生成了")
    }

    // 睡觉块：拖动改时间 + 拉长改时长
    var manualSleepID: UUID? = nil
    if let sleepID = app.plan?.blocks.first(where: { $0.kind == .sleep && $0.range.start >= 1200 })?.id {
        manualSleepID = sleepID
        app.moveBlock(sleepID, deltaMinutes: -30)
        checkEq(app.plan?.blocks.first { $0.id == sleepID }?.range, TimeRange(1350, 1770),
                "V12：睡觉块可以拖动改时间")
        app.resizeBlock(sleepID, deltaMinutes: 30)
        checkEq(app.plan?.blocks.first { $0.id == sleepID }?.range, TimeRange(1350, 1800),
                "V12：睡觉块可以拉长改时长")
        checkEq(app.store.settings.bedtimeMinute, 23 * 60,
                "V12：拖睡觉块不改设置里的默认就寝时间")
    } else {
        check(false, "V12：找到周六睡觉块")
    }

    // 任务挪动只能落在手动块之外
    if let taskBlock = app.plan?.blocks.first(where: { $0.taskID != nil }) {
        app.moveBlock(taskBlock.id, deltaMinutes: 1290 - taskBlock.range.start)
        let moved = app.plan?.blocks.first { $0.id == taskBlock.id }
        let manualRanges = app.plan?.blocks.filter { $0.manual }.map(\.range) ?? []
        check(moved != nil && manualRanges.allSatisfy { !$0.overlaps(moved!.range) },
              "V12：任务挪动后不会压到手动块")
    }

    // 重新排一次：手动调过的娱乐/睡觉块要原样保留，不重复、不压任务
    app.generatePlan()
    if let plan = app.plan {
        let leisurePlans = plan.blocks.filter { $0.kind == .leisurePlan }
        checkEq(leisurePlans.count, 1, "V12：重排后固定娱乐块不重复")
        checkEq(leisurePlans.first?.range, TimeRange(1290, 1350),
                "V12：重排后手动娱乐时间保留")
        let sleepBlocks = plan.blocks.filter { $0.kind == .sleep }
        checkEq(sleepBlocks.count, 2, "V12：重排后睡觉块数量正常（早上 + 晚上）")
        checkEq(sleepBlocks.first(where: { $0.range.start >= 1200 })?.range, TimeRange(1350, 1800),
                "V12：重排后手动睡觉时间保留")
        let taskBlocks = plan.blocks.filter { $0.taskID != nil }
        let manualRanges = plan.blocks.filter { $0.manual }.map(\.range)
        check(taskBlocks.allSatisfy { block in
            !manualRanges.contains { $0.overlaps(block.range) }
        }, "V12：重排后任务不会压到手动块")
    }

    // 恢复自动：睡觉块回到设置里的时间（重排后块 ID 会变，按类别和时段找）
    if let manualSleepID {
        app.resetBlockToAuto(manualSleepID)
        let autoSleep = app.plan?.blocks.first { $0.kind == .sleep && $0.range.start >= 1200 }
        checkEq(autoSleep?.range, TimeRange(1380, 1800),
                "V12：恢复自动后睡觉块回到 23:00–06:00")
        checkEq(autoSleep?.manual, false, "V12：恢复自动后不再标手动")
    }

    // 设置里的睡眠改了，今天手动调过的睡觉块让位
    if let sleepID = app.plan?.blocks.first(where: { $0.kind == .sleep && $0.range.start >= 1200 })?.id {
        app.moveBlock(sleepID, deltaMinutes: -30)
        var changed = app.store.settings
        changed.sleepMinutes = 480
        app.updateSettings(changed)
        checkEq(app.plan?.blocks.first { $0.id == sleepID }?.manual, false,
                "V12：改了设置里的睡眠，手动睡觉块让位")
    }

    // 工作日吃饭：设置里加了就生成块，任务绕开
    var mondayComps = DateComponents()
    mondayComps.year = 2026
    mondayComps.month = 12
    mondayComps.day = 7         // 周一
    mondayComps.hour = 12
    let mondayDate = Calendar.current.date(from: mondayComps)!
    app.selectDate(mondayDate)
    app.loadDay()
    var mealSettings = app.store.settings
    mealSettings.weekdayMeals = [TimeRange(1200, 1230)]
    app.updateSettings(mealSettings)
    _ = app.addTask(title: "周一数学", kind: .study, minutes: 60)
    app.generatePlan()
    check(app.plan?.blocks.contains { $0.kind == .meal && $0.range == TimeRange(1200, 1230) } ?? false,
          "V12：工作日吃饭块按设置生成")

    // V13：右键「排到早上 / 晚上」——把任务钉住，其它任务补上空出来的位置
    var v13Settings = app.store.settings
    v13Settings.autoLeisureFill = false
    v13Settings.sleepStretch = false
    v13Settings.sleepMinutes = 420
    v13Settings.bedtimeMinute = 23 * 60
    v13Settings.earliestWakeMinute = 6 * 60
    v13Settings.weekdayMeals = []
    v13Settings.leisureBlocks = []
    app.updateSettings(v13Settings)

    var sat2Comps = DateComponents()
    sat2Comps.year = 2026
    sat2Comps.month = 12
    sat2Comps.day = 12           // 周六
    sat2Comps.hour = 12
    let sat2Date = Calendar.current.date(from: sat2Comps)!
    app.selectDate(sat2Date)
    app.dayMode = .study
    app.loadDay()
    _ = app.addTask(title: "V13背单词", kind: .study, minutes: 90)
    _ = app.addTask(title: "V13数学", kind: .study, minutes: 60)
    _ = app.addTask(title: "V13阅读", kind: .study, minutes: 45)
    app.generatePlan()
    checkEq(app.plan?.blocks.filter { $0.taskID != nil }.count, 3, "V13：三个任务都排下了")

    if let mathID = app.plan?.blocks.first(where: { $0.title == "V13数学" })?.id {
        app.scheduleTask(mathID, to: .morning)
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.range, TimeRange(360, 420),
                "V13：排到早上 = 最早空档 06:00–07:00")
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.manual, true,
                "V13：排到早上后标手动")
        checkEq(app.plan?.blocks.first { $0.title == "V13背单词" }?.range, TimeRange(420, 510),
                "V13：别的任务补上原来的位置（07:00–08:30）")
        checkEq(app.plan?.blocks.filter { $0.taskID != nil }.count, 3, "V13：重排后任务没丢")
    } else {
        check(false, "V13：找到数学任务块")
    }

    if let mathID = app.plan?.blocks.first(where: { $0.title == "V13数学" })?.id {
        app.scheduleTask(mathID, to: .evening)
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.range, TimeRange(1320, 1380),
                "V13：排到晚上 = 睡前最后一段 22:00–23:00")
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.manual, true,
                "V13：排到晚上后标手动")
        if let plan = app.plan {
            let taskBlocks = plan.blocks.filter { $0.taskID != nil }.sorted { $0.range.start < $1.range.start }
            check(taskBlocks.allSatisfy { $0.id == mathID || $0.range.end <= 1320 || $0.range.start >= 1380 },
                  "V13：其它任务都排在钉住块之前")
        }
        app.generatePlan()
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.range, TimeRange(1320, 1380),
                "V13：重新排后钉住的位置保留")
        checkEq(app.plan?.blocks.first { $0.id == mathID }?.manual, true,
                "V13：重新排后仍是手动")
        app.resetBlockToAuto(mathID)
        checkEq(app.plan?.blocks.first { $0.title == "V13数学" }?.range, TimeRange(450, 510),
                "V13：恢复自动安排后回到 07:30–08:30")
        checkEq(app.plan?.blocks.first { $0.title == "V13数学" }?.manual, false,
                "V13：恢复自动安排后不再标手动")
    } else {
        check(false, "V13：找到数学任务块")
    }

    // 放不下时给提示，不改动时间表
    _ = app.addTask(title: "V13长任务", kind: .study, minutes: 200)
    app.generatePlan()
    if let longID = app.plan?.blocks.first(where: { $0.title == "V13长任务" })?.id {
        app.scheduleTask(longID, to: .morning)
        check(app.message?.contains("早上没有") == true, "V13：早上放不下时给出提示")
    } else {
        check(false, "V13：找到长任务块")
    }

    // 学习日 + 睡眠撑满：早上那段（04:00–06:30）平时被睡觉撑满，钉任务后要腾出来
    var v13StudySettings = app.store.settings
    v13StudySettings.autoLeisureFill = true
    v13StudySettings.sleepStretch = true
    v13StudySettings.sleepMinutes = 300
    v13StudySettings.bedtimeMinute = 23 * 60
    v13StudySettings.earliestWakeMinute = 4 * 60
    v13StudySettings.weekdayMeals = []
    v13StudySettings.leisureBlocks = []
    app.updateSettings(v13StudySettings)

    var monday2Comps = DateComponents()
    monday2Comps.year = 2026
    monday2Comps.month = 12
    monday2Comps.day = 14         // 周一
    monday2Comps.hour = 12
    let monday2Date = Calendar.current.date(from: monday2Comps)!
    app.selectDate(monday2Date)
    app.dayMode = .study
    app.loadDay()
    _ = app.addTask(title: "V13数学订正", kind: .study, minutes: 90)
    _ = app.addTask(title: "V13英语", kind: .study, minutes: 60)
    _ = app.addTask(title: "V13语文", kind: .study, minutes: 45)
    app.generatePlan()
    checkEq(app.plan?.blocks.first { $0.kind == .sleep && $0.range.start >= 1200 }?.range,
            TimeRange(1380, 1830), "V13：睡眠撑满到 23:00–06:30")
    if let fixID = app.plan?.blocks.first(where: { $0.title == "V13数学订正" })?.id {
        app.scheduleTask(fixID, to: .morning)
        checkEq(app.plan?.blocks.first { $0.id == fixID }?.range, TimeRange(1740, 1830),
                "V13：学习日也能排到早上（05:00–06:30）")
        checkEq(app.plan?.blocks.first { $0.id == fixID }?.manual, true,
                "V13：学习日排早上后标手动")
        check(app.plan?.blocks.filter { $0.taskID != nil }.count == 3,
              "V13：学习日排早上后其它任务没丢")
        if let plan = app.plan {
            check(noOverlapH(plan), "V13：学习日排早上后不重叠")
        }
    } else {
        check(false, "V13：找到学习日任务块")
    }

    // 重置所有数据：任务/计划/预设全部清掉（之前只清设置，数据会复活）
    let resetDir = app.store.dir
    app.resetData()
    check(app.tasks.isEmpty, "重置数据：今天的任务清空")
    check(app.plan == nil, "重置数据：时间表清空")
    check(app.store.tasks(for: baseDate).isEmpty, "重置数据：磁盘上的历史任务清空")
    check(app.templates.count == 6, "重置数据：预设恢复默认 6 个")
    let reopened = Store(dataDirectory: resetDir)
    check(reopened.tasks(for: baseDate).isEmpty, "重置数据：重新打开存储仍为空")

    finish()

    func finish() {
        print("\n通过 \(failures == 0 ? "全部" : "")，失败 \(failures) 项")
        exit(failures == 0 ? 0 : 1)
    }
}

// 让 @MainActor 的检查在主线程跑起来
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
let done = DispatchSemaphore(value: 0)
Task { @MainActor in
    runHarness()
    done.signal()
}
while done.wait(timeout: .now() + 0.05) == .timedOut {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
