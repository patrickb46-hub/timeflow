import Foundation

/// 排程参数：按学习:娱乐比例自动补娱乐（旧版的娱乐选项），以及睡前优先
struct SchedulerSettings {
    var autoLeisureFill: Bool = false
    var studyRatio: Double = 0.6
    var minLeisureMinutes: Int = 30
    var maxLeisureMinutes: Int = 120
    var leisureBeforeMinute: Int = 23 * 60
    /// 最少睡眠：睡眠块至少要这么长
    var minSleepMinutes: Int = 7 * 60
    /// 撑满上限：睡眠块最多这么长（默认 10 小时）
    var maxSleepMinutes: Int = 10 * 60
    /// 空闲时继续睡（撑满空档）；关掉就严格按设定时长睡
    var allowSleepFill: Bool = true

    init(autoLeisureFill: Bool = false, studyRatio: Double = 0.6,
         minLeisureMinutes: Int = 30, maxLeisureMinutes: Int = 120,
         leisureBeforeMinute: Int = 23 * 60,
         minSleepMinutes: Int = 7 * 60, maxSleepMinutes: Int = 10 * 60,
         allowSleepFill: Bool = true) {
        self.autoLeisureFill = autoLeisureFill
        self.studyRatio = studyRatio
        self.minLeisureMinutes = minLeisureMinutes
        self.maxLeisureMinutes = maxLeisureMinutes
        self.leisureBeforeMinute = leisureBeforeMinute
        self.minSleepMinutes = minSleepMinutes
        self.maxSleepMinutes = maxSleepMinutes
        self.allowSleepFill = allowSleepFill
    }
}

/// 顺序排程：按今日清单的顺序，把任务依次放进可安排时段；
/// 排完后再按比例补「自由娱乐」，并把睡眠画进时间表。
/// 纯函数：不碰界面、不碰存储、不读系统时间，同输入必定同输出，可以单测。
struct Scheduler {
    var settings: SchedulerSettings

    init(settings: SchedulerSettings = SchedulerSettings()) {
        self.settings = settings
    }

    // MARK: 主入口

