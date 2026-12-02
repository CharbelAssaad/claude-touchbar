import Darwin
import Foundation

// `ctb-hook`: Claude Code runs it on each hook event, with the event as JSON on stdin, and the Touch Bar app reads
// what it writes. It must be quick, print nothing and always exit 0: a failing hook shows as an error in Claude
// Code, and exit code 2 would block the tool. The one exception is a permission request while the app answers them
// (`answerPermissions`): then it waits for Allow or Deny on the Touch Bar and prints that answer.

/// Runs `body` holding an exclusive lock on `url`'s lock file: hooks for parallel tool calls run at the same time.
func locked(_ url: URL, _ body: () -> Void) {
    let fd = open(url.path + ".lock", O_CREAT | O_RDWR, 0o600)
    guard fd >= 0 else { return body() }
    defer { close(fd) }
    flock(fd, LOCK_EX)
    defer { flock(fd, LOCK_UN) }
    body()
}

/// The branch checked out in `cwd`'s repository, read from `.git/HEAD` rather than by running git.
func gitBranch(_ cwd: String) -> String? {
    var dir = URL(fileURLWithPath: cwd)
    for _ in 0..<12 {
        let dotGit = dir.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
            var gitDir = dotGit
            // A worktree's `.git` is a file: "gitdir: <path>".
            if !isDir.boolValue, let text = try? String(contentsOf: dotGit, encoding: .utf8), text.hasPrefix("gitdir:") {
                let path = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                gitDir = URL(fileURLWithPath: path, relativeTo: dir)
            }
            guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
            let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("ref: refs/heads/") { return String(line.dropFirst("ref: refs/heads/".count)) }
            return String(line.prefix(7))
        }
        let parent = dir.deletingLastPathComponent()
        if parent.path == dir.path { return nil }
        dir = parent
    }
    return nil
}

/// A process's parent and controlling terminal, from the kernel's process table. Unlike `proc_pidinfo`, it answers
/// for other users' processes too, such as the `login` (root's) between Terminal and its shell.
func procInfo(_ pid: pid_t) -> (parent: pid_t, tty: dev_t)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return (info.kp_eproc.e_ppid, info.kp_eproc.e_tdev)
}

/// Where the session runs, so the Touch Bar can jump to it: the outermost `.app` among this process's ancestors
/// (Terminal, iTerm, VS Code…), and the nearest one's terminal (`/dev/ttys003`), which picks out the very tab.
func host() -> (app: String?, tty: String?) {
    var app: String?
    var tty: String?
    var pid = getppid()
    for _ in 0..<24 where pid > 1 {
        var buffer = [CChar](repeating: 0, count: 4096)
        if app == nil, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            if let range = path.range(of: ".app/") { app = String(path[..<range.lowerBound]) + ".app" }
        }
        guard let info = procInfo(pid) else { break }
        if tty == nil, info.tty != -1, let name = devname(info.tty, S_IFCHR) { tty = "/dev/" + String(cString: name) }
        if app != nil { break }
        pid = info.parent
    }
    return (app, tty)
}

func oneLine(_ s: String, _ max: Int = 48) -> String {
    let flat = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
    let squeezed = flat.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    return squeezed.count > max ? String(squeezed.prefix(max - 1)) + "…" : squeezed
}

/// A short "on what" for the Touch Bar: the file, the command, the search.
func describe(_ tool: String, _ input: [String: Any]) -> String? {
    let text = { (key: String) in (input[key] as? String).map { oneLine($0) } }
    let file = { (key: String) in (input[key] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } }
    switch tool {
    case "Bash": return text("command")
    case "Read", "Edit", "MultiEdit", "Write": return file("file_path")
    case "NotebookEdit": return file("notebook_path")
    case "Grep": return text("pattern").map { "“\($0)”" }
    case "Glob": return text("pattern")
    case "WebSearch": return text("query")
    case "WebFetch": return (input["url"] as? String).flatMap { URL(string: $0)?.host }
    case "Task", "Agent": return text("description") ?? text("subagent_type")
    case "Skill": return text("skill") ?? text("command")
    case "TodoWrite": return (input["todos"] as? [Any]).map { "\($0.count) to-dos" }
    default:
        // mcp__server__tool → "server · tool"
        let parts = tool.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp" { return "\(parts[1]) · \(parts[2...].joined(separator: "__"))" }
        return nil
    }
}

