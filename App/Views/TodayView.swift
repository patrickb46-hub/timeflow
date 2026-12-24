import SwiftUI
import AppKit

/// 「今日计划」面板：预设 → 今日清单 → 加一项；底部固定生成/结束今日
struct TodayView: View {
    @EnvironmentObject var app: AppState

    @State private var newTitle = ""
    @State private var newKind: TaskKind = .study
    @State private var newMinutes = 30
    @State private var newPriority = 1
    @State private var presetsExpanded = true
    @FocusState private var addTitleFocused: Bool

    // 拖拽排序状态：手势坐标空间固定在列表容器上（见 .coordinateSpace），
    // 这样行本身跟着手移动时，translation 不会被自己吃掉（否则会只跟到一半、松手乱跳）。
    @State private var draggingTaskID: UUID?
    @State private var dragStartIndex = 0
    @State private var dragTargetIndex = 0
    @State private var dragTranslation: CGFloat = 0

    @State private var showEndDayConfirm = false

    /// 每行固定高度：拖拽落点按它算，不再依赖「看起来的 58」和实际行高不一致
    private let rowHeight: CGFloat = 66
    private let listSpace = "todayTaskList"

    private var plannedTotal: Int {
        app.tasks
            .filter { $0.status == .pending || $0.status == .scheduled }
            .reduce(0) { $0 + $1.estMinutes }
    }

    private var availableMinutes: Int {
        let day = app.store.availability(for: app.selectedDate, mode: app.dayMode, fixed: app.fixedBlocks)
        return Scheduler().freeIntervals(day: day, fixed: app.fixedBlocks)
            .reduce(0) { $0 + $1.minutes }
    }

