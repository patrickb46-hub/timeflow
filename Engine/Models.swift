import Foundation

// MARK: - 时间显示

/// 分钟数 → "HH:mm"（超过 24:00 的部分按次日时钟显示，00–23 循环）
func clockText(_ minute: Int) -> String {
    let m = ((minute % 1440) + 1440) % 1440
    return String(format: "%02d:%02d", m / 60, m % 60)
}

/// 区间结束时间的显示：1440 显示 24:00，超过 1440 显示「次日 HH:mm」
func clockEndLabel(_ minute: Int) -> String {
    if minute == 1440 { return "24:00" }
    if minute > 1440 { return "次日 " + clockText(minute) }
    return clockText(minute)
}

// MARK: - 基础类型

/// 任务类别
enum TaskKind: String, CaseIterable, Codable {
    case study    // 学习
    case leisure  // 娱乐
    case sport    // 运动
    case chore    // 杂事
    case habit    // 习惯

    var displayName: String {
        switch self {
        case .study: return "学习"
        case .leisure: return "娱乐"
        case .sport: return "运动"
        case .chore: return "杂事"
        case .habit: return "习惯"
        }
    }

    /// 算不算「学习时间」
    var isStudyLike: Bool { self == .study || self == .habit }
    var isLeisure: Bool { self == .leisure }

    /// 旧数据/外部数据里出现没见过的类别时不要整条丢弃，按「学习」处理
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TaskKind(rawValue: raw) ?? .study
    }
}

/// 日视图：自然日 0:00–24:00，或者用户自定义的「学习日」
enum DayMode: String, Codable, CaseIterable {
    case natural
    case study

    var displayName: String {
        switch self {
        case .natural: return "自然日"
        case .study: return "学习日"
        }
    }
}

/// 一段时间，单位是「距所选日期 00:00 的分钟数」。
/// 允许 end > 1440，表示跨到次日（例如 19:45–次日 06:30 = 1185–1830）。
struct TimeRange: Equatable, Codable, Hashable {
    var start: Int
    var end: Int

    init(_ start: Int, _ end: Int) {
        self.start = min(start, end)
        self.end = max(start, end)
    }

    private enum CodingKeys: String, CodingKey {
        case start, end
    }

    /// 解码也走一遍归一化：手改/旧数据里 start > end 时别变成负数时长
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let start = try c.decode(Int.self, forKey: .start)
        let end = try c.decode(Int.self, forKey: .end)
        self.init(start, end)
    }

    var minutes: Int { max(0, end - start) }

    func overlaps(_ other: TimeRange) -> Bool {
        start < other.end && other.start < end
    }

    func contains(_ minute: Int) -> Bool {
        start <= minute && minute < end
    }

    /// "19:45–次日 06:30" / "次日 06:00–06:30" / "13:00–24:00"
    var text: String {
        if start >= 1440 && end > 1440 {
            return "次日 \(clockText(start))–\(clockText(end))"
        }
        if start >= 1440 {
            return "次日 \(clockText(start))–\(clockEndLabel(end))"
        }
        return "\(clockText(start))–\(clockEndLabel(end))"
    }
}

// MARK: - 任务与预设

/// 任务预设：在「今日计划」里点一下就能加进今天的常用项目
struct TaskTemplate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var kind: TaskKind
    var estMinutes: Int
    var priority: Int = 1          // 0 最低，3 最高

    init(title: String, kind: TaskKind, estMinutes: Int, priority: Int = 1) {
        self.title = title
        self.kind = kind
        self.estMinutes = estMinutes
        self.priority = priority
    }
}

/// 今天要做的一条任务
struct TaskItem: Identifiable, Codable, Equatable {
    enum Status: String, Codable {
        case pending      // 待排
        case scheduled    // 已排
        case done         // 已完成
        case skipped      // 跳过
        case rolledOver   // 已顺延到明天

        /// 未知状态按「待排」处理，别让一条旧数据把整天的任务都带走
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Status(rawValue: raw) ?? .pending
        }
    }

    var id: UUID = UUID()
    var templateID: UUID?
    var title: String
    var kind: TaskKind
    var estMinutes: Int
    var actualMinutes: Int?
    var priority: Int = 1
    var status: Status = .pending

    init(id: UUID = UUID(), templateID: UUID? = nil, title: String,
         kind: TaskKind, estMinutes: Int, actualMinutes: Int? = nil,
         priority: Int = 1, status: Status = .pending) {
        self.id = id
        self.templateID = templateID
        self.title = title
        self.kind = kind
        self.estMinutes = estMinutes
        self.actualMinutes = actualMinutes
        self.priority = priority
        self.status = status
    }

    var isFinished: Bool { status == .done || status == .skipped || status == .rolledOver }
}

// MARK: - 固定块与作息

enum BlockKind: String, Codable {
    case study, leisure, sport, chore, habit
    case fixed       // 系统日历里的事件
    case meal        // 吃饭
    case sleep       // 睡觉
    case leisureFill // 按比例自动补的娱乐
    case leisurePlan // 用户自己定时的娱乐时段

    var displayName: String {
        switch self {
        case .study: return "学习"
        case .leisure: return "娱乐"
        case .sport: return "运动"
        case .chore: return "杂事"
        case .habit: return "习惯"
        case .fixed: return "固定"
        case .meal: return "吃饭"
        case .sleep: return "睡觉"
        case .leisureFill, .leisurePlan: return "娱乐"
        }
    }

