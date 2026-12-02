import AppKit

// The app's side of two sessions asking at once, run by selftest.sh while the hook holds both requests:
// `selftest-app <first to ask> <second to ask> <working>`. It reads the files as the app does, takes the taps the app
// would, and prints a line per check, as selftest.sh does. It writes no answer: both hooks go on holding.
@main
enum AppCheck {
    static var failed = 0

    static func check(_ what: String, _ got: String, _ want: String) {
        if got == want { print("  ok    \(what)") } else { failed += 1; print("  FAIL  \(what): wanted '\(want)', got '\(got)'") }
    }

    static func main() {
        let ids = Array(CommandLine.arguments.dropFirst())
        guard ids.count == 3 else { print("  FAIL  selftest-app wants three session ids"); exit(1) }
        let name = { (s: SessionState?) in s.map { s in ids.firstIndex(of: s.id).map { ["A", "B", "C"][$0] } ?? "?" } ?? "none" }
        let now = Date()
        var board = Board()
        board.load(Store.load(now: now), now: now)
        let face = { Face.make(board.snapshot, focus: board.focus, t: 0, now: now) }
        let asks = Dictionary(uniqueKeysWithValues: board.snapshot.sessions.map { (name($0), $0.ask?.id ?? "") })
        // On show: the session in front, whose request Allow and Deny answer, and what stands beside them.
        let shown = { () -> String in
            let f = face()
            return "\(name(board.focused)) \(board.focused?.phase.rawValue ?? "") asks:\(f.askID.map { id in asks.first { $0.value == id }?.key ?? "?" } ?? "none") [\(f.others.string)]"
        }

        check("the first to ask is in front, then the second, then the working one",
              board.snapshot.sessions.map(name).joined(), "ABC")
        check("A's Allow and Deny, with +1 waiting beside them", shown(), "A waiting asks:A [+1 waiting]")

        board.cycle(now: now)
        check("the pill goes to B: B's own Allow and Deny", shown(), "B waiting asks:B [+1 waiting]")
        board.load(Store.load(now: now), now: now)
        check("and B keeps its place when the files are read again", shown(), "B waiting asks:B [+1 waiting]")
        board.cycle(now: now)
        check("the pill goes round those asking, past the working session", shown(), "A waiting asks:A [+1 waiting]")

        check("Allow on A is taken", "\(board.answer(asks["A"]!, .allow, now: now))", "true")
        check("B comes forward at once, still asking: the dashboard stays open, no one else waiting",
              shown(), "B waiting asks:B []")
        board.load(Store.load(now: now), now: now)
        check("read again before A's hook has the answer: B stays in front, A runs its tool",
              "\(shown()) A:\(board.snapshot.sessions.first { name($0) == "A" }?.phase.rawValue ?? "")", "B waiting asks:B [] A:tool")
        exit(failed == 0 ? 0 : 1)
    }
}
