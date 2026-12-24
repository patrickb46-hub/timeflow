import SwiftUI

struct TimelineView: View {
    @EnvironmentObject var app: AppState

    private let hourHeight: CGFloat = 58
    private let labelWidth: CGFloat = 54
    private let topInset: CGFloat = 18
    private let bottomInset: CGFloat = 16
    private let timelineSpace = "timelineContent"

    /// 拖动模式：拖块正文 = 平移；从块底部 12pt 起拖 = 改时长
    private enum DragMode { case move, resize }

    @State private var dragBlockID: UUID?
    @State private var dragMode: DragMode = .move
    @State private var dragTranslation: CGFloat = 0

    // MARK: 时间范围（跟着作息走，学习日会跨午夜）

    private var availability: DayAvailability {
        app.store.availability(for: app.selectedDate, mode: app.dayMode, fixed: app.fixedBlocks)
    }

    private var startMinute: Int {
        let raw = min(availability.displayStart,
                      app.plan?.blocks.map(\.range.start).min() ?? availability.displayStart)
        return max(0, (raw / 60) * 60)
    }

    private var endMinute: Int {
        let raw = max(availability.displayEnd,
                      app.plan?.blocks.map(\.range.end).max() ?? availability.displayEnd)
        return max(startMinute + 60, Int(ceil(Double(raw) / 60.0)) * 60)
    }

    private var hourCount: Int { max(1, (endMinute - startMinute) / 60) }
    private var contentHeight: CGFloat { CGFloat(hourCount) * hourHeight + topInset + bottomInset }

    var body: some View {
        VStack(spacing: 14) {
            statsBar
            if let plan = app.plan {
                timeline(plan)
            } else {
                emptyState
            }
        }
        .padding(20)
    }

    // MARK: 顶部统计

    private var statsBar: some View {
        HStack(spacing: 10) {
            if let plan = app.plan {
                let taskBlocks = plan.blocks.filter { $0.taskID != nil }
                Chip(text: "已排 \(taskBlocks.count) 项", color: Theme.accent)
                Chip(text: "共 \(plan.usedMinutes) 分", color: .secondary)
                Chip(text: "学习 \(plan.studyMinutes) 分", color: TaskKind.study.color)
                if plan.leisureMinutes > 0 {
                    Chip(text: "娱乐 \(plan.leisureMinutes) 分", color: TaskKind.leisure.color)
                }
                if !plan.unscheduled.isEmpty {
                    Chip(text: "\(plan.unscheduled.count) 项没排下", color: .red)
                }
                if !plan.notes.isEmpty {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .help(plan.notes.joined(separator: "\n"))
                }
            }
            Spacer()
            Text("\(app.dayMode.displayName) · \(app.modeWindowTitle)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button {
                app.generatePlan()
            } label: {
                Label("重新排", systemImage: "arrow.clockwise")
            }
            .disabled(app.tasks.isEmpty)
        }
    }