func editedFile(_ tool: String, _ input: [String: Any]) -> String? {
    switch tool {
    case "Edit", "MultiEdit", "Write": return input["file_path"] as? String
    case "NotebookEdit": return input["notebook_path"] as? String
    default: return nil
    }
}

func record(turnSeconds: Double, tools: Int, edits: Int, at now: Date) {
    let url = Paths.day(now)
    // Earlier days' lock files are done with.
    let today = url.lastPathComponent + ".lock"
    for name in (try? FileManager.default.contentsOfDirectory(atPath: Paths.stats.path)) ?? [] where name.hasSuffix(".lock") && name != today {
        try? FileManager.default.removeItem(at: Paths.stats.appendingPathComponent(name))
    }
    locked(url) {
        var day = Coding.read(DayStats.self, from: url) ?? DayStats()
        day.turns += 1
        day.seconds += turnSeconds
        day.tools += tools
        day.edits += edits
        day.longestSeconds = max(day.longestSeconds, turnSeconds)
        Coding.write(day, to: url)
    }
}

/// Reads the session's file, lets `body` change it and writes it back, holding its lock: the hooks of parallel tool
/// calls run at the same time.
func update(_ id: String, _ event: [String: Any], _ body: (inout SessionState, Date) -> Void) {
    let fm = FileManager.default
    try? fm.createDirectory(at: Paths.sessions, withIntermediateDirectories: true)
    let url = Paths.session(id)
    locked(url) {
        let now = Date()
        let cwd = event["cwd"] as? String ?? fm.currentDirectoryPath
        var s = Coding.read(SessionState.self, from: url)
            ?? SessionState(id: id, project: "", cwd: cwd, branch: nil, phase: .idle, tool: nil, detail: nil, message: nil, turnStartedAt: nil, lastTurnSeconds: nil, toolCount: 0, editedFiles: [], hostApp: nil, updatedAt: now)
        // Looked for until found: a session file from before the hook found Terminal, or its tab, gets them now.
        if s.hostApp == nil || s.tty == nil {
            let found = host()
            s.hostApp = s.hostApp ?? found.app
            s.tty = s.tty ?? found.tty
        }
        s.cwd = cwd
        s.project = URL(fileURLWithPath: cwd).lastPathComponent
        s.branch = gitBranch(cwd)
        s.updatedAt = now
        if let transcript = event["transcript_path"] as? String { s.transcript = transcript }
        body(&s, now)
        Coding.write(s, to: url)
    }
}

