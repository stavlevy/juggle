import XCTest
@testable import Juggle

/// Grok Bot's bots and Cursor's agents, from files laid out as the two apps write them.
final class AgentAppsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("juggle-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func ms(minutesAgo: Double) -> Double { (now.timeIntervalSince1970 - minutesAgo * 60) * 1000 }

    private func write(_ record: String, _ value: [String: Any]) throws {
        let json = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "value": value])
        try (Data("\"sand.client.slice.account.x%7Cy.\(record)\"".utf8) + json)
            .write(to: folder.appendingPathComponent("\(UUID().uuidString).kblob"))
    }

    private func bot(_ id: String, minutesAgo: Double, hidden: Bool = false) -> [String: Any] {
        ["id": id, "name": id.uppercased(), "lastActivityAt": ms(minutesAgo: minutesAgo), "hasUnread": false, "isHiddenFromSidebar": hidden]
    }

    private func items(_ cursor: [CursorIndex.Agent] = []) -> [String: AgentAppsWatcher.Item] {
        let found = GrokBotRecords(folder: folder).read()
        let list = AgentAppsWatcher.items(grok: found, cursor: cursor, cutoff: now.addingTimeInterval(-24 * 3600), now: now)
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    func testBotWorksFromAMessageToItUntilItsAnswer() throws {
        try write("roster.last-roster", ["rows": [bot("asked", minutesAgo: 1), bot("answered", minutesAgo: 1), bot("left", minutesAgo: 50),
                                                  bot("old", minutesAgo: 3000), bot("hidden", minutesAgo: 1, hidden: true)]])
        let mine: [String: Any] = ["kind": "message", "role": "user", "timestampMs": ms(minutesAgo: 1)]
        let answer: [String: Any] = ["kind": "send-message", "timestampMs": ms(minutesAgo: 0.5)]
        try write("transcript.replicas.asked", ["entries": [answer, mine]])
        try write("transcript.replicas.answered", ["entries": [mine, answer]])
        try write("transcript.replicas.left", ["entries": [["kind": "message", "role": "user", "timestampMs": ms(minutesAgo: 50)]]])
        let found = items()
        XCTAssertEqual(Set(found.keys), ["grokbot-asked", "grokbot-answered", "grokbot-left"])
        XCTAssertEqual(found["grokbot-asked"]?.working, true)
        XCTAssertEqual(found["grokbot-answered"]?.working, false)
        XCTAssertEqual(found["grokbot-left"]?.working, false, "no answer for too long")
        XCTAssertEqual(found["grokbot-asked"]?.url, "grokbot://app/v1/agent?id=asked")
    }

    func testCursorAgentTakesItsStateFromGrokBot() throws {
        func agent(_ id: String, _ status: String, heard: Double) -> [String: Any] {
            ["persistedAt": ms(minutesAgo: heard), "info": ["bcId": id, "name": id, "status": status, "lastActivityAtMs": ms(minutesAgo: heard)]]
        }
        try write("cloud-agents.infos", ["entries": [agent("bc-run", "running", heard: 5), agent("bc-stale", "running", heard: 90),
                                                     agent("bc-bad", "error", heard: 5)]])
        let found = items([.init(id: "bc-run", title: "Port it", lastActivity: now.addingTimeInterval(-7200)),
                           .init(id: "local", title: "Here", lastActivity: now.addingTimeInterval(-60))])
        XCTAssertEqual(found["cursor-agent-bc-run"]?.title, "Port it")
        XCTAssertEqual(found["cursor-agent-bc-run"]?.working, true)
        XCTAssertEqual(found["cursor-agent-bc-stale"]?.working, false)
        XCTAssertEqual(found["cursor-agent-bc-bad"]?.failed, true)
        XCTAssertEqual(found["cursor-agent-local"]?.working, false)
        XCTAssertEqual(found["cursor-agent-local"]?.url, "cursor://anysphere.cursor-deeplink/agent?id=local")
        XCTAssertTrue(found["cursor-agent-bc-run"]?.url.hasSuffix("background-agent?bcId=bc-run") == true)
    }

    func testHalfWrittenFileIsNotARecord() {
        XCTAssertNil(GrokBotRecords.parse(Data("\"x.roster.last-roster\"{\"value\":{\"ro".utf8)))
    }
}
