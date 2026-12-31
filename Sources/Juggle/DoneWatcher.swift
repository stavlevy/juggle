import AppKit
import ApplicationServices

/// Lists the agents of Alta's Done app through macOS Accessibility (the same switch as the Claude desktop app).
/// Its side list shows every agent with its status, so that is what is read here: "<name>. <status, or the last message>". Done's own chat has no status in that list; whether it works
/// is only known while that chat is open.
final class DoneWatcher {
    static let bundleID = "com.altahq.done.desktop"
    static let idPrefix = "done-"
    private static let mainID = idPrefix + "main"

    struct Item {
        let id: String
        let title: String
        let status: SessionStatus // .done: not working now
    }

    /// One button of the window, in page order.
    struct Button {
        let label: String
        let element: AXUIElement?
    }

    private struct Page {
        var path = ""
        var buttons: [Button] = []
        var openChatWorking = false
    }

    private let onChange: ([Item]) -> Void
    private let queue = DispatchQueue(label: "done-watcher", qos: .utility)
    private var timer: Timer?
    private var busy = false
    private var prepared: pid_t = 0
    private var agents: [Item] = [] // the last list seen: it stays when the window or its side list is hidden
    private var listed: [Item] = [] // the same, as the side list says it
    private var answered: [String: Date] = [:] // agents seen working though the list still shows what they asked
    private var mainWorking: Date? // when Done's own chat was last seen working
    private var rows: [String: AXUIElement] = [:]
    private var lastLog = ""

    init(onChange: @escaping ([Item]) -> Void) { self.onChange = onChange }

