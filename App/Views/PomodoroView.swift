import SwiftUI

struct PomodoroView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var pomodoro: PomodoroManager

    /// 按时间表顺序排好的、还没做完的项目
    private var pendingTasks: [TaskItem] {
        var ordered: [TaskItem] = []
        if let plan = app.plan {
            for block in plan.blocks {
                guard let id = block.taskID,
                      let task = app.tasks.first(where: { $0.id == id }),
                      !task.isFinished,
                      !ordered.contains(where: { $0.id == task.id }) else { continue }
                ordered.append(task)
            }
        }
        for task in app.tasks where !task.isFinished && !ordered.contains(where: { $0.id == task.id }) {
            ordered.append(task)
        }
        return ordered
    }

    private var currentTask: TaskItem? { app.task(for: pomodoro.finishedTaskID) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                timerCard
                taskCard
            }
            .padding(20)
        }
        .onAppear { autoSelectIfNeeded() }
        .onChange(of: app.selectedDate) { _, _ in autoSelectIfNeeded() }
        .onChange(of: app.dayMode) { _, _ in autoSelectIfNeeded() }
    }

    /// 进入番茄钟页时：自动选当前/下一个项目，倒计时改成项目预计时间
    private func autoSelectIfNeeded() {
        guard pomodoro.mode == .idle else { return }
        let suggestion = app.pomodoroSuggestion()
        pomodoro.selectTask(suggestion.taskID, minutes: suggestion.minutes)
    }

    private var timerCard: some View {
        Card {
            VStack(spacing: 16) {
                HStack {
                    Text(pomodoro.modeTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let task = currentTask {
                        Chip(text: task.title, color: task.kind.color)
                    }
                    Spacer()
                    Text("📖 剩余时间在系统菜单栏，点它把 App 叫回最前")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                Text(clockTextFromSeconds(pomodoro.remaining))
                    .font(.system(size: 76, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(pomodoro.mode == .rest ? Color.green : Theme.accent)

                HStack(spacing: 10) {
                    Text("在做").foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { pomodoro.finishedTaskID },
                        set: { newValue in
                            if let id = newValue, let task = app.task(for: id) {
                                pomodoro.selectTask(id, minutes: task.estMinutes)
                            } else {
                                pomodoro.selectTask(nil, minutes: pomodoro.focusMinutes)
                            }
                        }
                    )) {
                        Text("不指定任务").tag(UUID?.none)
                        ForEach(pendingTasks) { task in
                            Text(task.title).tag(Optional(task.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)

                    Spacer()

                    Text("专注").foregroundStyle(.secondary)
                    NumberField(
                        value: Binding(
                            get: { pomodoro.focusMinutes },
                            set: { pomodoro.selectTask(pomodoro.finishedTaskID, minutes: $0) }
                        ),
                        range: 5...180,
                        suffix: "分钟",
                        width: 46
                    )
                    Text("休息").foregroundStyle(.secondary)
                    NumberField(value: $pomodoro.restMinutes, range: 1...60, suffix: "分钟", width: 40)
                }

                Text(projectDurationHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 10) {
                    if pomodoro.mode == .idle {
                        Button("开始专注") { pomodoro.start(taskID: pomodoro.finishedTaskID, day: app.selectedDate) }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                    } else if pomodoro.running {
                        Button("暂停") { pomodoro.togglePause() }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                    } else {
                        Button("继续") { pomodoro.togglePause() }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                    }

                    Button("休息 \(pomodoro.restMinutes) 分钟") { pomodoro.startRest() }
                    Button("结束") {
                        if pomodoro.mode == .focus {
                            // 手动结束专注也要追问「做完了吗」
                            pomodoro.endFocusNow()
                        } else {
                            pomodoro.stop()
                        }
                    }
                    .disabled(pomodoro.mode == .idle)
                    .help("结束当前专注，并询问这段是否做完了")

                    Spacer()

                    if let block = app.plan?.blocks.first(where: { $0.taskID == pomodoro.finishedTaskID }) {
                        Text("时间表里排在 \(block.range.text)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var projectDurationHint: String {
        guard let task = currentTask else {
            return "倒计时默认 25 分钟；选一个项目后会自动改成该项目的预计时长。"
        }
        return "已选「\(task.title)」：倒计时按项目时长 \(task.estMinutes) 分钟。手动切换项目也会同步改时长。"
    }

    private var taskCard: some View {
        Card("今天的项目") {
            if pendingTasks.isEmpty {
                Text("今天没有待做的项目。点右上角「今日计划」加几件。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(pendingTasks) { task in
                        taskRow(task)
                        if task.id != pendingTasks.last?.id {
                            Divider().opacity(0.35)
                        }
                    }
                }
            }
        }
    }

    private func taskRow(_ task: TaskItem) -> some View {
        let picked = pomodoro.finishedTaskID == task.id
        let block = app.plan?.blocks.first { $0.taskID == task.id }
        return HStack(spacing: 10) {
            Button {
                app.toggleDone(task.id)
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("标记完成")

            Text(task.title)
                .font(.system(size: 13, weight: .medium))
                .strikethrough(false)

            Chip(text: task.kind.displayName, color: task.kind.color)

            if let block {
                Chip(text: block.range.text, color: Theme.accent)
            } else {
                Chip(text: "还没排", color: .orange)
            }

            Spacer()

            Text("\(task.estMinutes) 分钟")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Button(picked ? "当前项目" : "选这个") {
                pomodoro.selectTask(task.id, minutes: task.estMinutes)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(picked ? Theme.accent : Color.secondary)
        }
        .padding(.vertical, 8)
    }
}

/// 番茄钟结束后的追问：做完了吗？没做完就按还需要多久重排
struct PomodoroFinishSheet: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var pomodoro: PomodoroManager

    @State private var showExtra = CommandLine.arguments.contains("--pomo-finish-extra")
    @State private var extraMinutes = 15

    /// 这一轮专注开始时的那一天（专注期间切了日期也不会错标到别的天）
    private var sessionDay: Date { pomodoro.sessionDay ?? app.selectedDate }

    private var task: TaskItem? { app.task(for: pomodoro.finishedTaskID, on: sessionDay) }

    private var pendingTasks: [TaskItem] {
        app.tasks(on: sessionDay).filter { !$0.isFinished }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .foregroundStyle(Theme.accent)
                Text(pomodoro.finishWasManual ? "结束这段专注？" : "专注时间到")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
            }

            if let task {
                Text("这一轮在做：\(task.title)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            if pomodoro.finishWasManual {
                Text("已手动停止计时。这段专注结束了吗？")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("这段专注结束了吗？")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if showExtra {
                HStack(spacing: 10) {
                    Text("这个任务还需要")
                    NumberField(value: $extraMinutes, range: 5...240, suffix: "分钟")
                    Button("重新排时间表") {
                        app.handlePomodoroUnfinished(taskID: pomodoro.finishedTaskID,
                                                     extraMinutes: extraMinutes,
                                                     day: sessionDay)
                        pomodoro.stop()
                        pomodoro.dismissFinish()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    Button("返回") { showExtra = false }
                }
            } else {
                HStack(spacing: 10) {
                    Button("完成了") {
                        if let id = pomodoro.finishedTaskID { app.markDone(id, on: sessionDay) }
                        pomodoro.startRest()
                        pomodoro.dismissFinish()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)

                    Button("还没做完") { showExtra = true }

                    Button("先休息一下") {
                        pomodoro.startRest()
                        pomodoro.dismissFinish()
                    }

                    Spacer()

                    Button("关闭") { pomodoro.dismissFinish() }
                }
            }

            Divider()

            Text("今天的项目")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(pendingTasks) { item in
                        HStack(spacing: 10) {
                            Button("标完成") { app.markDone(item.id, on: sessionDay) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.green)
                            Text(item.title)
                                .font(.system(size: 12))
                            Spacer()
                            Text("\(item.estMinutes) 分钟")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Button("设为当前") {
                                pomodoro.selectTask(item.id, minutes: item.estMinutes)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 5)
                    }
                    if pendingTasks.isEmpty {
                        Text("今天的任务都完成了")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding(22)
        .clearsInitialFocus()
        .frame(width: 560)
    }
}
