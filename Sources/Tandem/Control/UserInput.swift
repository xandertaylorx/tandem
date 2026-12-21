import AppKit
import Carbon.HIToolbox

/// Notices when the person clicks, types, scrolls or moves the mouse. They always win: the agent waits
/// until they stop, and pressing Esc twice ends the task.
@MainActor
final class UserInput {
    private var monitors: [Any] = []
    private var lastInput = Date.distantPast
    private var lastEscape = Date.distantPast
    private var lastMove = Date.distantPast
    private var travel: CGFloat = 0
    private var travelStart = Date.distantPast
    /// A model response can arrive long after the one-second busy interval expired.
    private(set) var revision = 0
    private(set) var interaction = 0
    /// Set while a task runs, so ordinary use is not tracked.
    var active = false { didSet { if active { lastInput = .distantPast; travel = 0 } } }
    var onStop: (() -> Void)?
    var onPointer: (() -> Void)?

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e, own: false) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e, own: true) }
            return e
        }) { monitors.append(m) }
    }

    private func handle(_ e: NSEvent, own: Bool) {
        if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Actuator.signature { return }
        if e.type == .mouseMoved { onPointer?() }
        if e.type == .keyDown, e.keyCode == UInt16(kVK_Escape) {
            if !e.isARepeat, Date().timeIntervalSince(lastEscape) < 1 { onStop?() }
            lastEscape = Date()
        }
        guard active else { return }
        // Using Tandem's own panel is not taking over.
        if own { return }
        if e.type == .mouseMoved {
            // A nudged desk is not an intervention; a deliberate move is.
            if Date().timeIntervalSince(travelStart) > 0.5 { travel = 0; travelStart = Date() }
            travel += abs(e.deltaX) + abs(e.deltaY)
            // Moving the pointer changes nothing on the screen, and most actions do not need it.
            if travel >= 16 { lastMove = Date() }
            return
        }
        interaction &+= 1
        revision &+= 1
        lastInput = Date()
    }

    var busy: Bool { Date().timeIntervalSince(lastInput) < 0.6 }
    /// The pointer is in the person's hand right now.
    var moving: Bool { Date().timeIntervalSince(lastMove) < 0.3 }

    /// Moving the pointer over to the approval button is expected. A click, key or scroll
    /// in another app is a real intervention and still invalidates the proposed action.
    func acceptPointerMovement() { lastInput = .distantPast }
}
