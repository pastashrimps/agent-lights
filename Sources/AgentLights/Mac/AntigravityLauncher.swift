import AppKit

extension ContinuationPlan {
    static func make(_ selection: Agent, goal: Bool, home: URL) throws -> Self {
        let reader = GeminiReader()
        guard selection.provider == .gemini, selection.id.hasPrefix("agy-"),
            let uuid = UUID(uuidString: String(selection.id.dropFirst(4))),
            selection.activity == .idle || (!goal && selection.activity == .waiting)
        else {
            throw ResumeIssue.unavailable
        }
        let current = reader.read(home: home, now: Date())
        guard let live = current.agents.first(where: { $0.id == selection.id }),
            live.activity == selection.activity, live.updated == selection.updated,
            live.cleaned().task == selection.task
        else { throw ResumeIssue.changed }
        guard let directory = reader.resumeWorkspace(id: selection.id, home: home, allowWaiting: !goal),
            !directory.path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw ResumeIssue.unavailable }
        let binary = try executable(home: home)
        return Self(agent: selection, directory: directory, binary: binary, uuid: uuid.uuidString.lowercased())
    }

    private static func executable(home: URL) throws -> URL {
        let candidates = [
            home.appendingPathComponent(".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"), URL(fileURLWithPath: "/usr/local/bin/agy"),
        ]
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        else {
            throw ResumeIssue.uninstalled
        }
        return binary
    }

    private static func quoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    private static let firstLines = ["#!/bin/zsh -f", "set -eu", "umask 077", "/bin/rm -f -- \"$0\""]

    static func sharedView(home: URL, finished: @escaping (Bool) -> Void) throws {
        let cli = try executable(home: home)
        let script =
            firstLines + [
                "builtin cd -q -- " + quoted(home.path),
                "exec " + quoted(cli.path) + " --server agentview",
            ]
        try openTerminal(script.joined(separator: "\n") + "\n", finished: finished)
    }

    func command(goal: Bool) -> String {
        let cli = Self.quoted(binary.path)
        var lines = Self.firstLines + ["builtin cd -q -- " + Self.quoted(directory.path)]
        if goal {
            // 'start' leaves an existing shared server and all of its work alone.
            // Fail closed if it can't run, rather than detach from a standalone process.
            lines += [
                cli + " server start",
                "exec " + cli + " --server --conversation " + Self.quoted(uuid) + " --prompt-interactive "
                    + Self.quoted("/goal " + Self.instruction),
            ]
        } else {
            lines.append(
                "exec " + cli + " --settings " + Self.quoted(#"{"sharedServer":"attach"}"#) + " --conversation "
                    + Self.quoted(uuid))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func open(goal: Bool, finished: @escaping (Bool) -> Void) throws {
        try Self.openTerminal(command(goal: goal), finished: finished)
    }

    private static func openTerminal(_ command: String, finished: @escaping (Bool) -> Void) throws {
        let fm = FileManager.default
        let file = fm.temporaryDirectory.appendingPathComponent("Agent-Lights-\(UUID().uuidString).command")
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app", isDirectory: true)
        try Data(command.utf8).write(to: file, options: .withoutOverwriting)
        do { try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path) } catch {
            try? fm.removeItem(at: file)
            throw error
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: config) { app, error in
            if error != nil || app == nil { try? fm.removeItem(at: file) }
            DispatchQueue.main.async { finished(error == nil && app != nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { try? fm.removeItem(at: file) }
    }
}
