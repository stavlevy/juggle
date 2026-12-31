import XCTest
@testable import Juggle

/// With "In Use" chosen under "Show Sessions", a session joins the list only once it works or needs you: a chat or tab
/// that is merely opened is not listed. Made-up sessions only.
final class OnlyWorkingTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ id: String, _ status: SessionStatus) -> Session {
        Session(id: id, title: "Plan the offsite", cwd: "", appBundle: "", termProgram: "",
                status: status, since: t0, lastUpdate: t0)
    }

    func testAChatOnlyOpenedIsLeftOut() {
        let kept = SessionStore.admitted([row("web-a", .done)], before: [], restorable: [])
        XCTAssertEqual(kept?.map(\.id), [])
    }

    func testAWorkingOrWaitingSessionJoins() {
        let list = [row("web-a", .thinking), row("web-b", .waiting)]
        XCTAssertNil(SessionStore.admitted(list, before: [], restorable: []))
    }

    /// Finished, a listed row stays until it is removed or its tab closes.
    func testAListedRowThatFinishesStays() {
        XCTAssertNil(SessionStore.admitted([row("web-a", .done)], before: [row("web-a", .thinking)], restorable: []))
    }

    func testOnlyTheNewQuietRowIsLeftOut() {
        let list = [row("web-a", .done), row("web-b", .done)]
        let kept = SessionStore.admitted(list, before: [row("web-a", .thinking)], restorable: [])
        XCTAssertEqual(kept?.map(\.id), ["web-a"])
    }

    func testAPinnedSessionComesBack() {
        var s = row("web-a", .done)
        s.pinned = true
        XCTAssertNil(SessionStore.admitted([s], before: [], restorable: []))
    }

    /// The rows listed when Juggle quit come back as their tabs report, finished or not.
    func testARowListedAtQuittingComesBack() {
        XCTAssertNil(SessionStore.admitted([row("web-a", .done)], before: [], restorable: ["web-a"]))
    }

    /// A desktop window's row takes its session's id: the same row, not a new one.
    func testADesktopWindowRowTakingItsSessionsIdStays() {
        var s = row("desktop-123", .done)
        s.desktopKey = "desktop-window-1"
        XCTAssertNil(SessionStore.admitted([s], before: [row("desktop-window-1", .thinking)], restorable: []))
    }

    /// With 24 hours or more, a finished session is listed if it is known to have worked, not for being opened.
    func testAFinishedSessionJoinsOnlyIfItWorked() {
        let list = [row("web-opened", .done), row("web-worked", .done)]
        let kept = SessionStore.admitted(list, before: [], restorable: []) { $0.id == "web-worked" }
        XCTAssertEqual(kept?.map(\.id), ["web-worked"])
    }

    /// Opening a session writes to its file: the last message says when it worked.
    func testATranscriptSaysWhenItLastWorked() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("juggle-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try """
        {"type":"user","message":{"role":"user","content":"Plan"},"timestamp":"2026-01-02T10:00:00.000Z"}
        {"type":"assistant","message":{"role":"assistant","content":[]},"timestamp":"2026-01-02T10:05:00.500Z"}
        {"type":"user","isMeta":true,"message":{"role":"user","content":"x"},"timestamp":"2026-01-09T08:00:00.000Z"}
        {"type":"cost-state","timestamp":"2026-01-09T08:00:00.000Z"}
        """.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(TranscriptInfo.read(file).lastMessage, Date(timeIntervalSince1970: 1_767_348_300.5))
    }
}