func handle(_ event: [String: Any]) {
    guard let name = event["hook_event_name"] as? String, let id = event["session_id"] as? String, !id.isEmpty else { return }
    let fm = FileManager.default
    try? fm.createDirectory(at: Paths.stats, withIntermediateDirectories: true)
    if name == "SessionEnd" {
        let url = Paths.session(id)
        try? fm.removeItem(at: url)
        try? fm.removeItem(atPath: url.path + ".lock")
        return
    }
    if name == "PermissionRequest" { return permission(event, session: id) }
    let tool = event["tool_name"] as? String
    let input = event["tool_input"] as? [String: Any] ?? [:]
    // A request held for the Touch Bar is over once its own conversation (the main one, or the subagent asking)
    // moves on: answered in the terminal, most likely.
    let agent = event["agent_id"] as? String
    let movesOn = { (s: SessionState) in s.ask.map { $0.agent == agent } ?? false }
    update(id, event) { s, now in
        switch name {
        case "SessionStart":
            // After an automatic compaction mid-turn the session starts again with Claude still at work.
            if (event["source"] as? String) == "compact", s.turnStartedAt != nil { s.phase = .thinking } else { s.phase = .idle }
        case "UserPromptSubmit":
            s.phase = .thinking
            s.turnStartedAt = now
            s.toolCount = 0
            s.editedFiles = []
            s.tool = nil
            s.detail = nil
            s.message = nil
            s.prompt = (event["prompt"] as? String).map { oneLine($0, 160) }
            s.recent = []
            if movesOn(s) { s.ask = nil }
        case "PreToolUse":
            s.phase = .tool
            s.tool = tool
            s.detail = tool.flatMap { describe($0, input) }
            s.toolCount += 1
            s.message = nil
            if let tool { s.recent = Array(((s.recent ?? []) + [Step(tool: tool, detail: s.detail)]).suffix(8)) }
            if s.turnStartedAt == nil { s.turnStartedAt = now }
            if movesOn(s) { s.ask = nil }
        case "PostToolUse":
            if s.phase == .tool || s.phase == .waiting { s.phase = .thinking }
            if let tool, let file = editedFile(tool, input), !s.editedFiles.contains(file) { s.editedFiles.append(file) }
            if movesOn(s), s.ask?.tool == tool { s.ask = nil }
        case "Notification":
            let message = event["message"] as? String ?? "Claude needs you"
            // By its type: a permission prompt or an MCP server's question needs you; the reminder after a minute
            // idle does not (the turn is already over), nor a sign-in that went through. Older versions send only
            // the message.
            switch event["notification_type"] as? String ?? (message.localizedCaseInsensitiveContains("waiting for your input") ? "idle_prompt" : "permission_prompt") {
            case "idle_prompt":
                // Waiting at the prompt: any turn is over (Esc sends no Stop), and no permission is pending.
                if s.phase != .done { s.phase = .idle }
                s.turnStartedAt = nil
                if movesOn(s) { s.ask = nil }
            case "permission_prompt", "elicitation_dialog":
                s.phase = .waiting
                s.message = message
            default:
                break
            }
        case "PreCompact":
            s.phase = .compacting
            // /compact is typed at the prompt: no turn is running, whatever an interrupted one left behind.
            if (event["trigger"] as? String) == "manual" { s.turnStartedAt = nil }
        case "Stop":
            let seconds = s.turnStartedAt.map { now.timeIntervalSince($0) } ?? 0
            s.phase = .done
            s.lastTurnSeconds = seconds
            s.turnStartedAt = nil
            s.message = nil
            if movesOn(s) { s.ask = nil }
            if seconds > 0 { record(turnSeconds: seconds, tools: s.toolCount, edits: s.editedFiles.count, at: now) }
        default:
            break
        }
    }
}

// MARK: Permission requests

/// Their "permission" is a question or a plan for you, with more answers than yes and no: they stay in the terminal.
let terminalOnly: Set<String> = ["AskUserQuestion", "ExitPlanMode", "EnterPlanMode"]

/// The longest a request is held for the Touch Bar, in seconds; hooks.sh gives the hook a little longer.
let longestWait = 590.0

/// "Bash", or "server · tool" for an MCP tool.
func toolName(_ tool: String) -> String {
    let parts = tool.components(separatedBy: "__")
    return parts.count >= 3 && parts[0] == "mcp" ? "\(parts[1]) · \(parts[2...].joined(separator: "__"))" : tool
}

/// The longest request the Touch Bar answers, in code points: a longer one could not be shown whole, and stays in the
/// terminal.
let longestShown = 600

/// All of `s` on one line, exactly: a line break shows as ⏎, a tab as →, and any other control or bidi character
/// (which could make the text read other than it runs) as its code, ‹U+202E›. Nil when it is longer than `max`:
/// what you allow must not hide past the end.
func flat(_ s: String, _ max: Int) -> String? {
    var out = ""
    for character in s {
        if character.isNewline { out += " ⏎ "; continue }
        if character == "\t" { out += "→"; continue }
        for scalar in character.unicodeScalars {
            let hidden = scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
            out += hidden ? String(format: "‹U+%04X›", scalar.value) : String(scalar)
        }
    }
    // Counted in code points, not characters: one character can stack thousands of them (Hangul jamo, combining
    // marks) and run far wider than it counts.
    return out.unicodeScalars.count > max ? nil : out
}

