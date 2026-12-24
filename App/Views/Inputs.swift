import SwiftUI
import AppKit

// MARK: - 文本解析

/// 接受 "7:30"、"7：30"、"0730"、"730"、"7" 这几种写法
func parseClock(_ raw: String) -> Int? {
    let text = raw
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "：", with: ":")
        .replacingOccurrences(of: ".", with: ":")
    guard !text.isEmpty else { return nil }

    if text.contains(":") {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
    guard let digits = Int(text) else { return nil }
    switch text.count {
    case 1, 2:
        guard (0...23).contains(digits) else { return nil }
        return digits * 60
    case 3, 4:
        let h = digits / 100
        let m = digits % 100
        guard (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    default:
        return nil
    }
}

func parseDate(_ raw: String, calendar: Calendar = .current) -> Date? {
    let text = raw
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "-", with: "/")
        .replacingOccurrences(of: ".", with: "/")
    let parts = text.split(separator: "/").compactMap { Int($0) }
    guard parts.count >= 2 else { return nil }
    var comps = DateComponents()
    if parts.count == 3 {
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
    } else {
        comps.year = calendar.component(.year, from: Date())
        comps.month = parts[0]
        comps.day = parts[1]
    }
    guard let date = calendar.date(from: comps) else { return nil }
    return calendar.startOfDay(for: date)
}

func dateText(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy/MM/dd"
    return f.string(from: date)
}

// MARK: - 时间输入（可直接打字）

struct HHMMField: View {
    @Binding var minutes: Int
    var width: CGFloat = 66

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .font(.system(size: 12, design: .monospaced))
            .frame(width: width)
            .focused($focused)
            .onAppear { text = clockText(minutes) }
            .onChange(of: minutes) { _, value in
                if !focused { text = clockText(value) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onSubmit { commit(); focused = false }
    }

    private func commit() {
        if let value = parseClock(text), value != minutes {
            minutes = value
        }
        text = clockText(minutes)
    }
}

// MARK: - 数字输入（可直接打字）

struct NumberField: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...1440
    var suffix: String = ""
    var width: CGFloat = 52

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: width)
                .focused($focused)
                .onAppear { text = "\(value)" }
                .onChange(of: value) { _, newValue in
                    if !focused { text = "\(newValue)" }
                }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
                }
                .onSubmit { commit(); focused = false }
            if !suffix.isEmpty {
                Text(suffix)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func commit() {
        if let parsed = Int(text.trimmingCharacters(in: .whitespaces)) {
            let clamped = min(range.upperBound, max(range.lowerBound, parsed))
            if clamped != value { value = clamped }
        }
        text = "\(value)"
    }
}

// MARK: - 小数输入（小时这类，支持 7.5）

struct DecimalField: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...24
    var suffix: String = ""
    var width: CGFloat = 46

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: width)
                .focused($focused)
                .onAppear { text = formatted(value) }
                .onChange(of: value) { _, newValue in
                    if !focused { text = formatted(newValue) }
                }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
                }
                .onSubmit { commit(); focused = false }
            if !suffix.isEmpty {
                Text(suffix)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func formatted(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.001 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.1f", value)
    }

    private func commit() {
        let cleaned = text
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "小时", with: "")
        if let parsed = Double(cleaned) {
            let half = (parsed * 2).rounded() / 2      // 按半小时取整
            let clamped = min(range.upperBound, max(range.lowerBound, half))
            if clamped != value { value = clamped }
        }
        text = formatted(value)
    }
}

// MARK: - 日期输入（可直接打字）

struct DateField: View {
    @Binding var date: Date
    var width: CGFloat = 112

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .font(.system(size: 12, design: .monospaced))
            .frame(width: width)
            .focused($focused)
            .onAppear { text = dateText(date) }
            .onChange(of: date) { _, value in
                if !focused { text = dateText(value) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onSubmit { commit(); focused = false }
    }

    private func commit() {
        if let parsed = parseDate(text) {
            let old = Calendar.current.startOfDay(for: date)
            if parsed != old { date = parsed }
        }
        text = dateText(date)
    }
}

// MARK: - 周几多选（选中变蓝）

struct WeekdayPicker: View {
    @Binding var selected: Set<Int>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { wd in
                let isOn = selected.contains(wd)
                Button {
                    var newValue = selected
                    if newValue.contains(wd) {
                        newValue.remove(wd)
                    } else {
                        newValue.insert(wd)
                    }
                    selected = newValue
                } label: {
                    Text(weekdayChar(wd))
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(isOn ? Theme.accent : Color.secondary.opacity(0.12))
                        )
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 打开面板时清掉初始焦点（避免输入框一打开就是蓝色选中）

final class EditingEndMonitor {
    private static var token: Any?

    static func install() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
            guard let window = NSApp.keyWindow,
                  let hit = window.contentView?.hitTest(event.locationInWindow) else {
                return event
            }
            if !(hit is NSTextView) && !(hit is NSTextField) {
                DispatchQueue.main.async {
                    if window.firstResponder is NSTextView {
                        window.makeFirstResponder(nil)
                    }
                }
            }
            return event
        }
    }
}

extension View {
    func clearsInitialFocus() -> some View {
        onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
    }
}
