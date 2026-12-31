import AppKit

extension SessionStore {
    // MARK: - Grok Bot and Cursor

    /// Grok Bot's bots and Cursor's agents: the watcher's list replaces what was listed before.
    func applyAgentApps(_ items: [AgentAppsWatcher.Item]) {
        let now = Date()
        var list = sessions
        let ids = Set(items.map(\.id))
        let gone = list.filter { $0.isAgentApp && !ids.contains($0.id) }
        keepPins(of: gone) // (a pin waits for the agent to come back, as for every other session)
        list.removeAll { $0.isAgentApp && !ids.contains($0.id) }
        var notices: [Session] = []
        for item in items {
            let status: SessionStatus = item.working ? .thinking : item.state == .waiting ? .waiting : .done
            let title = item.title.isEmpty ? "\(item.source) agent" : item.title
            if let i = list.firstIndex(where: { $0.id == item.id }) {
                var s = list[i]
                let before = s.status
                s.title = title
                if let look = item.look { s.look = look }
                if before != status {
                    s.status = status
                    s.since = now
                    s.lastUpdate = now
                } else if status == .done, item.lastActivity > s.lastUpdate {
                    s.since = item.lastActivity
                    s.lastUpdate = item.lastActivity
                }
                s.failed = item.failed
                if Self.markStopped(&s, before: before) {
                    notices.append(s)
                } else if item.read {
                    s.unseen = false
                }
                list[i] = s
            } else if status != .done || !(dismissed[item.id].map { $0 >= item.lastActivity } ?? false) {
                let since = status != .done ? now : item.lastActivity
                var s = Session(id: item.id, title: title, cwd: "", appBundle: item.bundleID,
                                termProgram: "", status: status, since: since, lastUpdate: since)
                s.titleSource = .claude
                s.url = item.url
                s.sourceOverride = item.source
                s.failed = item.failed
                s.look = item.look
                s.pinned = takePin(item.id)
                list.append(s)
            }
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
        for s in notices { onNotice?(s, s.statusLabel) }
    }

    /// Opens a bot or agent in its own app.
    func openAgentApp(_ s: Session) {
        if s.url.isEmpty { agentAppsWatcher?.press(s.id) }
        // By path when it runs: another copy (an installer disk image, for example) can have the same bundle id.
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: s.appBundle).first
        run("/usr/bin/open", (app?.bundleURL.map { ["-a", $0.path] } ?? ["-b", s.appBundle]) + (s.url.isEmpty ? [] : [s.url]))
    }

    // MARK: - Done

    /// Done's agents, as its side list shows them.
    func applyDone(_ items: [DoneWatcher.Item]) {
        let now = Date()
        var list = sessions
        let ids = Set(items.map(\.id))
        let gone = list.filter { $0.id.hasPrefix(DoneWatcher.idPrefix) && !ids.contains($0.id) }
        keepPins(of: gone)
        for s in gone { doneBefore[s.id] = s }
        list.removeAll { $0.id.hasPrefix(DoneWatcher.idPrefix) && (!ids.contains($0.id) || Self.restedLong($0, age: reach.age, now: now)) }
        for item in items {
            if let i = list.firstIndex(where: { $0.id == item.id }) {
                guard list[i].status != item.status else { continue }
                list[i].status = item.status
                list[i].since = now
                list[i].lastUpdate = now
                list[i].note = nil
            } else if item.status == .done {
                // Done lists every agent there is. One at rest is listed only if it was seen at work before (or is
                // pinned): one never seen at work did nothing to tell of.
                guard dismissed[item.id] == nil else { continue }
                let pinned = takePin(item.id)
                let before = doneBefore[item.id].flatMap { Self.restedLong($0, age: reach.age, now: now) ? nil : $0 }
                guard pinned || before != nil else { continue }
                var s = before ?? row(for: item, since: .distantPast, now: now)
                if s.status != .done { s.since = now }
                s.status = .done
                s.pinned = pinned
                s.note = before == nil ? "Idle" : nil // (since when is not known)
                list.append(s)
            } else {
                var s = row(for: item, since: now, now: now)
                s.pinned = takePin(item.id)
                list.append(s)
            }
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
    }

    private func row(for item: DoneWatcher.Item, since: Date, now: Date) -> Session {
        var s = Session(id: item.id, title: item.title, cwd: "", appBundle: DoneWatcher.bundleID,
                        termProgram: "", status: item.status, since: since, lastUpdate: now)
        s.titleSource = .claude
        s.sourceOverride = "Done"
        return s
    }

    /// An agent of Done's at rest for longer than the list reaches, or never seen at work.
    static func restedLong(_ s: Session, age: TimeInterval, now: Date) -> Bool {
        s.status == .done && !s.pinned && now.timeIntervalSince(s.since) > age
    }
}
