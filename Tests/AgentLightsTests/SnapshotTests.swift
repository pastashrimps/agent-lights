import Foundation
import XCTest

@testable import AgentLights

final class SnapshotTests: XCTestCase {
    private var subject: Snapshot {
        var data = Snapshot()
        func add(_ id: String, _ provider: Provider, _ state: Activity) {
            data.items.append(
                Agent(
                    id: id, provider: provider, name: "Example", task: "Task \(id)",
                    activity: state, updated: Date(timeIntervalSince1970: 100)))
        }
        add("A", .codex, .waiting)
        add("B", .codex, .working)
        add("C", .gemini, .quiet)
        add("D", .codex, .idle)
        add("E", .hermes, .idle)
        return data
    }

    func testEmptyHomeProducesSourceNotes() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let empty = SessionReader().poll(home: missing)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertEqual(empty.notes.count, Provider.allCases.count)
    }

    func testQuietSessionStaysVisibleWithoutIncreasingActiveCount() {
        let filtered = subject.filtered(provider: nil, search: "", live: true, privacy: false)
        XCTAssertEqual(filtered.map(\.id), ["A", "B", "C"])
        XCTAssertEqual(subject.working, 1)
        XCTAssertEqual(subject.waiting, 1)
    }

    func testFirstIdleProviderPrecedesRepeatedHistory() {
        let rows = subject.filtered(provider: nil, search: "", live: false, privacy: false)
        XCTAssertEqual(rows.map(\.id), ["A", "B", "C", "E", "D"])
    }

    func testHiddenTextCannotBeInferredFromSearch() {
        let search = { (hidden: Bool) in
            self.subject.filtered(provider: .codex, search: "Task", live: false, privacy: hidden)
        }
        XCTAssertTrue(search(true).isEmpty)
        XCTAssertEqual(search(false).count, 3)
    }

    func testSummaryOmitsAllDetailsAndTasksOmitsIdleHistory() throws {
        let summary = String(decoding: try subject.json(showTasks: false), as: UTF8.self)
        let detailed = String(decoding: try subject.json(showTasks: true), as: UTF8.self)
        XCTAssertFalse(summary.contains("Task"))
        XCTAssertFalse(summary.contains("Example"))
        XCTAssertTrue(detailed.contains("Task A"))
        XCTAssertTrue(detailed.contains("Task B"))
        XCTAssertFalse(detailed.contains("Task C"))
        XCTAssertFalse(detailed.contains("Task D"))
    }

    func testDisplayRedactsCredentialShapesBeforeTruncation() {
        XCTAssertEqual(safeText("hello\n\t world", 90), "hello world")
        let sample = "sk-" + String(repeating: "x", count: 24)
        XCTAssertEqual(safeText("token: sample " + sample, 90), "[hidden] [hidden]")
        XCTAssertEqual(safeText(sample, 4), "[hid")
    }
}
