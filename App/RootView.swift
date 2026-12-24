import SwiftUI
import AppKit

struct RootView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var pomodoro: PomodoroManager

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch app.tab {
                case .timeline:
                    TimelineView()
                case .pomodoro:
                    PomodoroView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
        .background(WindowAccessor().frame(width: 0, height: 0))
        .overlay(alignment: .bottom) {
            if let message = app.message {
                toast(message)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.message)
        .sheet(isPresented: $app.showPlanSheet) {
            PlanSheet()
                .environmentObject(app)
                .environmentObject(pomodoro)
        }
        .sheet(isPresented: $app.showSettings) {
            SettingsSheet()
                .environmentObject(app)
                .environmentObject(pomodoro)
        }
        .sheet(isPresented: $pomodoro.showFinish, onDismiss: {
            // Esc / 点外面等非按钮路径关闭时也要把番茄钟收回到空闲，避免卡在 📖 00:00
            pomodoro.dismissFinish()
        }) {
            PomodoroFinishSheet()
                .environmentObject(app)
                .environmentObject(pomodoro)
        }
        .alert("休息结束", isPresented: $pomodoro.showRestOver) {
            Button("好") {}
        } message: {
            Text("休息好了，回来继续干活。")
        }
        .alert("结束今日？", isPresented: $app.showEndDayConfirm) {
            Button("取消", role: .cancel) {}
            Button("结束今日") { app.endDay() }
        } message: {
            Text("没完成的任务会留到明天并自动排出明日计划；已完成的保持完成。")
        }
        .clearsInitialFocus()
        .onAppear {
            EditingEndMonitor.install()
            app.onAppear()
            pomodoro.onMenuBarClick = {
                app.tab = .pomodoro
                app.showPlanSheet = false
                app.showSettings = false
                WindowKeeper.shared.showWindow()
                refreshPomodoroSelection()
            }
            // 截图/自检用的命令行入口
            let args = CommandLine.arguments
            if args.contains("--pomo-start") {
                refreshPomodoroSelection()
                pomodoro.start(taskID: pomodoro.finishedTaskID, day: app.selectedDate)
            }
            if args.contains("--pomo-finish") {
                refreshPomodoroSelection()
                pomodoro.showFinish = true
            }
            if args.contains("--pomo-end-manual") {
                // 截图/自检用：启动专注后立刻模拟「手动结束」，验证也会弹追问
                refreshPomodoroSelection()
                pomodoro.start(taskID: pomodoro.finishedTaskID, day: app.selectedDate)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    pomodoro.endFocusNow()
                }
            }
            refreshPomodoroSelection()
        }
        .onChange(of: app.tab) { _, tab in
            if tab == .pomodoro { refreshPomodoroSelection() }
        }
        .onChange(of: app.plan?.blocks.count) { _, _ in
            if app.tab == .pomodoro { refreshPomodoroSelection() }
        }
        .onChange(of: app.now) { _, _ in
            // 每分钟跟一次：番茄钟页空闲时自动切到「当前/下一个」项目，「现在」线也会重画
            if app.tab == .pomodoro { refreshPomodoroSelection() }
        }
        .onChange(of: pomodoro.mode) { _, mode in
            if mode == .idle && app.tab == .pomodoro { refreshPomodoroSelection() }
        }
        .onChange(of: pomodoro.showFinish) { _, show in
            // 追问要弹之前先让出别的 sheet，避免 macOS 同时只允许一个 sheet 把追问吞掉
            if show {
                app.showPlanSheet = false
                app.showSettings = false
            }
        }
        .onChange(of: pomodoro.showRestOver) { _, show in
            if show {
                app.showPlanSheet = false
                app.showSettings = false
            }
        }
    }

    /// 进入番茄钟页时自动选当前/下一个项目，并把倒计时统一成项目时长
    private func refreshPomodoroSelection() {
        guard pomodoro.mode == .idle else { return }
        let suggestion = app.pomodoroSuggestion()
        pomodoro.selectTask(suggestion.taskID, minutes: suggestion.minutes)
    }

    // MARK: 顶部栏

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text("📖")
                    .font(.system(size: 15))
                Text("TimeFlow")
                    .font(.system(size: 15, weight: .bold))
            }

            Divider()
                .frame(height: 18)

            HStack(spacing: 2) {
                Button {
                    app.shiftDate(-1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("前一天")
                .accessibilityLabel("前一天")

                DateField(date: Binding(
                    get: { app.selectedDate },
                    set: { app.selectDate($0) }
                ))

                Button {
                    app.shiftDate(1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .help("后一天")
                .accessibilityLabel("后一天")
            }

            Picker("", selection: Binding(
                get: { app.dayMode },
                set: { app.setDayMode($0) }
            )) {
                ForEach(DayMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 138)
            .help("自然日按 00:00–24:00；学习日按你在设置里的作息（工作日 19:45–次日 06:30）")

            Spacer(minLength: 4)

            Picker("", selection: $app.tab) {
                ForEach(AppState.Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)

            Spacer(minLength: 4)

            Button {
                app.showPlanSheet = true
            } label: {
                Label("今日计划", systemImage: "square.and.pencil")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)

            Button {
                app.showEndDayConfirm = true
            } label: {
                Image(systemName: "flag.checkered")
            }
            .buttonStyle(.borderless)
            .help("结束今日：没完成的留到明天")
            .accessibilityLabel("结束今日")

            Button {
                app.exportExcel()
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .help("导出为 Excel 时间表")
            .accessibilityLabel("导出为 Excel")
            .disabled(app.plan == nil)

            Button {
                app.showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("设置：作息 / 用餐 / 提醒 / 日历 / 预设 / 数据")
            .accessibilityLabel("设置")

            Button {
                app.refresh()
                Task { await app.requestCalendarIfNeeded() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("刷新")
            .accessibilityLabel("刷新")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.cardBG.opacity(0.6))
    }

    private func toast(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.accent)
            Text(message)
                .font(.system(size: 12))
            Button {
                app.message = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(radius: 8, y: 4)
    }
}

/// 右上角「今日计划」打开的填写面板
struct PlanSheet: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("今日计划")
                    .font(.system(size: 15, weight: .semibold))
                Text(app.dateTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Chip(text: app.dayMode.displayName, color: Theme.accent)
                Text(app.modeWindowTitle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)

                Spacer()

                Button("今天") { app.selectActiveDate() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("明天") { app.selectActiveDate(offsetDays: 1) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button("关闭") { app.showPlanSheet = false }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            TodayView()
        }
        .frame(width: 800, height: 640)
        .clearsInitialFocus()
    }
}