    func makePlan(tasks: [TaskItem], fixed: [FixedBlock], day: DayAvailability,
                  notBefore: Int = 0, manualBlocks: [PlanBlock] = []) -> DayPlan {
        var notes: [String] = []

        // 0. 手动块先过一遍：任务块得完整落在可安排空档里、彼此不压着，
        //    否则松开它交回自动排序（比如设置改了窗口，钉住的位置已经不合法）。
        //    作息块（睡觉/吃饭/娱乐）本来就在窗口外，照旧保留。
        let baseFree = freeIntervals(day: day, fixed: fixed)
        var validManual: [PlanBlock] = []
        var droppedManualTasks = 0
        for block in manualBlocks {
            if block.taskID != nil {
                let fits = baseFree.contains {
                    $0.start <= block.range.start && $0.end >= block.range.end
                }
                let overlaps = validManual.contains { $0.range.overlaps(block.range) }
                guard fits, !overlaps else {
                    droppedManualTasks += 1
                    continue
                }
            }
            validManual.append(block)
        }
        if droppedManualTasks > 0 {
            notes.append("有 \(droppedManualTasks) 个手动钉住的任务位置已不合法，交回自动排序")
        }

        // 1. 可安排的空档（扣掉吃饭、固定日程和用户手动调整过的块）
        var free = freeIntervals(day: day, fixed: fixed, extraHoles: validManual.map(\.range))

        // 2. 只排「某个时刻之后」（番茄钟中途重排、当天重排都用到）
        if notBefore > 0 {
            free = free.compactMap { range in
                let start = max(range.start, notBefore)
                guard start < range.end else { return nil }
                return TimeRange(start, range.end)
            }
            notes.append("从 \(clockText(notBefore)) 之后开始排")
        }
        let totalFree = free.reduce(0) { $0 + $1.minutes }

        // 3. 按清单顺序依次放置：放得下就放进最早的空档，放不下进未排列表。
        //    手动摆过位置的任务（右键「排到早上/晚上」、或拖过时间表）不再参与排序，
        //    直接原样钉回去；它让出来的位置由后面的任务补上。
        let pinnedTaskIDs = Set(validManual.compactMap(\.taskID))
        let pending = tasks.filter {
            ($0.status == .pending || $0.status == .scheduled) && !pinnedTaskIDs.contains($0.id)
        }
        var placed: [(TaskItem, TimeRange)] = []
        var unscheduled: [TaskItem] = []
        var remainingFree = free

        for task in pending {
            let need = max(5, task.estMinutes)
            guard let slotIndex = remainingFree.firstIndex(where: { $0.minutes >= need }) else {
                unscheduled.append(task)
                continue
            }
            let slot = remainingFree[slotIndex]
            let range = TimeRange(slot.start, slot.start + need)
            placed.append((task, range))
            remainingFree.remove(at: slotIndex)
            if range.start > slot.start {
                remainingFree.append(TimeRange(slot.start, range.start))
            }
            if range.end < slot.end {
                remainingFree.append(TimeRange(range.end, slot.end))
            }
            remainingFree.sort { $0.start < $1.start }
        }

        // 4. 按学习:娱乐比例补娱乐（保留旧版的娱乐选项，可在设置里关）
        let studyPlaced = placed.filter { $0.0.kind.isStudyLike }.reduce(0) { $0 + $1.1.minutes }
        let leisurePlaced = placed.filter { $0.0.kind.isLeisure }.reduce(0) { $0 + $1.1.minutes }

        var leisureFill: [(TimeRange, Int)] = []
        if settings.autoLeisureFill, studyPlaced > 0 {
            let ratio = max(settings.studyRatio, 0.05)
            let rawTarget = Double(studyPlaced) * (1 - ratio) / ratio
            var target = Int(rawTarget.rounded())
            target = min(target, settings.maxLeisureMinutes)
            var need = max(target - leisurePlaced, settings.minLeisureMinutes - leisurePlaced, 0)
            if need > 0 {
                // 只在睡前空档里补（不把娱乐补到早上起床那段）。
                // 学习日坐标里「几点前睡」可能是 00:00–05:00：bedtime 比窗口起点还小，
                // 要平移到 +1440 再比，否则一段空档都筛不出来。
                let firstWindowStart = day.windows.map(\.start).min() ?? 0
                let cutoff = settings.leisureBeforeMinute < firstWindowStart
                    ? settings.leisureBeforeMinute + 1440
                    : settings.leisureBeforeMinute
                let evening = remainingFree
                    .filter { $0.start < cutoff }
                    .sorted { $0.start > $1.start }
                for slot in evening where need > 0 {
                    let length = min(need, slot.minutes)
                    guard length >= 5 else { continue }
                    let start = slot.end - length
                    leisureFill.append((TimeRange(start, start + length), length))
                    need -= length
                }
                if need > 0 {
                    notes.append("想在睡前补娱乐，但剩下的空档不够，今天没有补")
                }
            }
        }

        // 5. 组装时间表：固定日程 + 吃饭 + 娱乐时段 + 睡眠 + 任务块 + 自由娱乐
        var blocks: [PlanBlock] = []
        for (index, f) in fixed.enumerated() {
            blocks.append(PlanBlock(
                range: f.range, kind: f.kind, title: f.title, taskID: nil,
                reason: "系统日历里的固定安排，不可移动",
                origin: "fixed-\(index)"
            ))
        }
        for (index, meal) in day.meals.enumerated() {
            blocks.append(PlanBlock(
                range: meal, kind: .meal, title: "吃饭", taskID: nil,
                reason: "吃饭时间，保留",
                origin: "meal-\(index)"
            ))
        }
        for (index, leisure) in day.leisures.enumerated() {
            blocks.append(PlanBlock(
                range: leisure, kind: .leisurePlan, title: "娱乐", taskID: nil,
                reason: "每天固定的娱乐时段，可以在设置里改，也可以直接在时间表上拖",
                origin: "leisurePlan-\(index)"
            ))
        }
        for (index, sleep) in day.sleep.enumerated() {
            blocks.append(PlanBlock(
                range: sleep, kind: .sleep, title: "睡觉", taskID: nil,
                reason: "睡眠时间，不排任务（可在设置里改，也可以直接在时间表上拖）",
                origin: "sleep-\(index)"
            ))
        }
        for (task, range) in placed {
            let order = pending.firstIndex(where: { $0.id == task.id }).map { $0 + 1 } ?? 0
            blocks.append(PlanBlock(
                range: range, kind: blockKind(for: task), title: task.title, taskID: task.id,
                reason: "清单第 \(order) 项 · \(task.kind.displayName) · \(range.minutes) 分钟"
            ))
        }
        for (index, item) in leisureFill.enumerated() {
            let percent = Int((settings.studyRatio * 100).rounded())
            blocks.append(PlanBlock(
                range: item.0, kind: .leisureFill, title: "自由娱乐", taskID: nil,
                reason: "按学习:娱乐 \(percent):\(100 - percent) 自动补的娱乐，可在设置里关",
                origin: "leisureFill-\(index)"
            ))
        }
        // 5.5 睡眠撑满：任务结束后就开始睡，早上没安排也接着睡，总时长不超过上限。
        // 手动调过的睡眠块不参与撑满，同时当作障碍，避免自动睡眠块长到它身上
        let sleepFilled = settings.allowSleepFill
            ? fillSleep(&blocks, day: day, notBefore: notBefore,
                        extras: validManual.map(\.range))
            : 0
        // 5.6 手动调整过的作息块优先：同一来源的自动块（或被压住的自动块）让位，
        // 手动块原样放回来。这样重排一次也不会把用户拖过的睡觉/吃饭/娱乐盖回去。
        if !validManual.isEmpty {
            let manualIDs = Set(validManual.map(\.id))
            let manualOrigins = Set(validManual.compactMap(\.origin))
            blocks.removeAll { block in
                if manualIDs.contains(block.id) { return true }
                guard block.taskID == nil, !block.manual else { return false }
                if let origin = block.origin, manualOrigins.contains(origin) { return true }
                return validManual.contains { $0.range.overlaps(block.range) }
            }
            let usable = validManual.filter { manual in
                !blocks.contains { $0.range.overlaps(manual.range) }
            }
            if usable.count < validManual.count {
                notes.append("有 \(validManual.count - usable.count) 个手动调整过的块和新安排撞了，已按自动作息重排")
            }
            blocks += usable
        }
        blocks.sort { $0.range.start < $1.range.start }

        // 6. 统计（手动钉住的任务块也在时间表上，算进当天时长）
        let pinnedTaskBlocks = blocks.filter { $0.taskID != nil && $0.manual }
        let pinnedTaskMinutes = pinnedTaskBlocks.reduce(0) { $0 + $1.range.minutes }
        let pinnedStudyMinutes = pinnedTaskBlocks.filter { $0.kind.isStudyLike }
            .reduce(0) { $0 + $1.range.minutes }
        let pinnedLeisureMinutes = pinnedTaskBlocks.filter { $0.kind.isLeisureLike }
            .reduce(0) { $0 + $1.range.minutes }
        let studyMinutes = studyPlaced + pinnedStudyMinutes
        let leisureFixed = day.leisures.reduce(0) { $0 + $1.minutes }
        let leisureMinutes = leisurePlaced + leisureFill.reduce(0) { $0 + $1.1 }
            + leisureFixed + pinnedLeisureMinutes
        let usedMinutes = placed.reduce(0) { $0 + $1.1.minutes }
            + leisureFill.reduce(0) { $0 + $1.1 } + leisureFixed + pinnedTaskMinutes
        let freeMinutes = max(0, totalFree - sleepFilled)
        let finalSleepBlocks = blocks.filter { $0.kind == .sleep }

        notes.append("可安排 \(freeMinutes) 分钟（\(freeMinutes / 60) 小时 \(freeMinutes % 60) 分）")
        if !finalSleepBlocks.isEmpty {
            notes.append("睡眠时段不排任务：" + finalSleepBlocks.map(\.range.text).joined(separator: "、"))
        }
        if sleepFilled > 0 {
            notes.append("睡眠撑满，多睡了 \(sleepFilled) 分钟（最多 \(settings.maxSleepMinutes / 60) 小时）")
        }
        let sleepTotal = finalSleepBlocks.reduce(0) { $0 + $1.range.minutes }
        if sleepTotal > 0 && sleepTotal < settings.minSleepMinutes {
            notes.append("今天只能睡 \(sleepTotal) 分钟，比设定的最少 \(settings.minSleepMinutes) 分钟少")
        }
        let placedCount = placed.count + pinnedTaskBlocks.count
        if tasks.isEmpty {
            notes.append("今天还没有任务")
        } else if placedCount == 0 {
            notes.append("今天的任务都没排下")
        } else {
            notes.append("已排 \(placedCount) 项，共 \(usedMinutes) 分钟")
        }
        if !leisureFill.isEmpty {
            notes.append("按 \(Int(settings.studyRatio * 100)):\(100 - Int(settings.studyRatio * 100)) 补了 \(leisureFill.reduce(0) { $0 + $1.1 }) 分钟自由娱乐")
        }
        if !day.leisures.isEmpty {
            notes.append("固定娱乐时段：" + day.leisures.map(\.text).joined(separator: "、"))
        }
        if validManual.count > 0 {
            notes.append("保留了 \(validManual.count) 个你手动调过时间的块")
        }
        if !pinnedTaskBlocks.isEmpty {
            notes.append("手动钉住：" + pinnedTaskBlocks.map { "「\($0.title)」\($0.range.text)" }
                .joined(separator: "、"))
        }
        if !unscheduled.isEmpty {
            notes.append("有 \(unscheduled.count) 项在剩余空档里排不下，留在未排列表")
        }

        return DayPlan(
            blocks: blocks,
            unscheduled: unscheduled,
            studyMinutes: studyMinutes,
            leisureMinutes: leisureMinutes,
            freeMinutes: freeMinutes,
            usedMinutes: usedMinutes,
            notes: notes,
            planVersion: 3
        )
    }

