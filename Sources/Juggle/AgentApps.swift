import AppKit
import Foundation
import SQLite3

/// Follows Grok Bot's bots and Cursor's agents by reading the two apps' own records on this Mac:
/// - Grok Bot's cache (one small JSON file per record): its list of bots, the end of each bot's chat, and the
///   Cursor cloud agents its bots work with, with their state.
/// - Cursor's search index: the title and last activity of every agent, cloud and local. (Cursor's agents window
///   goes by "Grok Build" in newer versions; its bundle id is still Cursor's.)
/// Strictly read-only, and it needs no permission. These are internal files, so an update to either app can change
/// them; then its rows just stop appearing.
///
/// What they do not say: a bot is taken to be working from your message until its next one, so one that goes on
/// after a first answer shows as done. Cursor's index has no state, so an agent shows as working only when Grok
/// Bot follows it too.
final class AgentAppsWatcher {
    struct Item: Equatable {
        let id: String
        let title: String
        var working = false
        var failed = false
        let lastActivity: Date
        let url: String
        let source: String
        let bundleID: String
        /// You have read it in its own app.
        var read = false
    }

    private let queue = DispatchQueue(label: "Juggle.AgentAppsWatcher", qos: .utility)
    private let grokBot = GrokBotRecords(folder: GrokBotRecords.folder)
    private let folders = FolderWatch()
    private let onUpdate: ([Item]) -> Void
    private var backstop: Timer?
    private var busy = false
    private var again = false
    /// How far back agents are listed (`SessionStore.reach`). Main thread; read at each look.
    var maxAge: TimeInterval

    init(maxAge: TimeInterval, onUpdate: @escaping ([Item]) -> Void) {
        self.maxAge = maxAge
        self.onUpdate = onUpdate
    }

