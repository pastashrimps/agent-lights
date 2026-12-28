import Foundation
import SQLite3

/// Reads local Codex/ChatGPT metadata only. No requests to a running agent and
/// no access to tool arguments, command output or reasoning.
struct CodexReader {
    private struct Thread {
        let id: String
        let agent: String
        let title: String
        let parent: String?
        let updated: Date
        let model: String, harness: String
    }

    func read(home: URL, now: Date) -> Feed {
        let folder = home.appendingPathComponent(".codex")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        func open(_ prefix: String) -> OpaquePointer? {
            let filename = files.filter { name in
                name.hasPrefix(prefix) && name.hasSuffix(".sqlite")
                    && Int(name.dropFirst(prefix.count).dropLast(7)) != nil
            }.max { $0.compare($1, options: .numeric) == .orderedAscending }
            guard let name = filename else { return nil }
            return ReadOnlyStore.open(folder.appendingPathComponent(name))
        }

        guard let db = open("state_") else { return Feed([], note: "No readable Codex history") }
        defer { sqlite3_close(db) }
        guard let threads = catalog(db, home) else { return Feed([], note: "Can’t read Codex sessions") }
        guard !threads.isEmpty else { return Feed([], note: "No local sessions") }

        let history = open("thread_history_")
        defer { sqlite3_close(history) }
        // Reuse indexed lookups. Select the last turn, even if a previous
        // interrupted session left an orphaned inProgress row.
        let turn = prepare(
            history,
            """
            SELECT status, started_at, completed_at, turn_id FROM thread_turns
            WHERE thread_id = ? ORDER BY rollout_ordinal DESC LIMIT 1
            """)
        let tool = prepare(
            history,
            """
            SELECT item_type, created_at_ms, completed_at_ms FROM thread_items
            WHERE thread_id = ? AND turn_id = ? ORDER BY rollout_ordinal DESC LIMIT 1
            """)
        defer {
            sqlite3_finalize(turn)
            sqlite3_finalize(tool)
        }
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var live = [Agent]()
        var past = [Agent]()
        for thread in threads {
            var updated = thread.updated
            var activity: Activity = now.timeIntervalSince(updated) < 45 ? .recent : .idle
            var title = thread.title
            if title.isEmpty, let parent = thread.parent { title = byID[parent]?.title ?? "" }
            if title.isEmpty { title = thread.parent == nil ? "Untitled session" : "Delegated task" }

            if let turn, row(turn, [thread.id]) {
                let status = field(turn, 0)
                let start = sqlite3_column_double(turn, 1)
                let end = sqlite3_column_double(turn, 2)
                if status == "inProgress" && end == 0 {
                    var last = start
                    var action = ""
                    if let tool, row(tool, [thread.id, field(turn, 3)]) {
                        let done = sqlite3_column_double(tool, 2) / 1000
                        last = max(last, sqlite3_column_double(tool, 1) / 1000, done)
                        if done > now.timeIntervalSince1970 - 25 {
                            action = actionLabel(field(tool, 0))
                        }
                    }
                    if last > 0 { updated = Date(timeIntervalSince1970: last) }
                    // Don't leave a green light permanently on after a crash.
                    activity = now.timeIntervalSince(updated) < 900 ? .working : .idle
                    if !action.isEmpty { title += " · " + action }
                } else {
                    if end > 0 { updated = Date(timeIntervalSince1970: end) }
                    activity = status == "failed" && now.timeIntervalSince(updated) < 3600 ? .error : .idle
                }
            }
            let agent = Agent(
                id: thread.id, provider: .codex, name: thread.agent,
                task: title, activity: activity, updated: updated, model: thread.model, harness: thread.harness,
                parent: thread.parent ?? "")
            if activity == .idle || activity == .error { past.append(agent) } else { live.append(agent) }
        }
        return Feed(live.sorted { $0.updated > $1.updated } + past.sorted { $0.updated > $1.updated }.prefix(20))
    }

    private func catalog(_ db: OpaquePointer, _ home: URL) -> [Thread]? {
        guard let schema = prepare(db, "PRAGMA table_info(threads)") else { return nil }
        defer { sqlite3_finalize(schema) }
        var columns = Set<String>()
        while sqlite3_step(schema) == SQLITE_ROW { columns.insert(field(schema, 1)) }
        func optional(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
        // Internal policy checks aren't user agents. Filter these common rows before decoding JSON.
        var filter = columns.contains("archived") ? "WHERE archived = 0" : "WHERE 1"
        if columns.contains("source") { filter += #" AND source IS NOT '{"subagent":{"other":"guardian"}}'"# }
        let sql = """
            SELECT id, updated_at, substr(coalesce(nullif(\(optional("name")), ''), \(optional("title"))), 1, 180),
                   \(optional("agent_nickname")), \(optional("agent_path")), \(optional("cwd")), \(optional("source")), \(optional("model"))
            FROM threads \(filter)
            """
        guard let query = prepare(db, sql) else { return nil }
        defer { sqlite3_finalize(query) }
        var threads = [Thread]()
        let documents = home.appendingPathComponent("Documents/Codex").path + "/"
        var result = sqlite3_step(query)
        while result == SQLITE_ROW {
            defer { result = sqlite3_step(query) }
            let source = field(query, 6)
            var parent: String?
            if source.hasPrefix("{"),
                let info = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any],
                let sub = info["subagent"] as? [String: Any]
            {
                if sub["other"] as? String == "guardian" { continue }
                parent = (sub["thread_spawn"] as? [String: Any])?["parent_thread_id"] as? String
            }
            let path = field(query, 4).split(separator: "/").last.map(String.init) ?? ""
            let nickname = field(query, 3)
            let cwd = field(query, 5)
            var agent = source.contains("chatgpt") ? "ChatGPT" : "Codex"
            if !nickname.isEmpty || !path.isEmpty {
                let role = path.replacingOccurrences(of: "_", with: " ")
                agent = [nickname, role].filter { !$0.isEmpty }.joined(separator: " · ")
            } else if !cwd.isEmpty, cwd != "/", cwd != home.path, !cwd.hasPrefix(documents) {
                agent = URL(fileURLWithPath: cwd).lastPathComponent
            }
            let title = field(query, 2).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let updated = Date(timeIntervalSince1970: sqlite3_column_double(query, 1))
            threads.append(
                Thread(
                    id: field(query, 0), agent: agent, title: title, parent: parent, updated: updated,
                    model: field(query, 7), harness: source.contains("chatgpt") ? "ChatGPT · Codex" : "Codex"))
        }
        return result == SQLITE_DONE ? threads : nil
    }

    private func prepare(_ db: OpaquePointer?, _ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard let db, sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        return stmt
    }

    private func row(_ stmt: OpaquePointer, _ values: [String]) -> Bool {
        sqlite3_reset(stmt)
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(
                stmt, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func field(_ stmt: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""
    }

    private func actionLabel(_ kind: String) -> String {
        switch kind {
        case "commandExecution": return "Ran a command"
        case "webSearch": return "Searched the web"
        case "fileChange": return "Edited files"
        case "agentMessage": return "Wrote an update"
        case "imageGeneration": return "Generated an image"
        case "subAgentActivity", "collabAgentToolCall": return "Coordinated agents"
        default: return ""
        }
    }
}
