import Darwin
import Foundation
import SQLite3

/// Reads Hermes Desktop, CLI and gateway profile stores on the polling queue.
struct HermesReader {
    private final class Cache { var entries: [String: Snapshot] = [:] }
    private let cache = Cache()

    struct Stamp: Equatable {
        let inode: UInt64, size: Int64, seconds: Int, nanos: Int
        init?(_ path: String) {
            var s = stat()
            guard lstat(path, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG else { return nil }
            inode = s.st_ino
            size = s.st_size
            seconds = s.st_mtimespec.tv_sec
            nanos = s.st_mtimespec.tv_nsec
        }
    }

    private struct Snapshot {
        let db: Stamp, wal: Stamp?
        let rows: [Row]
    }

    private struct Turn {
        let until: TimeInterval, started: TimeInterval, pid: Int32
        func active(_ now: TimeInterval) -> Bool {
            guard until > now else { return false }
            // Signal zero checks for a dead holder without sending a signal.
            return pid <= 0 || kill(pid, 0) == 0 || errno != ESRCH
        }
    }

    private struct Row {
        let id: String, source: String, task: String
        let updated: TimeInterval, pending: Bool, turn: Turn?
        var model = "", parent = "", inferred = false
    }

    func read(home: URL, now: Date) -> Feed {
        let files = FileManager.default
        let root = home.appendingPathComponent(".hermes")
        let profiles = root.appendingPathComponent("profiles")
        let dirs =
            (try? files.contentsOfDirectory(
                at: profiles, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: .skipsHiddenFiles)) ?? []
        let stores =
            [root]
            + dirs.filter {
                let attrs = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return attrs?.isDirectory == true && attrs?.isSymbolicLink == false
            }
        var next: [String: Snapshot] = [:]
        var items: [(profile: String, agent: Agent)] = []
        var failures = 0
        let t = now.timeIntervalSince1970
        for dir in stores {
            let file = dir.appendingPathComponent("state.db")
            let path = file.path
            let name = dir == root ? "Default" : dir.lastPathComponent
            let key = dir == root ? "main" : "profile/" + name
            let rows: [Row]
            if let stamp = Stamp(path) {
                let wal = Stamp(path + "-wal")
                if let old = cache.entries[path], old.db == stamp, old.wal == wal {
                    next[path] = old
                    rows = old.rows
                } else if let found = load(file, now: t) {
                    next[path] = Snapshot(db: stamp, wal: wal, rows: found)
                    rows = found
                } else {
                    failures += 1
                    items.append(
                        (
                            key,
                            Agent(
                                id: "\(key)", provider: .hermes, name: name, task: "Session data unavailable",
                                activity: .error, updated: .distantPast)
                        ))
                    continue
                }
            } else if files.fileExists(atPath: dir.appendingPathComponent("config.yaml").path) {
                rows = []
            } else {
                continue
            }

            if rows.isEmpty {
                items.append(
                    (
                        key,
                        Agent(
                            id: "\(key)", provider: .hermes, name: name, task: "No recorded tasks",
                            activity: .idle, updated: .distantPast)
                    ))
            }
            for row in rows {
                let working = row.turn?.active(t) == true
                let recent = row.pending && row.updated > t - 90 && row.updated <= t + 5
                let kind = ["subagent": "Subagent", "oneshot": "CLI", "cron": "Schedule", "bot_room": "Bot"][
                    row.source]
                items.append(
                    (
                        key,
                        Agent(
                            id: "\(key)/\(row.id)", provider: .hermes,
                            name: kind.map { name + " · " + $0 } ?? name, task: row.task,
                            activity: working ? .working : (recent ? .recent : .idle),
                            updated: Date(timeIntervalSince1970: row.updated), model: row.model,
                            harness: "Hermes · " + name + " · " + (kind ?? row.source),
                            parent: row.parent.isEmpty ? "" : key + "/" + row.parent, inferred: row.inferred)
                    ))
            }
        }
        cache.entries = next
        // Keep each named profile visible even when it hasn't run recently.
        items.sort {
            $0.agent.updated == $1.agent.updated ? $0.agent.id < $1.agent.id : $0.agent.updated > $1.agent.updated
        }
        let related = Set(items.compactMap { $0.agent.parent.isEmpty ? nil : $0.agent.parent })
        var seen = Set<String>()
        var idle = 0
        let visible = items.compactMap { profile, agent -> Agent? in
            let first = seen.insert(profile).inserted
            guard agent.activity == .idle else { return agent }
            idle += 1
            return first || idle <= 20 || related.contains(agent.id) || related.contains(agent.parent)
                ? agent : nil
        }
        return Feed(
            visible,
            note: failures > 0 ? "Some Hermes data unavailable" : (visible.isEmpty ? "No local sessions" : nil))
    }

