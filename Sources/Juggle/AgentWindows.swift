import AppKit
import ApplicationServices

/// What a bot or agent is doing, as its app shows it.
enum AgentState: Equatable { case working, waiting, failed, done }

/// The side lists of Grok Bot and Cursor, through macOS Accessibility (the same switch as the Claude app): the only
/// place on this Mac that says whether a bot or agent works right now. Only the list is read, not the chat beside it;
/// of the chat open in Cursor just whether it has a form for secrets, which the list does not say (never what is in it).
final class AgentWindows {
    /// What the lists say, by the name or title of the row.
    struct Seen: Equatable {
        var bots: [String: AgentState] = [:]
        var agents: [String: AgentState] = [:]
    }

    /// One element of a window that has a text, in page order.
    struct Node {
        let depth: Int
        let role: String
        let label: String
        var element: AXUIElement?
    }

    struct Row {
        let title: String
        let state: AgentState
        var element: AXUIElement?
    }

    /// A row that is out of sight (window closed, list folded) keeps "working" and "needs you" for this long.
    static let holds: TimeInterval = 600

    /// An agent of Cursor that asked for secrets keeps "needs you" for this long while its chat is not open.
    static let asksFor: TimeInterval = 24 * 3600

    private final class App {
        let bundleID: String
        var pid: pid_t = 0
        /// Kept, because macOS lists only the windows of the current Space.
        var windows: [AXUIElement] = []
        var last: [String: (state: AgentState, at: Date)] = [:]
        var elements: [String: AXUIElement] = [:]
        /// Agents whose chat has a form for secrets, and when it was last seen.
        var asked: [String: Date] = [:]
        init(_ bundleID: String) { self.bundleID = bundleID }
    }

    private let grok = App(GrokBotRecords.bundleID)
    private let cursor = App(CursorIndex.bundleID)

    /// Reads both lists. Off the main thread. `botNames`: as Grok Bot's own records have them.
    func read(botNames: [String], now: Date = Date()) -> Seen {
        guard AXIsProcessTrusted() else { return Seen() }
        return Seen(bots: update(grok, now: now) { Self.bots(in: $0, names: botNames) },
                    agents: update(cursor, now: now) { Self.agents(in: $0) })
    }

    /// Opens a Cursor agent as a click on its row would. Off the main thread.
    func press(agent title: String) {
        if let row = cursor.elements[title] { AXUIElementPerformAction(row, kAXPressAction as CFString) }
    }

    // MARK: - What the rows say