    // MARK: 空状态

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text("这一天还没排")
                .font(.system(size: 16, weight: .semibold))
            Text("在「今日计划」里确认任务，点生成，时间表就出来了。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("填写今日计划") { app.showPlanSheet = true }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                Button("直接生成") { app.generatePlan() }
                    .disabled(app.tasks.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 时间轴

    private func timeline(_ plan: DayPlan) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                GeometryReader { geo in
                    let width = max(geo.size.width - labelWidth - 14, 220)
                    ZStack(alignment: .topLeading) {
                        hourGrid(width: width)
                        midnightDivider(width: width)
                        blockLayer(plan, width: width)
                        nowMarker(width: width)
                    }
                    .frame(width: geo.size.width, height: contentHeight)
                    // 坐标空间固定在时间轴内容层：拖拽时块自身随预览移动，
                    // 但鼠标位移仍按这一层算，不会形成「块一动就把位移吃掉」的反馈循环
                    .coordinateSpace(.named(timelineSpace))
                }
                .frame(height: contentHeight)
            }
            .onAppear {
                if app.isToday {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        proxy.scrollTo("now", anchor: .center)
                    }
                }
            }
            .onChange(of: app.selectedDate) { _, _ in
                if app.isToday {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        proxy.scrollTo("now", anchor: .center)
                    }
                }
            }
            .onChange(of: app.plan?.blocks.count) { _, newValue in
                guard newValue != nil, app.isToday else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    proxy.scrollTo("now", anchor: .center)
                }
            }
        }
        .background(Theme.cardBG)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func yOffset(_ minute: Int) -> CGFloat {
        topInset + CGFloat(minute - startMinute) / 60 * hourHeight
    }

    private func hourGrid(width: CGFloat) -> some View {
        ForEach(0...hourCount, id: \.self) { i in
            hourRow(index: i, width: width)
        }
    }

    private func hourRow(index i: Int, width: CGFloat) -> some View {
        let minute = startMinute + i * 60
        let y = yOffset(minute)
        return ZStack(alignment: .topLeading) {
            Text(clockText(minute))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: labelWidth - 10, alignment: .trailing)
                .position(x: (labelWidth - 10) / 2, y: y)

            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(width: width, height: 1)
                .position(x: labelWidth + width / 2, y: y)
        }
    }

    @ViewBuilder
    private func midnightDivider(width: CGFloat) -> some View {
        if startMinute < 1440 && endMinute > 1440 {
            let y = yOffset(1440)
            HStack(spacing: 6) {
                Text("次日")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: labelWidth - 10, alignment: .trailing)
                Rectangle()
                    .fill(Color.orange.opacity(0.45))
                    .frame(width: width, height: 1)
            }
            .position(x: labelWidth - 10 + (width + 10) / 2, y: y)
        }
    }

    private func blockLayer(_ plan: DayPlan, width: CGFloat) -> some View {
        ForEach(plan.blocks) { block in
            positionedBlock(block, width: width)
        }
    }

    private func snapMinutes(_ translation: CGFloat) -> Int {
        Int(((translation / hourHeight) * 60 / 5).rounded()) * 5
    }

    private func previewRange(_ block: PlanBlock) -> TimeRange {
        guard dragBlockID == block.id else { return block.range }
        let delta = snapMinutes(dragTranslation)
        if dragMode == .resize {
            return TimeRange(block.range.start, max(block.range.start + 5, block.range.end + delta))
        }
        let start = max(0, block.range.start + delta)
        return TimeRange(start, start + block.range.minutes)
    }

    private func positionedBlock(_ block: PlanBlock, width: CGFloat) -> some View {
        let range = previewRange(block)
        let rawHeight = CGFloat(range.minutes) / 60 * hourHeight - 2
        let compact = range.minutes < 20
        let height = compact ? max(rawHeight, 5) : max(rawHeight, 24)
        return blockView(block, compact: compact, preview: range, height: height)
            .frame(width: width, height: height)
            .position(x: labelWidth + width / 2, y: yOffset(range.start) + height / 2)
            .zIndex(dragBlockID == block.id ? 10 : 1)
    }

    @ViewBuilder
    private func nowMarker(width: CGFloat) -> some View {
        if app.isToday {
            let nowMinute = app.nowOffset
            if nowMinute >= startMinute && nowMinute <= endMinute {
                HStack(spacing: 3) {
                    Circle().fill(Color.red).frame(width: 5, height: 5)
                    Rectangle().fill(Color.red.opacity(0.65)).frame(width: width, height: 1)
                }
                .position(x: labelWidth + width / 2, y: yOffset(nowMinute))
                .id("now")
            }
        }
    }

    // MARK: 块

    @ViewBuilder
    private func blockView(_ block: PlanBlock, compact: Bool, preview: TimeRange, height: CGFloat) -> some View {
        if compact {
            RoundedRectangle(cornerRadius: 3)
                .fill(block.kind.color.opacity(0.45))
                .overlay(alignment: .leading) {
                    Rectangle().fill(block.kind.color).frame(width: 4)
                }
                .help("\(block.title) \(fixedTimeText(preview))")
                .contextMenu { contextMenu(for: block) }
                .gesture(blockGesture(for: block, displayedHeight: height))
        } else {
            fullBlockView(block, preview: preview, displayedHeight: height)
        }
    }

    private func fixedTimeText(_ range: TimeRange) -> String {
        range.text
    }

    @ViewBuilder
    private func fullBlockView(_ block: PlanBlock, preview: TimeRange, displayedHeight: CGFloat) -> some View {
        let task = app.task(for: block.taskID)
        let done = task?.status == .done
        let rolled = task?.status == .rolledOver
        let nowMinute = app.nowOffset
        let isNow = app.isToday
            && nowMinute >= preview.start && nowMinute < preview.end

        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(block.kind.color)
                .frame(width: 4)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: done ? "checkmark.circle.fill" : block.kind.icon)
                        .font(.system(size: 10))
                        .foregroundStyle(block.kind.color)
                    Text(block.title)
                        .font(.system(size: 12, weight: .semibold))
                        .strikethrough(done, color: .secondary)
                        .lineLimit(1)
                    if isNow { Chip(text: "现在", color: .red) }
                    if rolled { Chip(text: "顺延", color: .orange) }
                    if block.manual { Chip(text: "手动", color: .secondary) }
                    Spacer(minLength: 4)
                    Text(fixedTimeText(preview))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if preview.minutes >= 40 {
                    Text(block.reason)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 5)
            .padding(.trailing, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(block.kind.color.opacity(done ? 0.06 : 0.14),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(block.kind.color.opacity(isNow ? 0.9 : 0.35),
                        lineWidth: isNow ? 2 : 1)
        )
        .overlay(alignment: .bottom) { resizeHandle(for: block) }
        .opacity(done || rolled == true ? 0.55 : 1)
        .help(block.reason)
        .onTapGesture {
            if let id = block.taskID { app.toggleDone(id) }
        }
        .gesture(blockGesture(for: block, displayedHeight: displayedHeight))
        .contextMenu { contextMenu(for: block) }
    }

    /// 只画底部那条「可拉长」的提示；真正的命中判定在 blockGesture 里按起点位置区分。
    /// 任务块和睡觉/吃饭/娱乐块都能拉，系统日历的固定日程不能。
    @ViewBuilder
    private func resizeHandle(for block: PlanBlock) -> some View {
        if app.isAdjustable(block) {
            ZStack {
                Rectangle().fill(Color.clear)
                Capsule()
                    .fill(block.kind.color.opacity(0.55))
                    .frame(width: 26, height: 3)
            }
            .frame(height: 12)
            .allowsHitTesting(false)
        }
    }

    // MARK: 拖动块（平移 / 拉长）

    private func blockGesture(for block: PlanBlock, displayedHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(timelineSpace))
            .onChanged { value in
                if dragBlockID == nil {
                    dragBlockID = block.id
                    // 只有非紧凑(≥20 分钟)的块才可拉长；热区最多占块高 40%，
                    // 否则 10 分钟这种只有 8pt 高的块整块都落在热区里，一拖就变成改时长。
                    let canResize = app.isAdjustable(block) && displayedHeight >= 24
                    let band = min(12, displayedHeight * 0.4)
                    let bottom = yOffset(block.range.start) + displayedHeight
                    dragMode = (canResize && value.startLocation.y >= bottom - band) ? .resize : .move
                    dragTranslation = 0
                }
                guard dragBlockID == block.id else { return }
                dragTranslation = value.translation.height
            }
            .onEnded { value in
                guard dragBlockID == block.id else { return }
                let delta = snapMinutes(value.translation.height)
                let mode = dragMode
                dragBlockID = nil
                dragMode = .move
                dragTranslation = 0
                guard delta != 0 else { return }
                switch mode {
                case .move:
                    app.moveBlock(block.id, deltaMinutes: delta)
                case .resize:
                    app.resizeBlock(block.id, deltaMinutes: delta)
                }
            }
    }

    // MARK: 右键菜单

    @ViewBuilder
    private func contextMenu(for block: PlanBlock) -> some View {
        if let taskID = block.taskID, let task = app.task(for: taskID) {
            Button(task.status == .done ? "标记未完成" : "标记完成") {
                app.toggleDone(taskID)
            }
            Menu("时长") {
                Button("增加 5 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes + 5) }
                Button("减少 5 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes - 5) }
                Button("增加 15 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes + 15) }
                Button("减少 15 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes - 15) }
            }
            Menu("类别") {
                ForEach(TaskKind.allCases, id: \.self) { kind in
                    Button(kind.displayName) { app.setKind(taskID, kind) }
                }
            }
            Menu("优先级") {
                ForEach(0...3, id: \.self) { level in
                    Button("\(priorityNames[level])优先") { app.setPriority(taskID, level) }
                }
            }
            Divider()
            Button("排到早上") { app.scheduleTask(block.id, to: .morning) }
                .disabled(task.isFinished)
            Button("排到晚上") { app.scheduleTask(block.id, to: .evening) }
                .disabled(task.isFinished)
            if block.manual {
                Button("恢复自动安排") { app.resetBlockToAuto(block.id) }
            }
            Divider()
            Button("打开今日计划") { app.showPlanSheet = true }
            Button("删除这项", role: .destructive) { app.removeTask(taskID) }
        } else {
            if app.isAdjustable(block) {
                Menu("时长") {
                    Button("增加 5 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes + 5) }
                    Button("减少 5 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes - 5) }
                    Button("增加 15 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes + 15) }
                    Button("减少 15 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes - 15) }
                    Button("增加 30 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes + 30) }
                    Button("减少 30 分钟") { app.setBlockMinutes(block.id, minutes: block.range.minutes - 30) }
                }
                if block.manual {
                    Button("恢复自动作息") { app.resetBlockToAuto(block.id) }
                }
                Text(block.kind == .sleep
                     ? "每天几点睡、睡多久，也可以在设置里定"
                     : block.kind == .meal
                     ? "三餐时间可以在设置里改"
                     : "娱乐时段可以在设置里定，也可以在这里直接拖")
            } else {
                Text("系统日程，不可编辑")
            }
        }
    }
}
