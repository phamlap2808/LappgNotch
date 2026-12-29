// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import SwiftUI

@main
struct LappgNotchApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("LappgNotch", systemImage: "gauge.with.dots.needle.50percent") {
            MenuContent(model: delegate.model, openSettings: delegate.showSettings)
        }
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel
    let openSettings: () -> Void

    var body: some View {
        Toggle(tr("Mở bảng theo dõi", "Keep panel open"), isOn: $model.isPinned)
        Toggle(tr("Luôn hiện ở notch", "Always show in the notch"), isOn: $model.alwaysShowCompact)
        Divider()
        if let release = model.updates.release {
            Button(tr("Cập nhật lên bản \(release.version)…", "Update to \(release.version)…"), action: openSettings)
        } else {
            Button(tr("Kiểm tra bản mới…", "Check for updates…")) {
                openSettings()
                Task { await model.updates.check() }
            }
        }
        Button(tr("Cài đặt…", "Settings…"), action: openSettings).keyboardShortcut(",")
        Button(tr("Thoát LappgNotch", "Quit LappgNotch")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var notch: NotchController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        // Hai bản cùng chạy sẽ giành nhau socket của hook.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        model.showSettings = { [weak self] in self?.showSettings() }
        model.start()
        notch = NotchController(model: model)

        let key = "didShowWelcome"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            showSettings()
        }
    }

    /// `open -a LappgNotch tệp` hoặc kéo tệp vào biểu tượng app: cho vào khay.
    func application(_: NSApplication, open urls: [URL]) {
        if model.usesShelf { model.addToShelf(urls.filter(\.isFileURL)) }
    }

    func applicationWillTerminate(_: Notification) { model.stop() }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = tr("Cài đặt LappgNotch", "LappgNotch Settings")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        model.refreshHookStatus()
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
