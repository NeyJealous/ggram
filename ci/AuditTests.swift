import Foundation

// Run with GGPushAudit.swift on a host. Never linked into the app.
@main
struct AuditTests {
    static func registration() {
        let suite = "tests.push." + UUID().uuidString
        let db = UserDefaults(suiteName: suite)!
        defer { db.removePersistentDomain(forName: suite) }
        GGPushAudit.clear()
        typealias Request = (token: Data, voip: Bool, register: Bool, secret: Bool, reply: GGPushDriver.Reply)
        var requests: [Request] = []
        var actions: [Bool] = []
        var timers: [(Double, () -> Void)] = []
        var canceled = 0
        let driver = GGPushDriver(defaults: db, later: { timers.append(($0, $1)) })
        driver.requestSystem = { actions.append($0) }
        func fire(_ interval: Double) {
            let due = timers.filter { $0.0 == interval }
            timers.removeAll { $0.0 == interval }
            due.forEach { $0.1() }
        }
        let owner = NSObject()
        let second = NSObject()
        func target(_ id: NSObject, _ active: Bool = true) -> GGPushDriver.Endpoint {
            return GGPushDriver.Endpoint(account: id, enabled: active, testing: false) { token, voip, register, secret, reply in
                requests.append((token, voip, register, secret, reply))
                return { canceled += 1 }
            }
        }
        let a = Data(repeating: 0x37, count: 32)
        let b = Data(repeating: 0x68, count: 32)
        let c = Data(repeating: 0x8c, count: 32)
        let invalid = "TOKEN_WAS_INVALIDATED"
        driver.update([target(owner)])
        driver.begin()
        driver.begin()
        driver.begin(force: true)
        precondition(driver.waiting && actions == [false] && requests.isEmpty)
        driver.received(a, voip: false)
        driver.received(a, voip: false)
        driver.begin()
        driver.update([target(owner)])
        precondition(requests.count == 1 && requests[0].secret && !requests[0].voip)
        precondition(driver.localToken(forGeneration: driver.generation) == a)
        #if canImport(CryptoKit)
        precondition(driver.localFingerprint.count == 16)
        #endif
        let old = driver.generation
        driver.received(c, voip: true)
        precondition(requests.count == 2 && requests[1].voip && requests[1].secret)
        requests[1].reply(nil,400,invalid)
        precondition(actions == [false] && driver.retries == 0)
        requests[0].reply(true,0,"")
        driver.begin(force: true)
        precondition(actions == [false,false] && driver.waiting && requests.count == 2)
        precondition(driver.localToken(forGeneration: old) == nil)
        driver.received(a, voip: false)
        precondition(requests.count == 3 && driver.generation != old)
        precondition(GGPushAudit.export().contains("прежний"))
        driver.received(b, voip: false)
        precondition(requests.count == 3)
        requests[2].reply(nil,400,invalid)
        precondition(requests.count == 4 && requests[3].token == b && driver.retries == 0)
        precondition(GGPushAudit.export().contains("запоздалый"))
        requests[3].reply(nil,400,invalid)
        precondition(driver.waiting && actions.last == true && driver.retries == 1)
        driver.received(a, voip: false)
        driver.begin(force: true)
        precondition(requests.count == 4 && actions.count == 3)
        fire(1)
        precondition(actions == [false,false,true,false])
        driver.received(b, voip: false)
        precondition(requests.count == 5)
        requests[4].reply(nil,400,invalid)
        precondition(!driver.waiting && driver.retries == 1 && actions.count == 4)
        driver.received(b, voip: false)
        precondition(!driver.tokenAvailable && requests.count == 5 && !driver.acceptsAPS)
        driver.begin(force: true, reset: true)
        precondition(driver.retries == 0 && driver.waiting && actions.last == true)
        fire(1)
        driver.received(a, voip: false)
        requests[5].reply(true,0,"")
        precondition(GGPushAudit.export().contains("изменился"))
        precondition(driver.pendingCount == 0)
        driver.configure(encrypted: false, voip: false)
        precondition(requests.count == 7 && requests[6].voip && !requests[6].register && !requests[6].secret)
        precondition(driver.waiting && !driver.tokenAvailable)
        requests[6].reply(true,0,"")
        driver.received(b, voip: false)
        precondition(requests[7].register && !requests[7].secret && !requests[7].voip)
        let saved = GGPushDriver(defaults: UserDefaults(suiteName: suite)!)
        precondition(!saved.encrypted && !saved.voipEnabled && !saved.tokenAvailable)
        let privateError = "sample-personal-text-for-negative-test"
        requests[7].reply(nil,400,privateError)
        let snapshot = GGPushAudit.export()
        precondition(!snapshot.contains(privateError))
        precondition(!snapshot.contains(String(repeating: "68", count: 32)))
        precondition(!snapshot.contains(driver.localFingerprint))
        precondition(snapshot.contains("RPC 400"))
        precondition(!GGPushAudit.snapshot().fields.first { $0.hasPrefix("account.registerDevice · APNs") }!.contains("boolTrue"))
        driver.configure(encrypted: false, voip: true)
        precondition(requests.count == 9 && requests[8].register && requests[8].voip && requests[8].secret)
        driver.invalidateCalls()
        requests[8].reply(true,0,"")
        precondition(driver.pendingCount == 0)
        driver.received(c, voip: true)
        requests[9].reply(false,0,"")
        precondition(GGPushAudit.export().contains("boolFalse"))
        driver.configure(encrypted: true, voip: true)
        fire(30)
        precondition(!driver.waiting && !driver.tokenAvailable && requests.count == 10)
        driver.begin(force: true)
        driver.received(b, voip: false)
        precondition(requests[10].secret && !requests[10].voip)
        fire(45)
        precondition(driver.pendingCount == 0 && GGPushAudit.export().contains("LOCAL_TIMEOUT"))
        requests[10].reply(true,0,"")
        precondition(GGPushAudit.snapshot().fields.first { $0.hasPrefix("account.registerDevice · APNs") }!.contains("LOCAL_TIMEOUT"))
        driver.update([target(owner,false),target(second)])
        precondition(requests.count == 15 && driver.pendingCount == 4)
        precondition(!requests[11].register && requests[12].register)
        driver.update([])
        precondition(canceled == 15 && driver.pendingCount == 0)
        requests[12].reply(nil,400,invalid)
        precondition(!driver.waiting && driver.retries == 0)
        print("Push driver tests passed: initial, refresh, same, changed, parallel, late, reset limit, modes, restart, export, timeouts, account changes")
    }

    static func main() {
        registration()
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
