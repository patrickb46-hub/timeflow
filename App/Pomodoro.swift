import SwiftUI
import AppKit

func clockTextFromSeconds(_ seconds: Int) -> String {
    let s = max(0, seconds)
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%02d:%02d", s / 60, s % 60)
}

/// 番茄钟：倒计时用「截止时刻」算，不是每秒自减。
/// 这样离开桌面、锁屏、屏保、合盖再回来，剩余时间不会凭空少算或停住；
/// 同时用 ProcessInfo 的 activity 挡住 App Nap，空闲时计时器也照常走。
@MainActor
final class PomodoroManager: NSObject, ObservableObject {
    enum Mode {
        case idle
        case focus
        case rest
    }

    @Published var mode: Mode = .idle
    @Published var remaining: Int = 25 * 60
    @Published var running = false
    @Published var focusMinutes = 25
    @Published var restMinutes = 5
    @Published var finishedTaskID: UUID?
    /// 开始这一轮专注时的日期：专注期间切到别的日期，完成/重排仍然作用在原来那天
    @Published var sessionDay: Date?
    @Published var showFinish = false
    @Published var showRestOver = false
    /// 这次追问是手动点「结束」触发的（文案不一样）
    @Published var finishWasManual = false

    /// 点系统菜单栏计时器时回调，交给 App 把窗口显示到最前
    var onMenuBarClick: (() -> Void)?

    private var timer: Timer?
    private var statusItem: NSStatusItem?
    private var deadline: Date?
    private var activityToken: NSObjectProtocol?
    private var appObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    override init() {
        super.init()
        installObservers()
    }

    deinit {
        timer?.invalidate()
        for token in appObservers { NotificationCenter.default.removeObserver(token) }
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }

    // MARK: 系统事件

    private func installObservers() {
        let nc = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter

        // 回到前台、取消隐藏时对一次表
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didUnhideNotification] {
            appObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.syncRemaining() }
            })
        }
        // 唤醒、屏幕唤醒、解锁会话时对一次表
        for name in [NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.syncRemaining() }
            })
        }
    }

    // MARK: 状态

    var modeTitle: String {
        switch mode {
        case .idle: return "准备开始"
        case .focus: return "专注中"
        case .rest: return "休息中"
        }
    }

    var menuBarHint: String {
        if let id = finishedTaskID {
            return "点菜单栏的 📖 回到 App（当前项目 \(id.uuidString.prefix(4))…）"
        }
        return "剩余时间在系统菜单栏（📖），点一下回到 App"
    }

    // MARK: 控制

    /// 开始专注。时长用项目预计时间（由页面传入的 focusMinutes 决定）。
    func start(taskID: UUID?, day: Date) {
        finishedTaskID = taskID
        sessionDay = day
        mode = .focus
        remaining = max(1, focusMinutes) * 60
        beginCountdown()
    }

    func startRest() {
        mode = .rest
        remaining = max(1, restMinutes) * 60
        beginCountdown()
    }

    /// 用户切换项目时统一时长：倒计时 = 这个项目的预计时间
    func selectTask(_ taskID: UUID?, minutes: Int) {
        finishedTaskID = taskID
        focusMinutes = min(180, max(5, minutes))
        let seconds = focusMinutes * 60
        switch mode {
        case .idle:
            remaining = seconds
        case .focus:
            remaining = seconds
            if running { beginCountdown() } else { updateStatus() }
        case .rest:
            updateStatus()
        }
    }

    func togglePause() {
        guard mode != .idle else { return }
        if running {
            syncRemaining()
            guard remaining > 0 else { return }
            running = false
            deadline = nil
            stopTimer()
            endActivity()
        } else {
            beginCountdown()
        }
        updateStatus()
    }

    func stop() {
        stopTimer()
        running = false
        deadline = nil
        endActivity()
        mode = .idle
        remaining = max(1, focusMinutes) * 60
        updateStatus()
    }

    func dismissFinish() {
        showFinish = false
        // 关闭追问时如果还停在专注模式（定时到点或手动结束），收回到空闲
        if mode == .focus { stop() }
    }

    /// 手动点「结束」：停下当前专注，并触发「这段专注结束了吗？」追问
    func endFocusNow() {
        guard mode == .focus else {
            stop()
            return
        }
        stopTimer()
        running = false
        deadline = nil
        endActivity()
        finishWasManual = true
        showFinish = true
        updateStatus()
    }

    // MARK: 计时（墙钟）

    private func beginCountdown() {
        deadline = Date().addingTimeInterval(TimeInterval(max(0, remaining)))
        running = true
        beginActivity()
        startTimer()
        updateStatus()
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncRemaining() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// 按截止时刻重算剩余时间；到点就收尾
    func syncRemaining() {
        guard running, let dl = deadline else { return }
        let seconds = Int(ceil(dl.timeIntervalSinceNow))
        remaining = max(0, seconds)
        updateStatus()
        if remaining <= 0 { finish() }
    }

    private func finish() {
        stopTimer()
        running = false
        deadline = nil
        endActivity()
        if mode == .focus {
            finishWasManual = false
            showFinish = true
            NSSound(named: "Glass")?.play()
            // 到点后不再停在「专注中 00:00」：菜单栏该隐藏、状态回到空闲
            mode = .idle
            remaining = max(1, focusMinutes) * 60
        } else if mode == .rest {
            mode = .idle
            remaining = max(1, focusMinutes) * 60
            showRestOver = true
            NSSound(named: "Ping")?.play()
        }
        updateStatus()
    }

    // MARK: App Nap

    private func beginActivity() {
        endActivity()
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep,
                      .suddenTerminationDisabled,
                      .automaticTerminationDisabled],
            reason: "番茄钟倒计时"
        )
    }

    private func endActivity() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    // MARK: 系统菜单栏

    private func ensureStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(menuClicked)
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.toolTip = "TimeFlow 番茄钟：点一下打开/切回 App"
        item.isVisible = false
        statusItem = item
    }

    @objc private func menuClicked() {
        onMenuBarClick?()
    }

    /// 系统菜单栏显示剩余时间（📖 专注 / ☕️ 休息）
    private func updateStatus() {
        if mode != .idle { ensureStatusItem() }
        guard let item = statusItem else { return }
        switch mode {
        case .idle:
            item.isVisible = false
        case .focus, .rest:
            item.isVisible = true
            let icon = mode == .focus ? "📖" : "☕️"
            item.button?.title = "\(icon) \(clockTextFromSeconds(remaining))"
        }
    }
}
