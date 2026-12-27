import AppKit

@main struct AgentLights {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--status") || args.contains("--tasks") {
            let data = SessionReader().poll(home: FileManager.default.homeDirectoryForCurrentUser)
            do {
                let json = try data.json(showTasks: args.contains("--tasks"))
                FileHandle.standardOutput.write(json)
                print("")
            } catch { exit(1) }
            return
        }
        if let bundle = Bundle.main.bundleIdentifier,
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                .contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated })
        {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("local.agentlights.reveal"), object: nil, userInfo: nil, deliverImmediately: true
            )
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
