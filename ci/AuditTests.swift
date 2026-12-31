import Foundation

// Run with GGPushAudit.swift on a host. Never linked into the app.
@main
struct AuditTests {
    static func main() {
        GGPushAudit.clear()
        defer { GGPushAudit.clear() }
        precondition(GGPushAudit.snapshot().events.isEmpty)
        let now = Date()
        GGPushAudit.record(.push, "new", at: now)
        GGPushAudit.record(.push, "old", at: now.addingTimeInterval(-1))
        GGPushAudit.record(.push, "duplicate", at: now)
        precondition(GGPushAudit.snapshot().events.count == 1)
        GGPushAudit.record(.telegram, "boolFalse", failed: true)
        GGPushAudit.record(.telegram, "boolTrue")
        GGPushAudit.record(.calls, "VoIP result")
        DispatchQueue.concurrentPerform(iterations: 120) { i in
            GGPushAudit.record(.lifecycle, "test \(i)")
        }
        let state = GGPushAudit.snapshot()
        precondition(state.events.count == 100)
        precondition(Set(state.events).count == 100)
        for label in ["boolTrue", "boolFalse", "VoIP result", "new"] {
            precondition(state.fields.contains(where: { $0.contains(label) }))
        }
        GGPushAudit.clear()
        precondition(GGPushAudit.snapshot().events.isEmpty)
        precondition(!GGPushAudit.snapshot().fields.contains(where: { $0.contains("boolTrue") }))
        print("Push audit tests passed")
    }
}
