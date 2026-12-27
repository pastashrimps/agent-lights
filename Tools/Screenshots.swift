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

        func render(_ name: String) throws {
            window.setContentSize(NSSize(width: ViewState.width, height: state.height))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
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
    }
}
