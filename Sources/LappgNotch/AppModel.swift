// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import Observation

/// Nội dung của khung mở rộng.
enum Panel: Equatable {
    case dashboard
    case alert(ClaudeAlert)
    case notice(SystemNotice)
    /// Chỉ có dòng HUD; dùng cho màn hình không có notch vì ở đó không có dạng thu gọn.
    case hud
}

enum DashboardTab { case overview, history, network }

@MainActor @Observable
final class AppModel {
    private(set) var snapshot = SystemSnapshot()
    private(set) var cpuHistory: [Double] = []
    private(set) var gpuHistory: [Double] = []
    private(set) var memoryHistory: [Double] = []
    private(set) var downHistory: [Double] = []
    private(set) var upHistory: [Double] = []
    private(set) var network = NetworkStatus()
    private(set) var focus: FocusStatus = .unavailable
    private(set) var sessions: [ClaudeSession] = []
    private(set) var alerts: [ClaudeAlert] = []
    private(set) var isHookInstalled = false
    private(set) var hookError: String?
    private(set) var hasHermes = false
    private(set) var isHermesConnected = false
    private(set) var isChangingHermes = false
    private(set) var hermesError: String?
    private(set) var serverError: String?
    private(set) var remotes: [RemoteHost] = []
    private(set) var remoteStates: [RemoteHost.ID: RemoteTunnel.State] = [:]
    /// Máy đang được cài hoặc gỡ hook.
    private(set) var changingRemote: String?
    private(set) var remoteMessage: String?

    /// Giữ bảng luôn mở, không cần rê chuột.
    var isPinned = AppModel.preference("isPinned", default: false) {
        didSet { UserDefaults.standard.set(isPinned, forKey: "isPinned") }
    }
    /// Màn hình hiện tại có notch thật (nền đen) hay dùng khung nổi theo giao diện hệ thống.
    var isOnNotch = true
    var notchSize = CGSize.zero

    var alwaysShowCompact = AppModel.preference("alwaysShowCompact", default: true) {
        didSet { UserDefaults.standard.set(alwaysShowCompact, forKey: "alwaysShowCompact") }
    }
    var playsSound = AppModel.preference("playsSound", default: true) {
        didSet { UserDefaults.standard.set(playsSound, forKey: "playsSound") }
    }
    var alertsOnTaskCompleted = AppModel.preference("alertsOnTaskCompleted", default: true) {
        didSet { UserDefaults.standard.set(alertsOnTaskCompleted, forKey: "alertsOnTaskCompleted") }
    }
    /// Lượt ngắn hơn số giây này xong thì không thông báo.
    var minimumTurnSeconds = UserDefaults.standard.integer(forKey: "minimumTurnSeconds") {
        didSet { UserDefaults.standard.set(minimumTurnSeconds, forKey: "minimumTurnSeconds") }
    }

    var showsVolumeHUD = AppModel.preference("showsVolumeHUD", default: true) {
        didSet { UserDefaults.standard.set(showsVolumeHUD, forKey: "showsVolumeHUD") }
    }
    var showsBrightnessHUD = AppModel.preference("showsBrightnessHUD", default: true) {
        didSet { UserDefaults.standard.set(showsBrightnessHUD, forKey: "showsBrightnessHUD") }
    }
    var showsPowerHUD = AppModel.preference("showsPowerHUD", default: true) {
        didSet { UserDefaults.standard.set(showsPowerHUD, forKey: "showsPowerHUD") }
    }

    var showsNetworkHUD = AppModel.preference("showsNetworkHUD", default: true) {
        didSet { UserDefaults.standard.set(showsNetworkHUD, forKey: "showsNetworkHUD") }
    }
    /// Mặc định tắt: đây là lúc duy nhất app tự gửi yêu cầu ra Internet.
    var checksInternet = AppModel.preference("checksInternet", default: false) {
        didSet {
            UserDefaults.standard.set(checksInternet, forKey: "checksInternet")
            networkMonitor?.checksInternet = checksInternet
        }
    }

