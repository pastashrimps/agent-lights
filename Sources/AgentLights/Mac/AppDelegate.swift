import Cocoa
import SwiftUI

final class LightPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var handle: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handle?(event) == true { return }
        super.sendEvent(event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = ViewState()
    private let prefs = UserDefaults.standard
    private let queue = DispatchQueue(label: "local.agentlights.read", qos: .utility)
    private let reader = SessionReader()
    private var projects = ProjectReader()
    private var version = 0
    private var panel: LightPanel!
    private var status: NSStatusItem!
    private var timer: Timer?
    private var loading = false
    private var hiddenTicks = 0
    private var adjusting = false
    private var opened: [String: Date] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs.register(defaults: ["pin": true])
        state.pinned = prefs.bool(forKey: "pin")
        if CommandLine.arguments.contains("--gemini") { state.provider = .gemini }
        state.mini = prefs.bool(forKey: "mini")
        state.privacy = prefs.bool(forKey: "privacy")
        state.perform = { [weak self] action in
            guard let self else { return }
            switch action {
            case .projects: self.changeTab()
            case .toggleText: self.privacy()
            case .chat: self.updateChat()
            case .pin: self.pin()
            case .mini: self.mini()
            case .hide: self.hide()
            case .menu: self.menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            case .refresh: self.refresh()
            case .resume(let agent): self.resume(agent)
            case .review(let agent): self.resume(agent, review: true)
            case .start(let plan): self.resume(plan.agent, confirmed: plan)
            }
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Agent Lights")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            button.action = #selector(toggleWindow)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Agent Lights"
        }
        let frame = NSRect(x: 0, y: 0, width: ViewState.width, height: state.height)
        panel = LightPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Agent Lights"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = state.pinned ? .floating : .normal
        let content = NSHostingView(rootView: AgentPanel(state: state))
        content.sizingOptions = []
        panel.contentView = content
        panel.handle = { [weak self] in self?.key($0) ?? false }
        position(restore: true)
        panel.delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(checkScreen),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reveal),
            name: Notification.Name("local.agentlights.reveal"), object: nil)
        reveal()
        if CommandLine.arguments.contains("--projects") {
            state.mini = false
            changeTab()
        }
        let pulse = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.hiddenTicks = (self.hiddenTicks + 1) % 2
            if self.panel.isVisible || self.hiddenTicks == 0 { self.refresh() }
        }
        pulse.tolerance = 0.35
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
    }

    private func resume(_ agent: Agent, review: Bool = false, confirmed: ContinuationPlan? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let goal = review || confirmed != nil
        do {
            if let last = opened[agent.id], Date().timeIntervalSince(last) < 20 { throw ResumeIssue.launching }
            let plan = try ContinuationPlan.make(agent, goal: goal, home: home)
            if review {
                state.review = plan
                return
            }
            if let confirmed {
                guard confirmed.directory == plan.directory, confirmed.binary == plan.binary,
                    confirmed.uuid == plan.uuid, state.review?.agent.key == agent.key
                else { throw ResumeIssue.changed }
            }
            state.review = nil
            opened[agent.id] = Date()
            try plan.open(goal: goal) { [weak self] success in
                if !success {
                    self?.opened.removeValue(forKey: agent.id)
                    self?.state.issue = .failed
                } else {
                    self?.state.expanded = nil
                    self?.refresh()
                }
            }
        } catch {
            state.review = nil
            state.issue = error as? ResumeIssue ?? .failed
            refresh()
        }
    }

    private func position(restore: Bool) {
        let valid = NSScreen.screens
        let screen = status.button?.window?.screen ?? NSScreen.main ?? valid.first
        guard let visible = screen?.visibleFrame else { return }
        var top = NSPoint(x: visible.maxX - ViewState.width - 18, y: visible.maxY - 14)
        if restore, let raw = prefs.string(forKey: "location") {
            let point = NSPointFromString(raw)
            if valid.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(point) }) { top = point }
        }
        resize(top: top)
    }
    private func resize(top: NSPoint) {
        var rect = NSRect(x: top.x, y: top.y - state.height, width: ViewState.width, height: state.height)
        if let f = (NSScreen.screens.first { $0.visibleFrame.intersects(rect) } ?? NSScreen.main)?.visibleFrame {
            rect.origin.x = min(max(rect.minX, f.minX), f.maxX - rect.width)
            rect.origin.y = min(max(rect.minY, f.minY), f.maxY - rect.height)
        }
        adjusting = true
        panel.setFrame(rect, display: true)
        panel.invalidateShadow()
        adjusting = false
    }
    func windowDidMove(_ notification: Notification) {
        if !adjusting {
            prefs.set(NSStringFromPoint(NSPoint(x: panel.frame.minX, y: panel.frame.maxY)), forKey: "location")
        }
    }
    @objc private func checkScreen() {
        guard let panel else { return }
        if !NSScreen.screens.contains(where: {
            $0.visibleFrame.intersection(panel.frame).width > 80
                && $0.visibleFrame.intersection(panel.frame).height > 34
        }) {
            position(restore: false)
        }
    }
    @objc private func refresh() {
        guard !loading else { return }
        loading = true
        queue.async { [weak self] in
            guard let self else { return }
            let data = autoreleasepool { self.reader.poll(home: FileManager.default.homeDirectoryForCurrentUser) }
            DispatchQueue.main.async {
                self.loading = false
                self.state.snapshot = data
                if self.state.projects { self.updateChat() }
                let text = data.working + data.waiting > 0 ? " \(data.working + data.waiting)" : ""
                if let button = self.status.button {
                    if button.title != text { button.title = text }
                    button.toolTip = "Agent Lights  ·  \(data.working) working  ·  \(data.waiting) waiting"
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reveal()
        return true
    }
    @objc private func reveal() {
        guard let panel else { return }
        checkScreen()
        panel.orderFrontRegardless()
        refresh()
    }
    @objc private func hide() {
        state.dismiss()
        panel.orderOut(nil)
        clearChat()
    }
    @objc private func toggleWindow() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        {
            let list = menu()
            status.menu = list
            status.button?.performClick(nil)
            status.menu = nil
            return
        }
        if panel.isVisible { hide() } else { reveal() }
    }
    private func clearChat() {
        version += 1
        projects = ProjectReader()
        state.chat = ChatPage()
        state.parties = []
    }
    private func changeTab() {
        let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        state.projects.toggle()
        state.query = ""
        state.expanded = nil
        state.dismiss()
        clearChat()
        state.historyCount = 40
        resize(top: top)
        if state.projects { updateChat() }
    }
    private func updateChat() {
        guard state.projects, !state.mini, !state.privacy, panel.isVisible else { return }
        version += 1
        let ticket = version
        state.parties = Party.group(state.snapshot)
        guard let party = state.party else {
            state.chat = ChatPage()
            return
        }
        if state.selectedParty != party.key {
            state.historyCount = 40
            state.chat = ChatPage()
            state.selectedParty = party.key
        }
        let limit = state.historyCount
        queue.async { [weak self, projects] in
            let result = autoreleasepool {
                (try? projects.read(
                    home: FileManager.default.homeDirectoryForCurrentUser, party: party, count: limit))
                    ?? ChatPage(note: "Local messages unavailable")
            }
            DispatchQueue.main.async {
                guard let self, self.version == ticket else { return }
                if self.state.chat != result { self.state.chat = result }
            }
        }
    }

    @objc private func pin() {
        state.pinned.toggle()
        panel.level = state.pinned ? .floating : .normal
        prefs.set(state.pinned, forKey: "pin")
    }
    @objc private func mini() {
        let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        state.dismiss()
        state.mini.toggle()
        if state.mini { clearChat() }
        prefs.set(state.mini, forKey: "mini")
        resize(top: top)
    }
    @objc private func privacy() {
        state.privacy.toggle()
        clearChat()
        if state.projects { updateChat() }
        state.query = ""
        state.expanded = nil
        prefs.set(state.privacy, forKey: "privacy")
    }
    @objc private func restorePosition() {
        position(restore: false)
        reveal()
    }
    @objc private func showAgents() {
        do {
            try ContinuationPlan.sharedView(home: FileManager.default.homeDirectoryForCurrentUser) {
                [weak self] ok in
                if !ok {
                    self?.state.issue = .failed
                    self?.reveal()
                }
            }
        } catch {
            state.issue = error as? ResumeIssue ?? .failed
            reveal()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func key(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if state.review != nil || state.issue != nil {
                state.dismiss()
            } else if !state.query.isEmpty {
                state.query = ""
            } else if state.expanded != nil {
                state.expanded = nil
            } else {
                hide()
            }
            return true
        }
        guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers else {
            return false
        }
        switch key.lowercased() {
        case "q": quit()
        case "w": hide()
        case "f":
            if state.projects { changeTab() }
            state.dismiss()
            if state.mini { mini() }
            state.focusSearch += 1
        case "r": refresh()
        case "v", "c", "x", "a":
            guard let editor = panel.firstResponder as? NSTextView else { return false }
            switch key.lowercased() {
            case "v": editor.paste(nil)
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            default: editor.selectAll(nil)
            }
        default: return false
        }
        return true
    }

    private func menu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        func item(_ label: String, _ selector: Selector? = nil, checked: Bool = false) {
            let entry = m.addItem(withTitle: label, action: selector, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = selector != nil
            entry.state = checked ? .on : .off
        }
        if !panel.isVisible { item("Show Agent Lights", #selector(reveal)) }
        item("Keep on Top", #selector(pin), checked: state.pinned)
        item("Compact View", #selector(mini), checked: state.mini)
        item("Hide Task Text", #selector(privacy), checked: state.privacy)
        item("Reset Position", #selector(restorePosition))
        if !state.snapshot.cliIDs.isEmpty {
            m.addItem(.separator())
            item("Open Gemini Agent View", #selector(showAgents))
        }
        m.addItem(.separator())
        let date = state.snapshot.time?.formatted(date: .omitted, time: .standard) ?? "…"
        item("Last checked at \(date)")
        item("Refresh Now", #selector(refresh))
        let legend = NSMenu()
        legend.autoenablesItems = false
        for a in [Activity.working, .waiting, .quiet, .recent, .idle, .error] {
            let line = legend.addItem(withTitle: a.label + "   " + a.hint, action: nil, keyEquivalent: "")
            line.isEnabled = false
        }
        let info = m.addItem(withTitle: "Activity Lights", action: nil, keyEquivalent: "")
        info.submenu = legend
        m.addItem(.separator())
        if panel.isVisible { item("Hide Window", #selector(hide)) }
        item("Quit Agent Lights", #selector(quit))
        return m
    }
}
