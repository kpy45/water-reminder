import AppKit
import Darwin

let previewNotification = Notification.Name("local.water-reminder.yushi.preview")
var instanceLock: Int32 = -1

func acquireInstanceLock() -> Bool {
    let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.water-reminder.yushi", isDirectory: true)
    do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return false }
    instanceLock = Darwin.open(folder.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    return instanceLock >= 0 && flock(instanceLock, LOCK_EX | LOCK_NB) == 0
}

struct Schedule {
    var next: Date
    var snooze: Date?
    var enabled = true
    init(now: Date) { next = Self.boundary(now) }
    static func boundary(_ date: Date) -> Date {
        Calendar.current.nextDate(after: date, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime)!
    }
    mutating func poll(_ now: Date) -> Bool {
        guard enabled else { return false }
        let due = now >= next || (snooze.map { now >= $0 } ?? false)
        if now >= next { next = Self.boundary(now) }
        if due { snooze = nil }
        return due
    }
    mutating func postpone(_ now: Date) { snooze = now.addingTimeInterval(300) }
    mutating func setEnabled(_ value: Bool, now: Date) {
        enabled = value; snooze = nil; next = Self.boundary(now)
    }
}

struct DrinkEntry: Codable {
    let id: UUID
    let timestamp: Date
    let milliliters: Int
}

enum DrinkAction { case confirmed, manual, closed, postponed }

final class DrinkStore {
    struct Archive: Codable { let version: Int; let entries: [DrinkEntry] }
    let url: URL
    private(set) var entries: [DrinkEntry]
    private let writeData: (Data, URL) throws -> Void
    init(url: URL, writeData: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) throws {
        self.url = url
        self.writeData = writeData
        if FileManager.default.fileExists(atPath: url.path) {
            let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
            guard archive.version == 1, archive.entries.allSatisfy({ $0.milliliters > 0 && $0.milliliters <= 10000 }), Set(archive.entries.map(\.id)).count == archive.entries.count else {
                throw NSError(domain: "雨時紀錄", code: 1, userInfo: [NSLocalizedDescriptionKey: "飲水資料格式不正確，原檔已保留。"])
            }
            entries = archive.entries
        } else { entries = [] }
    }
    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("雨時", isDirectory: true).appendingPathComponent("drinks.json")
    }
    func today(_ date: Date = Date(), calendar: Calendar = .current) -> Int {
        entries.filter { calendar.isDate($0.timestamp, inSameDayAs: date) }.reduce(0) { $0 + $1.milliliters }
    }
    var total: Int { entries.reduce(0) { $0 + $1.milliliters } }
    @discardableResult func apply(_ action: DrinkAction, at date: Date = Date()) throws -> Bool {
        switch action {
        case .closed, .postponed: return false
        case .confirmed, .manual:
            var updated = entries
            updated.append(DrinkEntry(id: UUID(), timestamp: date, milliliters: 200))
            try save(updated); return true
        }
    }
    func undo() throws { guard !entries.isEmpty else { return }; try save(Array(entries.dropLast())) }
    @discardableResult func reset(confirmed: Bool) throws -> Bool {
        guard confirmed else { return false }
        try save([]); return true
    }
    private func save(_ updated: [DrinkEntry]) throws {
        let data = try JSONEncoder().encode(Archive(version: 1, entries: updated))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeData(data, url)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        entries = updated
    }
}