    /// A row of Grok Bot reads "<name>, Main Bot, Unread activity, Working".
    static func bots(in nodes: [Node], names: [String]) -> [Row] {
        let names = names.map { ($0, $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }.filter { !$0.1.isEmpty }
        return nodes.filter { $0.role == kAXButtonRole }.compactMap { node in
            let match = names.filter { name in
                guard node.label.hasPrefix(name.1) else { return false }
                return node.label.dropFirst(name.1.count).first.map(separators.contains) ?? true
            }.max { $0.1.count < $1.1.count }
            guard let match else { return nil }
            let notes = node.label.dropFirst(match.1.count).split(whereSeparator: separators.contains)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let state: AgentState = notes.contains(where: botWaiting.contains) ? .waiting
                : notes.contains(where: botWorking.contains) ? .working : .done
            return Row(title: match.0, state: state, element: node.element)
        }
    }

    /// A row of Cursor is a button with the title, and in it an image with the state. (Up to the next button: a
    /// heading, "Repositories", has the rows of its whole section under it.)
    static func agents(in nodes: [Node]) -> [Row] {
        nodes.indices.compactMap { i in
            guard nodes[i].role == kAXButtonRole else { return nil }
            let inside = nodes[(i + 1)...].prefix { $0.depth > nodes[i].depth && $0.role != kAXButtonRole }
            guard let state = inside.lazy.filter({ $0.role == kAXImageRole }).compactMap({ agentStates[$0.label] }).first else { return nil }
            return Row(title: nodes[i].label, state: state, element: nodes[i].element)
        }
    }

    /// The chats open in Cursor's window, by title, and whether each has a form for secrets to fill in. Its row in the
    /// list says "Completed" all the same. `nodes`: the panels, buttons and secret fields of the chat side.
    static func openChats(in nodes: [Node]) -> [String: Bool] {
        var chats: [String: Bool] = [:]
        for i in nodes.indices where nodes[i].role == tabPanel && !nodes[i].label.isEmpty {
            let inside = nodes[(i + 1)...].prefix { $0.depth > nodes[i].depth }
            // (Folded, the form is a button.)
            let asks = inside.contains { $0.role == secretField || $0.role == kAXButtonRole && $0.label.hasPrefix("Add app secrets") }
            chats[nodes[i].label] = asks || chats[nodes[i].label] ?? false
        }
        return chats
    }

    static let tabPanel = "AXTabPanel"
    static let secretField = kAXSecureTextFieldSubrole as String

    /// What several windows say, the front one first: each title as the first window that has it shows it. (The same
    /// window can be met twice, as macOS now names it and as it did before. Counted as one list, every row would have
    /// a twin, and no bot's work would show any more.)
    static func byTitle(windows: [[Row]]) -> [String: Row] {
        windows.reduce(into: [:]) { seen, rows in seen.merge(byTitle(rows)) { front, _ in front } }
    }

    /// Two rows with one title can not be told apart: nothing is said about either.
    static func byTitle(_ rows: [Row]) -> [String: Row] {
        Dictionary(grouping: rows, by: \.title).compactMapValues { $0.count == 1 ? $0[0] : nil }
    }

    private static let separators: Set<Character> = [",", "，", "、", "،"]

    /// (Cursor's window is in English only.)
    private static let agentStates: [String: AgentState] = [
        "In progress": .working, "Needs attention": .waiting, "Error": .failed, "Completed": .done, "Completed, unread": .done,
    ]

    /// "Working" and "Needs attention" in every language Grok Bot has.
    private static let botWorking: Set<String> = [
        "A trabalhar", "Aan het werk", "Al lavoro", "Arbeitet", "Arbejder", "Arbetar", "Bekerja", "Dela", "Dolgozik",
        "Inafanya kazi", "Jobber", "Lucrează", "Nagtatrabaho", "Pracuje", "Trabajando", "Trabalhando",
        "Travail en cours", "Työskentelee", "Werk", "Working", "Yana aiki", "Çalışıyor", "Đang làm việc", "Εργάζεται",
        "Працює", "Работает", "עובד", "جارٍ العمل", "در حال کار", "کام کر رہا ہے", "काम करत आहे", "काम चल रहा है",
        "কাজ করছে", "કામ કરી રહ્યું છે", "வேலை செய்கிறது", "పని చేస్తోంది", "กำลังทำงาน", "作業中", "工作中", "작업 중",
    ]
    private static let botWaiting: Set<String> = [
        "Attention requise", "Behöver uppmärksamhet", "Benodig aandag", "Braucht Aufmerksamkeit", "Cần chú ý",
        "Dikkat gerektiriyor", "Figyelmet igényel", "Heeft aandacht nodig", "Inahitaji uangalizi",
        "Kailangan ng atensyon", "Kræver opmærksomhed", "Necesită atenție", "Needs attention", "Perlu perhatian",
        "Potrebna je pozornost", "Precisa de atenção", "Requiere atención", "Richiede attenzione",
        "Trenger oppmerksomhet", "Vaatii huomiota", "Vyžaduje pozornost", "Wymaga uwagi", "Yana buƙatar kulawa",
        "Χρειάζεται προσοχή", "Потребує уваги", "Требует внимания", "דורש תשומת לב", "بحاجة إلى اهتمام",
        "توجہ درکار ہے", "نیازمند توجه", "ध्यान देने की ज़रूरत है", "लक्ष देणे आवश्यक", "মনোযোগ প্রয়োজন",
        "ધ્યાન આપવાની જરૂર છે", "கவனம் தேவை", "శ్రద్ధ అవసరం", "ต้องดำเนินการ", "対応が必要", "需要关注", "需要注意", "확인 필요",
    ]

    // MARK: - Reading the windows

    private func update(_ app: App, now: Date, rows: ([Node]) -> [Row]) -> [String: AgentState] {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first else {
            app.pid = 0
            app.windows = []
            app.last = [:]
            app.elements = [:]
            app.asked = [:]
            return [:]
        }
        let root = AXUIElementCreateApplication(running.processIdentifier)
        if app.pid != running.processIdentifier {
            app.pid = running.processIdentifier
            app.windows = []
            AXUIElementSetMessagingTimeout(root, 1)
        }
        let listed = Self.values(root, [kAXWindowsAttribute])[0] as? [AXUIElement] ?? []
        var chat: [Node] = []
        var count = 0
        func read(_ window: AXUIElement) -> [Row] {
            let nodes = Self.nodes(of: window, readsChat: app.bundleID == CursorIndex.bundleID, chat: &chat)
            count += nodes.count
            return rows(nodes)
        }
        var lists = listed.map(read)
        // Only when none of this Space's windows has the list: the ones seen before, which may be on another.
        if lists.allSatisfy(\.isEmpty) {
            let others = app.windows.filter { old in
                !listed.contains { CFEqual($0, old) } && Self.values(old, [kAXRoleAttribute])[0] is String
            }
            lists += others.map(read)
            app.windows = listed + others
        } else {
            app.windows = listed
        }
        // An app of this kind builds the tree only once asked to; asking again does no harm.
        if count < 5 { AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) }

        let seen = Self.byTitle(windows: lists)
        app.elements = seen.compactMapValues(\.element)
        app.last = app.last.filter { title, old in
            seen[title] == nil && [.working, .waiting].contains(old.state) && now.timeIntervalSince(old.at) < Self.holds
        }
        for (title, row) in seen { app.last[title] = (row.state, now) }
        guard app.bundleID == CursorIndex.bundleID else { return app.last.mapValues(\.state) }

        let open = Self.openChats(in: chat)
        app.asked = app.asked.filter { title, at in
            open[title] == nil && seen[title]?.state != .working && now.timeIntervalSince(at) < Self.asksFor
        }
        for (title, asks) in open where asks { app.asked[title] = now }
        return app.last.mapValues(\.state).merging(app.asked.mapValues { _ in .waiting }) { $1 }
    }

