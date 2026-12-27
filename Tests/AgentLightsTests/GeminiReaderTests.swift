import Foundation
import SQLite3
import XCTest

@testable import AgentLights

final class GeminiReaderTests: XCTestCase {
    private let fm = FileManager.default
    private let reader = GeminiReader()
    private func createFixture() throws -> (URL, OpaquePointer, OpaquePointer) {
        let home = fm.temporaryDirectory.appendingPathComponent("fixture \(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        func createIndex(_ folder: String) throws -> OpaquePointer {
            let base = home.appendingPathComponent(".gemini/" + folder)
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            var db: OpaquePointer?
            XCTAssertTrue(
                sqlite3_open(base.appendingPathComponent("conversation_summaries.db").path, &db) == SQLITE_OK)
            XCTAssertTrue(
                sqlite3_exec(
                    db,
                    """
                    PRAGMA journal_mode=WAL;
                    CREATE TABLE conversation_summaries (conversation_id TEXT, title TEXT, preview TEXT,
                    last_modified_time DATETIME, status TEXT, agent_name TEXT, not_fully_idle NUMERIC,
                    has_waiting_steps NUMERIC, killed NUMERIC, model TEXT, source TEXT);
                    """, nil, nil, nil) == SQLITE_OK)
            return db!
        }
        let app = try createIndex("antigravity")
        let cli = try createIndex("antigravity-cli")
        addTeardownBlock {
            sqlite3_close(app)
            sqlite3_close(cli)
        }
        XCTAssertTrue(
            sqlite3_exec(
                app,
                """
                INSERT INTO conversation_summaries VALUES
                ('busy', 'Review API', '', datetime('now', '-45 seconds'), 'CASCADE_RUN_STATUS_RUNNING', 'Worker', 0, 0, 0, 'test', ''),
                ('flag', '', 'Testing', datetime('now'), 'CASCADE_RUN_STATUS_IDLE', '', 1, 0, 0, '', ''),
                ('wait', '', 'Request inputs', datetime('now','-3 hours'), 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, 0, '', 'CORTEX_TRAJECTORY_SOURCE_CLI'),
                ('stale', 'Old', '', datetime('now', '-5 hours'), 'CASCADE_RUN_STATUS_RUNNING', '', 1, 0, 0, '', ''),
                ('killed', 'Stopped', '', datetime('now'), 'CASCADE_RUN_STATUS_BUSY', '', 1, 1, 1, '', '');
                """, nil, nil, nil) == SQLITE_OK)
        XCTAssertTrue(
            sqlite3_exec(
                cli,
                """
                INSERT INTO conversation_summaries VALUES
                ('wait', '', 'Request inputs', datetime('now','-3 hours'), 'CASCADE_RUN_STATUS_IDLE', '', 0, 1, 0, '', '');
                ALTER TABLE conversation_summaries ADD COLUMN app_data_dir TEXT DEFAULT 'antigravity-cli';
                ALTER TABLE conversation_summaries ADD COLUMN non_top_level INTEGER DEFAULT 1;
                ALTER TABLE conversation_summaries ADD COLUMN nesting_depth INTEGER DEFAULT 0;
                ALTER TABLE conversation_summaries ADD COLUMN parent_conversation_id TEXT DEFAULT '';
                ALTER TABLE conversation_summaries ADD COLUMN spawner_conversation_id TEXT DEFAULT '';
                ALTER TABLE conversation_summaries ADD COLUMN workspace_uris TEXT DEFAULT '[]';
                UPDATE conversation_summaries SET last_modified_time='2026-01-01 01:01:01.100' WHERE conversation_id='wait';
                """, nil, nil, nil) == SQLITE_OK)
        XCTAssertTrue(
            sqlite3_exec(
                app,
                """
                UPDATE conversation_summaries SET last_modified_time='2026-01-01 01:01:01.100' WHERE conversation_id='wait';
                """, nil, nil, nil) == SQLITE_OK)
        return (home, app, cli)
    }

