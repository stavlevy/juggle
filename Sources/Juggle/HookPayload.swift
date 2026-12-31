import Foundation

/// The JSON Claude Code sends to every hook on stdin (only the fields we use),
/// plus what the Chrome extension sends.
struct HookPayload: Decodable {
    var sessionId: String?
    var hookEventName: String?
    var cwd: String?
    var prompt: String?
    var message: String?
    /// What kind of notification (hook event "Notification"): "permission_prompt", "idle_prompt", ...
    var notificationType: String?
    var transcriptPath: String?
    /// Tool events (PreToolUse, PostToolUse, PermissionRequest): which tool, which call, and the few fields
    /// of its input the live line names (see `ToolInput`).
    var toolName: String?
    var toolUseId: String?
    var toolInput: ToolInput?
    /// Set on the events of a subagent (they don't change what the main agent is said to be doing).
    var agentId: String?
    /// An MCP server asking something (Notification "elicitation_dialog"), when Claude Code names it.
    var mcpServerName: String?
    /// "Stop": what the session left running in the background (Claude Code wakes it when that ends).
    var backgroundTasks: BackgroundTasks?
    // Sent by the Chrome extension (events "ExternalStatus" and "ExternalList").
    var status: String?
    var title: String?
    var url: String?
    var account: String?
    var sessions: [ExternalItem]?
    /// What the Chrome extension says is open in claude.ai tabs (event "ExternalOpen").
    var chats: [String]?
    var code: [String]?
    /// The chat's tab is in front and focused: the user is looking at it.
    var visible: Bool?
    /// "ExternalCode": the Claude Code session on the web that the tab in front shows, if any.
    var seen: String?
    /// "ExternalCode": the version of the Chrome extension that sent it.
    var extensionVersion: String?
    /// "ExternalOpen": which copy of the extension sent it (one per Chrome profile), and when it read its
    /// tabs (milliseconds since 1970).
    var instance: String?
    var takenAt: Double?
    /// "ExternalCode": every session id claude.ai listed, of any age (`sessions` has only the recent ones),
    /// and whether that was all of them (claude.ai gives at most a page).
    var allIds: [String]?
    var complete: Bool?
}

/// What a session still runs in the background as its turn ends: commands, subagents, workflows, ... Claude goes on
/// by itself when they are over, so until then the session is not done. (Read leniently: whatever this list looks
/// like, the Stop it came with must be heard.)
struct BackgroundTasks: Decodable {
    struct Item: Decodable {
        var type: String?
        var command: String?
    }

    var items: [Item] = []

    init(from decoder: Decoder) throws { items = (try? [Item](from: decoder)) ?? [] }

    /// How long a command may keep a session working: one that runs longer is likelier a server left on.
    static let commandWait: TimeInterval = 30 * 60
    /// The same for the rest (subagents, workflows), which end by themselves.
    static let otherWait: TimeInterval = 3 * 3600

    /// Until when the session counts as working on what it left running. Nil: it waits for nothing.
    func awaited(from now: Date) -> Date? {
        items.compactMap { item -> TimeInterval? in
            guard item.type == "shell" else { return Self.otherWait }
            return Self.staysOn(item.command ?? "") ? nil : Self.commandWait
        }.max().map(now.addingTimeInterval)
    }

    /// Commands that run until they are stopped (a dev server, a log followed): nothing to wait for.
    static func staysOn(_ command: String) -> Bool {
        let stays = #"\b(npm|yarn|pnpm|bun) (run )?(dev|start|serve|watch|preview)\b|--watch\b|\btail -[fF]\b"#
            + #"|\bhttp\.server\b|\b(runserver|uvicorn|gunicorn|nodemon|http-server|live-server)\b|\b(next|astro|rails|flask) (dev|start|run|s|server)\b"#
        return command.range(of: stays, options: .regularExpression) != nil
    }
}

/// One recent claude.ai chat or Claude Code session on the web, as listed by the Chrome extension.
struct ExternalItem: Decodable {
    let id: String
    let title: String?
    let updatedAt: String?
    /// Claude Code on the web only: "working", "blocked" (its turn is over and it waits for you, with or without a real ask), "completed" or "failed".
    var status: String?
}