    /// `chat`: of the chat side, only its panels, buttons and secret fields (see `openChats`).
    private static func nodes(of window: AXUIElement, readsChat: Bool, chat: inout [Node]) -> [Node] {
        var nodes: [Node] = []
        var visited = 0
        var found: [Node] = []
        func walk(_ el: AXUIElement, _ depth: Int, inChat: Bool = false) {
            guard visited < 4000, depth < 60 else { return }
            visited += 1
            let v = values(el, [kAXRoleAttribute, kAXSubroleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXChildrenAttribute])
            let isChat = v[1] as? String == "AXLandmarkMain"
            if isChat, !readsChat { return }
            let inChat = inChat || isChat
            let label = [v[2] as? String, v[3] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            let role = v[0] as? String ?? "", subrole = v[1] as? String ?? ""
            if inChat {
                if [tabPanel, secretField].contains(subrole) {
                    found.append(Node(depth: depth, role: subrole, label: label))
                } else if role == kAXButtonRole {
                    found.append(Node(depth: depth, role: role, label: label))
                }
            } else if !label.isEmpty {
                nodes.append(Node(depth: depth, role: role, label: label, element: el))
            }
            for child in v[4] as? [AXUIElement] ?? [] { walk(child, depth + 1, inChat: inChat) }
        }
        walk(window, 0)
        chat += found
        return nodes
    }

    private static func values(_ el: AXUIElement, _ names: [String]) -> [AnyObject?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &out) == .success,
              let list = out as [AnyObject]?, list.count == names.count else { return names.map { _ in nil } }
        return list
    }
}