    var isStudyLike: Bool { self == .study || self == .habit }
    var isLeisureLike: Bool { self == .leisure || self == .leisureFill || self == .leisurePlan }

    /// 兼容旧数据：未知类型按「固定」处理，不让整份计划解码失败
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BlockKind(rawValue: raw) ?? .fixed
    }
}

/// 不可移动的块：日历事件、吃饭
struct FixedBlock: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var kind: BlockKind
    var range: TimeRange
}

/// 某一天（按自然日或学习日）的可安排时间
struct DayAvailability: Codable {
    var windows: [TimeRange]   // 可安排时间窗（已挖掉睡眠）；学习日可以超过 1440（跨午夜）
    var meals: [TimeRange]     // 吃饭占用的时段（同样用当天的分钟偏移）
    var sleep: [TimeRange] = [] // 睡眠时段，用来在时间轴上画「睡觉」
    var leisures: [TimeRange] = [] // 用户固定下来的娱乐时段（每天一样，可在设置里改）

    var startBound: Int { windows.map(\.start).min() ?? 0 }
    var endBound: Int { windows.map(\.end).max() ?? 1440 }
    var totalMinutes: Int { windows.reduce(0) { $0 + $1.minutes } }

    /// 时间轴显示范围：连窗口两端的睡眠块一起算，周六的 00:00–06:00、23:00–24:00 才画得出来
    var displayStart: Int {
        (windows.map(\.start) + sleep.map(\.start)).min() ?? 0
    }
    var displayEnd: Int {
        (windows.map(\.end) + sleep.map(\.end)).max() ?? 1440
    }
}

// MARK: - 排出来的结果

struct PlanBlock: Identifiable, Codable {
    var id: UUID = UUID()
    var range: TimeRange
    var kind: BlockKind
    var title: String
    var taskID: UUID?
    var reason: String
    /// 用户在时间表上亲手挪过/拉过这个块：重排时保留它，不会被默认作息盖回去
    var manual: Bool = false
    /// 这个块是自动生出来的哪一块（sleep-0 / meal-2 / leisurePlan-0 …）。
    /// 手动改过之后靠它认领「重新排时该让位的是哪一块」，不会误伤同类的其它块。
    var origin: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, range, kind, title, taskID, reason, manual, origin
    }

    init(id: UUID = UUID(), range: TimeRange, kind: BlockKind, title: String,
         taskID: UUID?, reason: String, manual: Bool = false, origin: String? = nil) {
        self.id = id
        self.range = range
        self.kind = kind
        self.title = title
        self.taskID = taskID
        self.reason = reason
        self.manual = manual
        self.origin = origin
    }

    /// 旧计划里没有 manual / origin 字段，读成默认值即可，不能因此让整份计划解码失败
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        range = try c.decode(TimeRange.self, forKey: .range)
        kind = try c.decode(BlockKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        taskID = try c.decodeIfPresent(UUID.self, forKey: .taskID)
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        manual = try c.decodeIfPresent(Bool.self, forKey: .manual) ?? false
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
    }
}

struct DayPlan: Codable {
    var blocks: [PlanBlock]
    var unscheduled: [TaskItem]
    var studyMinutes: Int
    var leisureMinutes: Int
    var freeMinutes: Int
    var usedMinutes: Int
    var notes: [String]
    /// 计划结构版本：2 起睡眠按「最少时长 + 撑满」排；旧计划没有这个字段，读作 1，会提示重排
    var planVersion: Int? = nil

    var slackMinutes: Int { max(0, freeMinutes - usedMinutes) }
}

// MARK: - 列表拖动排序（纯函数，方便单测）

/// 今日清单拖拽排序的几何计算。界面只负责把指针位移传进来，落点由这里算，避免行高变化或
/// 坐标空间抖动导致「拖两行只挪一行」。
enum ReorderMath {
    /// 拖动结束后的目标下标。
    /// - Parameters:
    ///   - start: 起始行下标
    ///   - translation: 指针相对起点的垂直位移（向下为正）
    ///   - rowHeight: 每行固定高度
    ///   - count: 列表项数
    /// - Returns: 目标下标（0..<count）；位移不到半行时仍返回 start
    static func targetIndex(start: Int, translation: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
        guard count > 1, rowHeight > 0 else { return max(0, min(start, max(0, count - 1))) }
        let from = min(max(0, start), count - 1)
        let steps = Int((translation / rowHeight).rounded())
        return min(max(0, from + steps), count - 1)
    }

    /// 拖动过程中每一行应该临时偏移多少：被拖的行跟手，夹在中间的其它行让出空位。
    /// 松手时调用方把模型真正重排，并把偏移动画回 0，两边抵消就是平滑落位。
    static func rowOffset(index: Int, start: Int, target: Int,
                          translation: CGFloat, rowHeight: CGFloat) -> CGFloat {
        if index == start { return translation }
        if start < target, index > start, index <= target { return -rowHeight }
        if start > target, index >= target, index < start { return rowHeight }
        return 0
    }

    /// 把拖动位移夹在列表范围内：第一行不能再往上拖出去，最后一行也不能拖到列表外的卡片外。
    static func clampTranslation(_ translation: CGFloat, start: Int,
                                 rowHeight: CGFloat, count: Int) -> CGFloat {
        guard count > 0, rowHeight > 0 else { return 0 }
        let from = min(max(0, start), count - 1)
        return min(max(translation, -CGFloat(from) * rowHeight),
                   CGFloat(count - 1 - from) * rowHeight)
    }
}
