import AppKit
import SwiftUI

/// Renders only the view's backing bitmap. The capture target excludes readers and launchers.
@main
struct Screenshots {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let state = ViewState()
        let time = Date(timeIntervalSince1970: 1_777_622_400)
        func row(_ id: String, _ provider: Provider, _ name: String, _ task: String, _ activity: Activity) -> Agent
        {
            Agent(id: id, provider: provider, name: name, task: task, activity: activity, updated: time)
        }
        let layout = row("layout", .gemini, "Antigravity CLI", "Check the settings layout", .idle)
        state.snapshot = Snapshot(
            items: [
                row("brief", .hermes, "Research", "Choose a source for the morning brief", .waiting),
                row("keyboard", .codex, "Codex", "Add keyboard shortcuts to the editor", .working),
                row("colors", .gemini, "Antigravity CLI", "Check contrast in dark mode", .working),
                layout,
                row("search", .gemini, "Antigravity", "Review search suggestions", .idle),
            ], cliIDs: ["layout", "colors"], time: time)

        let window = NSPanel(
            contentRect: NSRect(x: -2000, y: 0, width: ViewState.width, height: state.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: AgentPanel(state: state))
        view.sizingOptions = []
        window.contentView = view
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func capture() throws -> NSBitmapImageRep {
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * 2,
                    pixelsHigh: Int(bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { throw CocoaError(.fileWriteUnknown) }
            bitmap.size = bounds.size
            view.cacheDisplay(in: bounds, to: bitmap)
            return bitmap
        }
        func render(_ name: String) throws {
            window.setContentSize(NSSize(width: ViewState.width, height: state.height))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let bitmap = try capture()
            guard let data = bitmap.representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try releasePNG(data).write(to: URL(fileURLWithPath: "Docs/Images/\(name).png"))
        }
        try render("overview")
        state.mini = true
        try render("compact")
        state.mini = false
        state.provider = .gemini
        state.expanded = layout.key
        try render("resume")
        state.review = ContinuationPlan(
            agent: layout, directory: URL(fileURLWithPath: "/Projects/Notebook"),
            binary: URL(fileURLWithPath: "/demo/agy"), uuid: "demo")
        try render("goal")
        state.dismiss()
        state.projects = true
        let names = ["Spaceport", "Flight path", "Traffic", "Lighting", "Orbit", "Effects"]
        let agents = names.enumerated().map { n, name in
            Agent(
                id: "main/" + String(n), provider: .hermes, name: "Studio", task: name, activity: .working,
                updated: time, model: n < 4 ? "Agent Venus" : "NemoChonk Nano", harness: "Hermes · Studio",
                parent: n == 0 ? "" : "main/0")
        }
        let party = Party(id: agents[0].id, members: agents)
        state.parties = [
            party, Party(id: "1", members: [row("1", .codex, "Atlas", "Engine", .working)]),
            Party(id: "2", members: [row("2", .gemini, "Team", "Docs", .waiting)]),
        ]
        state.selectedParty = party.key
        let lines = [
            (0, "Keep the east runway clear until the last shuttle leaves.", 1),
            (1, "When does the shuttle cross the runway?", 2),
            (
                2,
                "At 18 seconds. The turn now starts just past the last beacon, so the tower stays visible throughout the shot.",
                1
            ),
            (1, "I’ll hold the wide shot for one more second before moving in.", 0),
        ]
        state.chat.lines = lines.enumerated().map { i, event in
            ChatLine(
                id: String(i), member: agents[event.0].id, time: time.addingTimeInterval(Double(11 * i)),
                label: "", body: event.1, target: agents[event.2].id)
        }
        try render("projects")

        // Regression check on the offscreen view only. Switching projects clears
        // the old page before the reader supplies the new, variably sized rows.
        // No input or scrolling should be needed to paint the message body.
        func checkChat(_ index: Int, lines: Int, length: Int) throws {
            let project = state.parties[index]
            state.choose(project)
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            state.chat.lines = (0..<lines).map { i in
                ChatLine(
                    id: project.key + "/\(i)", member: project.members[i % project.members.count].id, time: time,
                    label: "",
                    body: i == lines - 1
                        ? "The editor has finished reading."
                        : String(
                            repeating: "Example message body sent to the editor. ", count: (i % 5 + 1) * length))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.16))
            let image = try capture()
            // Exclude the tabs, agent strip, sender badge, scroll bar and footer.
            let width = image.pixelsWide
            let height = image.pixelsHigh
            var ink = 0
            for y in stride(from: height * 4 / 10, to: height * 9 / 10, by: 2) {
                for x in stride(from: width / 6, to: width * 5 / 6, by: 2) {
                    if let pixel = image.colorAt(x: x, y: y), pixel.greenComponent > 0.6 { ink += 1 }
                }
            }
            guard ink > 30 else {
                print("Blank transcript after switching to a \(lines)-message chat")
                exit(1)
            }
        }
        try checkChat(1, lines: 44, length: 9)
        try checkChat(2, lines: 2, length: 1)
        try checkChat(0, lines: 75, length: 30)
        try checkChat(1, lines: 1, length: 1)
        print("Chat switch rendering passed.")
    }
}
