import AppKit
import ApplicationServices

/// What a bot or agent is doing, as its app shows it.
enum AgentState: Equatable { case working, waiting, failed, done }

/// The side lists of Grok Bot and Cursor, through macOS Accessibility (the same switch as the Claude app): the only
/// place on this Mac that says whether a bot or agent works right now. Only the list is read, never the chat beside it.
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

    private final class App {
        let bundleID: String
        var pid: pid_t = 0
        /// Kept, because macOS lists only the windows of the current Space.
        var windows: [AXUIElement] = []
        var last: [String: (state: AgentState, at: Date)] = [:]
        var elements: [String: AXUIElement] = [:]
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

    /// A row of Cursor is a button with the title, and in it an image with the state.
    static func agents(in nodes: [Node]) -> [Row] {
        nodes.indices.compactMap { i in
            guard nodes[i].role == kAXButtonRole else { return nil }
            let inside = nodes[(i + 1)...].prefix { $0.depth > nodes[i].depth }
            guard let state = inside.lazy.filter({ $0.role == kAXImageRole }).compactMap({ agentStates[$0.label] }).first else { return nil }
            return Row(title: nodes[i].label, state: state, element: nodes[i].element)
        }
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
            return [:]
        }
        let root = AXUIElementCreateApplication(running.processIdentifier)
        if app.pid != running.processIdentifier {
            app.pid = running.processIdentifier
            app.windows = []
            AXUIElementSetMessagingTimeout(root, 1)
        }
        let listed = Self.values(root, [kAXWindowsAttribute])[0] as? [AXUIElement] ?? []
        app.windows = listed + app.windows.filter { old in
            !listed.contains { CFEqual($0, old) } && Self.values(old, [kAXRoleAttribute])[0] is String
        }
        let nodes = app.windows.flatMap(Self.nodes)
        // An app of this kind builds the tree only once asked to; asking again does no harm.
        if nodes.count < 5 { AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) }

        let seen = Self.byTitle(rows(nodes))
        app.elements = seen.compactMapValues(\.element)
        app.last = app.last.filter { title, old in
            seen[title] == nil && [.working, .waiting].contains(old.state) && now.timeIntervalSince(old.at) < Self.holds
        }
        for (title, row) in seen { app.last[title] = (row.state, now) }
        return app.last.mapValues(\.state)
    }

    private static func nodes(of window: AXUIElement) -> [Node] {
        var nodes: [Node] = []
        var visited = 0
        func walk(_ el: AXUIElement, _ depth: Int) {
            guard visited < 4000, depth < 60 else { return }
            visited += 1
            let v = values(el, [kAXRoleAttribute, kAXSubroleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXChildrenAttribute])
            // (The chat itself.)
            if v[1] as? String == "AXLandmarkMain" { return }
            let label = [v[2] as? String, v[3] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            if !label.isEmpty { nodes.append(Node(depth: depth, role: v[0] as? String ?? "", label: label, element: el)) }
            for child in v[4] as? [AXUIElement] ?? [] { walk(child, depth + 1) }
        }
        walk(window, 0)
        return nodes
    }

    private static func values(_ el: AXUIElement, _ names: [String]) -> [AnyObject?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &out) == .success,
              let list = out as [AnyObject]?, list.count == names.count else { return names.map { _ in nil } }
        return list
    }
}