    func start() {
        folders.onChange = { [weak self] paths in
            // (Cursor writes a lot beside its index.)
            if paths.contains(where: { $0.hasPrefix(GrokBotRecords.folder.path) || $0.contains(CursorIndex.fileName) }) { self?.poll() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard [GrokBotRecords.bundleID, CursorIndex.bundleID].contains(app?.bundleIdentifier) else { return }
                // (An app that quits is still listed as running for a moment.)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.poll() }
            }
        }
        backstop = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.poll() }
        poll()
        // (The first look of a newly installed copy can come back with nothing: look again soon, not in a minute.)
        for delay in [3.0, 10, 25] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.poll() } }
    }

    /// Reads again now (the reach changed).
    func lookAgain() { poll() }

    /// Reads now, or once the read under way is over; at most once every two seconds.
    private func poll() {
        folders.watch([GrokBotRecords.folder.path, CursorIndex.file.deletingLastPathComponent().path])
        guard !busy else { again = true; return }
        busy = true
        func open(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
        let grokOpen = open(GrokBotRecords.bundleID), cursorOpen = open(CursorIndex.bundleID)
        let cutoff = Date().addingTimeInterval(-maxAge)
        queue.async { [weak self] in
            guard let self else { return }
            // Like the Claude app, each counts as open on all its recent agents while it runs.
            let grok = grokOpen ? self.grokBot.read() : GrokBotRecords.Found()
            let agents = cursorOpen ? CursorIndex.read(CursorIndex.file, since: cutoff) : []
            DispatchQueue.main.async {
                // nil = the index was busy or unreadable this time: keep what is shown.
                if let agents { self.onUpdate(Self.items(grok: grok, cursor: agents, cutoff: cutoff, now: Date())) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    self.busy = false
                    if self.again { self.again = false; self.poll() }
                }
            }
        }
    }

    /// A message with no answer for this long: the bot is not working on it any more, as far as we can tell.
    static let botPatience: TimeInterval = 30 * 60
    /// Grok Bot last heard about a cloud agent this long ago: "running" is not news any more.
    static let runningHolds: TimeInterval = 3600

    static func items(grok: GrokBotRecords.Found, cursor: [CursorIndex.Agent], cutoff: Date, now: Date) -> [Item] {
        var items: [Item] = []
        for bot in grok.bots where !bot.hidden {
            let working = grok.unanswered[bot.id].map { now.timeIntervalSince($0) < botPatience } ?? false
            guard working || bot.lastActivity > cutoff else { continue }
            items.append(Item(id: GrokBotRecords.idPrefix + bot.id, title: bot.name, working: working,
                              lastActivity: bot.lastActivity, url: "grokbot://app/v1/agent?id=\(bot.id)",
                              source: "Grok Bot", bundleID: GrokBotRecords.bundleID, read: !bot.unread))
        }
        var agents = Dictionary(cursor.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for state in grok.cloudAgents.values { // (the index can be hours behind; Grok Bot knows newer ones)
            let known = agents[state.id]
            agents[state.id] = CursorIndex.Agent(id: state.id, title: known.map(\.title) ?? state.name,
                                                 lastActivity: max(known?.lastActivity ?? .distantPast, state.lastActivity))
        }
        for agent in agents.values {
            let state = grok.cloudAgents[agent.id]
            let working = state.map { ["running", "creating"].contains($0.status) && now.timeIntervalSince($0.heard) < runningHolds } ?? false
            guard working || agent.lastActivity > cutoff else { continue }
            // (Newer activity than Grok Bot heard of: what it says is out of date.)
            let current = state.map { agent.lastActivity <= max($0.lastActivity, $0.heard) } ?? false
            items.append(Item(id: CursorIndex.idPrefix + agent.id, title: agent.title, working: working,
                              failed: current && state?.status == "error", lastActivity: agent.lastActivity,
                              url: CursorIndex.link(to: agent.id), source: "Cursor", bundleID: CursorIndex.bundleID))
        }
        return items
    }
}

/// Grok Bot's cache: files that hold a record's name (a JSON string) and then the record (JSON).
final class GrokBotRecords {
    static let bundleID = "com.anysphere.sand"
    static let idPrefix = "grokbot-"
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Grok Bot/sand-client-persistence")

    struct Bot: Equatable { let id: String, name: String, lastActivity: Date, hidden: Bool, unread: Bool }
    struct CloudAgent: Equatable { let id: String, name: String, status: String, lastActivity: Date, heard: Date }
    struct Found {
        var bots: [Bot] = []
        /// Bots whose chat ends with a message to them, and when it was sent.
        var unanswered: [String: Date] = [:]
        var cloudAgents: [String: CloudAgent] = [:]
    }
    enum Record {
        case bots([Bot]), chat(bot: String, unanswered: Date?), cloudAgents([CloudAgent]), other
    }

    private let folder: URL
    /// Each file as read at its modification date: only what changed is read again.
    private var known: [String: (modified: Date, record: Record)] = [:]

    init(folder: URL) { self.folder = folder }

    func read() -> Found {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var records: [String: (modified: Date, record: Record)] = [:]
        for file in files where file.pathExtension == "kblob" {
            let name = file.lastPathComponent
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            if let old = known[name], old.modified == modified {
                records[name] = old
            } else if let record = (try? Data(contentsOf: file)).flatMap(Self.parse) {
                records[name] = (modified, record)
            } else {
                records[name] = known[name] // (caught half-written: as it was)
            }
        }
        known = records
        var found = Found()
        for (_, record) in records.values {
            switch record {
            case .bots(let bots): found.bots += bots
            case .chat(let bot, let since): found.unanswered[bot] = since
            case .cloudAgents(let agents): for a in agents { found.cloudAgents[a.id] = a }
            case .other: break
            }
        }
        return found
    }

    /// nil: not readable.
    static func parse(_ data: Data) -> Record? {
        let quote = UInt8(ascii: "\"")
        guard data.first == quote, let end = data.dropFirst().firstIndex(of: quote),
              let name = String(data: data[data.index(after: data.startIndex)..<end], encoding: .utf8) else { return nil }
        let isChat = name.contains(".transcript.replicas.")
        guard isChat || name.hasSuffix(".roster.last-roster") || name.hasSuffix(".cloud-agents.infos") else { return .other }
        guard let json = try? JSONSerialization.jsonObject(with: Data(data[data.index(after: end)...])) as? [String: Any],
              let value = json["value"] as? [String: Any] else { return nil }

        if isChat {
            let bot = name.components(separatedBy: ".transcript.replicas.").last ?? ""
            return .chat(bot: bot, unanswered: unanswered(value["entries"] as? [[String: Any]] ?? []))
        }
        if name.hasSuffix(".roster.last-roster") {
            return .bots((value["rows"] as? [[String: Any]] ?? []).compactMap { row in
                guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
                return Bot(id: id, name: name, lastActivity: date(row["lastActivityAt"]) ?? .distantPast,
                           hidden: row["isHiddenFromSidebar"] as? Bool ?? false || row["isRemovedFromSidebar"] as? Bool ?? false,
                           unread: row["hasUnread"] as? Bool ?? false)
            })
        }
        return .cloudAgents((value["entries"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let info = entry["info"] as? [String: Any], let id = info["bcId"] as? String else { return nil }
            return CloudAgent(id: id, name: info["name"] as? String ?? "", status: info["status"] as? String ?? "",
                              lastActivity: date(info["lastActivityAtMs"]) ?? .distantPast, heard: date(entry["persistedAt"]) ?? .distantPast)
        })
    }

    /// When the chat ends with a message to the bot (yours, or another bot's), the time it was sent.
    private static func unanswered(_ entries: [[String: Any]]) -> Date? {
        let last = entries.last { ["message", "send-message", "user-attachment"].contains($0["kind"] as? String ?? "") }
        guard let last else { return nil }
        let toBot = last["kind"] as? String == "user-attachment" || last["role"] as? String == "user"
        return toBot ? date(last["timestampMs"]) : nil
    }

    private static func date(_ ms: Any?) -> Date? { (ms as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
}

/// The index Cursor searches its agents by.
enum CursorIndex {
    static let bundleID = "com.todesktop.230313mzl4w4u92"
    static let idPrefix = "cursor-agent-"
    static let fileName = "molten-search-index.sqlite"
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cursor/molten").appendingPathComponent(fileName)

    struct Agent: Equatable { let id: String, title: String, lastActivity: Date }

    /// Opens an agent in Cursor: one in the cloud, or one on this Mac.
    static func link(to id: String) -> String {
        "cursor://anysphere.cursor-deeplink/" + (id.hasPrefix("bc-") ? "background-agent?bcId=" : "agent?id=") + id
    }

    /// nil: it is there, but could not be read this time.
    static func read(_ file: URL, since cutoff: Date) -> [Agent]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        // With no write-ahead log beside it, SQLite opens such a file read-only only when told nobody writes to it.
        let quiet = !FileManager.default.fileExists(atPath: file.path + "-wal")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.absoluteString + (quiet ? "?immutable=1" : "?mode=ro"), &db,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 300)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT session_id, title, updated_at FROM sessions WHERE updated_at > ?", -1, &stmt, nil) == SQLITE_OK
        else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(cutoff.timeIntervalSince1970 * 1000))
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        var agents: [Agent] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                agents.append(Agent(id: text(0), title: text(1),
                                    lastActivity: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2) / 1000)))
            case SQLITE_DONE: return agents
            default: return nil
            }
        }
    }
}
