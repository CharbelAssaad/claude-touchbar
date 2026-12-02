import AppKit

/// ↗: brings forward where a session runs. In Terminal and iTerm2, its very tab, found by its terminal device through
/// AppleScript (macOS asks once to let Claude Touch Bar control them); elsewhere (VS Code, Ghostty, Warp…), the app.
enum Jump {
    static func to(app path: String, tty: String?) {
        let url = URL(fileURLWithPath: path)
        // The app at once; the tab follows, if the script can find it.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        guard let tty, let id = Bundle(url: url)?.bundleIdentifier, let script = scripts[id] else { return }
        // osascript, so a first-time permission prompt never holds up the Touch Bar; the tty goes in as an argument,
        // never into the script's text. A window without tabs (Terminal's settings) is passed over.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = script.split(separator: "\n").flatMap { ["-e", String($0)] } + [tty]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private static let scripts = [
        "com.apple.Terminal": """
            on run argv
            tell application id "com.apple.Terminal"
            repeat with w in windows
            try
            repeat with t in tabs of w
            if tty of t is item 1 of argv then
            if miniaturized of w then set miniaturized of w to false
            set selected tab of w to t
            set index of w to 1
            activate
            return
            end if
            end repeat
            end try
            end repeat
            end tell
            end run
            """,
        "com.googlecode.iterm2": """
            on run argv
            tell application id "com.googlecode.iterm2"
            repeat with w in windows
            try
            repeat with t in tabs of w
            repeat with s in sessions of t
            if tty of s is item 1 of argv then
            select w
            select t
            select s
            activate
            return
            end if
            end repeat
            end repeat
            end try
            end repeat
            end tell
            end run
            """,
    ]
}
