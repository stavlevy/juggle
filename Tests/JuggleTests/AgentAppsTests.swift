import ApplicationServices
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

    func testBotNeedsYouWhileItsQuestionIsOpen() throws {
        let ids = ["open", "said", "heard", "picked", "skipped", "moved", "works", "old"]
        try write("roster.last-roster", ["rows": ids.map { bot($0, minutesAgo: 1) }])
        func ask(_ more: [String: Any] = [:], minutesAgo: Double = 20) -> [String: Any] {
            let widget: [String: Any] = ["prompt": "Start now?", "options": [["label": "Yes"], ["label": "Show me first"]]]
            return ["kind": "send-message", "timestampMs": ms(minutesAgo: minutesAgo), "message": ["type": "widget", "widget": widget]]
                .merging(more) { $1 }
        }
        let text: [String: Any] = ["kind": "send-message", "timestampMs": ms(minutesAgo: 5), "message": ["type": "text", "content": "So?"]]
        let mine: [String: Any] = ["kind": "message", "role": "user", "timestampMs": ms(minutesAgo: 40)]
        try write("transcript.replicas.open", ["entries": [mine, ask()]])
        try write("transcript.replicas.said", ["entries": [ask(), text]])
        try write("transcript.replicas.heard", ["entries": [ask(), mine.merging(["fromAgent": ["id": "bc-1"]]) { $1 }, text]])
        try write("transcript.replicas.picked", ["entries": [ask(["respondedValue": "Yes"])]])
        try write("transcript.replicas.skipped", ["entries": [ask(["widgetSkipped": true])]])
        try write("transcript.replicas.moved", ["entries": [ask(), mine, text]])
        try write("transcript.replicas.works", ["entries": [ask()]])
        try write("transcript.replicas.old", ["entries": [ask(minutesAgo: 3000)]])
        // (The side list marks none of them once you have looked.)
        let seen = AgentWindows.Seen(bots: Dictionary(uniqueKeysWithValues: ids.map { ($0.uppercased(), $0 == "works" ? .working : .done) }))
        let list = AgentAppsWatcher.items(grok: GrokBotRecords(folder: folder).read(), cursor: [], seen: seen,
                                          cutoff: now.addingTimeInterval(-24 * 3600), now: now)
        let states = Dictionary(uniqueKeysWithValues: list.map { (String($0.id.dropFirst(GrokBotRecords.idPrefix.count)), $0.state) })
        XCTAssertEqual(states, ["open": .waiting, "said": .waiting, "heard": .waiting, "picked": .done, "skipped": .done, "moved": .done,
                                "works": .working, "old": .done])
    }

    func testBotWorksWhileTheAgentItGaveWorkToDoes() throws {
        let ids = ["waits", "heard", "idle", "asks"]
        try write("roster.last-roster", ["rows": ids.map { bot($0, minutesAgo: 1) }])
        func to(_ agent: String) -> [String: Any] {
            ["kind": "message", "role": "assistant", "timestampMs": ms(minutesAgo: 9), "toAgent": ["id": agent, "kind": "cloud-agent"]]
        }
        let back: [String: Any] = ["kind": "message", "role": "user", "timestampMs": ms(minutesAgo: 8), "fromAgent": ["id": "bc-run"]]
        let told: [String: Any] = ["kind": "send-message", "timestampMs": ms(minutesAgo: 7)]
        let ask = told.merging(["message": ["type": "widget", "widget": ["options": [["label": "Yes"]]]]]) { $1 }
        try write("transcript.replicas.waits", ["entries": [back, to("bc-run"), told]])
        try write("transcript.replicas.heard", ["entries": [to("bc-run"), back, told]])
        try write("transcript.replicas.idle", ["entries": [to("bc-done"), told]])
        try write("transcript.replicas.asks", ["entries": [to("bc-run"), ask]])
        try write("cloud-agents.infos", ["entries": [("bc-run", "running"), ("bc-done", "finished")].map { id, status in
            ["persistedAt": ms(minutesAgo: 1), "info": ["bcId": id, "name": id, "status": status, "lastActivityAtMs": ms(minutesAgo: 1)]]
        }])
        let found = items()
        XCTAssertEqual(found["grokbot-waits"]?.state, .working)
        XCTAssertEqual(found["grokbot-heard"]?.state, .done, "its agent answered; what it does now is for someone else")
        XCTAssertEqual(found["grokbot-idle"]?.state, .done)
        XCTAssertEqual(found["grokbot-asks"]?.state, .waiting, "a question to you goes first")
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

    // MARK: - The apps' side lists

    private func node(_ depth: Int, _ role: String, _ label: String) -> AgentWindows.Node { .init(depth: depth, role: role, label: label) }

    func testBotRowSaysWhetherItWorks() {
        let nodes = [node(5, "AXButton", "Search"), node(6, "AXButton", "Alta, Working"),
                     node(6, "AXButton", "Alta Center, Main Bot, Unread activity, Working"),
                     node(6, "AXButton", "Todo, Needs attention"), node(6, "AXButton", "Working"),
                     node(6, "AXButton", "\u{5E9}\u{5E4}\u{5D4}, \u{5E2}\u{5D5}\u{5D1}\u{5D3}")]
        let rows = AgentWindows.byTitle(AgentWindows.bots(in: nodes, names: ["Alta", "Alta Center", "Todo", "Working", "\u{5E9}\u{5E4}\u{5D4}"]))
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows["Alta"]?.state, .working)
        XCTAssertEqual(rows["Alta Center"]?.state, .working)
        XCTAssertEqual(rows["Todo"]?.state, .waiting)
        XCTAssertEqual(rows["Working"]?.state, .done, "its name, not its state")
        XCTAssertEqual(rows["\u{5E9}\u{5E4}\u{5D4}"]?.state, .working, "in Hebrew")
    }

    func testCursorRowTakesTheStateInsideIt() {
        let nodes = [node(3, "AXButton", "New Chat"), node(1, "AXButton", "Repositories"),
                     node(3, "AXButton", "Port it"), node(5, "AXImage", "In progress"), node(5, "AXImage", "Cloud Agent"),
                     node(3, "AXButton", "Old"), node(5, "AXImage", "Completed, unread"), node(6, "AXImage", "Merged pull request"),
                     node(3, "AXButton", "Twin"), node(5, "AXImage", "In progress"), node(3, "AXButton", "Twin"), node(5, "AXImage", "Error")]
        let rows = AgentWindows.byTitle(AgentWindows.agents(in: nodes))
        XCTAssertEqual(Set(rows.keys), ["Port it", "Old"], "two of one title can not be told apart")
        XCTAssertEqual(rows["Port it"]?.state, .working)
        XCTAssertEqual(rows["Old"]?.state, .done)
    }

    /// After hours of moving between Spaces one window was met twice, and a bot at work showed as done.
    func testAWindowMetTwiceStillSaysWhoWorks() {
        let front: [AgentWindows.Row] = [.init(title: "Alta", state: .working), .init(title: "Todo", state: .done)]
        let before: [AgentWindows.Row] = [.init(title: "Alta", state: .done), .init(title: "Old", state: .waiting)]
        let rows = AgentWindows.byTitle(windows: [[], front, before])
        XCTAssertEqual(rows.mapValues(\.state), ["Alta": .working, "Todo": .done, "Old": .waiting])
        XCTAssertTrue(AgentWindows.byTitle(windows: [front + front]).isEmpty, "twins in one list can not be told apart")
    }

    func testCursorChatWithAFormForSecretsNeedsYou() {
        let panel = AgentWindows.tabPanel, secret = AgentWindows.secretField
        let nodes = [node(5, panel, "Toys"), node(9, "AXButton", "Copy message"), node(9, secret, "Secret value"), node(8, "AXButton", "Save"),
                     node(5, panel, "Folded"), node(9, "AXButton", "Add app secrets (3)"), node(5, panel, "Plain"), node(9, "AXButton", "Save")]
        XCTAssertEqual(AgentWindows.openChats(in: nodes), ["Toys": true, "Folded": true, "Plain": false])
    }

    func testWindowDecidesOverTheFiles() throws {
        try write("roster.last-roster", ["rows": [bot("busy", minutesAgo: 3), bot("idle", minutesAgo: 1)]])
        // A message on the way, and work that goes on after it.
        try write("transcript.replicas.busy", ["entries": [["kind": "send-message", "timestampMs": ms(minutesAgo: 3)]]])
        try write("transcript.replicas.idle", ["entries": [["kind": "message", "role": "user", "timestampMs": ms(minutesAgo: 1)]]])
        let old = CursorIndex.Agent(id: "bc-1", title: "Old", lastActivity: now.addingTimeInterval(-90 * 3600))
        let list = AgentAppsWatcher.items(grok: GrokBotRecords(folder: folder).read(), cursor: [old],
                                          seen: .init(bots: ["BUSY": .working, "IDLE": .done], agents: ["Old": .working, "New": .working, "Never": .done]),
                                          lastWorked: ["Old": now, "New": now], cutoff: now.addingTimeInterval(-24 * 3600), now: now)
        let found = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.state) })
        XCTAssertEqual(found, ["grokbot-busy": .working, "grokbot-idle": .done, "cursor-agent-bc-1": .working, "cursor-agent-window-New": .working])
    }

    func testDoneListsEveryBee() {
        let labels = ["New bee", "Hide sidebar", "Done",
                      "Map. Thinking\u{2026}, shared team bee, Unread", "Unpin Map", "Options for Map",
                      "Mail. Draft: Re: hello, shared team bee", "Pin Mail", "Options for Mail",
                      "CRM. , shared team bee", "Pin CRM", "Options for CRM",
                      "Prep. Working on 3 things", "Pin Prep", "Options for Prep", "Open Birthday Bee", "Add Birthday Bee", "More"]
        let found = DoneWatcher.agents(in: labels.map { .init(label: $0, element: nil) }) ?? []
        XCTAssertEqual(found.map(\.item.title), ["Map", "Mail", "CRM", "Prep"])
        XCTAssertEqual(found.map(\.item.status), [.thinking, .waiting, .done, .thinking])
    }

    /// A bee that was answered with a message works on, though the side list still shows the form it asked with.
    func testABeeThatWorksInItsOpenChatDoesNotNeedYou() {
        let bees = [DoneWatcher.Item(id: "a", title: "Mail", status: .waiting), .init(id: "b", title: "Mail Doctor", status: .waiting),
                    .init(id: "c", title: "CRM", status: .done)]
        func open(_ labels: [String]) -> String? { DoneWatcher.openAgent(in: labels.map { .init(label: $0, element: nil) }, of: bees)?.id }
        XCTAssertEqual(open(["Mail. Fill in: Code", "Reply to Mail Doctor: Draft: Hello", "Mail profile", "Stop"]), "a")
        XCTAssertEqual(open(["Mail Doctor profile"]), "b")
        XCTAssertNil(open(["Mail. Fill in: Code", "Options for Mail"]))

        let now = Date()
        var answered = ["a": now.addingTimeInterval(-60), "b": now.addingTimeInterval(-700), "c": now]
        XCTAssertEqual(DoneWatcher.withAnswers(bees, answered: &answered, now: now).map(\.status), [.thinking, .waiting, .done])
        XCTAssertEqual(Array(answered.keys), ["a"], "what no longer asks, or was left long ago, is forgotten")
    }

    /// Folded, Done's side list has names only. A click on a bee in Juggle must still find its button.
    func testAFoldedSideListStillOpensTheRightChat() {
        let bees = [DoneWatcher.Item(id: "a", title: "Mail", status: .waiting), .init(id: "b", title: "Mail Doctor", status: .done),
                    .init(id: "c", title: "CRM", status: .done), .init(id: "d", title: "Mail", status: .done)]
        func buttons(_ labels: [String]) -> [DoneWatcher.Button] {
            labels.enumerated().map { .init(label: $1, element: AXUIElementCreateApplication(pid_t($0 + 1))) }
        }
        let folded = buttons(["Show sidebar", "Done, Unread", "Search", "Mail Doctor, Unread", "Mail", "Mail", "Mail profile"])
        XCTAssertFalse(DoneWatcher.saysMore(than: bees, in: folded), "names say nothing about who works")
        let found = DoneWatcher.named(bees, in: folded)
        XCTAssertEqual(found.map(\.item.id), ["a", "b", "d"])
        XCTAssertEqual(found.map(\.element), [folded[4].element, folded[3].element, folded[5].element])
        XCTAssertTrue(DoneWatcher.saysMore(than: bees, in: buttons(["Mail. Working"])))
        XCTAssertEqual(["Done", "Done, Unread", "Done is working", "Mail"].map(DoneWatcher.opensDone), [true, true, false, false])
    }

    func testABotKeepsTheColourAndShapeItHasInItsApp() {
        XCTAssertEqual(GrokBotRecords.look(colour: "blue", shape: "wedge"), "blue wedge")
        XCTAssertEqual(GrokBotRecords.look(colour: "black", shape: ""), "black blob")
        XCTAssertNil(GrokBotRecords.look(colour: "", shape: ""), "a new bot has none")
        XCTAssertEqual(SessionLook("brown heart").shape, "heart")
        XCTAssertNil(SessionLook("brown").shape)
    }
}
