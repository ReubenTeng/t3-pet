import Foundation
import Testing
@testable import T3PetCore

struct TrayModelTests {
    private func row(_ index: Int, _ state: ThreadState, title: String = "Example") -> ThreadSummary {
        ThreadSummary(id: String(index), title: title, projectName: nil, state: state,
                      fromSubagent: false, isStale: false, updatedAt: Date(timeIntervalSince1970: Double(index)))
    }

    private func snapshot(_ rows: [ThreadSummary]) -> PetSnapshot {
        PetSnapshot(threads: rows, petState: rows.map(\.state).max() ?? .idle, needsInputCount: 0, source: .ok)
    }

    @Test func groupsActiveSectionsByPriority() {
        let rows = [row(1, .ready), row(2, .running), row(3, .sleeping), row(4, .needsInput), row(5, .idle), row(6, .blocked)]
        #expect(TrayModel.build(snapshot(rows)).sections.map(\.state) == [.needsInput, .blocked, .ready, .running])
    }

    @Test func runningShowsFiveNewestAndCountsTheRest() throws {
        let running = (1...7).map { row($0, .running) }
        let section = try #require(TrayModel.build(snapshot(running)).sections.first)
        #expect(section.rows.map(\.id) == ["7", "6", "5", "4", "3"])
        #expect(section.hiddenCount == 2)
    }

    @Test func emptySnapshotHasNoSections() {
        #expect(TrayModel.build(snapshot([])).sections.isEmpty)
    }

    @Test func preservesLongEmojiTitle() throws {
        let title = String(repeating: "👩🏽‍💻", count: 300)
        let section = try #require(TrayModel.build(snapshot([row(1, .needsInput, title: title)])).sections.first)
        #expect(section.rows.first?.title == title)
    }
}
