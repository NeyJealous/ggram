import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

// All mutations (including transport completions) run on the main queue.
// Nothing byte-derived is sent to GGPushAudit. Never persist tokens.
public final class GGPushDriver {
    public static let shared = GGPushDriver()
    public typealias Reply = (Bool?, Int32, String) -> Void
    public typealias Transport = (Data, Bool, Bool, Bool, @escaping Reply) -> () -> Void
    public struct Endpoint {
        let id: ObjectIdentifier
        let enabled: Bool
        let testing: Bool
        let transport: Transport
        public init(account: AnyObject, enabled: Bool, testing: Bool, transport: @escaping Transport) {
            self.id = ObjectIdentifier(account)
            self.enabled = enabled
            self.testing = testing
            self.transport = transport
        }
    }

    private struct Key: Hashable {
        let id: ObjectIdentifier
        let voip: Bool
    }
    private final class Flight {
        let number: Int
        let generation: Int
        let registering: Bool
        var cancel: (() -> Void)?
        init(_ number: Int, _ generation: Int, _ registering: Bool) {
            self.number = number
            self.generation = generation
            self.registering = registering
        }
    }
    private final class Lane {
        var generation = 0
        var token: Data?
        var previous: Data?
        var changes = 0
        var completed = Set<ObjectIdentifier>()
        func advance() {
            generation += 1
            completed.removeAll()
        }
        func forget() {
            if let value = token { previous = value }
            token = nil
            advance()
        }
        func receive(_ data: Data) -> String {
            let comparison = token ?? previous
            let changed = comparison.map { $0 != data }
            if changed == true { changes += 1 }
            previous = nil
            token = data
            return changed.map { $0 ? "изменился" : "прежний" } ?? "первый в сеансе"
        }
    }
    private let aps = Lane()
    private let calls = Lane()
    private var endpoints: [Endpoint] = []
    private var flights: [Key: Flight] = [:]
    private var serial = 0
    private var ticket = 0
    private var resetting = false
    private var blocked = false
    public var acceptsAPS: Bool { !resetting && !blocked }
    private var initialRequested = false
    private let defaults: UserDefaults
    private let encryptionKey = "personal.push.encrypted.v2"
    private let voipKey = "personal.push.calls.v2"
    private let later: (Double, @escaping () -> Void) -> Void
    public var requestSystem: ((Bool) -> Void)?
    public var apiId: Int32 = 0
    public private(set) var waiting = false
    public private(set) var retries = 0
    public private(set) var encrypted: Bool
    public private(set) var voipEnabled: Bool
    public var generation: Int { aps.generation }
    public var callGeneration: Int { calls.generation }
    public var tokenAvailable: Bool { aps.token != nil && !waiting }
    public var lastRequest: Int { serial }
    public var pendingCount: Int { flights.count }

    init(defaults: UserDefaults = .standard, later: @escaping (Double, @escaping () -> Void) -> Void = { delay, task in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { task() }
    }) {
        self.defaults = defaults
        self.later = later
        self.encrypted = defaults.object(forKey: encryptionKey) as? Bool ?? true
        self.voipEnabled = defaults.object(forKey: voipKey) as? Bool ?? true
    }

    public var modeDescription: String {
        (encrypted ? "APNs с secret" : "APNs без secret") + (voipEnabled ? " + VoIP" : " · без VoIP")
    }

    // Only the local UI calls these. No raw bytes or fingerprints enter the log model.
    public var localFingerprint: String {
        guard tokenAvailable, let token = aps.token else { return "нет актуального токена" }
        #if canImport(CryptoKit)
        return SHA256.hash(data: token).prefix(8).map { String(format: "%02x", $0) }.joined()
        #else
        return "нужен CryptoKit"
        #endif
    }

    public func localToken(forGeneration generation: Int) -> Data? {
        guard tokenAvailable, generation == aps.generation else { return nil }
        return aps.token
    }

    public func configure(encrypted: Bool, voip: Bool) {
        precondition(Thread.isMainThread)
        let changeAPS = self.encrypted != encrypted
        let changeCalls = self.voipEnabled != voip
        self.encrypted = encrypted
        self.voipEnabled = voip
        defaults.set(encrypted, forKey: encryptionKey)
        defaults.set(voip, forKey: voipKey)
        GGPushAudit.record(.mode, modeDescription)
        if changeCalls {
            calls.advance()
            GGPushAudit.record(.calls, voip ? "Включение VoIP" : "Отключение VoIP на сервере")
            pump(true)
        }
        if changeAPS && !waiting { begin(force: true, reset: false) }
    }

    public func update(_ next: [Endpoint]) {
        precondition(Thread.isMainThread)
        let same = endpoints.count == next.count && zip(endpoints, next).allSatisfy {
            $0.id == $1.id && $0.enabled == $1.enabled && $0.testing == $1.testing
        }
        endpoints = next
        if same { return }
        let removed = flights.keys.filter { key in !next.contains { $0.id == key.id } }
        for key in removed {
            if let f = flights.removeValue(forKey: key) {
                f.cancel?()
                GGPushAudit.record(.history, "RPC #\(f.number) отменён при смене аккаунта")
            }
        }
        GGPushAudit.record(.accounts, "Активных \(next.count), получают \(next.filter { $0.enabled }.count)")
        aps.advance()
        calls.advance()
        pump(false)
        pump(true)
    }

