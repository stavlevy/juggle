@testable import Juggle
import XCTest

final class SessionLookTests: XCTestCase {
    private func session(_ id: String, look: String? = nil) -> Session {
        var s = Session(id: id, title: id, cwd: "", appBundle: "", termProgram: "", status: .done, since: .distantPast, lastUpdate: .distantPast)
        s.look = look
        return s
    }

    func testSessionsOfOneAppGetDifferentColoursAndKeepThem() {
        let ids = (0..<8).map { DoneWatcher.idPrefix + "agent-\($0)" }
        let first = SessionLook.give(to: ids.map { session($0) })
        XCTAssertEqual(Set(first.compactMap(\.look)).count, 8)
        XCTAssertEqual(SessionLook.give(to: first), first)

        let more = SessionLook.give(to: [session(DoneWatcher.idPrefix + "agent-new")] + first.dropFirst())
        XCTAssertEqual(more[0].look, first[0].look, "the colour nobody has any more")
        XCTAssertEqual(Array(more.dropFirst()), Array(first.dropFirst()))
    }

    func testEachAppStartsItsColoursAgain() {
        let list = SessionLook.give(to: [session("a"), session(DoneWatcher.idPrefix + "b"), session(GrokBotRecords.idPrefix + "c", look: "red hex")])
        XCTAssertEqual(list.map(\.look), ["blue", "blue", "red hex"])
        XCTAssertFalse(SessionLook.given.contains("violet"), "violet says that something needs you")
    }
}
