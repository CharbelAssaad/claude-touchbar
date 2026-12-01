import Darwin
import Foundation

// `ctb-hook`: Claude Code runs it on each hook event, with the event as JSON on stdin, and the Touch Bar app reads
// what it writes. It must be quick, print nothing and always exit 0: a failing hook shows as an error in Claude
// Code, and exit code 2 would block the tool.

/// Runs `body` holding an exclusive lock on `url`'s lock file: hooks for parallel tool calls run at the same time.
func locked(_ url: URL, _ body: () -> Void) {
    let fd = open(url.path + ".lock", O_CREAT | O_RDWR, 0o644)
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

/// The outermost `.app` among this process's ancestors (Terminal, iTerm, VS Code…), so the Touch Bar can jump to it.
func hostApp() -> String? {
    var pid = getppid()
    for _ in 0..<16 where pid > 1 {
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            if let range = path.range(of: ".app/") { return String(path[..<range.lowerBound]) + ".app" }
        }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        pid = pid_t(info.pbi_ppid)
    }
    return nil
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

func handle(_ event: [String: Any]) {
    guard let name = event["hook_event_name"] as? String, let id = event["session_id"] as? String, !id.isEmpty else { return }
    let fm = FileManager.default
    try? fm.createDirectory(at: Paths.sessions, withIntermediateDirectories: true)
    try? fm.createDirectory(at: Paths.stats, withIntermediateDirectories: true)
    let url = Paths.session(id)
    if name == "SessionEnd" {
        try? fm.removeItem(at: url)
        try? fm.removeItem(atPath: url.path + ".lock")
        return
    }
    locked(url) {
        let now = Date()
        let cwd = event["cwd"] as? String ?? fm.currentDirectoryPath
        var s = Coding.read(SessionState.self, from: url)
            ?? SessionState(id: id, project: "", cwd: cwd, branch: nil, phase: .idle, tool: nil, detail: nil, message: nil, turnStartedAt: nil, lastTurnSeconds: nil, toolCount: 0, editedFiles: [], hostApp: hostApp(), updatedAt: now)
        s.cwd = cwd
        s.project = URL(fileURLWithPath: cwd).lastPathComponent
        s.branch = gitBranch(cwd)
        s.updatedAt = now
        if let transcript = event["transcript_path"] as? String { s.transcript = transcript }
        let tool = event["tool_name"] as? String
        let input = event["tool_input"] as? [String: Any] ?? [:]
        switch name {
        case "SessionStart":
            s.phase = .idle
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
        case "PreToolUse":
            s.phase = .tool
            s.tool = tool
            s.detail = tool.flatMap { describe($0, input) }
            s.toolCount += 1
            s.message = nil
            if let tool { s.recent = Array(((s.recent ?? []) + [Step(tool: tool, detail: s.detail)]).suffix(8)) }
            if s.turnStartedAt == nil { s.turnStartedAt = now }
        case "PostToolUse":
            if s.phase == .tool || s.phase == .waiting { s.phase = .thinking }
            if let tool, let file = editedFile(tool, input), !s.editedFiles.contains(file) { s.editedFiles.append(file) }
        case "Notification":
            let message = event["message"] as? String ?? "Claude needs you"
            // The reminder after a minute idle is not a request: the turn is already over.
            if message.localizedCaseInsensitiveContains("waiting for your input") {
                if s.phase != .done { s.phase = .idle }
            } else {
                s.phase = .waiting
                s.message = message
            }
        case "PreCompact":
            s.phase = .compacting
        case "Stop":
            let seconds = s.turnStartedAt.map { now.timeIntervalSince($0) } ?? 0
            s.phase = .done
            s.lastTurnSeconds = seconds
            s.turnStartedAt = nil
            s.message = nil
            if seconds > 0 { record(turnSeconds: seconds, tools: s.toolCount, edits: s.editedFiles.count, at: now) }
        default:
            break
        }
        Coding.write(s, to: url)
    }
}

let input = FileHandle.standardInput.readDataToEndOfFile()
if let event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] { handle(event) }
exit(0)
