import SwiftUI

/// 顶部齿轮打开的设置面板：作息 / 用餐 / 提醒 / 日历 / 预设 / 数据
struct SettingsSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var settings = AppSettings()
    @State private var loaded = false
    @State private var section = SettingsSheet.initialSection

    private static var initialSection: Int {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--settings-tab"), idx + 1 < args.count,
           let value = Int(args[idx + 1]) {
            return max(0, min(7, value))
        }
        return 0
    }
    @State private var showResetConfirm = false

    @State private var newPresetTitle = ""
    @State private var newPresetKind: TaskKind = .study
    @State private var newPresetMinutes = 30

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "gearshape")
                    .foregroundStyle(Theme.accent)
                Text("设置")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Picker("", selection: $section) {
                Text("作息").tag(0)
                Text("睡眠").tag(1)
                Text("用餐").tag(2)
                Text("娱乐").tag(3)
                Text("提醒").tag(4)
                Text("日历").tag(5)
                Text("预设").tag(6)
                Text("数据").tag(7)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Divider()

            Form {
                switch section {
                case 0: scheduleSection
                case 1: sleepSection
                case 2: mealSection
                case 3: leisureSection
                case 4: notifySection
                case 5: calendarSection
                case 6: presetSection
                default: dataSection
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 660, height: 580)
        .onAppear {
            settings = app.store.settings
            loaded = true
        }
        .onChange(of: settings) { _, newValue in
            guard loaded else { return }
            app.updateSettings(newValue)
        }
        .alert("重置所有数据？", isPresented: $showResetConfirm) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                app.resetData()
                settings = app.store.settings
            }
        } message: {
            Text("预设、任务清单和历史时间表都会清空，恢复成默认预设。不能撤销。")
        }
    }

    // MARK: 作息

    private var scheduleSection: some View {
        Section("可安排时间（按学习日窗口）") {
            ScheduleWindowEditor(title: "工作日", window: $settings.weekdayWindow)
            ScheduleWindowEditor(title: "周六", window: $settings.saturdayWindow)
            ScheduleWindowEditor(title: "周日", window: $settings.sundayWindow)
            Text("默认按你的作息：工作日 19:45–次日 06:30（算一个自创的「学习日」）；周六全天；周日 13:00–次日 06:30。结束时间勾「次日」就表示排到第二天早上；周六勾「全天」表示 00:00–24:00。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 睡眠

    private var sleepHours: Binding<Double> {
        Binding(
            get: { Double(settings.sleepMinutes) / 60.0 },
            set: { settings.sleepMinutes = max(180, min(720, Int(($0 * 60).rounded()))) }
        )
    }

    private var sleepSection: some View {
        Section("睡眠") {
            HStack {
                Text(settings.sleepStretch ? "最少睡眠" : "睡眠时长")
                Spacer()
                DecimalField(value: sleepHours, range: 3...12, suffix: "小时")
            }
            HStack {
                Text("几点前睡")
                Spacer()
                HHMMField(minutes: $settings.bedtimeMinute)
            }
            Toggle("空闲时继续睡（撑满空档）", isOn: $settings.sleepStretch)
            if settings.sleepStretch {
                HStack {
                    Text("几点后起（底线）")
                    Spacer()
                    HHMMField(minutes: $settings.earliestWakeMinute)
                }
            }
            Text(settings.sleepStretch
                 ? "撑满模式：最少睡 \(settings.sleepMinutes / 60) 小时，最后一项做完就开始睡、早上没安排就接着睡，最多 \(settings.maxSleepFillMinutes / 60) 小时，但不会早于「几点后起」。"
                 : "固定模式：每天就是 \(settings.sleepMinutes / 60) 小时，起床时间 = 睡前 + 时长，不再自动多睡；想多睡就把上面的时长改大。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("实际会挖掉的一段：\(TimeRange(settings.bedtimeMinute, settings.sleepEndMinute).text)。今天想临时改，直接在时间表上拖「睡觉」块就行，改的是当天，不动这里的默认值。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 学习与娱乐

    private var studyPercent: Binding<Int> {
        Binding(
            get: { Int((settings.studyRatio * 100).rounded()) },
            set: { settings.studyRatio = Double(min(90, max(10, $0))) / 100 }
        )
    }

    private var leisureSection: some View {
        Group {
            Section("每天固定的娱乐时段（不会被排任务）") {
                ForEach(Array(settings.leisureBlocks.indices), id: \.self) { index in
                    HStack(spacing: 8) {
                        HHMMField(minutes: rangeBinding(\.leisureBlocks, index: index, isStart: true))
                        Text("到").foregroundStyle(.secondary)
                        HHMMField(minutes: rangeBinding(\.leisureBlocks, index: index, isStart: false))
                        Text("\(settings.leisureBlocks[index].minutes) 分钟")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            settings.leisureBlocks.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button("加一段娱乐") {
                    settings.leisureBlocks.append(TimeRange(21 * 60, 22 * 60))
                }
                Text("比如每天 21:00–22:00 看剧。这些时段每天都会出现在时间表里，任务会绕开；也可以直接在时间表上拖这一块改时间、拉下边缘改时长（只改当天）。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("自动补娱乐（任务排完还有空档时）") {
                Toggle("自动补娱乐", isOn: $settings.autoLeisureFill)
                HStack {
                    Text("学习占比")
                    Spacer()
                    NumberField(value: studyPercent, range: 10...90, suffix: "%")
                }
                HStack {
                    Text("娱乐每天至少")
                    Spacer()
                    NumberField(value: $settings.minLeisureMinutes, range: 0...180, suffix: "分钟")
                }
                Text("任务排完后，如果娱乐不够，会在睡前空档里补一段「自由娱乐」；排不下就不补。不想自动补就关掉开关。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 用餐

    private var mealSection: some View {
        Group {
            Section("工作日吃饭（不会被排任务）") {
                ForEach(Array(settings.weekdayMeals.indices), id: \.self) { index in
                    mealRow(\.weekdayMeals, index: index)
                }
                Button("加一顿") { settings.weekdayMeals.append(TimeRange(12 * 60, 13 * 60)) }
            }

            Section("周六、周日吃饭（不会被排任务）") {
                ForEach(Array(settings.weekendMeals.indices), id: \.self) { index in
                    mealRow(\.weekendMeals, index: index)
                }
                Button("加一顿") { settings.weekendMeals.append(TimeRange(12 * 60, 13 * 60)) }
                Text("用餐只保留落在可安排窗口里的部分：周日 13:00 才开始，09:00 / 11:30 的饭不会生成块。工作日默认没有用餐（窗口从 19:45 才开始），需要的话在这里加。也可以在时间表上直接拖当天的吃饭块。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func mealRow(_ keyPath: WritableKeyPath<AppSettings, [TimeRange]>, index: Int) -> some View {
        HStack(spacing: 8) {
            HHMMField(minutes: rangeBinding(keyPath, index: index, isStart: true))
            Text("到").foregroundStyle(.secondary)
            HHMMField(minutes: rangeBinding(keyPath, index: index, isStart: false))
            Spacer()
            Button {
                settings[keyPath: keyPath].remove(at: index)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.plain)
        }
    }

    private func rangeBinding(_ keyPath: WritableKeyPath<AppSettings, [TimeRange]>,
                              index: Int, isStart: Bool) -> Binding<Int> {
        Binding(
            get: {
                let list = settings[keyPath: keyPath]
                guard list.indices.contains(index) else { return 0 }
                return isStart ? list[index].start : list[index].end
            },
            set: { value in
                var list = settings[keyPath: keyPath]
                guard list.indices.contains(index) else { return }
                let old = list[index]
                list[index] = isStart ? TimeRange(value, old.end) : TimeRange(old.start, value)
                settings[keyPath: keyPath] = list
            }
        )
    }

    // MARK: 提醒

    private var notifySection: some View {
        Section("提醒") {
            Toggle("任务开始前提醒", isOn: $settings.notificationsEnabled)
            HStack {
                Text("提前")
                Spacer()
                NumberField(value: $settings.notifyBeforeMinutes, range: 0...60, suffix: "分钟")
            }
            HStack {
                Text(app.notificationAuthorized ? "通知已授权" : "通知未授权")
                    .foregroundStyle(app.notificationAuthorized ? Color.secondary : Color.red)
                Spacer()
                if !app.notificationAuthorized {
                    Button("请求权限") {
                        Task { await app.checkNotificationAuth() }
                    }
                }
            }
        }
    }

    // MARK: 日历

    private var calendarSection: some View {
        Section("系统日历（只读，用来把已有日程当固定块）") {
            HStack {
                Text(app.calendarAuthorized ? "日历已授权" : "日历未授权，读不到日程")
                    .foregroundStyle(app.calendarAuthorized ? Color.secondary : Color.red)
                Spacer()
                Button(app.calendarAuthorized ? "刷新" : "请求权限") {
                    Task { await app.requestCalendarIfNeeded() }
                }
            }
            Text("勾选要读的日历，全不勾就全读。只读，不改你的日历。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            ForEach(app.calendars) { cal in
                Toggle(cal.title + (cal.readonly ? "（只读）" : ""), isOn: Binding(
                    get: { settings.selectedCalendarIDs.contains(cal.id) },
                    set: { on in
                        if on {
                            if !settings.selectedCalendarIDs.contains(cal.id) {
                                settings.selectedCalendarIDs.append(cal.id)
                            }
                        } else {
                            settings.selectedCalendarIDs.removeAll { $0 == cal.id }
                        }
                    }
                ))
            }
            if !app.calendars.isEmpty {
                Button("全不选（读所有日历）") { settings.selectedCalendarIDs = [] }
            }
        }
    }

    // MARK: 预设

    private var presetSection: some View {
        Section("任务预设（在今日计划里点一下就能加入）") {
            ForEach(app.templates) { preset in
                HStack(spacing: 8) {
                    TextField("", text: Binding(
                        get: { preset.title },
                        set: { value in
                            var copy = preset
                            copy.title = value
                            app.updateTemplate(copy)
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)

                    Picker("", selection: Binding(
                        get: { preset.kind },
                        set: { value in
                            var copy = preset
                            copy.kind = value
                            app.updateTemplate(copy)
                        }
                    )) {
                        ForEach(TaskKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 80)

                    NumberField(value: Binding(
                        get: { preset.estMinutes },
                        set: { value in
                            var copy = preset
                            copy.estMinutes = max(5, value)
                            app.updateTemplate(copy)
                        }
                    ), range: 5...600, suffix: "分钟", width: 42)

                    Spacer()

                    Button {
                        app.deleteTemplate(preset.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                TextField("新预设名称", text: $newPresetTitle)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                Picker("", selection: $newPresetKind) {
                    ForEach(TaskKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 80)
                NumberField(value: $newPresetMinutes, range: 5...600, suffix: "分钟", width: 42)
                Button("添加预设") {
                    let title = newPresetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    app.addTemplate(TaskTemplate(title: title, kind: newPresetKind,
                                                 estMinutes: newPresetMinutes))
                    newPresetTitle = ""
                }
                .disabled(newPresetTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
            }
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        Section("数据") {
            Text(app.store.dir.path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            HStack {
                Button("打开数据文件夹") { app.openDataFolder() }
                Button("重置所有数据", role: .destructive) { showResetConfirm = true }
            }
            Text("数据只存在这台 Mac 上，不联网、不要账号。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

/// 一行作息编辑器：全天 / 开始 / 次日 / 结束
struct ScheduleWindowEditor: View {
    let title: String
    @Binding var window: TimeRange

    private var isAllDay: Bool { window.start == 0 && window.end >= 1440 }
    private var crossesMidnight: Bool { window.end > 1440 }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .frame(width: 56, alignment: .leading)

            Toggle("全天", isOn: Binding(
                get: { isAllDay },
                set: { on in
                    if on {
                        window = TimeRange(0, 1440)
                    } else if isAllDay {
                        window = TimeRange(8 * 60, 23 * 60)
                    }
                }
            ))
            .toggleStyle(.checkbox)

            if !isAllDay {
                HHMMField(minutes: startBinding)
                Text("到").foregroundStyle(.secondary)
                Toggle("次日", isOn: Binding(
                    get: { crossesMidnight },
                    set: { on in
                        if on {
                            let endClock = window.end % 1440
                            window = TimeRange(window.start, 1440 + max(5, endClock))
                        } else {
                            let endClock = window.end % 1440
                            window = TimeRange(window.start, max(window.start + 5, endClock))
                        }
                    }
                ))
                .toggleStyle(.checkbox)
                HHMMField(minutes: endBinding)
            }

            Spacer()

            Text(window.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private var startBinding: Binding<Int> {
        Binding(
            get: { window.start % 1440 },
            set: { value in
                let endClock = window.end
                window = TimeRange(value, endClock)
            }
        )
    }

    private var endBinding: Binding<Int> {
        Binding(
            get: { window.end % 1440 },
            set: { value in
                if crossesMidnight {
                    window = TimeRange(window.start, 1440 + value)
                } else {
                    window = TimeRange(window.start, max(window.start + 5, value))
                }
            }
        )
    }
}