    private func load(_ file: URL, now: TimeInterval) -> [Row]? {
        guard let db = ReadOnlyStore.open(file, timeoutMS: 15) else { return nil }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { return nil }

        func text(_ s: OpaquePointer, _ i: Int32) -> String {
            sqlite3_column_text(s, i).map { String(cString: $0) } ?? ""
        }
        @discardableResult func query(_ sql: String, ids: [String] = [], _ visit: (OpaquePointer) -> Void) -> Bool
        {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return false }
            defer { sqlite3_finalize(s) }
            for (i, id) in ids.enumerated() {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(s, Int32(i + 1), id, -1, transient) == SQLITE_OK else { return false }
            }
            var rc = sqlite3_step(s)
            while rc == SQLITE_ROW {
                visit(s)
                rc = sqlite3_step(s)
            }
            return rc == SQLITE_DONE
        }
        func columns(_ table: String) -> Set<String> {
            var keys = Set<String>()
            query("PRAGMA table_info(\(table))") { keys.insert(text($0, 1)) }
            return keys
        }
        let keys = columns("sessions")
        guard keys.isSuperset(of: ["id", "started_at"]) else { return nil }

        // Open sessions may be idle. Hermes uses these renewable turn leases
        // for the running indicator in its own project tree.
        var turns: [String: Turn] = [:]
        query("SELECT conversation_id, expires_at, acquired_at, holder FROM session_turn_leases") { s in
            let token = text(s, 3).split(separator: ":").first { $0.hasPrefix("pid=") }
            let pid = token.flatMap { Int32($0.dropFirst(4)) } ?? 0
            let turn = Turn(until: sqlite3_column_double(s, 1), started: sqlite3_column_double(s, 2), pid: pid)
            if turn.active(now) { turns[text(s, 0)] = turn }
        }
        var delegates: [String: Row] = [:]
        query(
            """
            SELECT COALESCE(json_extract(record_json,'$.session_id'),subagent_id),
                   substr(json_extract(record_json,'$.goal'),1,200), updated_at, owner_pid, expires_at
            FROM resumable_subagents WHERE state IN ('running','claimed') AND json_valid(record_json)
            """
        ) { s in
            let id = text(s, 0)
            let goal = clean(text(s, 1))
            let updated = sqlite3_column_double(s, 2)
            let pid = sqlite3_column_int(s, 3)
            let expiry = sqlite3_column_type(s, 4) == SQLITE_NULL ? Double.infinity : sqlite3_column_double(s, 4)
            let turn = Turn(until: expiry, started: updated, pid: pid)
            guard !id.isEmpty, pid > 0, turn.active(now) else { return }
            turns[id] = turn
            delegates[id] = Row(
                id: id, source: "subagent", task: goal.isEmpty ? "Delegated task" : goal, updated: updated,
                pending: false, turn: turn)
        }