    func testNativeSourcePrecedenceAndStaleStatus() throws {
        let (home, app, _) = try createFixture()
        let now = Date()
        let project = home.appendingPathComponent(".gemini/tmp/project/chats")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try #"""
        {"messages":[{"type":"user","content":"Older"},{"type":"user","content":[{"text":"Newer"}]},{"type":"gemini","model":"gemini-3"}]}
        """#.write(to: project.appendingPathComponent("session-test.json"), atomically: true, encoding: .utf8)
        try #"""
        {"type":"user","content":"Archive"}
        {"type":"gemini","content":"Done"}
        """#.write(to: project.appendingPathComponent("session-test.jsonl"), atomically: true, encoding: .utf8)
        let feed = reader.read(home: home, now: now)
        let agents = Dictionary(uniqueKeysWithValues: feed.agents.map { ($0.id, $0) })
        XCTAssertTrue(agents.count == 7)
        XCTAssertTrue(agents["agy-busy"]?.activity == .working && agents["agy-busy"]?.name == "Worker · test")
        XCTAssertTrue(agents["agy-flag"]?.activity == .working)
        XCTAssertTrue(agents["agy-wait"]?.activity == .waiting && agents["agy-wait"]?.name == "Antigravity CLI")
        XCTAssertTrue(agents["agy-stale"]?.activity == .quiet && agents["agy-killed"]?.activity == .idle)
        XCTAssertTrue(agents["cli-project/session-test.json"]?.task == "Newer")
        XCTAssertTrue(agents["cli-project/session-test.jsonl"]?.task == "Archive")
        XCTAssertTrue(feed.agents.filter({ $0.activity == .recent }).count == 2)
        XCTAssertTrue(
            sqlite3_exec(
                app,
                "UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE' WHERE conversation_id='busy'",
                nil, nil, nil) == SQLITE_OK)
        let second = reader.read(home: home, now: now.addingTimeInterval(90))
        XCTAssertTrue(second.agents.first(where: { $0.id == "agy-busy" })?.activity == .idle)
        XCTAssertTrue(!second.agents.contains(where: { $0.activity == .recent }))
        XCTAssertTrue(
            sqlite3_exec(
                app,
                """
                UPDATE conversation_summaries SET last_modified_time='2026-01-01 01:01:01.900' WHERE conversation_id='wait';
                """, nil, nil, nil) == SQLITE_OK)
        XCTAssertTrue(
            reader.read(home: home, now: now).agents.first(where: { $0.id == "agy-wait" })?.activity == .idle)
    }

    func testValidateOriginalWorkspaceAndLaunchOnlyThroughStub() throws {
        let (home, _, cli) = try createFixture()
        let rawID = UUID().uuidString.lowercased()
        let id = "agy-" + rawID
        let conversation = home.appendingPathComponent(".gemini/antigravity-cli/conversations/" + rawID + ".db")
        let workspace = home.appendingPathComponent("Test's folder & (test) #1 – test", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: conversation.deletingLastPathComponent(), withIntermediateDirectories: true)
        func workspaceLookup(_ allowWaiting: Bool = false) -> URL? {
            reader.resumeWorkspace(id: id, home: home, allowWaiting: allowWaiting)
        }
        XCTAssertTrue(!reader.isCLIConversation(id: id, home: home) && workspaceLookup() == nil)
        try Data("fixture".utf8).write(to: conversation)
        XCTAssertTrue(reader.isCLIConversation(id: id, home: home) && workspaceLookup() == nil)
        for bad in [rawID, "cli-" + rawID, "agy-../" + rawID, id + ".db", "agy-' OR 1=1", id + "\0"] {
            XCTAssertTrue(!reader.isCLIConversation(id: bad, home: home))
            XCTAssertTrue(reader.resumeWorkspace(id: bad, home: home, allowWaiting: true) == nil)
        }
        XCTAssertTrue(
            sqlite3_exec(
                cli,
                """
                INSERT INTO conversation_summaries (conversation_id,last_modified_time,status,not_fully_idle,killed,has_waiting_steps,source)
                VALUES ('\(rawID)',datetime('now','-1 day'),'CASCADE_RUN_STATUS_IDLE',0,0,0,'');
                """, nil, nil, nil) == SQLITE_OK)
        func update(_ fields: String) {
            let query = "UPDATE conversation_summaries SET \(fields) WHERE conversation_id = '\(rawID)'"
            XCTAssertTrue(sqlite3_exec(cli, query, nil, nil, nil) == SQLITE_OK)
        }
        func setPaths(_ paths: [String]) throws {
            let json = String(decoding: try JSONEncoder().encode(paths), as: UTF8.self)
            update("workspace_uris = '" + json.replacingOccurrences(of: "'", with: "''") + "'")
        }
        let good = workspace.absoluteString
        for invalid in [
            [], [good, good], ["file://user:pass@localhost/"], ["file://localhost/"], ["https://example.org/"],
            ["file:////tmp"], ["file:///tmp%00"], ["file:///tmp?code=test"], ["file:///tmp#fragment"],
            [workspace.appendingPathComponent("absent").absoluteString], [conversation.absoluteString],
        ] {
            try setPaths(invalid)
            XCTAssertTrue(workspaceLookup(true) == nil)
        }
        try setPaths([good])
        XCTAssertTrue(workspaceLookup()?.path == workspace.path)
        for changed in [
            "killed=1", "not_fully_idle=1", "nesting_depth=1", "parent_conversation_id='parent'",
            "spawner_conversation_id='parent'", "app_data_dir='antigravity'",
            "source='CORTEX_TRAJECTORY_SOURCE_DESKTOP'",
            "status='CASCADE_RUN_STATUS_RUNNING'", "status='CASCADE_RUN_STATUS_BUSY'",
            "status='CASCADE_RUN_STATUS_CANCELING'", "status='unknown'", "status=''",
        ] {
            update(changed)
            XCTAssertTrue(workspaceLookup(true) == nil)
            update(
                "killed=0, not_fully_idle=0, nesting_depth=0, parent_conversation_id='', spawner_conversation_id='', app_data_dir='antigravity-cli', source='', status='CASCADE_RUN_STATUS_IDLE'"
            )
        }
        update("app_data_dir='/example/antigravity-cli', has_waiting_steps=1")
        XCTAssertTrue(workspaceLookup() == nil && workspaceLookup(true)?.path == workspace.path)
        update("has_waiting_steps=0, status='CASCADE_RUN_STATUS_WAITING'")
        XCTAssertTrue(workspaceLookup() == nil && workspaceLookup(true)?.path == workspace.path)
        update("has_waiting_steps=1, status='CASCADE_RUN_STATUS_BUSY'")
        XCTAssertTrue(workspaceLookup(true) == nil)
        update("status='CASCADE_RUN_STATUS_IDLE', has_waiting_steps=0, not_fully_idle=0")
        let tool = home.appendingPathComponent(".local/bin/agy")
        try fm.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stub = """
            #!/bin/zsh -f
            echo "$PWD" >> ./record
            for arg in "$@"; do print -r -- "$arg" >> ./record; done
            if [[ $1 = "server" && -f ./fail ]]; then exit 5; fi
            exit 0
            """
        try stub.write(to: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let item = try XCTUnwrap(SessionReader().poll(home: home).items.first { $0.id == id })
        let input = try ContinuationPlan.make(item, goal: true, home: home)
        guard input.binary == tool else { return XCTFail("Only the local test double may run") }
        XCTAssertEqual(input.directory.path, workspace.path)
        XCTAssertEqual(input.uuid, rawID)
        let log = workspace.appendingPathComponent("record")
        func attempt(goal: Bool, shouldFail: Bool = false) throws -> [String] {
            let file = home.appendingPathComponent("test.command")
            let cmd = input.command(goal: goal)
            guard cmd.contains(quoteTest(tool.path)) else { return [] }
            XCTAssertTrue(!cmd.contains("--dangerously") && !cmd.contains("--continue"))
            try cmd.write(to: file, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-f", file.path]
            try p.run()
            p.waitUntilExit()
            XCTAssertTrue(shouldFail ? p.terminationStatus != 0 : p.terminationStatus == 0)
            XCTAssertTrue(!fm.fileExists(atPath: file.path))
            let result = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
            try fm.removeItem(at: log)
            return result
        }
        func quoteTest(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let resume = try attempt(goal: false)
        XCTAssertTrue(
            resume == [workspace.path, "--settings", #"{"sharedServer":"attach"}"#, "--conversation", rawID])
        let pass = try attempt(goal: true)
        XCTAssertTrue(
            pass == [
                workspace.path, "server", "start", workspace.path, "--server", "--conversation", rawID,
                "--prompt-interactive", "/goal " + ContinuationPlan.instruction,
            ])
        try Data().write(to: workspace.appendingPathComponent("fail"))
        let stopped = try attempt(goal: true, shouldFail: true)
        XCTAssertTrue(stopped == [workspace.path, "server", "start"])
        update("has_waiting_steps=1")
        XCTAssertTrue((try? ContinuationPlan.make(item, goal: true, home: home)) == nil)
        let waiting = try XCTUnwrap(SessionReader().poll(home: home).items.first { $0.id == id })
        XCTAssertTrue((try? ContinuationPlan.make(waiting, goal: true, home: home)) == nil)
        XCTAssertTrue((try? ContinuationPlan.make(waiting, goal: false, home: home)) != nil)
        update("has_waiting_steps=0, title='Different task'")
        XCTAssertTrue((try? ContinuationPlan.make(item, goal: true, home: home)) == nil)
    }
}