    // MARK: 睡眠撑满

    /// 睡眠块向两边撑满：最后一项结束后就睡、早上没安排接着睡，
    /// 总时长不超过 maxSleepMinutes；只往「可排窗口 + 睡眠」覆盖到的范围里撑，
    /// 不越过窗口之间的空档（例如白天上课的那段）。返回多睡出来的分钟数。
    /// extras 是用户手动调整过的块，撑满时也要绕开它们。
    @discardableResult
    func fillSleep(_ blocks: inout [PlanBlock], day: DayAvailability, notBefore: Int,
                   extras: [TimeRange] = []) -> Int {
        let sleepIndices = blocks.indices.filter { blocks[$0].kind == .sleep && !blocks[$0].manual }
        guard !sleepIndices.isEmpty else { return 0 }
        let spaces = merge(day.windows + day.sleep).filter { $0.minutes > 0 }
        guard !spaces.isEmpty else { return 0 }
        // 「从现在开始重排」时，不把已经过去的时间算成睡觉
        let lower = notBefore > 0 ? max(day.displayStart, notBefore) : day.displayStart
        let upper = day.displayEnd
        let cap = max(settings.maxSleepMinutes, settings.minSleepMinutes)
        let occupied = merge(blocks.filter { $0.kind != .sleep }.map(\.range)
            .sorted { $0.start < $1.start })
        let extraHoles = merge(extras)

        var added = 0
        for idx in sleepIndices {
            let original = blocks[idx].range
            guard let space = spaces.first(where: { $0.start <= original.start && original.end <= $0.end }) else {
                continue
            }
            let otherSleep = blocks.indices
                .filter { $0 != idx && blocks[$0].kind == .sleep }
                .map { blocks[$0].range }
            let blockers = merge((occupied + otherSleep + extraHoles).sorted { $0.start < $1.start })

            var start = original.start
            var end = original.end
            var spare = cap - original.minutes

            // 往后撑：停在上一个块的结束时刻 / 窗口开头 / 重排起点
            if spare > 0 {
                let prevEnd = blockers.filter { $0.end <= start }.map(\.end).max() ?? space.start
                let boundary = max(space.start, prevEnd, lower)
                let room = max(0, start - boundary)
                let take = min(room, spare)
                start -= take
                spare -= take
            }
            // 往前撑：停在下一个块的开始时刻 / 窗口结束
            if spare > 0 {
                let nextStart = blockers.filter { $0.start >= end }.map(\.start).min() ?? space.end
                let boundary = min(space.end, nextStart, upper)
                let room = max(0, boundary - end)
                let take = min(room, spare)
                end += take
            }
            if start != original.start || end != original.end {
                added += (end - start) - original.minutes
                blocks[idx].range = TimeRange(start, end)
            }
        }
        return added
    }