        func field(_ col: String, _ alt: String = "NULL") -> String { keys.contains(col) ? "s." + col : alt }
        let messages = columns("messages")
        let linked = messages.isSuperset(of: ["session_id", "role", "timestamp"])
        let recent =
            " FROM messages m WHERE m.session_id=s.id" + (messages.contains("active") ? " AND m.active=1" : "")
        let latest = " ORDER BY m.timestamp DESC LIMIT 1"
        let prompt =
            linked && messages.contains("content")
            ? "(SELECT substr(m.content,1,200)\(recent) AND m.role='user'\(latest))" : "NULL"
        let calls = messages.contains("tool_calls") ? " OR (m.role='assistant' AND length(m.tool_calls)>2)" : ""
        let pending = linked ? "(SELECT m.role IN ('user','tool')\(calls)\(recent)\(latest))" : "0"
        let event =
            linked && !keys.contains("last_activity_at") ? "(SELECT m.timestamp\(recent)\(latest))" : "NULL"
        let date = "COALESCE(\(field("last_activity_at",event)),s.started_at)"
        let visible = "COALESCE(\(field("archived")),0)=0 AND COALESCE(\(field("hidden")),0)=0"
        let hasMessages = "COALESCE(\(field("message_count","1")),0)>0"
        let ids = Array(turns.keys)
        let live = ids.isEmpty ? "0" : "s.id IN (" + ids.map { _ in "?" }.joined(separator: ",") + ")"
        // Limit lookups of message text to visible, shortlisted conversations.
        var rows: [Row] = []
        let ok = query(
            """
            WITH history AS (
                SELECT id FROM sessions s WHERE \(visible) AND \(hasMessages)
                ORDER BY \(date) DESC, s.started_at DESC LIMIT 20
            )
            SELECT s.id, \(field("source")), \(date), \(visible),
                   CASE WHEN \(visible) THEN COALESCE(
                        NULLIF(trim(\(field("last_activity_description"))),''),
                        NULLIF(trim(\(field("title"))),''),\(prompt)) END,
                   CASE WHEN \(field("ended_at")) IS NULL THEN \(pending) ELSE 0 END,
                   \(field("model")), \(field("parent_session_id")), \(field("cwd")), s.started_at
            FROM sessions s WHERE \(live) OR s.id IN (SELECT id FROM history)
                OR (\(hasMessages) AND \(field("ended_at")) IS NULL AND \(date) > \(now - 90))
            """, ids: ids
        ) { s in
            let id = text(s, 0)
            let source = text(s, 1)
            let delegate = delegates.removeValue(forKey: id)
            guard sqlite3_column_int(s, 3) == 1 else { return }
            let turn = turns[id]
            let updated = max(sqlite3_column_double(s, 2), turn?.started ?? 0)
            let pending = sqlite3_column_int(s, 5) != 0
            let title = delegate?.task ?? clean(text(s, 4))
            var parent = text(s, 7)
            var inferred = false
            // One-shots have no parent ID. Associate only a single matching
            // launcher in this profile within the startup window.
            if source == "oneshot", parent.isEmpty, !text(s, 8).isEmpty, linked, messages.contains("tool_calls") {
                let start = sqlite3_column_double(s, 9)
                if start.isFinite {
                    var matches = Set<String>()
                    let found = query(
                        """
                        SELECT DISTINCT m.session_id FROM messages m,
                          json_each(CASE WHEN json_valid(m.tool_calls) THEN m.tool_calls ELSE '[]' END) t
                        WHERE m.timestamp BETWEEN \(start-15) AND \(start+1) AND m.role='assistant'
                          AND json_extract(t.value,'$.function.name')='terminal'
                          AND json_extract(json_extract(t.value,'$.function.arguments'),'$.workdir')=?
                          AND json_extract(json_extract(t.value,'$.function.arguments'),'$.command') LIKE '%hermes chat %--oneshot%'
                        LIMIT 2
                        """, ids: [text(s, 8)]
                    ) { matches.insert(text($0, 0)) }
                    if found, matches.count == 1, let only = matches.first, only != id {
                        parent = only
                        inferred = true
                    }
                }
            }
            let fallback = source == "subagent" ? "Delegated task" : "Untitled session"
            rows.append(
                Row(
                    id: id, source: source, task: title.isEmpty ? fallback : title, updated: updated,
                    pending: pending, turn: turn, model: text(s, 6), parent: parent, inferred: inferred))
        }
        return ok ? rows + delegates.values : nil
    }

    private func clean(_ text: String) -> String {
        let result = text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return result.hasPrefix("[{") || result.hasPrefix("{\"") ? "" : result
    }
}
