// Compares what Juggle's list says with what Grok Bot, Cursor and Done show on this Mac right now. Run by live-check.sh.
// It reads the apps anew, with Juggle's own reading code, so it finds a Juggle that has gone wrong while it ran.
import AppKit
import ApplicationServices

/// (The one type the reading code needs from the rest of Juggle.)
enum SessionStatus: String { case waiting, thinking, done }

let seconds = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 30
/// Juggle looks every 3 seconds and saves a moment later: only what differs for longer than this is wrong.
let patience: TimeInterval = 9

guard AXIsProcessTrusted() else {
    print("Can't look: the app this runs in needs the Accessibility switch (System Settings, Privacy & Security).")
    exit(2)
}

struct Shown { let app: String, title: String, says: SessionStatus }

func values(_ element: AXUIElement, _ names: [String]) -> [AnyObject?] {
    var out: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &out) == .success,
          let list = out as [AnyObject]?, list.count == names.count else { return names.map { _ in nil } }
    return list
}

/// Done's side list.
func doneAgents() -> [Shown] {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: DoneWatcher.bundleID).first else { return [] }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    var buttons: [DoneWatcher.Button] = []
    func walk(_ element: AXUIElement, _ depth: Int) {
        guard depth < 60 else { return }
        let v = values(element, [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXChildrenAttribute])
        if v[0] as? String == kAXButtonRole {
            buttons.append(.init(label: [v[1] as? String, v[2] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? "", element: nil))
        }
        for child in v[3] as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    for window in values(root, [kAXWindowsAttribute])[0] as? [AXUIElement] ?? [] { walk(window, 0) }
    return (DoneWatcher.agents(in: buttons) ?? []).map { Shown(app: "Done", title: $0.item.title, says: $0.item.status) }
}

func juggleRows() -> [String: Set<String>] {
    let file = NSHomeDirectory() + "/Library/Application Support/Juggle/state.json"
    guard let data = FileManager.default.contents(atPath: file),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    var rows: [String: Set<String>] = [:]
    for session in json["sessions"] as? [[String: Any]] ?? [] {
        guard let app = session["sourceOverride"] as? String, let title = session["title"] as? String,
              let status = session["status"] as? String else { continue }
        rows[app + "\u{1F}" + title, default: []].insert(status)
    }
    return rows
}

let records = GrokBotRecords(folder: GrokBotRecords.folder)
var since: [String: Date] = [:]
var wrong: Set<String> = [], looked: Set<String> = []
var most: [String: Int] = [:]
let end = Date().addingTimeInterval(seconds)
while Date() < end {
    let bots = records.read().bots.filter { !$0.hidden }
    // (A new reader each time: nothing it saw before can mislead it.)
    let seen = AgentWindows().read(botNames: bots.map(\.name))
    func status(_ state: AgentState) -> SessionStatus { state == .working ? .thinking : state == .waiting ? .waiting : .done }
    let visible = Set(bots.map(\.name))
    let shown = seen.bots.filter { visible.contains($0.key) }.map { Shown(app: "Grok Bot", title: $0.key, says: status($0.value)) }
        + seen.agents.map { Shown(app: "Cursor", title: $0.key, says: status($0.value)) } + doneAgents()
    for (app, rows) in Dictionary(grouping: shown, by: \.app) { most[app] = max(most[app] ?? 0, rows.count) }

    let juggle = juggleRows()
    var differs: Set<String> = []
    for row in shown where row.says != .done {
        looked.insert(row.app + row.title)
        let says = juggle[row.app + "\u{1F}" + row.title] ?? []
        // (A bee that was answered with a message works on, while Done's list still shows what it asked.)
        if says.contains(row.says.rawValue) || row.app == "Done" && row.says == .waiting && says.contains("thinking") { continue }
        differs.insert("\(row.app), \"\(row.title)\": the app shows \(row.says.rawValue), Juggle \(says.isEmpty ? "does not list it" : says.sorted().joined(separator: "/"))")
    }
    since = since.filter { differs.contains($0.key) }
    for one in differs {
        since[one] = since[one] ?? Date()
        if Date().timeIntervalSince(since[one]!) > patience, wrong.insert(one).inserted { print("WRONG  \(one)") }
    }
    Thread.sleep(forTimeInterval: 1.5)
}
print("Read: " + (most.isEmpty ? "no rows (are the apps open, with their side lists showing?)" : most.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value) rows" }.joined(separator: ", ")))
print(wrong.isEmpty ? "Juggle agrees on the \(looked.count) at work or waiting." : "\(wrong.count) wrong.")
exit(wrong.isEmpty ? (most.isEmpty ? 2 : 0) : 1)
