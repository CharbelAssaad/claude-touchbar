import AppKit

/// DFRFoundation's two C functions, looked up at run time: the framework is private, so there is nothing to link.
enum DFR {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    private typealias Presence = @convention(c) (CFString, Bool) -> Void
    private typealias CloseBox = @convention(c) (Bool) -> Void

    /// Shows (or hides) our item in the Control Strip.
    static func setPresence(_ id: NSTouchBarItem.Identifier, _ present: Bool) {
        guard let symbol = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(symbol, to: Presence.self)(id.rawValue as CFString, present)
    }

    /// The ✕ at the left of the expanded bar, which folds it back into the Control Strip.
    static func showCloseBox(_ show: Bool) {
        guard let symbol = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(symbol, to: CloseBox.self)(show)
    }
}
