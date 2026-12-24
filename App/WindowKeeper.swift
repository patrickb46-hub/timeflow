import SwiftUI
import AppKit

/// 接住主窗口：
/// - 点红叉 / Cmd+W 只隐藏窗口，不退出 App（番茄钟和菜单栏倒计时继续跑）
/// - 点菜单栏计时器、点 Dock 图标时，把窗口取消最小化、取消隐藏、置顶并激活
final class WindowKeeper: NSObject, NSWindowDelegate {
    static let shared = WindowKeeper()
    weak var window: NSWindow?

    func keep(_ window: NSWindow) {
        self.window = window
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func showWindow() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard let window = window else {
            openNewWindowFallback()
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// 极端情况下 SwiftUI 没恢复出窗口（例如上次异常退出）：借「文件 → 新建窗口」重建一个
    private func openNewWindowFallback() {
        guard let mainMenu = NSApp.mainMenu else { return }
        for top in mainMenu.items {
            for item in top.submenu?.items ?? [] {
                if item.keyEquivalent == "n", let action = item.action {
                    NSApp.sendAction(action, to: item.target, from: item)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        if let window = self.window {
                            window.makeKeyAndOrderFront(nil)
                        }
                    }
                    return
                }
            }
        }
    }
}

/// 把 SwiftUI 的窗口交给 WindowKeeper
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                WindowKeeper.shared.keep(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowKeeper.shared.showWindow()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--debug-log") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            var text = "windows=\(NSApp.windows.count) hidden=\(NSApp.isHidden) policy=\(NSApp.activationPolicy().rawValue) active=\(NSApp.isActive)\n"
            for window in NSApp.windows {
                text += "  win class=\(type(of: window)) visible=\(window.isVisible) mini=\(window.isMiniaturized) frame=\(window.frame) title=\(window.title)\n"
            }
            FileHandle.standardError.write(Data(text.utf8))
        }
    }
}
