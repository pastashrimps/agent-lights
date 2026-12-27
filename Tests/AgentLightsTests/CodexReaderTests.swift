import Foundation
import SQLite3
import XCTest

@testable import AgentLights

final class CodexReaderTests: XCTestCase {
    func testTurnStateSubagentTitlesAndWALIsolation() throws {
        let reader = CodexReader()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func snapshot() -> [String: Agent] {
            Dictionary(uniqueKeysWithValues: reader.read(home: root, now: now).agents.map { ($0.id, $0) })
        }
        func db(_ name: String, _ sql: String) {
            var d: OpaquePointer?
            XCTAssertTrue(sqlite3_open(folder.appendingPathComponent(name).path, &d) == SQLITE_OK)
            defer { sqlite3_close(d) }
            let code = sqlite3_exec(d, sql, nil, nil, nil)
            XCTAssertTrue(code == SQLITE_OK, String(cString: sqlite3_errmsg(d)))
        }
        XCTAssertTrue(snapshot().isEmpty)
        db(
            "state_5.sqlite",
            """
            create table threads(id text primary key, updated_at int, title text, name text, source text,
                                 archived int default 0, agent_nickname text, agent_path text, cwd text);
            insert into threads (id,updated_at,title,name,source,archived) values
               ('a',1999999998,'hello','Fix the app','vscode',0),
               ('b',1999999997,'hello','Guard','{"subagent":{"other":"guardian"}}',0),
               ('c',1999999996,'hello','Archive','cli',1),
               ('d',1999999995,'','','{"subagent":{"thread_spawn":{"parent_thread_id":"a"}}}',0),
               ('e',1999999994,'Old','Old thread','cli',0),
               ('f',1999999993,'Test','Failed thread','cli',0),
               ('g',1999999992,'Last','Old turn','cli',0);
            update threads set agent_nickname='Ada',agent_path='/root/quick_check' where id='d';
            """)
        let fallback = snapshot()
        XCTAssertTrue(fallback.count == 5)
        XCTAssertTrue(fallback["a"]?.activity == .recent)
        XCTAssertTrue(fallback["d"]?.name == "Ada · quick check")
        XCTAssertTrue(fallback["d"]?.task == "Fix the app")
        db(
            "thread_history_1.sqlite",
            """
            create table thread_turns(thread_id text, turn_id text, started_at int, completed_at int, rollout_ordinal int, status text);
            create table thread_items(thread_id text, turn_id text, created_at_ms int, completed_at_ms int, rollout_ordinal int, item_type text);
            insert into thread_turns values ('a','t1',1999999000,NULL,1,'inProgress'),
               ('d','t2',1999999994,NULL,1,'inProgress'),
               ('e','t3',1999998000,NULL,1,'inProgress'),
               ('f','t4',1999999993,1999999999,1,'failed'),
               ('g','t5',1999999966,NULL,1,'inProgress'),
               ('g','t6',1999999991,1999999992,2,'completed');
            insert into thread_items values ('a','t1',1999999998000,1999999999000,1,'fileChange');
            """)
        let live = snapshot()
        XCTAssertTrue(live["a"]?.activity == .working)
        XCTAssertTrue(live["a"]?.task == "Fix the app · Edited files")
        XCTAssertTrue(live["d"]?.activity == .working)
        XCTAssertTrue(live["e"]?.activity == .idle)
        XCTAssertTrue(live["f"]?.activity == .error)
        XCTAssertTrue(live["g"]?.activity == .idle)
        db(
            "state_5.sqlite",
            (1...25).map { "insert into threads (id,updated_at,title) values ('extra\($0)',1999900000,'x');" }
                .joined())
        XCTAssertTrue(snapshot().count == 22)
        db(
            "state_10.sqlite",
            "create table threads(id text primary key, updated_at int, title text); insert into threads values ('alt',1999998999,'title');"
        )
        XCTAssertTrue(snapshot().count == 1)
        XCTAssertTrue(snapshot()["alt"]?.activity == .idle)
        let sidecars = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(
            !sidecars.contains { $0.hasSuffix("-shm") || $0.hasSuffix("-wal") || $0.hasSuffix("-journal") })
        // All changes must be visible from WAL while a writer holds a connection.
        var dbWriter: OpaquePointer?
        XCTAssertTrue(sqlite3_open(folder.appendingPathComponent("state_10.sqlite").path, &dbWriter) == SQLITE_OK)
        defer { sqlite3_close(dbWriter) }
        XCTAssertTrue(
            sqlite3_exec(
                dbWriter, "pragma journal_mode = wal; update threads set title='Committed';", nil, nil, nil)
                == SQLITE_OK)
        XCTAssertTrue(snapshot()["alt"]?.task == "Committed")
        XCTAssertTrue(
            sqlite3_exec(dbWriter, "begin immediate; update threads set title='Pending';", nil, nil, nil)
                == SQLITE_OK)
        XCTAssertTrue(snapshot()["alt"]?.task == "Committed")
        XCTAssertTrue(sqlite3_exec(dbWriter, "commit;", nil, nil, nil) == SQLITE_OK)
        XCTAssertTrue(snapshot()["alt"]?.task == "Pending")
    }
}
