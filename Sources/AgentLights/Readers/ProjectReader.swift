import Foundation
import SQLite3

/// A short read transaction for one selected party. Never queries reasoning fields.
final class ProjectReader {
    enum Issue: Error { case unavailable }
    private struct Key: Equatable {
        let path: String, ids: [String], count: Int, db: HermesReader.Stamp, wal: HermesReader.Stamp?
    }
    private var cache: (Key, ChatPage)?
    typealias Object = [String: Any]
    func read(home: URL, party: Party, count: Int) throws -> ChatPage {
        let file: URL
        switch party.lead.provider {
        case .hermes:
            let parts = party.id.split(separator: "/", maxSplits: party.id.hasPrefix("profile/") ? 2 : 1)
            var dir = home.appendingPathComponent(".hermes")
            if parts.count == 3, parts[0] == "profile", parts[1] != ".", parts[1] != ".." {
                dir = dir.appendingPathComponent("profiles").appendingPathComponent(String(parts[1]))
            } else if parts.count != 2 || parts[0] != "main" {
                throw Issue.unavailable
            }
            file = dir.appendingPathComponent("state.db")
        case .codex:
            let dir = home.appendingPathComponent(".codex")
            let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            guard
                let match = files.filter({
                    $0.hasPrefix("thread_history_") && $0.hasSuffix(".sqlite")
                        && Int($0.dropFirst(15).dropLast(7)) != nil
                }).max(by: { $0.compare($1, options: .numeric) == .orderedAscending })
            else { throw Issue.unavailable }
            file = dir.appendingPathComponent(match)
        case .gemini:
            if party.id.hasPrefix("cli-") {
                return try gemini(home: home, agent: party.lead, count: count)
            }
            return ChatPage(
                lines: party.members.map {
                    ChatLine(id: $0.key, member: $0.id, time: $0.updated, label: "Task", body: $0.task)
                }, note: "Antigravity · task summaries only")
        }
        guard file.resolvingSymlinksInPath().standardizedFileURL == file.standardizedFileURL,
            let dbStamp = HermesReader.Stamp(file.path)
        else { throw Issue.unavailable }
        let key = Key(
            path: file.path, ids: party.members.map(\.id), count: count, db: dbStamp,
            wal: .init(file.path + "-wal"))
        if let cache, cache.0 == key { return cache.1 }
        guard let db = ReadOnlyStore.open(file) else { throw Issue.unavailable }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw Issue.unavailable }
        var page = ChatPage()
        for a in party.members {
            let hermes = a.provider == .hermes
            let sid =
                hermes
                ? String(a.id.split(separator: "/", maxSplits: a.id.hasPrefix("profile/") ? 2 : 1).last ?? "")
                : a.id
            let sql =
                hermes
                ? """
                SELECT m.id,m.timestamp,m.role,CASE WHEN m.role='tool' AND coalesce(m.tool_name,'') != 'delegate_task' THEN substr(m.content,1,4096) ELSE m.content END,
                       m.tool_calls,m.tool_name
                  FROM messages m JOIN sessions s ON s.id=m.session_id
                 WHERE m.session_id=? AND m.active=1 AND coalesce(s.hidden,0)=0 AND coalesce(s.archived,0)=0
                   AND m.role IN ('user','assistant','tool')
                 ORDER BY m.timestamp DESC,m.id DESC LIMIT \(count+1)
                """
                : """
                SELECT item_id,created_at_ms/1000.0,item_type,
                 CASE item_type WHEN 'agentMessage' THEN json_extract(item_json,'$.text')
                  WHEN 'userMessage' THEN (SELECT group_concat(json_extract(value,'$.text'),char(10)) FROM json_each(item_json,'$.content') WHERE json_extract(value,'$.type')='text')
                  WHEN 'collabAgentToolCall' THEN json_extract(item_json,'$.prompt')
                  ELSE json_extract(item_json,'$.status') END,
                 json_extract(item_json,'$.tool'),json_extract(item_json,'$.receiverThreadIds[0]')
                FROM thread_items WHERE thread_id=? AND json_valid(item_json)
                  AND item_type IN ('userMessage','agentMessage','collabAgentToolCall','commandExecution','fileChange','mcpToolCall')
                ORDER BY rollout_ordinal DESC LIMIT \(count+1)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
                throw Issue.unavailable
            }
            defer { sqlite3_finalize(s) }
            guard
                sqlite3_bind_text(s, 1, sid, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
            else { throw Issue.unavailable }
            func field(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
            var n = 0
            var batch = [ChatLine]()
            while true {
                let rc = sqlite3_step(s)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw Issue.unavailable }
                if n == count {
                    page.more = true
                    break
                }
                n += 1
                let time = Date(timeIntervalSince1970: sqlite3_column_double(s, 1))
                let id = a.key + "/" + field(0)
                let role = field(2)
                let body = field(3)
                var row = [ChatLine]()
                func append(_ kind: String, _ value: String, tool: Bool = false, target: String = "") {
                    guard !value.isEmpty || tool else { return }
                    row.append(
                        ChatLine(
                            id: id + "-\(row.count)", member: a.id, time: time, label: safeText(kind, 100),
                            body: chatText(value), tool: tool,
                            target: party.members.first {
                                $0.provider == .hermes && $0.id.hasSuffix("/" + target) && !target.isEmpty
                            }?.id ?? target))
                }
                switch role {
                case "user", "userMessage":
                    append(a.parent.isEmpty ? "User" : "Input", body)
                case "assistant", "agentMessage":
                    append("", body)
                    if hermes, !field(4).isEmpty,
                        let calls = try? JSONSerialization.jsonObject(with: Data(field(4).utf8)) as? [Object]
                    {
                        for c in calls {
                            let fn = c["function"] as? Object ?? c
                            let name = fn["name"] as? String ?? "Tool"
                            let args = fn["arguments"] as? Object ?? object(fn["arguments"] as? String ?? "")
                            let to =
                                ["target", "recipient", "subagent_id", "to"].compactMap { args[$0] as? String }
                                .first ?? ""
                            let message =
                                ["message", "text", "body", "content", "prompt", "goal"].compactMap {
                                    args[$0] as? String
                                }.first ?? ""
                            if name == "delegate_task", let tasks = args["tasks"] as? [Object] {
                                for task in tasks {
                                    let text = ["goal", "context"].compactMap { task[$0] as? String }.joined(
                                        separator: "\n\n")
                                    append("Assignment", text)
                                }
                            } else if [
                                "delegate_task", "send_message", "message_agent", "subagent.steer", "request_help",
                                "publish_handoff", "broadcast_team",
                            ].contains(name), !message.isEmpty {
                                append(name, message, target: to)
                            } else {
                                let path =
                                    ["path", "file_path", "action", "pattern"].compactMap { args[$0] as? String }
                                    .first ?? ""
                                append(name, path, tool: true)
                            }
                        }
                    }
                case "tool":
                    let obj = object(body)
                    if field(5) == "delegate_task" {
                        let results = obj["results"] as? [Object] ?? [obj]
                        for r in results {
                            if let summary = r["summary"] as? String { append("Delegation result", summary) }
                        }
                    }
                    let failed =
                        (obj["error"] as? String)?.isEmpty == false || (obj["exit_code"] as? Int ?? 0) != 0
                        || obj["success"] as? Bool == false
                    let outcome = failed ? "Error" : obj["status"] as? String ?? "Returned"
                    append(field(5), outcome, tool: true)
                case "collabAgentToolCall":
                    append(field(4), body, tool: body.isEmpty, target: field(5))
                default: append(role, body, tool: true)
                }
                batch.append(contentsOf: row.reversed())
            }
            page.lines.append(contentsOf: batch.reversed())
        }
        page.lines.sort { $0.time < $1.time }
        cache = (key, page)
        return page
    }
    private func gemini(home: URL, agent: Agent, count: Int) throws -> ChatPage {
        let parts = agent.id.dropFirst(4).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0] != ".", parts[0] != "..",
            parts[1].hasPrefix("session-")
        else { throw Issue.unavailable }
        let file = home.appendingPathComponent(".gemini/tmp").appendingPathComponent(String(parts[0]))
            .appendingPathComponent("chats").appendingPathComponent(String(parts[1]))
        guard ["json", "jsonl"].contains(file.pathExtension),
            file.resolvingSymlinksInPath().standardizedFileURL == file.standardizedFileURL,
            let stamp = HermesReader.Stamp(file.path)
        else { throw Issue.unavailable }
        let key = Key(path: file.path, ids: [agent.id], count: count, db: stamp, wal: nil)
        if let cache, cache.0 == key { return cache.1 }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let records: [Object]
        if file.pathExtension == "jsonl" {
            records = data.split(separator: 10).reversed().lazy.compactMap { line -> Object? in
                guard let r = try? JSONSerialization.jsonObject(with: line) as? Object else { return nil }
                return r["message"] as? Object ?? r
            }.prefix(count + 1).reversed()
        } else {
            guard let chat = try JSONSerialization.jsonObject(with: data) as? Object,
                let list = chat["messages"] as? [Object]
            else { throw Issue.unavailable }
            records = list
        }
        let iso = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var page = ChatPage(more: records.count > count)
        for (i, r) in records.suffix(count).enumerated() {
            let type = r["type"] as? String ?? r["role"] as? String ?? ""
            guard ["user", "gemini", "assistant"].contains(type) else { continue }
            let parts = r["content"] as? [Object] ?? []
            let content =
                r["content"] as? String
                ?? parts.compactMap { ($0["thought"] as? Bool) == true ? nil : $0["text"] as? String }.joined(
                    separator: "\n")
            guard !content.isEmpty else { continue }
            let ts = r["timestamp"] as? String ?? ""
            let at = precise.date(from: ts) ?? iso.date(from: ts) ?? agent.updated
            page.lines.append(
                ChatLine(
                    id: agent.key + "/" + (r["id"] as? String ?? "\(ts)-\(i)"), member: agent.id, time: at,
                    label: type == "user" ? "User" : "", body: chatText(content)))
        }
        cache = (key, page)
        return page
    }
    private func object(_ string: String) -> Object {
        (try? JSONSerialization.jsonObject(with: Data(string.utf8))) as? Object ?? [:]
    }
}