    /// Chặn phím âm lượng, độ sáng để HUD của macOS không hiện. Mặc định tắt vì cần quyền Accessibility.
    var replacesSystemHUD = AppModel.preference("replacesSystemHUD", default: false) {
        didSet {
            UserDefaults.standard.set(replacesSystemHUD, forKey: "replacesSystemHUD")
            if replacesSystemHUD { MediaKeyInterceptor.requestPermission() }
            syncMediaKeys()
        }
    }
    private(set) var isInterceptingKeys = false
    /// Hiện thông báo của mọi app ở notch thay cho banner của macOS. Mặc định tắt vì cần quyền Accessibility.
    var replacesSystemNotifications = AppModel.preference("replacesSystemNotifications", default: false) {
        didSet {
            UserDefaults.standard.set(replacesSystemNotifications, forKey: "replacesSystemNotifications")
            if replacesSystemNotifications { MediaKeyInterceptor.requestPermission() } else { notices.removeAll() }
            syncNotifications()
        }
    }
    private(set) var isInterceptingNotifications = false
    private(set) var notices = NoticeQueue()
    private(set) var history = NoticeHistory()
    var tab = DashboardTab.overview
    var hidesInFullScreen = AppModel.preference("hidesInFullScreen", default: false) {
        didSet { UserDefaults.standard.set(hidesInFullScreen, forKey: "hidesInFullScreen") }
    }
    var showsMusic = AppModel.preference("showsMusic", default: true) {
        didSet { UserDefaults.standard.set(showsMusic, forKey: "showsMusic") }
    }
    var usesShelf = AppModel.preference("usesShelf", default: true) {
        didSet { UserDefaults.standard.set(usesShelf, forKey: "usesShelf") }
    }

    let music = MusicMonitor()
    let networkTools = NetworkTools()
    private(set) var shelf = Shelf(
        bookmarks: UserDefaults.standard.array(forKey: "shelfBookmarks") as? [Data] ?? []
    )
    /// Đang kéo tệp gần notch.
    var isDraggingFile = false

    let updates = UpdateModel()
    /// Mở cửa sổ Cài đặt, nơi có nút cập nhật.
    @ObservationIgnored var showSettings: (() -> Void)?
    private static let updateNoticeID = "lappgnotch-update"

    private(set) var hud: HUDEvent?
    /// NotchController giữ nguyên giá trị này khi khung đang đóng, để nội dung không đổi giữa chừng.
    var panel = Panel.dashboard

    var currentAlert: ClaudeAlert? { alerts.first }

    private var store = ClaudeSessionStore()
    private let sampler = SystemSampler()
    private let installer = HookInstaller()
    private let hermes = HermesInstaller()
    private var server: HookServer?
    private var tunnels: [RemoteHost.ID: (server: HookServer, tunnel: RemoteTunnel)] = [:]
    private var sampling: Task<Void, Never>?
    private var hudMonitor: HUDMonitor?
    private var networkMonitor: NetworkMonitor?
    private var hudTimer: Task<Void, Never>?
    private let mediaKeys = MediaKeyInterceptor()
    private let notifications = NotificationInterceptor()

    private static func preference(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }

    func start() {
        refreshHookStatus()
        if installer.needsUpdate { setHookInstalled(true) }
        if hermes.needsUpdate { try? hermes.writeFiles() } // có hiệu lực từ lần Hermes khởi động sau
        do {
            server = try HookServer(path: HookInstaller.defaultSocketPath) { [weak self] event in
                // DispatchQueue.main giữ đúng thứ tự sự kiện; Task riêng lẻ thì không đảm bảo.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(event) } }
            }
        } catch {
            serverError = tr("Không mở được kênh nhận thông báo: \(error)", "The notification channel could not be opened: \(error)")
        }

        startRemotes()

        hudMonitor = HUDMonitor { [weak self] event in self?.show(event) }
        mediaKeys.monitor = hudMonitor
        let monitor = NetworkMonitor(checksInternet: checksInternet) { [weak self] status in
            self?.network = status
            self?.networkTools.refresh()
        } onEvent: { [weak self] event in
            guard let self else { return }
            show(.network(event))
            networkTools.runScripts(for: event, status: network)
        }
        networkMonitor = monitor
        network = monitor.status
        networkTools.start()
        syncMediaKeys()
        music.start()
        notifications.onNotice = { [weak self] notice in
            self?.notices.add(notice)
            self?.history.add(.app(notice))
        }
        notifications.isShowing = { [weak self] id in self?.notices.items.contains { $0.id == id } ?? false }
        syncNotifications()

        updates.onFound = { [weak self] release in
            let notice = SystemNotice(
                id: Self.updateNoticeID, app: "LappgNotch",
                title: tr("Có bản \(release.version)", "Version \(release.version) is available"),
                body: tr("Bấm để xem và cập nhật", "Click to see what's new and update")
            )
            self?.notices.add(notice)
            self?.history.add(.app(notice))
        }
        updates.schedule()

        sampling = Task { [weak self, sampler] in
            while !Task.isCancelled {
                let snapshot = await sampler.sample()
                let focus = await Task.detached { FocusReader().read() }.value
                guard let self else { return }
                apply(snapshot, focus: focus)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        sampling?.cancel()
        server?.stop()
        for id in tunnels.keys { closeTunnel(id) }
        mediaKeys.stop()
        notifications.stop()
    }

    private func apply(_ new: SystemSnapshot, focus newFocus: FocusStatus) {
        snapshot = new
        if let cpu = new.cpu { cpuHistory = (cpuHistory + [cpu]).suffix(HistoryBars.capacity) }
        if let gpu = new.gpu { gpuHistory = (gpuHistory + [gpu]).suffix(HistoryBars.capacity) }
        if let memory = new.memory { memoryHistory = (memoryHistory + [memory.fraction]).suffix(HistoryBars.capacity) }
        if let rate = new.network {
            downHistory = (downHistory + [rate.downBytesPerSecond]).suffix(HistoryBars.capacity)
            upHistory = (upHistory + [rate.upBytesPerSecond]).suffix(HistoryBars.capacity)
        }
        if focus != newFocus { focus = newFocus }
        store.prune()
        updateSessions()
        if tab == .network { networkTools.refresh() }
        syncMediaKeys() // quyền có thể vừa được cấp hoặc thu hồi
        syncNotifications()
    }

    private func syncMediaKeys() {
        let active = mediaKeys.sync(enabled: replacesSystemHUD)
        if active != isInterceptingKeys { isInterceptingKeys = active }
    }

    private func syncNotifications() {
        let active = notifications.sync(enabled: replacesSystemNotifications)
        if active != isInterceptingNotifications { isInterceptingNotifications = active }
    }

    // MARK: Thông báo của app khác

    func open(_ notice: SystemNotice) {
        if notice.id == Self.updateNoticeID {
            dismissNotice(notice.id)
            showSettings?()
            return
        }
        // Banner còn thì bấm hộ để tới đúng chỗ (đúng cuộc trò chuyện, đúng email); hết rồi thì chỉ mở app.
        if !notifications.open(notice.id), let url = AppLookup.url(named: notice.app) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        dismissNotice(notice.id)
    }

    func open(_ entry: NoticeHistory.Entry) {
        switch entry.source {
        case let .agent(alert): open(alert.origin)
        case let .app(notice): open(notice)
        }
    }

    func markHistoryRead() { if history.unreadCount > 0 { history.markAllRead() } }
    func removeFromHistory(_ id: NoticeHistory.Entry.ID) { history.remove(id) }
    func clearHistory() { history.removeAll() }

    func dismissNotice(_ id: SystemNotice.ID) { notices.remove(id) }

    // MARK: Mạng

    /// Mở một trang HTTP để mạng chuyển hướng sang trang đăng nhập của nó.
    func openLoginPage() { NSWorkspace.shared.open(URL(string: "http://captive.apple.com")!) }

    // MARK: Khay tệp

    func addToShelf(_ urls: [URL]) { shelf.add(urls); saveShelf() }
    func removeFromShelf(_ id: Shelf.Item.ID) { shelf.remove(id); saveShelf() }
    func clearShelf() { shelf.removeAll(); saveShelf() }

    private func saveShelf() { UserDefaults.standard.set(shelf.bookmarks, forKey: "shelfBookmarks") }

    // MARK: HUD

    private func show(_ event: HUDEvent) {
        let (isEnabled, seconds) = switch event {
        case .volume: (showsVolumeHUD, 1.5)
        case .brightness: (showsBrightnessHUD, 1.5)
        case .pluggedIn, .unplugged: (showsPowerHUD, 3.0)
        case .lowBattery: (showsPowerHUD, 6.0)
        case .network(.disconnected), .network(.needsLogin), .network(.noInternet): (showsNetworkHUD, 5.0)
        case .network: (showsNetworkHUD, 2.5)
        }
        guard isEnabled else { return }
        hud = event
        hudTimer?.cancel()
        hudTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hud = nil
        }
    }

    // MARK: Phiên Claude và Hermes

    private func receive(_ event: ClaudeEvent) {
        let alert = store.handle(event)
        updateSessions()
        // Người dùng đã trả lời ở phiên đó rồi: lời nhắc cũ hết ý nghĩa.
        let waiting = Set(sessions.filter(\.isWaiting).map(\.id))
        alerts.removeAll { $0.kind == .needsInput && !waiting.contains($0.sessionID) }
        if let alert, shouldPresent(alert) { enqueue(alert) }
    }

    private func updateSessions() {
        let latest = store.sessions
        if latest != sessions { sessions = latest }
    }

    private func shouldPresent(_ alert: ClaudeAlert) -> Bool {
        switch alert.kind {
        case .taskCompleted: alertsOnTaskCompleted
        case .done: (alert.turnDuration ?? .infinity) >= Double(minimumTurnSeconds)
        case .needsInput, .failed, .info: true
        }
    }

    private func enqueue(_ alert: ClaudeAlert) {
        // Mỗi phiên chỉ giữ một thông báo cho mỗi loại, nhờ vậy hàng đợi không dồn lại.
        alerts.removeAll { $0.sessionID == alert.sessionID && $0.kind == alert.kind }
        if alert.kind == .needsInput {
            alerts.insert(alert, at: 0)
        } else {
            alerts.append(alert)
        }
        history.add(.agent(alert))
        playSound(for: alert.kind)
    }

    private func playSound(for kind: ClaudeAlert.Kind) {
        if case .on = focus { return }
        guard playsSound else { return }
        let name: String? = switch kind {
        case .needsInput: "Ping"
        case .done: "Glass"
        case .failed: "Basso"
        case .taskCompleted, .info: nil
        }
        if let name { NSSound(named: name)?.play() }
    }

    /// Quay lại nơi phiên đang chạy. Trả về false khi không biết phiên ở đâu.
    @discardableResult
    func open(_ origin: SessionOrigin?) -> Bool {
        switch origin {
        case let origin? where origin.conversationURL != nil:
            return NSWorkspace.shared.open(origin.conversationURL!)
        case let .app(bundleID)?:
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
            return true
        default:
            return false
        }
    }

    func dismiss(_ id: ClaudeAlert.ID) { alerts.removeAll { $0.id == id } }

    func sendTestAlert() {
        enqueue(ClaudeAlert(
            kind: .done, sessionID: "test", project: "LappgNotch",
            title: tr("Claude đã xong", "Claude finished"), message: tr("Đây là thông báo thử", "This is a test notification"), turnDuration: 83
        ))
    }

    // MARK: Máy khác qua SSH

    private func startRemotes() {
        if let data = UserDefaults.standard.data(forKey: "remoteHosts") {
            remotes = (try? JSONDecoder().decode([RemoteHost].self, from: data)) ?? []
        }
        remotes.forEach(openTunnel)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tunnels.values.forEach { $0.tunnel.reconnect() } }
        }
    }

    private func saveRemotes() { UserDefaults.standard.set(try? JSONEncoder().encode(remotes), forKey: "remoteHosts") }

    /// Cài hook trên máy kia rồi giữ kết nối. Trả về false khi địa chỉ không hợp lệ.
    func addRemote(_ destination: String) -> Bool {
        remoteMessage = nil
        guard let host = RemoteHost(destination: destination) else {
            remoteMessage = tr("Địa chỉ không hợp lệ. Nhập như sau lệnh ssh, ví dụ user@10.0.0.5.", "Invalid address. Type what you would put after ssh, for example user@10.0.0.5.")
            return false
        }
        guard !remotes.contains(where: { $0.name == host.name }) else {
            remoteMessage = tr("Máy \(host.name) đã có trong danh sách.", "\(host.name) is already in the list.")
            return false
        }
        changingRemote = host.name
        Task {
            let result = await Task.detached { Result { try RemoteInstaller(host: host).install() } }.value
            changingRemote = nil
            switch result {
            case let .success(installed):
                remotes.append(host)
                saveRemotes()
                openTunnel(host)
                remoteMessage = tr("Đã cài cho \(installed.agents.map(\.name).joined(separator: " và ")) trên \(host.name). ", "Set up \(installed.agents.map(\.name).joined(separator: " and ")) on \(host.name). ")
                    + (installed.hermesError.map { tr("Chưa nối được Hermes: \($0)", "Hermes could not be connected: \($0)") }
                        ?? tr("Phiên đang mở ở đó có thể cần khởi động lại.", "Sessions already open there may need a restart."))
            case let .failure(error):
                remoteMessage = "\(host.name): \(error.localizedDescription)"
            }
        }
        return true
    }

    func removeRemote(_ host: RemoteHost) {
        remoteMessage = nil
        changingRemote = host.name
        closeTunnel(host.id)
        store.removeSessions(host: host.name)
        updateSessions()
        Task {
            let result = await Task.detached { Result { try RemoteInstaller(host: host).uninstall() } }.value
            changingRemote = nil
            remotes.removeAll { $0.id == host.id }
            saveRemotes()
            if case let .failure(error) = result {
                remoteMessage = tr("Đã bỏ \(host.name) khỏi danh sách nhưng chưa gỡ được hook trên đó: \(error.localizedDescription)", "\(host.name) was removed from the list, but its hooks could not be removed: \(error.localizedDescription)")
            }
        }
    }

    func reconnectRemote(_ host: RemoteHost) { tunnels[host.id]?.tunnel.reconnect() }

    private func openTunnel(_ host: RemoteHost) {
        // Mỗi máy một socket riêng, nên nguồn của sự kiện do app biết chứ không do máy kia tự khai.
        let path = (HookInstaller.defaultSocketPath as NSString).deletingLastPathComponent + "/remote-\(host.id).sock"
        do {
            let server = try HookServer(path: path, host: host.name) { [weak self] event in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(event) } }
            }
            let tunnel = RemoteTunnel(host: host, localSocket: path) { [weak self] state in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.remoteChanged(host, state) } }
            }
            tunnels[host.id] = (server, tunnel)
            tunnel.start()
        } catch {
            remoteStates[host.id] = .failed(tr("Không mở được kênh nhận thông báo: \(error)", "The notification channel could not be opened: \(error)"), retries: false)
        }
    }

    private func closeTunnel(_ id: RemoteHost.ID) {
        guard let (server, tunnel) = tunnels.removeValue(forKey: id) else { return }
        tunnel.stop()
        server.stop()
        remoteStates[id] = nil
    }

    private func remoteChanged(_ host: RemoteHost, _ state: RemoteTunnel.State) {
        guard tunnels[host.id] != nil else { return }
        // Rớt một nhịp thì giữ phiên; nối lại vẫn hỏng thì bỏ, kẻo notch báo "đang chạy" mãi.
        if case .failed = state, remoteStates[host.id] == .connecting {
            store.removeSessions(host: host.name)
            updateSessions()
        }
        remoteStates[host.id] = state
    }

    // MARK: Hook

    func refreshHookStatus() {
        isHookInstalled = installer.isInstalled
        hasHermes = hermes.isAvailable
        isHermesConnected = hermes.isInstalled
    }

    /// Lệnh `hermes` chạy vài giây nên phải ở ngoài main thread.
    func setHermesConnected(_ connect: Bool) {
        guard !isChangingHermes else { return }
        isChangingHermes = true
        hermesError = nil
        Task { [hermes] in
            let result = await Task.detached { Result { try connect ? hermes.install() : hermes.uninstall() } }.value
            if case let .failure(error) = result { hermesError = error.localizedDescription }
            isChangingHermes = false
            refreshHookStatus()
        }
    }

    func setHookInstalled(_ install: Bool) {
        do {
            hookError = nil
            if install { try installer.install() } else { try installer.uninstall() }
        } catch {
            hookError = error.localizedDescription
        }
        refreshHookStatus()
    }
}