func drinkSelfTest() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rain-water-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("drinks.json")
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
    let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 23, minute: 59))!
    let tomorrow = day.addingTimeInterval(120)
    let store = try DrinkStore(url: url)
    precondition(store.total == 0)
    _ = try store.apply(.closed, at: day); _ = try store.apply(.postponed, at: day)
    precondition(store.total == 0 && !FileManager.default.fileExists(atPath: url.path))
    _ = try store.apply(.confirmed, at: day); _ = try store.apply(.manual, at: day)
    _ = try store.apply(.confirmed, at: tomorrow)
    precondition(store.total == 600 && store.today(day, calendar: calendar) == 400 && store.today(tomorrow, calendar: calendar) == 200)
    let reloaded = try DrinkStore(url: url)
    precondition(reloaded.total == 600 && reloaded.entries.count == 3)
    try reloaded.undo()
    precondition(reloaded.total == 400 && reloaded.today(tomorrow, calendar: calendar) == 0)
    let afterUndo = try DrinkStore(url: url)
    precondition(afterUndo.total == 400)
    let beforeCancel = try Data(contentsOf: url)
    let cancelled = try afterUndo.reset(confirmed: false)
    precondition(!cancelled && afterUndo.total == 400)
    let afterCancel = try Data(contentsOf: url)
    precondition(beforeCancel == afterCancel)
    let deniedReset = try DrinkStore(url: url, writeData: { _, _ in throw CocoaError(.fileWriteNoPermission) })
    do { _ = try deniedReset.reset(confirmed: true); preconditionFailure("重置寫入失敗應回報") } catch { }
    let afterDeniedReset = try Data(contentsOf: url)
    precondition(deniedReset.total == 400 && beforeCancel == afterDeniedReset)
    let reset = try afterUndo.reset(confirmed: true)
    precondition(reset && afterUndo.total == 0 && afterUndo.today(day, calendar: calendar) == 0)
    let resetReloaded = try DrinkStore(url: url)
    precondition(resetReloaded.entries.isEmpty && resetReloaded.total == 0)
    try Data("broken".utf8).write(to: url)
    do { _ = try DrinkStore(url: url); preconditionFailure("損毀資料應拒絕載入") } catch { }
    let unchanged = try String(contentsOf: url, encoding: .utf8)
    precondition(unchanged == "broken")
    let blocked = folder.appendingPathComponent("blocked")
    try Data().write(to: blocked)
    let failed = try DrinkStore(url: blocked.appendingPathComponent("drinks.json"))
    do { _ = try failed.apply(.confirmed, at: day); preconditionFailure("寫入失敗應回報") } catch { }
    precondition(failed.total == 0)
    print("PASS：飲水確認／補記、關閉及延後不計入、跨日與歷來加總、重啟持久化、撤銷、損毀保留、寫入失敗不灌水；使用隔離暫存資料。")
    print("PASS：重置確認後歸零及重載、取消不更動原檔、重置失敗保留記憶體與原檔；使用隔離暫存資料。")
}

func selfTest() {
    let now = Date(timeIntervalSince1970: 1_800_000_123)
    var s = Schedule(now: now)
    precondition(s.next > now && s.next.timeIntervalSince(now) <= 3600)
    let hour = s.next
    precondition(!s.poll(hour.addingTimeInterval(-1)))
    precondition(s.poll(hour)); precondition(!s.poll(hour))
    s.postpone(hour)
    precondition(!s.poll(hour.addingTimeInterval(299)))
    precondition(s.poll(hour.addingTimeInterval(300)))
    precondition(!s.poll(hour.addingTimeInterval(301)))
    s.setEnabled(false, now: now)
    precondition(!s.poll(now.addingTimeInterval(10000)))
    s.setEnabled(true, now: now)
    precondition(s.poll(now.addingTimeInterval(9000)))
    precondition(s.next > now.addingTimeInterval(9000))
    print("PASS：整點邊界、單次觸發、延後５分鐘、暫停、喚醒補提醒與跳過舊整點。")
    do { try drinkSelfTest() } catch { fatalError("飲水測試失敗：\(error)") }
}

final class RainView: NSView {
    struct Drop { let x: CGFloat; let speed: Double; let length: CGFloat; let phase: Double; let opacity: CGFloat }
    private let drops: [Drop] = (0..<140).map { _ in Drop(x: .random(in: 0...1.04), speed: .random(in: 420...980), length: .random(in: 24...100), phase: .random(in: 0...1), opacity: .random(in: 0.14...0.6)) }
    private var frameTimer: Timer?
    private let started = Date()
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        frameTimer?.invalidate()
        if window != nil {
            frameTimer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.needsDisplay = true }
            RunLoop.main.add(frameTimer!, forMode: .common)
        }
    }
    deinit { frameTimer?.invalidate() }
    func stop() { frameTimer?.invalidate(); frameTimer = nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.025, green: 0.085, blue: 0.12, alpha: 1).setFill(); bounds.fill()
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        NSGradient(starting: NSColor(calibratedRed: 0.08, green: 0.25, blue: 0.31, alpha: 1), ending: NSColor(calibratedRed: 0.025, green: 0.085, blue: 0.12, alpha: 1))?.draw(fromCenter: center, radius: 0, toCenter: center, radius: max(bounds.width, bounds.height) * 0.7, options: .drawsAfterEndingLocation)
        let t = Date().timeIntervalSince(started)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for d in drops {
            let cycle = bounds.height + d.length + 80
            let y = CGFloat((t * d.speed * (reduced ? 0.2 : 1) + d.phase * Double(cycle)).truncatingRemainder(dividingBy: Double(cycle))) - d.length
            let path = NSBezierPath(); path.lineWidth = 1.5
            path.move(to: NSPoint(x: d.x * bounds.width, y: y))
            path.line(to: NSPoint(x: d.x * bounds.width - 3, y: y + d.length))
            NSColor(calibratedRed: 0.66, green: 0.9, blue: 0.98, alpha: d.opacity).setStroke(); path.stroke()
        }
    }
}