    // MARK: 时间窗计算

    func freeIntervals(day: DayAvailability, fixed: [FixedBlock],
                       extraHoles: [TimeRange] = []) -> [TimeRange] {
        let holes = fixed.map(\.range) + day.meals + day.leisures + extraHoles
        var result: [TimeRange] = []
        for w in day.windows {
            result += subtract(holes, from: w)
        }
        return merge(result).filter { $0.minutes >= 5 }
    }

    /// 从 window 里挖掉 holes，返回剩下的段
    func subtract(_ holes: [TimeRange], from window: TimeRange) -> [TimeRange] {
        var cursor = window.start
        var result: [TimeRange] = []
        for hole in holes.sorted(by: { $0.start < $1.start }) {
            if hole.end <= window.start || hole.start >= window.end { continue }
            let hs = max(hole.start, window.start)
            let he = min(hole.end, window.end)
            if he <= cursor { continue }
            if hs > cursor { result.append(TimeRange(cursor, hs)) }
            cursor = max(cursor, he)
        }
        if cursor < window.end { result.append(TimeRange(cursor, window.end)) }
        return result
    }

    /// 合并首尾相接或重叠的段
    func merge(_ ranges: [TimeRange]) -> [TimeRange] {
        let sorted = ranges.sorted { $0.start < $1.start }
        var out: [TimeRange] = []
        for r in sorted {
            if let last = out.last, r.start <= last.end {
                out[out.count - 1] = TimeRange(last.start, max(last.end, r.end))
            } else {
                out.append(r)
            }
        }
        return out
    }

    func carve(_ range: TimeRange, from free: [TimeRange]) -> [TimeRange] {
        var out: [TimeRange] = []
        for slot in free {
            if range.end <= slot.start || range.start >= slot.end {
                out.append(slot)
            } else {
                if range.start > slot.start { out.append(TimeRange(slot.start, range.start)) }
                if range.end < slot.end { out.append(TimeRange(range.end, slot.end)) }
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    // MARK: 辅助

    func blockKind(for task: TaskItem) -> BlockKind {
        switch task.kind {
        case .study: return .study
        case .leisure: return .leisure
        case .sport: return .sport
        case .chore: return .chore
        case .habit: return .habit
        }
    }
}
