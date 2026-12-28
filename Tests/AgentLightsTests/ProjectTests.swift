import Foundation
import SQLite3
import XCTest

@testable import AgentLights

final class ProjectTests: XCTestCase {
    func testPartyAndTranscript() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent(".hermes/profiles/demo")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ str: String) {
            XCTAssertEqual(sqlite3_exec(db, str, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        }
        let text = String(repeating: "A real line with spaces and punctuation.\n", count: 440) + "final line."
        sql(
            """
            PRAGMA journal_mode=WAL;
            CREATE TABLE sessions(id TEXT,parent_session_id TEXT,source TEXT,model TEXT,title TEXT,started_at REAL,ended_at REAL,hidden INT,archived INT,cwd TEXT);
            CREATE TABLE messages(id INTEGER PRIMARY KEY,session_id TEXT,timestamp REAL,role TEXT,content TEXT,tool_name TEXT,tool_calls TEXT,active INT,reasoning_content TEXT);
            INSERT INTO sessions VALUES ('lead',NULL,'local','Nova','Bridge',12,NULL,0,0,'/demo'),
            ('worker','lead','subagent','Nova','Notes',22,NULL,0,0,'/demo'),
            ('b',NULL,'oneshot','Spark','Tests',23,NULL,0,0,'/demo'),
            ('unrelated',NULL,'oneshot','Spark','Unrelated',23,NULL,0,0,'/other'),
            ('hidden',NULL,'local','Nova','Hidden',24,NULL,1,0,'/demo');
            INSERT INTO messages VALUES (1,'lead',20,'assistant','Assigning review',NULL,'[{"function":{"name":"terminal","arguments":{"command":"hermes chat --oneshot -q hello","workdir":"/demo"}}}]',1,NULL),
            (2,'worker',25,'assistant','Checking notes',NULL,'[{"function":{"name":"message_agent","arguments":{"target":"lead","message":"Ready"}}}]',1,'private-marker'),
            (3,'worker',26,'tool','{"error":"sample"}','read_file',NULL,1,NULL),
            (4,'worker',27,'assistant','deleted-marker',NULL,NULL,0,NULL),
            (5,'b',28,'assistant','\(text)',NULL,NULL,1,NULL),
            (6,'unrelated',29,'user','unrelated-marker',NULL,NULL,1,NULL),
            (7,'hidden',30,'user','hidden-marker',NULL,NULL,1,NULL);
            """)
        let feed = HermesReader().read(home: home, now: Date(timeIntervalSince1970: 30))
        let groups = Party.group(Snapshot(items: feed.agents))
        XCTAssertEqual(groups.count, 2)
        let party = try XCTUnwrap(groups.first)
        XCTAssertEqual(party.members.count, 3)
        XCTAssertEqual(party.members.filter(\.inferred).count, 1)
        XCTAssertEqual(party.members.first(where: { $0.inferred })?.model, "Spark")
        let reader = ProjectReader()
        let short = try reader.read(home: home, party: party, count: 1)
        XCTAssertTrue(short.more)
        let full = try reader.read(home: home, party: party, count: 40)
        XCTAssertFalse(full.more)
        XCTAssertEqual(full.lines.last?.body, text)
        XCTAssertTrue(full.lines.contains { $0.body == "Ready" && !$0.tool })
        XCTAssertFalse(full.lines.contains { $0.body.contains("marker") })
        sql("INSERT INTO messages VALUES (8,'worker',40,'assistant','password=sampleSecret',NULL,NULL,1,NULL)")
        let update = try reader.read(home: home, party: party, count: 40)
        XCTAssertEqual(update.lines.last?.body, "[hidden]")
        XCTAssertEqual(update.lines.count, full.lines.count + 1)
    }

    func testCodexMessages() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent(".codex")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("thread_history_1.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE thread_items(thread_id TEXT,item_id TEXT,created_at_ms INT,item_json TEXT,item_type TEXT,rollout_ordinal INT);
            INSERT INTO thread_items VALUES ('t','1',1000,'{"content":[{"type":"text","text":"Hi"}]}','userMessage',1),
            ('t','2',1100,'{"text":"private"}','reasoning',2),
            ('t','3',1200,'{"prompt":"Please review","receiverThreadIds":["r"],"tool":"sendInput"}','collabAgentToolCall',3),
            ('t','4',1300,'{"text":"Finished."}','agentMessage',4);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let a = Agent(id: "t", provider: .codex, name: "Team", task: "Notes", activity: .idle, updated: Date())
        let result = try ProjectReader().read(home: home, party: Party(id: "t", members: [a]), count: 40)
        XCTAssertEqual(result.lines.map(\.body), ["Hi", "Please review", "Finished."])
        XCTAssertEqual(result.lines[1].target, "r")
    }

    func testGeminiMessages() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent(".gemini/tmp/sample/chats")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for ext in ["json", "jsonl"] {
            let name = "session-demo." + ext
            let records = [
                #"{"type":"user","content":"Check"}"#,
                #"{"type":"gemini","content":[{"text":"ignored","thought":true},{"text":"Ready"}]}"#,
            ]
            let text =
                ext == "json"
                ? "{\"messages\":[" + records.joined(separator: ",") + "]}" : records.joined(separator: "\n")
            try Data(text.utf8).write(to: dir.appendingPathComponent(name))
            let a = Agent(
                id: "cli-sample/" + name, provider: .gemini, name: "Gemini", task: "Notes", activity: .recent,
                updated: Date())
            let result = try ProjectReader().read(home: home, party: Party(id: a.id, members: [a]), count: 40)
            XCTAssertEqual(result.lines.map(\.body), ["Check", "Ready"])
        }
    }
}