final class RainWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var item: NSStatusItem!
    private var windows: [RainWindow] = []
    private var timer: Timer?
    private var schedule = Schedule(now: Date())
    private var timeItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var escapeMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var showing = false
    private var drinks: DrinkStore?
    private var drinkError: String?
    private var todayItem: NSMenuItem!
    private var totalItem: NSMenuItem!
    private var manualItem: NSMenuItem!
    private var undoItem: NSMenuItem!
    private var resetItem: NSMenuItem!
    private var totalLabels: [NSTextField] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { drinks = try DrinkStore(url: DrinkStore.defaultURL) }
        catch { drinkError = "紀錄讀取失敗，原檔已保留。"; NSLog("雨時：飲水紀錄讀取失敗。") }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "drop.fill", accessibilityDescription: "雨時喝水提醒")
        item.button?.image?.isTemplate = true
        item.button?.title = " 雨時"
        item.button?.toolTip = "每個整點，喝２００ ml 的水"
        let menu = NSMenu(); menu.delegate = self
        let title = NSMenuItem(title: "雨時・每次２００ ml", action: nil, keyEquivalent: ""); menu.addItem(title)
        timeItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); menu.addItem(timeItem)
        todayItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); menu.addItem(todayItem)
        totalItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); menu.addItem(totalItem)
        manualItem = add(menu, "補記２００ ml", #selector(manualRecord), "")
        undoItem = add(menu, "撤銷上一筆", #selector(undoRecord), "")
        resetItem = add(menu, "重置所有飲水紀錄…", #selector(resetRecords), "")
        menu.addItem(.separator())
        add(menu, "立即下場雨", #selector(show), "r")
        pauseItem = add(menu, "暫停整點提醒", #selector(toggle), "")
        menu.addItem(.separator())
        add(menu, "結束雨時", #selector(quit), "q")
        item.menu = menu
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.dismiss(); return nil }; return event
        }
        tick()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(previewRequested), name: previewNotification, object: nil)
        NSLog("雨時：待命啟動；整點提醒開啟。")
        NSLog("雨時：飲水紀錄狀態＝%@；已載入筆數＝%ld。", drinks == nil ? "讀取失敗" : "可用", drinks?.entries.count ?? 0)
    }
    func menuWillOpen(_ menu: NSMenu) { refreshTotals() }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem === manualItem { return drinks != nil }
        if menuItem === undoItem { return !(drinks?.entries.isEmpty ?? true) }
        if menuItem === resetItem { return drinks != nil }
        return true
    }
    private func refreshTotals() {
        guard todayItem != nil else { return }
        todayItem.title = drinks.map { "今日累計・\($0.today()) ml" } ?? "今日累計・無法讀取"
        totalItem.title = drinks.map { "歷來累計・\($0.total) ml" } ?? "歷來累計・無法讀取"
        manualItem.isEnabled = drinks != nil; undoItem.isEnabled = !(drinks?.entries.isEmpty ?? true)
        for field in totalLabels { field.stringValue = drinkError ?? drinks.map { "今天已喝 \($0.today()) ml・這杯喝完再加２００ ml" } ?? "紀錄暫時無法使用" }
    }
    private func record(_ action: DrinkAction) -> Bool {
        guard let drinks = drinks else { presentDrinkError(); return false }
        do { _ = try drinks.apply(action); drinkError = nil; refreshTotals(); return true }
        catch { drinkError = "紀錄儲存失敗，這杯尚未計入，請重試。"; refreshTotals(); presentDrinkError(); return false }
    }
    private func presentDrinkError() {
        if showing { NSSound.beep(); return }
        let alert = NSAlert(); alert.messageText = "飲水紀錄未儲存"; alert.informativeText = drinkError ?? "請檢查本機資料夾權限。"; alert.runModal()
    }
    @objc private func manualRecord() { _ = record(.manual) }
    @objc private func undoRecord() {
        do { try drinks?.undo(); drinkError = nil; refreshTotals() }
        catch { drinkError = "撤銷儲存失敗，原紀錄保留。"; refreshTotals(); presentDrinkError() }
    }
    @objc private func resetRecords() {
        guard let drinks = drinks else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "重置所有飲水紀錄？"
        alert.informativeText = "這會永久清除全部飲水紀錄，今日累計與歷來累計都會歸零。此動作無法復原。"
        alert.addButton(withTitle: "取消")
        let confirm = alert.addButton(withTitle: "確認重置全部紀錄"); confirm.keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        let confirmed = alert.runModal() == .alertSecondButtonReturn
        do { if try drinks.reset(confirmed: confirmed) { drinkError = nil; refreshTotals() } }
        catch { drinkError = "重置失敗，飲水紀錄尚未清除，請重試。"; refreshTotals(); presentDrinkError() }
    }
    @objc private func previewRequested() { NSLog("雨時：收到手動試播通知。"); show() }
    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key); entry.target = self; menu.addItem(entry); return entry
    }
    private func tick() {
        if schedule.poll(Date()) { show() }
        let format = DateFormatter(); format.dateFormat = "HH：mm"
        timeItem.title = schedule.enabled ? (schedule.snooze == nil ? "下次整點・" : "稍後提醒・") + format.string(from: schedule.snooze ?? schedule.next) : "整點提醒已暫停"
        refreshTotals()
    }
    @objc private func woke() { tick() }
    @objc private func screenChanged() { if showing { closeWindows(); makeWindows() } }
    @objc private func toggle() {
        schedule.setEnabled(!schedule.enabled, now: Date())
        pauseItem.title = schedule.enabled ? "暫停整點提醒" : "恢復整點提醒"; tick()
    }
    @objc private func show() {
        guard !showing else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        showing = true; makeWindows(); NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
        NSLog("雨時：已顯示雨滴提醒；視窗數＝%ld；可見視窗數＝%ld。", windows.count, windows.filter { $0.isVisible }.count)
    }
    private func label(_ text: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text); field.font = .systemFont(ofSize: size, weight: weight); field.textColor = color; field.alignment = .center; return field
    }
    private func button(_ title: String, action: Selector, primary: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action); button.bezelStyle = .rounded; button.controlSize = .large
        button.font = .systemFont(ofSize: 17); button.bezelColor = primary ? NSColor(calibratedRed: 0.68, green: 0.89, blue: 0.93, alpha: 1) : nil
        button.heightAnchor.constraint(equalToConstant: 46).isActive = true; return button
    }
    private func makeWindows() {
        for screen in NSScreen.screens {
            let window = RainWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.hidesOnDeactivate = false; window.backgroundColor = .black; window.isOpaque = true
            let rain = RainView(frame: NSRect(origin: .zero, size: screen.frame.size)); window.contentView = rain
            let pale = NSColor(calibratedRed: 0.76, green: 0.9, blue: 0.94, alpha: 1)
            let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 20
            stack.addArrangedSubview(label("停一下，聽場雨。", size: 18, color: pale))
            stack.addArrangedSubview(label("200 ml", size: min(150, screen.frame.height * 0.19), color: .white, weight: .ultraLight))
            stack.addArrangedSubview(label("該喝水囉。", size: 36, color: .white))
            stack.addArrangedSubview(label("慢慢喝，這一刻留給自己。", size: 17, color: pale))
            let tally = label("", size: 15, color: pale); totalLabels.append(tally); stack.addArrangedSubview(tally)
            let actions = NSStackView(views: [button("喝好了，繼續今天", action: #selector(done), primary: true), button("５ 分鐘後提醒", action: #selector(later))]); actions.spacing = 14
            stack.addArrangedSubview(actions)
            stack.addArrangedSubview(label("按 ESC 隨時關閉", size: 13, color: pale.withAlphaComponent(0.7)))
            stack.translatesAutoresizingMaskIntoConstraints = false; rain.addSubview(stack)
            NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: rain.centerXAnchor), stack.centerYAnchor.constraint(equalTo: rain.centerYAnchor), stack.widthAnchor.constraint(lessThanOrEqualTo: rain.widthAnchor, constant: -40)])
            let close = button("關閉 ×", action: #selector(dismiss)); close.translatesAutoresizingMaskIntoConstraints = false; rain.addSubview(close)
            NSLayoutConstraint.activate([close.trailingAnchor.constraint(equalTo: rain.trailingAnchor, constant: -28), close.topAnchor.constraint(equalTo: rain.topAnchor, constant: 28)])
            windows.append(window); window.orderFrontRegardless()
        }
        refreshTotals()
    }
    private func closeWindows() {
        for window in windows { (window.contentView as? RainView)?.stop(); window.orderOut(nil); window.close() }; windows.removeAll(); totalLabels.removeAll()
    }
    @objc private func dismiss() {
        guard showing else { return }; closeWindows(); showing = false
        if let app = previousApp, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { app.activate(options: []) }
        previousApp = nil
        NSLog("雨時：提醒已關閉。")
    }
    @objc private func done() { guard showing else { return }; if record(.confirmed) { dismiss() } }
    @objc private func later() { schedule.postpone(Date()); dismiss(); tick() }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate(); closeWindows(); if let monitor = escapeMonitor { NSEvent.removeMonitor(monitor) }
    }
}

if CommandLine.arguments.contains("--self-test") { selfTest() }
else if CommandLine.arguments.contains("--preview") {
    DistributedNotificationCenter.default().postNotificationName(previewNotification, object: nil, userInfo: nil, deliverImmediately: true)
    print("已向執行中的雨時送出試播通知。")
} else if !acquireInstanceLock() {
    print("雨時已在執行，略過重複啟動。")
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
