import AppKit
import QuartzCore

private let productName = "流光"
private let white = NSColor(srgbRed: 0.94, green: 0.96, blue: 1, alpha: 1)
private let muted = NSColor(srgbRed: 0.64, green: 0.70, blue: 0.78, alpha: 1)
private let accent = NSColor(srgbRed: 0.41, green: 0.83, blue: 0.79, alpha: 1)

private func symbol(_ name: String, label: String, size: CGFloat = 17) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: label)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}

private func textLabel(_ value: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
    let label = NSTextField(labelWithString: value)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.lineBreakMode = .byTruncatingMiddle
    return label
}

final class PlayerWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        if styleMask.contains(.fullScreen) { toggleFullScreen(sender) }
    }
}

final class SeekSlider: NSSlider {
    var trackingEnded: (() -> Void)?
    private(set) var isTracking = false

    override func mouseDown(with event: NSEvent) {
        isTracking = true
        super.mouseDown(with: event)
        isTracking = false
        trackingEnded?()
    }
}

final class Stage: NSView {
    var onOpen: ((URL) -> Void)?
    var onMotion: ((NSPoint) -> Void)?
    var onDoubleClick: (() -> Void)?
    private var mouseArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let mouseArea { removeTrackingArea(mouseArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        mouseArea = area
    }

    override func mouseMoved(with event: NSEvent) { onMotion?(convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        firstURL(in: sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = firstURL(in: sender) else { return false }
        onOpen?(url)
        return true
    }

    private func firstURL(in sender: any NSDraggingInfo) -> URL? {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true])?.first as? URL
    }
}

final class PlayerApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let stage = Stage()
    private let idleView = NSView()
    private let video = NSView()
    private let controls = NSVisualEffectView()
    private let overlayTitle = textLabel("", size: 13, color: white, weight: .medium)
    private let status = textLabel("拖入视频，或打开文件", size: 14, color: muted)
    private let currentTime = textLabel("0:00", size: 11, color: white)
    private let remainingTime = textLabel("−0:00", size: 11, color: muted)
    private let timeline = SeekSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let volume = NSSlider(value: 80, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let playButton = NSButton(frame: .zero)
    private let muteButton = NSButton(frame: .zero)
    private let subtitleButton = NSButton(frame: .zero)
    private let audioButton = NSButton(frame: .zero)
    private let fullScreenButton = NSButton(frame: .zero)

    private var window: PlayerWindow!
    private var engine: OpaquePointer?
    private var videoLayer: VideoLayer?
    private var media: URL?
    private var pendingOpen: URL?
    private var updateTimer: Timer?
    private var fadeTimer: Timer?
    private var menuIsOpen = false
    private var hasLoaded = false
    private var lastDuration = 0.0
    private var shortcutMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        buildWindow()
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        if let pendingOpen {
            self.pendingOpen = nil
            openVideo(pendingOpen)
        } else {
            showPlayer()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window == nil { pendingOpen = url } else { openVideo(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showPlayer() }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(menuItem("打开文件…", #selector(openPanel)))
        return menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
        fadeTimer?.invalidate()
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        videoLayer?.detach()
        if let engine { lp_destroy(engine) }
    }

    func windowWillClose(_ notification: Notification) {
        clearMedia()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        videoLayer?.contentsScale = window.backingScaleFactor
        stage.layer?.contentsScale = window.backingScaleFactor
    }

    func windowDidEnterFullScreen(_ notification: Notification) { updateFullScreenButton() }
    func windowDidExitFullScreen(_ notification: Notification) { updateFullScreenButton() }

    private func menuItem(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    private func installMenus() {
        let bar = NSMenu()
        func add(_ title: String, items: [NSMenuItem]) -> NSMenu {
            let container = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach { menu.addItem($0) }
            container.submenu = menu
            bar.addItem(container)
            return menu
        }

        _ = add(productName, items: [
            menuItem("关于流光", #selector(about)),
            .separator(),
            NSMenuItem(title: "隐藏流光", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            .separator(),
            NSMenuItem(title: "退出流光", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        ])
        _ = add("文件", items: [
            menuItem("打开文件…", #selector(openPanel), key: "o"),
            .separator(),
            NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        ])
        let full = menuItem("进入或退出全屏", #selector(toggleFullScreen), key: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        _ = add("播放", items: [
            menuItem("播放或暂停", #selector(togglePause)),
            menuItem("后退 10 秒", #selector(skipBack)),
            menuItem("前进 10 秒", #selector(skipForward)),
            menuItem("上一帧  ,", #selector(previousFrame)),
            menuItem("下一帧  .", #selector(nextFrame)),
            .separator(),
            full
        ])
        _ = add("字幕", items: [menuItem("载入字幕文件…", #selector(openSubtitle))])
        NSApp.windowsMenu = add("窗口", items: [
            NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        ])
        NSApp.mainMenu = bar
    }

    private func buildWindow() {
        window = PlayerWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = productName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 510, height: 300)
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        window.contentView = stage
        window.center()

        stage.onOpen = { [weak self] in self?.openVideo($0) }
        stage.onMotion = { [weak self] position in
            if position.y < 132 { self?.showControls() }
        }
        stage.onDoubleClick = { [weak self] in
            guard let self, self.media != nil else { return }
            self.toggleFullScreen()
        }
        video.wantsLayer = true
        video.layer?.backgroundColor = NSColor.black.cgColor
        fill(video, in: stage)
        video.isHidden = true

        buildIdleView()
        buildControls()
    }

    private func fill(_ child: NSView, in parent: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
    }

    private func buildIdleView() {
        idleView.wantsLayer = true
        let gradient = CAGradientLayer()
        gradient.colors = [
            NSColor(srgbRed: 0.025, green: 0.042, blue: 0.066, alpha: 1).cgColor,
            NSColor(srgbRed: 0.045, green: 0.095, blue: 0.12, alpha: 1).cgColor,
            NSColor(srgbRed: 0.04, green: 0.057, blue: 0.077, alpha: 1).cgColor
        ]
        gradient.startPoint = CGPoint(x: 0.04, y: 0.12)
        gradient.endPoint = CGPoint(x: 0.94, y: 0.96)
        idleView.layer = gradient
        fill(idleView, in: stage)

        let mark = NSImageView(image: symbol("play.circle", label: "", size: 59) ?? NSImage())
        mark.contentTintColor = accent
        mark.setAccessibilityElement(false)
        let name = textLabel(productName, size: 42, color: white, weight: .semibold)
        status.alignment = .center
        let open = NSButton(title: "打开文件…", target: self, action: #selector(openPanel))
        open.bezelStyle = .rounded
        open.controlSize = .large
        let prompt = NSStackView(views: [mark, name, status, open])
        prompt.orientation = .vertical
        prompt.alignment = .centerX
        prompt.spacing = 13
        prompt.setCustomSpacing(23, after: status)
        prompt.translatesAutoresizingMaskIntoConstraints = false
        idleView.addSubview(prompt)
        NSLayoutConstraint.activate([
            prompt.centerXAnchor.constraint(equalTo: idleView.centerXAnchor),
            prompt.centerYAnchor.constraint(equalTo: idleView.centerYAnchor, constant: -8),
            status.widthAnchor.constraint(lessThanOrEqualTo: idleView.widthAnchor, constant: -70)
        ])
    }

    private func configureIcon(_ button: NSButton, _ name: String, _ label: String, _ action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = white
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        setIcon(button, name, label)
    }

    private func setIcon(_ button: NSButton, _ name: String, _ label: String) {
        guard button.toolTip != label else { return }
        button.image = symbol(name, label: label)
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    private func buildControls() {
        overlayTitle.translatesAutoresizingMaskIntoConstraints = false
        overlayTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        controls.material = .hudWindow
        controls.blendingMode = .withinWindow
        controls.state = .active
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 15
        controls.layer?.masksToBounds = true
        controls.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(controls)
        controls.isHidden = true

        configureIcon(playButton, "pause.fill", "暂停", #selector(togglePause))
        configureIcon(muteButton, "speaker.wave.2", "静音", #selector(toggleMute))
        configureIcon(subtitleButton, "captions.bubble", "字幕", #selector(showSubtitles))
        configureIcon(audioButton, "waveform", "音轨", #selector(showAudio))
        configureIcon(fullScreenButton, "arrow.up.left.and.arrow.down.right", "全屏", #selector(toggleFullScreen))

        timeline.sliderType = .linear
        timeline.controlSize = .small
        timeline.target = self
        timeline.action = #selector(seekToSlider)
        timeline.isContinuous = false
        timeline.setAccessibilityLabel("播放进度")
        timeline.setContentHuggingPriority(.defaultLow, for: .horizontal)
        timeline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeline.trackingEnded = { [weak self] in self?.scheduleFade() }
        volume.controlSize = .small
        volume.target = self
        volume.action = #selector(changeVolume)
        volume.setAccessibilityLabel("音量")
        volume.widthAnchor.constraint(equalToConstant: 61).isActive = true

        for label in [currentTime, remainingTime] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        }
        remainingTime.alignment = .right

        let shortcutRow = NSStackView(views: [playButton, overlayTitle, muteButton, volume,
                                             subtitleButton, audioButton, fullScreenButton])
        shortcutRow.orientation = .horizontal
        shortcutRow.alignment = .centerY
        shortcutRow.spacing = 9
        let timeRow = NSStackView(views: [currentTime, timeline, remainingTime])
        timeRow.orientation = .horizontal
        timeRow.alignment = .centerY
        timeRow.spacing = 8

        let rows = NSStackView(views: [timeRow, shortcutRow])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 3
        rows.translatesAutoresizingMaskIntoConstraints = false
        controls.addSubview(rows)

        let centered = controls.centerXAnchor.constraint(equalTo: stage.centerXAnchor)
        let nominalWidth = controls.widthAnchor.constraint(equalToConstant: 692)
        nominalWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            centered, nominalWidth,
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: stage.leadingAnchor, constant: 22),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: stage.trailingAnchor, constant: -22),
            controls.bottomAnchor.constraint(equalTo: stage.bottomAnchor, constant: -25),
            rows.topAnchor.constraint(equalTo: controls.topAnchor, constant: 8),
            rows.bottomAnchor.constraint(equalTo: controls.bottomAnchor, constant: -8),
            rows.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: 15),
            rows.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -15),
            timeRow.widthAnchor.constraint(equalTo: rows.widthAnchor),
            shortcutRow.widthAnchor.constraint(equalTo: rows.widthAnchor)
        ])
    }

    private func showPlayer() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func prepareEngine() -> Bool {
        if engine != nil { return true }

        let bundled = Bundle.main.privateFrameworksURL?.appendingPathComponent("libmpv.2.dylib").path
        let candidates = [
            bundled,
            "/Applications/IINA.app/Contents/Frameworks/libmpv.2.dylib",
            NSHomeDirectory() + "/Applications/IINA.app/Contents/Frameworks/libmpv.2.dylib",
            "/opt/homebrew/lib/libmpv.2.dylib",
            "/usr/local/lib/libmpv.2.dylib"
        ].compactMap { $0 }
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            guard let player = lp_create(path) else {
                NSLog("libmpv initialization: %s", lp_error())
                continue
            }
            guard let layer = VideoLayer.make(), layer.attach(player) else {
                lp_destroy(player)
                continue
            }
            layer.contentsScale = window.backingScaleFactor
            video.layer = layer
            videoLayer = layer
            engine = player
            return true
        }
        return false
    }

    private func openVideo(_ url: URL) {
        guard url.isFileURL else { return }
        showPlayer()
        guard prepareEngine(), let engine else {
            showError("找不到可用的播放引擎。请确认 IINA 在「应用程序」文件夹里。")
            return
        }
        media = url
        hasLoaded = false
        lastDuration = 0
        timeline.doubleValue = 0
        timeline.isEnabled = false
        currentTime.stringValue = "0:00"
        remainingTime.stringValue = "−0:00"
        overlayTitle.stringValue = url.deletingPathExtension().lastPathComponent
        overlayTitle.toolTip = url.lastPathComponent
        idleView.isHidden = true
        video.isHidden = false
        updateTimer?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
        showControls()
        if lp_command(engine, 1, "loadfile", url.path, "replace") < 0 {
            showError("无法打开这段视频。")
            return
        }
        command("set", "pause", "no")
        command("set", "volume", String(volume.intValue))
    }

    private func clearMedia() {
        if media != nil { command("stop") }
        media = nil
        hasLoaded = false
        lastDuration = 0
        updateTimer?.invalidate()
        updateTimer = nil
        fadeTimer?.invalidate()
        fadeTimer = nil
        controls.isHidden = true
        video.isHidden = true
        idleView.isHidden = false
        overlayTitle.stringValue = ""
        overlayTitle.toolTip = nil
        status.stringValue = "拖入视频，或打开文件"
    }

    private func showError(_ message: String) {
        clearMedia()
        status.stringValue = message
    }

    private func refresh() {
        guard let engine, media != nil else { return }
        var event = lp_event(engine)
        var loadFailed = false
        while event.type != 0 {
            switch event.type {
            case 6: hasLoaded = false
            case 8:
                hasLoaded = true
                loadFailed = false
            case 7 where event.reason == 4: loadFailed = true
            case 5 where event.reply == 1 && event.error < 0: loadFailed = true
            default: break
            }
            event = lp_event(engine)
        }
        if loadFailed && flag("idle-active", default: true) {
            showError("无法播放这段视频。请检查文件是否完整，或试试其他文件。")
            return
        }
        guard hasLoaded else { return }
        lastDuration = max(0, number("duration"))
        timeline.isEnabled = lastDuration > 0
        let elapsed = max(0, number("time-pos"))
        if !timeline.isTracking {
            timeline.doubleValue = lastDuration > 0 ? min(elapsed / lastDuration, 1) : 0
        }
        currentTime.stringValue = timeLabel(elapsed)
        remainingTime.stringValue = "−" + timeLabel(max(0, lastDuration - elapsed))
        let paused = flag("pause") || flag("eof-reached")
        setIcon(playButton, paused ? "play.fill" : "pause.fill", paused ? "播放" : "暂停")
        let muted = flag("mute")
        setIcon(muteButton, muted ? "speaker.slash" : "speaker.wave.2", muted ? "取消静音" : "静音")
    }

    private func timeLabel(_ time: Double) -> String {
        guard time.isFinite, time < Double(Int32.max) else { return "0:00" }
        let seconds = Int(max(0, time))
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func command(_ first: String, _ second: String? = nil, _ third: String? = nil) {
        guard let engine else { return }
        first.withCString { a in
            (second ?? "").withCString { b in
                (third ?? "").withCString { c in
                    _ = lp_command(engine, 0, a, second == nil ? nil : b, third == nil ? nil : c)
                }
            }
        }
    }

    private func number(_ key: String) -> Double {
        guard let engine else { return 0 }
        let value = lp_number(engine, key, 0)
        return value.isFinite ? value : 0
    }

    private func flag(_ key: String, default defaultValue: Bool = false) -> Bool {
        guard let engine else { return defaultValue }
        return lp_flag(engine, key, defaultValue ? 1 : 0) != 0
    }

    private func string(_ key: String) -> String? {
        guard let engine, let value = lp_string(engine, key) else { return nil }
        defer { free(value) }
        return String(validatingCString: value)
    }

    private func showControls() {
        guard media != nil else { return }
        controls.isHidden = false
        scheduleFade()
    }

    private func scheduleFade() {
        fadeTimer?.invalidate()
        guard media != nil else { return }
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
            guard let self else { return }
            let point = self.controls.convert(self.window.mouseLocationOutsideOfEventStream, from: nil)
            if self.menuIsOpen || self.timeline.isTracking || self.controls.bounds.contains(point) {
                self.scheduleFade()
            } else {
                self.controls.isHidden = true
            }
        }
    }

    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: productName])
    }

    @objc private func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "打开"
        showPlayer()
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let url = panel.url { self?.openVideo(url) }
        }
    }

    @objc private func openSubtitle() {
        guard media != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = media?.deletingLastPathComponent()
        panel.prompt = "载入字幕"
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let path = panel.url?.path { self?.command("sub-add", path, "select") }
        }
    }

    @objc private func togglePause() {
        guard media != nil else { return }
        if flag("eof-reached") {
            command("seek", "0", "absolute+exact")
            command("set", "pause", "no")
        } else {
            command("cycle", "pause")
        }
        showControls()
    }

    @objc private func previousFrame() { stepFrame(backward: true) }
    @objc private func nextFrame() { stepFrame(backward: false) }

    private func stepFrame(backward: Bool) {
        guard media != nil else { return }
        command(backward ? "frame-back-step" : "frame-step")
        showControls()
    }

    @objc private func skipBack() { skip(-10) }
    @objc private func skipForward() { skip(10) }

    private func skip(_ seconds: Int) {
        guard media != nil else { return }
        command("seek", String(seconds), "relative+exact")
        showControls()
    }

    @objc private func seekToSlider() {
        guard lastDuration > 0 else { return }
        command("seek", String(timeline.doubleValue * lastDuration), "absolute+exact")
        showControls()
    }

    @objc private func changeVolume() {
        command("set", "volume", String(volume.intValue))
        showControls()
    }

    @objc private func toggleMute() {
        guard media != nil else { return }
        command("cycle", "mute")
        showControls()
    }

    @objc private func toggleFullScreen() { window.toggleFullScreen(nil) }

    private func updateFullScreenButton() {
        let full = window.styleMask.contains(.fullScreen)
        setIcon(fullScreenButton, full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                full ? "退出全屏" : "全屏")
        showControls()
    }

    @objc private func showSubtitles() { showTracks(of: "sub", property: "sid", at: subtitleButton) }
    @objc private func showAudio() { showTracks(of: "audio", property: "aid", at: audioButton) }

    private func showTracks(of type: String, property: String, at button: NSButton) {
        guard hasLoaded else { return }
        let menu = NSMenu()
        let activeID = string(property)
        let trackCount = Int(min(2048, max(0, number("track-list/count"))))
        for index in 0..<trackCount {
            let prefix = "track-list/\(index)"
            guard string("\(prefix)/type") == type, let id = string("\(prefix)/id") else { continue }
            let title = string("\(prefix)/title")
            let language = string("\(prefix)/lang").map {
                Locale(identifier: "zh_Hans").localizedString(forLanguageCode: $0) ?? $0
            }
            let description = [title, language].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let item = menuItem(description.isEmpty ? "轨道 \(id)" : description, #selector(selectTrack(_:)))
            item.representedObject = [property, id]
            item.state = id == activeID ? .on : .off
            menu.addItem(item)
        }
        if type == "sub" {
            if menu.items.count > 0 { menu.addItem(.separator()) }
            let off = menuItem("关闭字幕", #selector(selectTrack(_:)))
            off.representedObject = [property, "no"]
            off.state = activeID == nil || activeID == "no" ? .on : .off
            menu.addItem(off)
            menu.addItem(menuItem("载入字幕文件…", #selector(openSubtitle)))
        } else if menu.items.isEmpty {
            menu.addItem(NSMenuItem(title: "没有音轨", action: nil, keyEquivalent: ""))
        }
        menuIsOpen = true
        let location = NSPoint(x: button.bounds.minX, y: button.bounds.maxY + 6)
        menu.popUp(positioning: nil, at: location, in: button)
        menuIsOpen = false
        scheduleFade()
    }

    @objc private func selectTrack(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? [String], choice.count == 2 else { return }
        command("set", choice[0], choice[1])
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === window, window.attachedSheet == nil, media != nil,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }

        switch event.keyCode {
        case 49: togglePause()
        case 43: previousFrame()
        case 47: nextFrame()
        case 123: skipBack()
        case 124: skipForward()
        case 125, 126:
            volume.doubleValue += event.keyCode == 126 ? 5 : -5
            changeVolume()
        default: return false
        }
        return true
    }
}

let app = NSApplication.shared
let delegate = PlayerApp()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
