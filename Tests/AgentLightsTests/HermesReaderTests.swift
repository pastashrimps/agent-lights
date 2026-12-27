import Foundation
import SQLite3
import XCTest

@testable import AgentLights

final class HermesReaderTests: XCTestCase {
    func testLiveLeasesDelegationExpiryAndProfileCoverage() throws {
        let reader = HermesReader()
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("test-" + UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let root = home.appendingPathComponent(".hermes")
        let when = Date(timeIntervalSince1970: 2000)
        func read(_ time: TimeInterval = 0) -> Feed { reader.read(home: home, now: when.addingTimeInterval(time)) }
        XCTAssertTrue(read().agents.isEmpty)
        for d in ["garage", "backup", "brand-new"] {
            try files.createDirectory(
                at: root.appendingPathComponent("profiles/" + d), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("profiles/brand-new/config.yaml"))
        let state = root.appendingPathComponent("state.db").path
        var db: OpaquePointer?
        func execute(_ sql: String) {
            let err = sqlite3_exec(db, sql, nil, nil, nil)
            XCTAssertTrue(err == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        }
        XCTAssertTrue(sqlite3_open(state, &db) == SQLITE_OK)
        execute(
            """
            PRAGMA journal_mode=WAL;
            CREATE TABLE sessions(id TEXT, source TEXT, title TEXT, started_at REAL, ended_at REAL, last_activity_at REAL, message_count INT, hidden INT, archived INT);
            CREATE TABLE messages(session_id TEXT, role TEXT, timestamp REAL, content TEXT, tool_calls TEXT);
            CREATE TABLE session_turn_leases(conversation_id TEXT, holder TEXT, acquired_at REAL, expires_at REAL);
            CREATE TABLE resumable_subagents(subagent_id TEXT, state TEXT, record_json TEXT, owner_pid INT, updated_at REAL, expires_at REAL);
            INSERT INTO sessions VALUES
             ('one','local','Latest project',1900,NULL,1995,1,0,0),
             ('two','local',NULL,1898,NULL,1990,2,0,0),
             ('three','subagent','Final answer',1800,NULL,1999,2,0,0),
             ('four','acp',NULL,1900,1990,NULL,0,0,0),
             ('five','local','Prior task',1997,1999,1998,1,0,0),
             ('six','local','Invisible',1990,NULL,1999,1,1,0),
             ('seven','local','Archived',1990,NULL,1999,1,0,1),
             ('eight','subagent','Initial title',1912,NULL,1981,1,0,0),
             ('nine','local','Queued',1997,NULL,1997,0,0,0);
            INSERT INTO messages VALUES
             ('one','assistant',1995,'Running','[{}]'),
             ('two','user',1990,'Find  local
             files',NULL),
             ('three','assistant',1999,'Done',NULL),
             ('five','user',1998,'Finished',NULL);
            INSERT INTO session_turn_leases VALUES
             ('one','pid=\(getpid()):turn=one',1991,2050),
             ('nine','turn=nine',1997,2050),
             ('three','turn=expired',1901,1998),
             ('two','pid=2147483645:turn=dead',1990,2200);
            INSERT INTO resumable_subagents VALUES
             ('run-1', 'running', '{"session_id":"eight","goal":"Delegate work"}',\(getpid()),1999,NULL),
             ('run-2', 'claimed', '{"session_id":"standalone","goal":"Write docs"}',\(getpid()),1999,NULL);
            """)
        let a = read().agents
        XCTAssertTrue(a.count == 8, a.map(\.task).joined(separator: ", "))
        XCTAssertTrue(
            Set(a.filter { $0.activity == .working }.map(\.task)) == [
                "Latest project", "Delegate work", "Write docs", "Queued",
            ], a.map { $0.task + "=" + $0.activity.rawValue }.joined(separator: ", "))
        XCTAssertTrue(a.filter { $0.activity == .recent }.map(\.task) == ["Find local files"])
        XCTAssertTrue(
            Set(a.filter { $0.activity == .idle }.map(\.task)) == [
                "Final answer", "No recorded tasks", "Prior task",
            ])
        XCTAssertTrue(read(100).agents.filter { $0.activity == .working }.count == 2)
        XCTAssertTrue(read(100).agents.filter { $0.activity == .recent }.isEmpty)
        execute(
            "UPDATE sessions SET title='Updated' WHERE id='one';DELETE FROM session_turn_leases;UPDATE resumable_subagents SET state='completed';"
        )
        let changed = read().agents
        XCTAssertTrue(changed.filter { $0.activity == .working }.isEmpty)
        XCTAssertTrue(changed.filter { $0.task == "Updated" }.count == 1)
        sqlite3_close(db)
        for d in ["garage", "backup"] {
            let path = root.appendingPathComponent("profiles/" + d + "/state.db").path
            XCTAssertTrue(sqlite3_open(path, &db) == SQLITE_OK)
            execute("CREATE TABLE sessions(id TEXT, title TEXT, started_at REAL);")
            if d == "garage" {
                for n in 0...49 { execute("INSERT INTO sessions VALUES ('\(n)','Task \(n)',\(n))") }
            }
            sqlite3_close(db)
        }
        func stateFiles() -> [String] { (try? files.contentsOfDirectory(atPath: root.path).sorted()) ?? [] }
        let before = stateFiles()
        let b = read(100).agents
        XCTAssertTrue(b.count == 21 || b.count == 22)
        XCTAssertTrue(
            Set(b.map { String($0.name.split(separator: " ")[0]) }) == [
                "Default", "garage", "backup", "brand-new",
            ])
        XCTAssertTrue(b.contains { $0.task == "Task 49" && $0.activity == .idle })
        XCTAssertTrue(stateFiles() == before)
    }
}
