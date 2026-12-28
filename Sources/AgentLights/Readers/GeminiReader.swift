import Foundation
import SQLite3

/// Reads the local Antigravity summary index, plus Gemini CLI chat files when present.
/// No access to the daemons, account files or per-conversation Antigravity transcripts.
struct GeminiReader {
    private let files = FileManager.default
    private let idleLimit = 20
    // Polls are serial. Keep only small display strings, never full chat data.
    private final class ChatCache { var entries: [URL: (size: Int, agent: Agent)] = [:] }
    private let cache = ChatCache()

    func read(home: URL, now: Date) -> Feed {
        let base = home.appendingPathComponent(".gemini")
        var unique = [String: Agent]()
        var failed = false
        for folder in ["antigravity", "antigravity-cli"] {
            let path = base.appendingPathComponent(folder + "/conversation_summaries.db")
            guard files.fileExists(atPath: path.path) else { continue }
            guard let rows = summaries(at: path, cli: folder.hasSuffix("-cli"), now: now) else {
                failed = true
                continue
            }
            // Both products mirror records. On equal timestamps prefer the originating
            // index, which can carry extra flags (e.g. CLI has_waiting_steps).
            for (agent, original) in rows {
                if let old = unique[agent.id],
                    old.updated > agent.updated || (old.updated == agent.updated && !original)
                {
                    continue
                }
                unique[agent.id] = agent
            }
        }
        for agent in cliChats(at: base.appendingPathComponent("tmp"), now: now) {
            unique[agent.id] = agent
        }
        let sorted = unique.values.sorted { a, b in
            a.updated == b.updated ? a.id < b.id : a.updated > b.updated
        }
        let live = sorted.filter { $0.activity != .idle }
        let agents = live + sorted.lazy.filter { $0.activity == .idle }.prefix(idleLimit)
        return Feed(
            agents,
            note: failed ? "Couldn’t read an Antigravity index" : (agents.isEmpty ? "No local sessions" : nil))
    }

    private func cliID(_ id: String) -> String? {
        guard id.hasPrefix("agy-") else { return nil }
        let raw = String(id.dropFirst(4))
        guard raw.utf8.count == 36, let uuid = UUID(uuidString: raw),
            uuid.uuidString.lowercased() == raw.lowercased()
        else { return nil }
        return raw
    }

