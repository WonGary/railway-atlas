import Foundation

// Run on macOS together with Sources/RailwayAtlas/Views/RideCameraInput.swift.
@main enum TicketFocusTraceCheck {
    static func main() {
        var quiet = TicketFocusTrace(initialLens: 0.5)
        precondition(quiet.sample(adjusting: false, lens: 0.5, oneShotLocked: false) == .waiting)
        precondition(quiet.sample(adjusting: false, lens: 0.501, oneShotLocked: false, expired: true) == .noFeedback)

        var cycle = TicketFocusTrace(initialLens: 0.5)
        precondition(cycle.sample(adjusting: true, lens: 0.5, oneShotLocked: false) == .scanning)
        precondition(cycle.sample(adjusting: false, lens: 0.5, oneShotLocked: false) == .settled)

        var newTap = TicketFocusTrace(initialLens: 0.5)
        precondition(newTap.sample(adjusting: false, lens: 0.5, oneShotLocked: false) == .waiting)
        precondition(newTap.sample(adjusting: false, lens: 0.5, oneShotLocked: true) == .settled)

        var silentMotor = TicketFocusTrace(initialLens: 0.3)
        precondition(silentMotor.sample(adjusting: false, lens: 0.26, oneShotLocked: false) == .settled)
        var slow = TicketFocusTrace(initialLens: 0.4)
        precondition(slow.sample(adjusting: true, lens: 0.47, oneShotLocked: false, expired: true) == .stillScanning)
        var unknown = TicketFocusTrace(initialLens: .nan)
        precondition(unknown.sample(adjusting: false, lens: .nan, oneShotLocked: false, expired: true) == .noFeedback)
        print("PASS: focus feedback (9 assertions)")
    }
}
