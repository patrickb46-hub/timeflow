import Foundation

// 命令行自检：不打开界面，把「建数据 → 自定义作息 → 排程 → 落盘 → 重读 → 导出 Excel」整条链路跑一遍
// 用法：./selftest <数据目录>

let args = CommandLine.arguments
let dataPath = args.count > 1 ? args[1] : NSTemporaryDirectory() + "timeflow-selftest"
let dataURL = URL(fileURLWithPath: dataPath)
try? FileManager.default.removeItem(at: dataURL)

var failures = 0
func check(_ cond: Bool, _ name: String) {
    if cond {
        print("PASS  \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}

let store = Store(dataDirectory: dataURL)
check(store.templates.count == 6, "首次启动写入 6 个默认预设（实际 \(store.templates.count)）")

let settings = store.settings
check(settings.weekdayWindow == TimeRange(1185, 1830), "默认工作日作息 19:45–次日 06:30")
check(settings.saturdayWindow == TimeRange(0, 1440), "默认周六全天")
check(settings.sundayWindow == TimeRange(780, 1830), "默认周日 13:00–次日 06:30")
check(settings.weekendMeals.count == 3, "默认周末三餐")

let today = Calendar.current.startOfDay(for: Date())
let day = store.availability(for: today, mode: .study)
check(!day.windows.isEmpty, "学习日有可安排时段（\(day.windows.map(\.text).joined(separator: "、"))）")

// 今日任务：3 个预设 + 1 个临时
var tasks: [TaskItem] = [
    TaskItem(title: "数学作业", kind: .study, estMinutes: 60, priority: 2),
    TaskItem(title: "背单词", kind: .habit, estMinutes: 30, priority: 2),
    TaskItem(title: "跑步", kind: .sport, estMinutes: 30, priority: 1),
    TaskItem(title: "临时：整理周报", kind: .chore, estMinutes: 20, priority: 1),
]
store.setTasks(tasks, for: today)
check(store.tasks(for: today).count == 4, "任务能存下来")

let scheduler = Scheduler()
let plan = scheduler.makePlan(tasks: tasks, fixed: [], day: day)
check(!plan.blocks.isEmpty, "生成了时间表（\(plan.blocks.count) 个块）")
check(plan.blocks.filter { $0.taskID != nil }.count == 4, "4 项任务都排进去了")

let sorted = plan.blocks.sorted { $0.range.start < $1.range.start }
var overlap = false
for i in 1..<max(sorted.count, 1) where sorted[i].range.start < sorted[i - 1].range.end {
    overlap = true
}
check(!overlap, "时间块之间没有重叠")

let outsideWindow = plan.blocks.filter { $0.taskID != nil }.contains { block in
    !day.windows.contains { $0.start <= block.range.start && $0.end >= block.range.end }
}
check(!outsideWindow, "任务块都在可安排时段里")

store.setPlan(plan, for: today, mode: .study)

// 重新打开存储，确认真的落盘
let reopened = Store(dataDirectory: dataURL)
check(reopened.tasks(for: today).count == 4, "重开存储后任务还在")
check(reopened.plan(for: today, mode: .study)?.blocks.count == plan.blocks.count,
      "重开存储后学习日计划还在")
check(reopened.plan(for: today, mode: .natural) == nil, "自然日计划不会串到学习日")

// 同输入两次结果一致
let plan2 = scheduler.makePlan(tasks: tasks, fixed: [], day: day)
let sig1 = plan.blocks.map { "\($0.range.start)-\($0.range.end)-\($0.title)" }
let sig2 = plan2.blocks.map { "\($0.range.start)-\($0.range.end)-\($0.title)" }
check(sig1 == sig2, "同输入两次排程结果一致")

// 导出 Excel
var rows: [[XLSXCell]] = [
    [.text("开始"), .text("结束"), .text("时长(分钟)"), .text("类别"), .text("任务"), .text("状态")],
]
for block in plan.blocks.sorted(by: { $0.range.start < $1.range.start }) {
    rows.append([
        .text(clockText(block.range.start)),
        .text(clockEndLabel(block.range.end)),
        .number(Double(block.range.minutes)),
        .text(block.kind.displayName),
        .text(block.title),
        .text("未完成"),
    ])
}
let xlsx = XLSXWriter.build(sheetName: "时间表", rows: rows)
let xlsxURL = dataURL.appendingPathComponent("plan.xlsx")
try? xlsx.write(to: xlsxURL)
check(xlsx.count > 1000, "Excel 导出文件大小合理（\(xlsx.count) 字节）")
check(xlsx.prefix(2) == Data([0x50, 0x4B]), "Excel 文件头是 ZIP 的 PK")

let report = """
TimeFlow 自检报告
数据目录：\(dataURL.path)
任务数：\(tasks.count)
可安排：\(day.windows.map(\.text).joined(separator: "、"))（共 \(day.totalMinutes) 分钟）
计划块数：\(plan.blocks.count)
已排：\(plan.usedMinutes) 分钟，未排：\(plan.unscheduled.count) 项
Excel：\(xlsxURL.path)（\(xlsx.count) 字节）

结论：\(failures == 0 ? "全部通过" : "有 \(failures) 项失败")
"""
try? report.write(to: dataURL.appendingPathComponent("selftest-report.txt"),
                  atomically: true, encoding: .utf8)
print("\n" + report)
exit(failures == 0 ? 0 : 1)