    func setEnabled(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        if on {
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.scan() }
        } else {
            clear()
        }
    }

    /// Opens the agent's chat, as a click on it in Done would, and brings Done forward.
    func focus(sessionID: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first,
              let url = app.bundleURL else { return }
        if let row = rows[sessionID] { AXUIElementPerformAction(row, kAXPressAction as CFString) }
        app.activate(options: [.activateAllWindows])
        // Done hides its window when it is closed; opening the app again brings it back.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func clear() {
        agents = []
        listed = []
        answered = [:]
        rows = [:]
        mainWorking = nil
        onChange([])
    }

    private func scan() {
        guard !busy, AXIsProcessTrusted() else { return }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else {
            if !agents.isEmpty || mainWorking != nil { clear() }
            return
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if prepared != app.processIdentifier {
            prepared = app.processIdentifier
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        busy = true
        queue.async { [weak self] in
            guard let self else { return }
            let pages = ((self.values(root, [kAXWindowsAttribute])[0]) as? [AXUIElement] ?? []).map(self.read)
            DispatchQueue.main.async {
                self.busy = false
                if self.timer != nil { self.update(pages) }
            }
        }
    }

    private func update(_ pages: [Page]) {
        for page in pages {
            let list = Self.agents(in: page.buttons)
            // Folded, the side list has names only: they say nothing about who works, but a click needs them.
            if let list, listed.isEmpty || Self.saysMore(than: list.map(\.item), in: page.buttons) {
                listed = list.map(\.item)
                rows = [:]
                for row in list { rows[row.item.id] = row.element }
            } else {
                for row in Self.named(listed, in: page.buttons) { rows[row.item.id] = row.element }
            }
            if let main = page.buttons.first(where: { Self.opensDone($0.label) }) { rows[Self.mainID] = main.element }
            if page.path == "/bee/done" || page.path.hasPrefix("/bee/done/") {
                mainWorking = page.openChatWorking ? Date() : nil
            } else if page.path.hasPrefix("/bee/"), let open = Self.openAgent(in: page.buttons, of: listed) {
                answered[open.id] = page.openChatWorking ? Date() : nil
            }
        }
        agents = Self.withAnswers(listed, answered: &answered, now: Date())
        // Left while it worked: its end can't be seen, so stop claiming it works after 10 minutes.
        if let seen = mainWorking, Date().timeIntervalSince(seen) > 600 { mainWorking = nil }

        // Only numbers, to check that the window is readable.
        let log = "Done: \(pages.count) windows, \(pages.map(\.buttons.count)) buttons, \(agents.count) agents, "
            + "\(agents.filter { $0.status == .thinking }.count) working, \(agents.filter { $0.status == .waiting }.count) waiting"
        if log != lastLog { lastLog = log; NSLog("%@", log) }

        guard !agents.isEmpty || mainWorking != nil || pages.contains(where: { !$0.buttons.isEmpty }) else { return }
        onChange([Item(id: Self.mainID, title: "Done", status: mainWorking != nil ? .thinking : .done)] + agents)
    }

    /// The agent whose chat is open: the chat has a button "<name> profile". (Its other buttons with an agent's name
    /// say more than that, and the longest name wins, as one agent's name can be a part of another's.)
    static func openAgent(in buttons: [Button], of agents: [Item]) -> Item? {
        let labels = Set(buttons.map(\.label))
        return agents.filter { agent in DoneLabels.profile.contains { labels.contains($0.replacingOccurrences(of: "{{name}}", with: agent.title)) } }
            .max { $0.title.count < $1.title.count }
    }

    /// What an agent asked for stays in the side list until that very form is filled in, also when you answered with a
    /// message and it went on. Its open chat shows that it works; once you leave the chat, that holds for 10 minutes
    /// at most, as its end can't be seen, or until the list no longer says that it asks.
    static func withAnswers(_ agents: [Item], answered: inout [String: Date], now: Date) -> [Item] {
        let asking = Set(agents.filter { $0.status == .waiting }.map(\.id))
        answered = answered.filter { asking.contains($0.key) && now.timeIntervalSince($0.value) <= 600 }
        return agents.map { answered[$0.id] == nil ? $0 : Item(id: $0.id, title: $0.title, status: .thinking) }
    }

    /// Whether the side list says more about its agents than their names.
    static func saysMore(than agents: [Item], in buttons: [Button]) -> Bool {
        agents.contains { agent in buttons.contains { $0.label.hasPrefix(agent.title + ". ") } }
    }

    /// The agents' buttons in the folded side list: "<name>", or "<name>, Unread". It comes before the open chat, so
    /// the first button with the name is the one; agents with the same name keep their order.
    static func named(_ agents: [Item], in buttons: [Button]) -> [(item: Item, element: AXUIElement?)] {
        var used: Set<Int> = []
        return agents.compactMap { agent in
            guard let i = buttons.indices.first(where: { i in
                !used.contains(i) && (buttons[i].label == agent.title || buttons[i].label.hasPrefix(agent.title + ", "))
            }) else { return nil }
            used.insert(i)
            return (agent, buttons[i].element)
        }
    }

    /// The button of Done's own chat, above the agents: "Done", or "Done, Unread".
    static func opensDone(_ label: String) -> Bool {
        DoneLabels.openDone.contains(label) || label == "Done" || label.hasPrefix("Done, ")
    }

    /// The agents of the side list: "<name>. <status, or the last message>", each followed by its own two buttons,
    /// "Pin <name>" and "Options for <name>". nil: no list in this window.
    static func agents(in buttons: [Button]) -> [(item: Item, element: AXUIElement?)]? {
        let rows = buttons.indices.dropLast(2).filter { i in
            guard let dot = buttons[i].label.range(of: ". ") else { return false }
            let name = buttons[i].label[..<dot.lowerBound]
            return !name.isEmpty && buttons[i + 1].label.contains(name) && buttons[i + 2].label.contains(name)
        }.map { buttons[$0] }
        return rows.isEmpty ? olderAgents(in: buttons) : items(rows)
    }

    /// Before those buttons: what is between "Open your chat with Done" and "New bee".
    private static func olderAgents(in buttons: [Button]) -> [(item: Item, element: AXUIElement?)]? {
        guard let end = buttons.firstIndex(where: { DoneLabels.newAgent.contains($0.label) }),
              let start = buttons[..<end].lastIndex(where: { opensDone($0.label) })
        else { return nil }
        return items(Array(buttons[(start + 1)..<end]))
    }

    private static func items(_ buttons: [Button]) -> [(item: Item, element: AXUIElement?)] {
        var seen: [String: Int] = [:]
        return buttons.compactMap { button in
            guard !button.label.isEmpty else { return nil }
            // When the side list is narrow it has names only, and no status.
            let dot = button.label.range(of: ". ")
            let name = dot.map { String(button.label[..<$0.lowerBound]) } ?? button.label
            let text = dot.map { String(button.label[$0.upperBound...]) } ?? ""
            let n = (seen[name] ?? 0) + 1
            seen[name] = n
            return (Item(id: idPrefix + "agent-" + name + (n > 1 ? "#\(n)" : ""), title: name, status: status(text)), button.element)
        }
    }

    static func status(_ text: String) -> SessionStatus {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Working on 3 things" → "Working on {{count}} things"
        let general = text.replacingOccurrences(of: #"\p{Nd}+"#, with: "{{count}}", options: .regularExpression)
        // Notes can follow: "Thinking…, shared team bee, Unread".
        func says(_ labels: Set<String>, _ text: String) -> Bool {
            labels.contains(text) || labels.contains { text.hasPrefix($0 + ", ") }
        }
        if says(DoneLabels.working, text) || says(DoneLabels.working, general) { return .thinking }
        return says(DoneLabels.waiting, text) || DoneLabels.asks.contains(where: text.hasPrefix) ? .waiting : .done
    }

    // MARK: - Reading the window

    private func read(_ window: AXUIElement) -> Page {
        var page = Page()
        var visited = 0
        func walk(_ el: AXUIElement, _ depth: Int) {
            if visited > 6000 || depth > 60 { return }
            visited += 1
            let v = values(el, [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXChildrenAttribute, "AXURL"])
            let role = v[0] as? String
            let label = [v[1] as? String, v[2] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            if role == "AXWebArea", page.path.isEmpty { page.path = (v[4] as? URL)?.path ?? "" }
            if DoneLabels.openChatWorking.contains(label) { page.openChatWorking = true }
            if role == kAXButtonRole { page.buttons.append(Button(label: label, element: el)) }
            for c in v[3] as? [AXUIElement] ?? [] { walk(c, depth + 1) }
        }
        walk(window, 0)
        return page
    }

    /// Several attributes in one call; what is missing comes back as something else than the expected type.
    private func values(_ el: AXUIElement, _ names: [String]) -> [AnyObject?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &out) == .success,
              let list = out as [AnyObject]?, list.count == names.count else { return names.map { _ in nil } }
        return list
    }
}