/// All of what a tool would do, for the Touch Bar to show before you allow it; nil when it cannot be shown whole.
/// For an edit, the file's path: the change itself is in the terminal.
func full(_ tool: String, _ input: [String: Any]) -> String? {
    let text = { (key: String) in (input[key] as? String).flatMap { flat($0, longestShown) } }
    switch tool {
    case "Bash": return text("command")
    case "Read", "Edit", "MultiEdit", "Write": return text("file_path")
    case "NotebookEdit": return text("notebook_path")
    case "WebFetch": return text("url")
    case "WebSearch": return text("query")
    default:
        guard let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) else { return nil }
        return flat(String(decoding: data, as: UTF8.self), longestShown)
    }
}

/// Claude asks to use a tool. The Touch Bar shows it at once (Claude Code's own notification comes after about six
/// seconds). When the app answers permissions, the request is held open until Allow or Deny is tapped, the app
/// leaves it to the terminal (↗, or its wait running out), or the conversation moves on without it; then the answer,
/// if any, is printed for Claude Code. Printing nothing leaves the request to Claude Code's own prompt.
func permission(_ event: [String: Any], session id: String) {
    let tool = event["tool_name"] as? String ?? "a tool"
    let input = event["tool_input"] as? [String: Any] ?? [:]
    let app = Coding.read(AppPresence.self, from: Paths.app)
    let holds = app.map { $0.answers && $0.isRunning } ?? false
    // Held only when the Touch Bar can show all of it.
    let shown = full(tool, input)
    let ask = holds && !terminalOnly.contains(tool) && shown != nil
        ? Ask(id: UUID().uuidString, pid: getpid(), tool: tool, full: shown, at: Date(), agent: event["agent_id"] as? String)
        : nil
    update(id, event) { s, _ in
        s.phase = .waiting
        s.message = "Claude needs your permission to use \(toolName(tool))"
        s.tool = tool
        s.detail = describe(tool, input)
        s.ask = ask
    }
    guard let ask, let app else { return }
    try? FileManager.default.createDirectory(at: Paths.answers, withIntermediateDirectories: true)
    let answer = wait(for: ask, in: Paths.session(id), until: Date().addingTimeInterval(min(max(app.wait, 1), longestWait)))
    try? FileManager.default.removeItem(at: Paths.answer(ask.id))
    // Moved on without it: the session is someone else's business now.
    guard let answer else { return }
    update(id, event) { s, _ in
        guard s.ask?.id == ask.id else { return }
        s.ask = nil
        switch answer {
        case .allow: s.phase = .tool; s.message = nil
        case .deny: s.phase = .thinking; s.message = nil
        case .pass: break
        }
    }
    decide(answer)
}

/// The Touch Bar's answer; `pass` when the app leaves the request to the terminal or stops answering, nil when the
/// conversation moved on (another event cleared the request).
func wait(for ask: Ask, in session: URL, until deadline: Date) -> Answer? {
    let file = Paths.answer(ask.id)
    var tick = 0
    while Date() < deadline {
        if let text = try? String(contentsOf: file, encoding: .utf8), let answer = Answer(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return answer
        }
        tick += 1
        if tick % 5 == 0 {
            if Coding.read(SessionState.self, from: session)?.ask?.id != ask.id { return nil }
            if Coding.read(AppPresence.self, from: Paths.app).map({ $0.answers && $0.isRunning }) != true { return .pass }
        }
        usleep(100_000)
    }
    return .pass
}

/// Prints the decision for Claude Code, as its PermissionRequest hooks expect it.
func decide(_ answer: Answer) {
    let decision: [String: Any]
    switch answer {
    case .allow: decision = ["behavior": "allow"]
    case .deny: decision = ["behavior": "deny", "message": "The user denied this from the Touch Bar."]
    case .pass: return
    }
    let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    if let data = try? JSONSerialization.data(withJSONObject: out) { FileHandle.standardOutput.write(data) }
}

// What the hook writes (prompts, commands) is for this user alone, as Claude Code's own files are.
umask(0o077)
let input = FileHandle.standardInput.readDataToEndOfFile()
if let event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] { handle(event) }
exit(0)