    public func begin(force: Bool = false, reset: Bool = false) {
        precondition(Thread.isMainThread)
        if waiting || (!force && initialRequested) { return }
        retries = 0
        request(reset: reset)
    }

    private func request(reset: Bool) {
        guard let requestSystem, !waiting else { return }
        initialRequested = true
        waiting = true
        blocked = false
        resetting = reset
        aps.forget()
        ticket += 1
        let t = ticket
        GGPushAudit.record(.telegram, "Ожидание нового ответа iOS · G\(generation)")
        if reset {
            GGPushAudit.record(.registration, "Сброс APNs · G\(generation)")
            requestSystem(true)
            later(1) { [weak self] in
                guard let self, self.waiting, self.ticket == t else { return }
                self.resetting = false
                self.ask(t)
            }
        } else {
            ask(t)
        }
    }

    private func ask(_ t: Int) {
        GGPushAudit.record(.registration, "registerForRemoteNotifications · G\(generation) · повторов \(retries)")
        requestSystem?(false)
        later(30) { [weak self] in
            guard let self, self.ticket == t, self.waiting else { return }
            self.failed(-1001)
        }
    }

    public func failed(_ code: Int) {
        precondition(Thread.isMainThread)
        guard waiting && !resetting else { return }
        waiting = false
        GGPushAudit.record(.registration, "Ошибка APNs \(code) · G\(generation)", failed: true)
        GGPushAudit.record(.telegram, "Нет нового токена · G\(generation)")
    }

    public func received(_ data: Data, voip: Bool) {
        precondition(Thread.isMainThread)
        guard !data.isEmpty else { return }
        let lane = voip ? calls : aps
        if !voip && !acceptsAPS {
            GGPushAudit.record(.history, "Пропущен callback до следующего запроса")
            return
        }
        if lane.token == data { return }
        if voip || !waiting { lane.advance() }
        if !voip {
            waiting = false
            initialRequested = true
        }
        let change = lane.receive(data)
        GGPushAudit.record(voip ? .voip : .token, "\(data.count) байт · \(change) · G\(lane.generation)")
        pump(voip)
    }

    public func invalidateCalls() {
        precondition(Thread.isMainThread)
        calls.forget()
        GGPushAudit.record(.voip, "PushKit отозвал токен", failed: true)
        GGPushAudit.record(.calls, "Ожидание нового токена PushKit")
    }

    private func pump(_ voip: Bool) {
        let lane = voip ? calls : aps
        guard let token = lane.token, voip || !waiting else { return }
        let current = lane.generation
        for endpoint in endpoints {
            if current != lane.generation { break }
            let key = Key(id: endpoint.id, voip: voip)
            if flights[key] != nil || lane.completed.contains(endpoint.id) { continue }
            let register = endpoint.enabled && (!voip || voipEnabled)
            let secret = register && (voip || encrypted)
            serial += 1
            let f = Flight(serial, current, register)
            flights[key] = f
            let label = voip ? 9 : 1
            let action = register ? "registerDevice" : "unregisterDevice"
            GGPushAudit.record(voip ? .calls : .telegram, "RPC #\(serial) G\(current) \(action) type \(label) · secret \(secret) · sandbox false" + (register ? " · flags 1" : ""))
            let cancel = endpoint.transport(token, voip, register, secret) { [weak self, weak f] result, code, message in
                guard let f else { return }
                self?.finish(key, f, result, code, message)
            }
            if flights[key] === f {
                f.cancel = cancel
                later(45) { [weak self, weak f] in
                    guard let self, let f, self.flights[key] === f else { return }
                    self.finish(key, f, nil, -1001, "LOCAL_TIMEOUT")
                }
            } else {
                cancel()
            }
        }
    }

    private func finish(_ key: Key, _ f: Flight, _ result: Bool?, _ code: Int32, _ message: String) {
        precondition(Thread.isMainThread)
        guard flights[key] === f else { return }
        flights.removeValue(forKey: key)
        f.cancel?()
        f.cancel = nil
        let lane = key.voip ? calls : aps
        let action = f.registering ? "register" : "unregister"
        let tag = "RPC #\(f.number) G\(f.generation) type \(key.voip ? 9 : 1) \(action)"
        let safe = ["TOKEN_WAS_INVALIDATED", "TOKEN_INVALID", "TOKEN_TYPE_INVALID", "TOKEN_EMPTY", "APP_PUSH_CERT_MISSING", "API_ID_INVALID", "AUTH_KEY_UNREGISTERED", "INPUT_REQUEST_TOO_LONG", "LOCAL_TIMEOUT"]
        let reason = safe.contains(message) ? message : "RPC"
        let label = result.map { $0 ? "boolTrue" : "boolFalse" } ?? "\(reason) \(code)"
        if lane.generation != f.generation {
            GGPushAudit.record(.history, "\(tag) · запоздалый ответ \(label), пропущен")
            pump(key.voip)
            return
        }
        lane.completed.insert(key.id)
        GGPushAudit.record(key.voip ? .calls : .telegram, "\(tag) · \(label)", failed: result != true)
        if result == true && f.registering {
            GGPushAudit.record(key.voip ? .callSuccess : .success, tag)
        }
        if !key.voip && f.registering && result == nil && reason == "TOKEN_WAS_INVALIDATED" {
            if retries == 0 {
                retries = 1
                request(reset: true)
            } else {
                blocked = true
                aps.forget()
                GGPushAudit.record(.registration, "Лимит сбросов · G\(generation). Нужен ручной повтор.")
            }
        }
    }
}