    private var unfinishedCount: Int {
        app.tasks.filter { $0.status == .pending || $0.status == .scheduled }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        summaryCard
                        presetCard
                        taskCard
                        addCard
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(20)
                }
                .onChange(of: app.lastAddedTaskID) { _, newValue in
                    guard newValue != nil else { return }
                    scrollToBottom(proxy)
                }
                .onChange(of: draggingTaskID) { _, newValue in
                    if newValue == nil { dragTranslation = 0 }
                }
            }
            Divider()
            actionRow
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .alert("结束今日？", isPresented: $showEndDayConfirm) {
            Button("取消", role: .cancel) {}
            Button("结束今日") { app.endDay() }
        } message: {
            Text("没完成的任务会留到明天并自动排出明日计划；已完成的保持完成。")
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        // 等新行布局完再滚，点预设和点「添加」都走这里
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    // MARK: 顶部概览

    private var summaryCard: some View {
        Card {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.dateTitle)
                        .font(.system(size: 22, weight: .bold))
                    Text("\(app.dayMode.displayName) · \(app.modeWindowTitle)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 8) {
                        Chip(text: "预计 \(plannedTotal) 分",
                             color: plannedTotal > availableMinutes ? .red : Theme.accent)
                        Chip(text: "可安排 \(availableMinutes) 分", color: .secondary)
                    }
                    Text(plannedTotal > availableMinutes
                         ? "超出可安排时间，排不下的会留在未排列表"
                         : "还有 \(max(0, availableMinutes - plannedTotal)) 分钟空档")
                        .font(.system(size: 11))
                        .foregroundStyle(plannedTotal > availableMinutes ? Color.red : Color.secondary)
                }
            }
        }
    }

    // MARK: 任务预设（可折叠）

    private var presetCard: some View {
        Card {
            DisclosureGroup(isExpanded: $presetsExpanded) {
                if app.templates.isEmpty {
                    Text("还没有预设。在下面加任务后，点任务右边的「⋯ → 存为预设」。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
                        presetChip
                    }
                    .padding(.top, 8)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2")
                        .foregroundStyle(Theme.accent)
                    Text("任务预设")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(app.templates.count) 个 · 点一下加入今日计划")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(presetsExpanded ? "收起" : "展开")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private var presetChip: some View {
        ForEach(app.templates) { preset in
            Button {
                _ = app.addTask(from: preset)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: preset.kind.icon)
                        .font(.system(size: 12))
                        .foregroundStyle(preset.kind.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Text("\(preset.kind.displayName) · \(preset.estMinutes) 分钟")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(preset.kind.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(preset.kind.color.opacity(0.2), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("加入今日计划：\(preset.title)")
            .contextMenu {
                Button("加入今日计划") { _ = app.addTask(from: preset) }
                Divider()
                Button("删除这个预设", role: .destructive) { app.deleteTemplate(preset.id) }
            }
        }
    }

    // MARK: 今日清单

    private var taskCard: some View {
        Card("今日清单 · \(app.tasks.count) 项") {
            if app.tasks.isEmpty {
                emptyTasks
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(app.tasks.enumerated()), id: \.element.id) { index, task in
                        taskRow(task, index: index)
                    }
                }
                // 手势坐标空间钉在这一层：行再上下移动，鼠标位移也按列表算，不会被行自身吃掉
                .coordinateSpace(.named(listSpace))
            }
        }
    }

    private var emptyTasks: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text("今天还没有任务")
                .font(.system(size: 13, weight: .medium))
            Text("点上面的预设，或者在下面加一条。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    /// 列表里的临时偏移：被拖的行跟手，其它行按目标位置让出空位。
    private func rowOffset(index: Int) -> CGFloat {
        guard draggingTaskID != nil else { return 0 }
        return ReorderMath.rowOffset(index: index,
                                     start: dragStartIndex,
                                     target: dragTargetIndex,
                                     translation: dragTranslation,
                                     rowHeight: rowHeight)
    }

    private func taskRow(_ task: TaskItem, index: Int) -> some View {
        let isDragging = draggingTaskID == task.id
        let plannedBlock = app.plan?.blocks.first { $0.taskID == task.id }

        return HStack(alignment: .center, spacing: 10) {
            dragHandle(task: task, index: index, isDragging: isDragging)

            rowContent(task, plannedBlock: plannedBlock)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .frame(height: rowHeight)
        .background {
            // 拖动时浮起：底下垫一层卡片色，避免透出后面的行
            if isDragging {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.cardBG)
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            }
        }
        .overlay(alignment: .bottom) {
            if index < app.tasks.count - 1 {
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)
                    .padding(.leading, 26)
            }
        }
        .offset(y: isDragging ? dragTranslation : rowOffset(index: index))
        .zIndex(isDragging ? 10 : 0)
        .opacity(isDragging ? 0.97 : 1)
    }

    /// 拖拽把手：整行高、宽 24 的命中区（原来只有 16×7，基本点不中）
    private func dragHandle(task: TaskItem, index: Int, isDragging: Bool) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isDragging ? Theme.accent : Color.secondary.opacity(0.75))
            .frame(width: 24, height: rowHeight)
            .contentShape(Rectangle())
            .help("按住上下拖动，调整任务顺序")
            .accessibilityLabel("调整顺序")
            .accessibilityHint("上下拖动可移动这项任务")
            .gesture(taskDragGesture(task: task, index: index))
    }

    @ViewBuilder
    private func rowContent(_ task: TaskItem, plannedBlock: PlanBlock?) -> some View {
        let done = task.status == .done

        Button {
            app.toggleDone(task.id)
        } label: {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(done ? Color.green : Color.secondary)
        }
        .buttonStyle(.plain)

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(task.title)
                    .font(.system(size: 14, weight: .medium))
                    .strikethrough(done, color: .secondary)
                    .foregroundStyle(done ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(task.title)
                    .accessibilityLabel(task.title)
                if task.templateID != nil {
                    Chip(text: "预设", color: .secondary)
                }
                if task.status == .rolledOver {
                    Chip(text: "已顺延", color: .orange)
                    Button("取回今天") { app.takeBackToToday(task.id) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
                if let block = plannedBlock {
                    Chip(text: block.range.text, color: Theme.accent)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Chip(text: task.kind.displayName, color: task.kind.color)
                Chip(text: "\(priorityNames[min(task.priority, 3)])优先",
                     color: priorityColor(task.priority))
                NumberField(
                    value: Binding(
                        get: { task.estMinutes },
                        set: { app.setMinutes(task.id, $0) }
                    ),
                    range: 5...600,
                    suffix: "分钟",
                    width: 44
                )
            }
        }

        Menu {
            Menu("类别") {
                ForEach(TaskKind.allCases, id: \.self) { kind in
                    Button(kind.displayName) { app.setKind(task.id, kind) }
                }
            }
            Menu("优先级") {
                ForEach(0...3, id: \.self) { level in
                    Button("\(priorityNames[level])优先") { app.setPriority(task.id, level) }
                }
            }
            Divider()
            Button("存为预设") {
                app.addTemplate(TaskTemplate(title: task.title, kind: task.kind,
                                             estMinutes: task.estMinutes,
                                             priority: task.priority))
            }
            Divider()
            Button("删除任务", role: .destructive) { app.removeTask(task.id) }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 24)
        .accessibilityLabel("更多操作")

        Button {
            app.removeTask(task.id)
        } label: {
            Image(systemName: "trash")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("删除这项")
        .accessibilityLabel("删除任务")
    }

    // MARK: 拖拽排序

    private func taskDragGesture(task: TaskItem, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(listSpace))
            .onChanged { value in
                if draggingTaskID == nil {
                    draggingTaskID = task.id
                    dragStartIndex = index
                    dragTargetIndex = index
                    dragTranslation = 0
                }
                guard draggingTaskID == task.id else { return }
                let clamped = ReorderMath.clampTranslation(value.translation.height,
                                                           start: dragStartIndex,
                                                           rowHeight: rowHeight,
                                                           count: app.tasks.count)
                dragTranslation = clamped
                let target = ReorderMath.targetIndex(start: dragStartIndex,
                                                     translation: clamped,
                                                     rowHeight: rowHeight,
                                                     count: app.tasks.count)
                if target != dragTargetIndex {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        dragTargetIndex = target
                    }
                }
            }
            .onEnded { value in
                guard draggingTaskID == task.id else { return }
                let from = dragStartIndex
                let clamped = ReorderMath.clampTranslation(value.translation.height,
                                                           start: from,
                                                           rowHeight: rowHeight,
                                                           count: app.tasks.count)
                let to = ReorderMath.targetIndex(start: from,
                                                 translation: clamped,
                                                 rowHeight: rowHeight,
                                                 count: app.tasks.count)
                // 同时做三件事：清掉临时偏移、让布局动画落位、模型真正换序。
                // 行在拖动中 = 原槽位 + 偏移；落位后 = 新槽位 + 0，两边正好接上。
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    draggingTaskID = nil
                    dragTranslation = 0
                    dragTargetIndex = from
                    if to != from {
                        app.moveTask(from: from, to: to)
                    }
                }
            }
    }

    // MARK: 加一项

    private var addCard: some View {
        Card("加一项") {
            HStack(spacing: 10) {
                TextField("例如：数学卷子、练琴、整理书包", text: $newTitle)
                    .textFieldStyle(.roundedBorder)
                    .focused($addTitleFocused)
                    .onSubmit(addNew)

                Picker("", selection: $newKind) {
                    ForEach(TaskKind.allCases, id: \.self) { kind in
                        Label(kind.displayName, systemImage: kind.icon).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 92)

                NumberField(value: $newMinutes, range: 5...600, suffix: "分钟", width: 46)

                Picker("", selection: $newPriority) {
                    ForEach(0...3, id: \.self) { level in
                        Text("\(priorityNames[level])优先").tag(level)
                    }
                }
                .labelsHidden()
                .frame(width: 84)

                Button("添加", action: addNew)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addNew() {
        guard app.addTask(title: newTitle, kind: newKind, minutes: newMinutes,
                          priority: newPriority) != nil else { return }
        // 清空输入框但保持焦点，方便连续加任务（列表会自动滚到底部）。
        // 点击「添加」时 EditingEndMonitor 会把焦点清掉，这里补回来（下一轮 runloop 再补一次防止竞态）
        newTitle = ""
        addTitleFocused = true
        DispatchQueue.main.async { addTitleFocused = true }
    }

    // MARK: 底部操作（固定，不随滚动消失）

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                app.generatePlan()
            } label: {
                Label(app.plan == nil ? "生成\(app.dayMode.displayName)时间表" : "重新生成时间表",
                      systemImage: "wand.and.stars")
                    .frame(minWidth: 170)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.large)
            .disabled(app.tasks.isEmpty)

            Button {
                showEndDayConfirm = true
            } label: {
                Label("结束今日", systemImage: "flag.checkered")
            }
            .controlSize(.large)
            .disabled(app.tasks.isEmpty)
            .help("把没完成的项留到明天，然后切到明天")

            Spacer()

            if app.needsPlan && app.plan != nil {
                Label("计划有更新，建议重排一下", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            } else {
                Text("\(unfinishedCount) 项未完成")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