    /// Cheap UI hint only. Recheck the native CLI index immediately before resuming.
    func isCLIConversation(id: String, home: URL) -> Bool {
        guard let uuid = cliID(id) else { return false }
        let path = home.appendingPathComponent(".gemini/antigravity-cli/conversations/\(uuid).db")
        guard let info = try? path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return false
        }
        return info.isRegularFile == true && info.isSymbolicLink == false
    }

    func resumeWorkspace(id: String, home: URL, allowWaiting: Bool) -> URL? {
        guard let uuid = cliID(id), isCLIConversation(id: id, home: home) else { return nil }
        let index = home.appendingPathComponent(".gemini/antigravity-cli/conversation_summaries.db")
        guard let db = ReadOnlyStore.open(index) else { return nil }
        defer { sqlite3_close(db) }
        // A headless CLI run can be non_top_level without being a child. Use actual
        // parent links and nesting depth. Never use the UI's stale-activity timeout here.
        let sql = """
            SELECT workspace_uris FROM conversation_summaries
             WHERE conversation_id = ?1
               AND (app_data_dir = 'antigravity-cli' OR app_data_dir LIKE '%/antigravity-cli')
               AND source IN ('', 'CORTEX_TRAJECTORY_SOURCE_CLI')
               AND nesting_depth = 0 AND parent_conversation_id = '' AND spawner_conversation_id = ''
               AND killed = 0 AND not_fully_idle = 0
               AND ((status = 'CASCADE_RUN_STATUS_IDLE' AND has_waiting_steps = 0)
                    OR (?2 = 1 AND has_waiting_steps IN (0,1) AND status IN
                        ('CASCADE_RUN_STATUS_IDLE', 'CASCADE_RUN_STATUS_WAITING',
                         'CASCADE_RUN_STATUS_WAITING_FOR_INPUT', 'CASCADE_RUN_STATUS_WAITING_FOR_USER',
                         'CASCADE_RUN_STATUS_WAITING_FOR_USER_INPUT', 'CASCADE_RUN_STATUS_WAITING_FOR_APPROVAL')))
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
            sqlite3_bind_text(stmt, 1, uuid, -1, copy) == SQLITE_OK,
            sqlite3_bind_int(stmt, 2, allowWaiting ? 1 : 0) == SQLITE_OK,
            sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_text(stmt, 0)
        else { return nil }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
        guard sqlite3_step(stmt) == SQLITE_DONE,
            let paths = try? JSONDecoder().decode([String].self, from: data), paths.count == 1,
            let raw = paths.first, raw.hasPrefix("file:///"),
            let parts = URLComponents(string: raw, encodingInvalidCharacters: false),
            parts.user == nil, parts.password == nil, parts.port == nil, (parts.host ?? "").isEmpty,
            parts.query == nil, parts.fragment == nil,
            let path = parts.percentEncodedPath.removingPercentEncoding,
            path.hasPrefix("/"), !path.hasPrefix("//"),
            path.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func summaries(at url: URL, cli: Bool, now: Date) -> [(Agent, Bool)]? {
        guard let db = ReadOnlyStore.open(url) else { return nil }
        defer { sqlite3_close(db) }
        var info: OpaquePointer?
        defer { sqlite3_finalize(info) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(conversation_summaries)", -1, &info, nil) == SQLITE_OK
        else {
            return nil
        }
        var columns = Set<String>()
        while sqlite3_step(info) == SQLITE_ROW {
            if let name = sqlite3_column_text(info, 1) { columns.insert(String(cString: name)) }
        }
        guard columns.contains("conversation_id"), columns.contains("last_modified_time") else { return nil }
        func field(_ key: String, _ fallback: String = "''") -> String {
            columns.contains(key) ? key : fallback
        }
        let busy =
            "(\(field("not_fully_idle", "0")) OR \(field("status")) IN ('CASCADE_RUN_STATUS_RUNNING','CASCADE_RUN_STATUS_BUSY','CASCADE_RUN_STATUS_CANCELING'))"
        let waiting = "(\(field("has_waiting_steps", "0")) OR \(field("status")) LIKE '%WAITING%')"
        let parent =
            columns.contains("parent_conversation_id") && columns.contains("title")
            ? "(SELECT substr(p.title,1,240) FROM conversation_summaries p WHERE p.conversation_id = s.parent_conversation_id)"
            : "''"
        let query = """
            SELECT conversation_id, substr(\(field("title")),1,260), substr(\(field("preview")),1,360),
                   (julianday(last_modified_time) - 2440587.5) * 86400.0, \(field("agent_name")),
                   \(field("source")), (\(field("app_data_dir")) = 'antigravity-cli'
                     OR \(field("app_data_dir")) LIKE '%/antigravity-cli'),
                   \(busy), \(waiting), \(field("killed", "0")), \(field("model_name", field("model"))), \(parent), coalesce(nullif(\(field("parent_conversation_id")),''),\(field("spawner_conversation_id")))
            FROM conversation_summaries s
            WHERE \(busy) OR \(waiting) OR conversation_id IN
                (SELECT conversation_id FROM conversation_summaries
                 ORDER BY last_modified_time DESC LIMIT \(idleLimit + 10))
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
        func text(_ i: Int32) -> String {
            guard let value = sqlite3_column_text(stmt, i) else { return "" }
            return String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var rows = [(Agent, Bool)]()
        while true {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else { return nil }
            let id = text(0)
            let seconds = sqlite3_column_double(stmt, 3)
            guard !id.isEmpty, seconds > 0 else { continue }
            let updated = Date(timeIntervalSince1970: seconds)
            let sourceCLI =
                text(5).hasSuffix("_CLI") || sqlite3_column_int(stmt, 6) != 0
                || (cli && !columns.contains("app_data_dir"))
            let defaultName = sourceCLI ? "Antigravity CLI" : "Antigravity"
            let name = text(4).isEmpty ? defaultName : text(4)
            var title = text(1).isEmpty ? text(2) : text(1)
            if title.isEmpty && !text(11).isEmpty { title = "Part of " + text(11) }
            var activity: Activity = .idle
            if sqlite3_column_int(stmt, 9) == 0 {
                if sqlite3_column_int(stmt, 8) != 0 {
                    activity = .waiting
                } else if sqlite3_column_int(stmt, 7) != 0 {
                    // A long turn or a stale flag can both look silent. Never offer a duplicate launch.
                    activity = now.timeIntervalSince(updated) < 1800 ? .working : .quiet
                }
            }
            let agent = Agent(
                id: "agy-" + id, provider: .gemini, name: label(name, model: text(10)),
                task: title.isEmpty ? "Untitled session" : clean(title),
                activity: activity, updated: updated, model: text(10), harness: defaultName,
                parent: text(12).isEmpty ? "" : "agy-" + text(12))
            rows.append((agent, sourceCLI == cli))
        }
    }

    private func label(_ name: String, model: String) -> String {
        let suffix = model.isEmpty || model.lowercased().contains("gemini") ? "" : " · " + model
        return String(clean(name + suffix).prefix(64))
    }

    private func clean(_ text: String) -> String {
        String(text.prefix(360).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(240))
    }

    private func cliChats(at root: URL, now: Date) -> [Agent] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard
            let projects = try? files.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
        else { return [] }
        var chats = [(URL, Date, Int)]()
        for project in projects {
            let directory = project.appendingPathComponent("chats")
            guard
                let urls = try? files.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles])
            else { continue }
            for url in urls
            where url.lastPathComponent.hasPrefix("session-") && ["json", "jsonl"].contains(url.pathExtension) {
                guard let metadata = try? url.resourceValues(forKeys: Set(keys)), metadata.isRegularFile == true,
                    let date = metadata.contentModificationDate, let size = metadata.fileSize, size > 0
                else { continue }
                chats.append((url, date, size))
            }
        }
        var fresh = [URL: (size: Int, agent: Agent)]()
        var idleCount = 0
        for (url, modified, size) in chats.sorted(by: { $0.1 > $1.1 }) {
            let activity: Activity = now.timeIntervalSince(modified) < 60 ? .recent : .idle
            if activity == .idle {
                if idleCount >= idleLimit { break }
                idleCount += 1
            }
            if let old = cache.entries[url], old.size == size, old.agent.updated == modified {
                let a = old.agent
                fresh[url] = (
                    size,
                    Agent(
                        id: a.id, provider: .gemini, name: a.name, task: a.task,
                        activity: activity, updated: modified, model: a.model, harness: a.harness)
                )
            } else {
                let (title, model) = cliSummary(url: url, size: size)
                let project = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                let agent = Agent(
                    id: "cli-" + project + "/" + url.lastPathComponent, provider: .gemini,
                    name: label("Gemini CLI", model: model),
                    task: title.isEmpty ? "Untitled session" : clean(title),
                    activity: activity, updated: modified, model: model, harness: "Gemini CLI")
                fresh[url] = (size, agent)
            }
        }
        cache.entries = fresh
        return fresh.values.map(\.agent)
    }

    private func cliSummary(url: URL, size: Int) -> (String, String) {
        typealias Record = [String: Any]
        guard let file = try? FileHandle(forReadingFrom: url) else { return ("", "") }
        defer { try? file.close() }
        var records = [Record]()
        var fallback = ""
        if url.pathExtension == "jsonl" {
            if size > 512_000 { try? file.seek(toOffset: UInt64(size - 512_000)) }
            guard let data = try? file.read(upToCount: 512_000) else { return ("", "") }
            for line in data.split(separator: 10) {
                if let row = try? JSONSerialization.jsonObject(with: line) as? Record {
                    records.append(row["message"] as? Record ?? row)
                }
            }
        } else if size <= 4_000_000, let data = try? file.read(upToCount: 4_000_000),
            let chat = try? JSONSerialization.jsonObject(with: data) as? Record
        {
            records = chat["messages"] as? [Record] ?? []
            fallback = chat["summary"] as? String ?? chat["title"] as? String ?? ""
        }
        var model = ""
        for row in records.reversed() {
            if model.isEmpty, let name = row["model"] as? String { model = name }
            guard (row["type"] as? String ?? row["role"] as? String) == "user" else { continue }
            if let text = row["content"] as? String { return (text, model) }
            if let parts = row["content"] as? [Record],
                let text = parts.compactMap({ $0["text"] as? String }).first
            {
                return (text, model)
            }
        }
        return (fallback, model)
    }
}
