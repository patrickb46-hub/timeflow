import SwiftUI

enum Theme {
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let cardBG = Color(nsColor: .controlBackgroundColor)
    static let corner: CGFloat = 14
    static let accent = Color(red: 0.30, green: 0.45, blue: 0.95)
    static let book = Color(red: 0.90, green: 0.45, blue: 0.25)
}

// MARK: - 卡片

struct Card<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBG)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - 小标签

struct Chip: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

// MARK: - 类别颜色与图标

extension TaskKind {
    var color: Color {
        switch self {
        case .study: return Color(red: 0.29, green: 0.44, blue: 0.95)
        case .leisure: return Color(red: 0.98, green: 0.60, blue: 0.20)
        case .sport: return Color(red: 0.16, green: 0.72, blue: 0.42)
        case .chore: return Color(red: 0.55, green: 0.55, blue: 0.60)
        case .habit: return Color(red: 0.62, green: 0.35, blue: 0.90)
        }
    }

    var icon: String {
        switch self {
        case .study: return "book.closed.fill"
        case .leisure: return "gamecontroller.fill"
        case .sport: return "figure.run"
        case .chore: return "tray.full.fill"
        case .habit: return "repeat.circle.fill"
        }
    }
}

extension BlockKind {
    var color: Color {
        switch self {
        case .study: return Color(red: 0.29, green: 0.44, blue: 0.95)
        case .leisure: return Color(red: 0.98, green: 0.60, blue: 0.20)
        case .sport: return Color(red: 0.16, green: 0.72, blue: 0.42)
        case .chore: return Color(red: 0.55, green: 0.55, blue: 0.60)
        case .habit: return Color(red: 0.62, green: 0.35, blue: 0.90)
        case .fixed: return Color(red: 0.35, green: 0.45, blue: 0.55)
        case .meal: return Color(red: 0.85, green: 0.55, blue: 0.20)
        case .sleep: return Color(red: 0.45, green: 0.42, blue: 0.72)
        case .leisureFill: return Color(red: 0.98, green: 0.60, blue: 0.20)
        case .leisurePlan: return Color(red: 0.98, green: 0.52, blue: 0.18)
        }
    }

    var icon: String {
        switch self {
        case .study: return "book.closed.fill"
        case .leisure: return "gamecontroller.fill"
        case .sport: return "figure.run"
        case .chore: return "tray.full.fill"
        case .habit: return "repeat.circle.fill"
        case .fixed: return "calendar"
        case .meal: return "fork.knife"
        case .sleep: return "moon.zzz.fill"
        case .leisureFill: return "sparkles"
        case .leisurePlan: return "gamecontroller.fill"
        }
    }
}

extension TaskItem.Status {
    var displayName: String {
        switch self {
        case .pending: return "待排"
        case .scheduled: return "已排"
        case .done: return "完成"
        case .skipped: return "跳过"
        case .rolledOver: return "顺延"
        }
    }
}

let priorityNames = ["低", "中", "高", "急"]

func priorityColor(_ p: Int) -> Color {
    switch p {
    case 0: return .secondary
    case 1: return .blue
    case 2: return .orange
    default: return .red
    }
}

// MARK: - 周几

let weekdayChars = Array("日一二三四五六")

func weekdayChar(_ wd: Int) -> String {
    // 1=周日 → "日"，2=周一 → "一"
    let idx = max(0, min(6, wd - 1))
    return String(weekdayChars[idx])
}

func weekdayName(_ wd: Int) -> String {
    "周" + weekdayChar(wd)
}
