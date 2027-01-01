import Foundation

// Only fixed labels, sizes, counters, booleans and numeric error codes reach this store.
// No token, payload, account identifier, raw NSError or server-supplied text.
public enum GGPushAudit {
    public enum Field: String, CaseIterable {
        case permission = "Запрос разрешения"
        case registration = "Регистрация APNs"
        case token = "Токен APNs"
        case telegram = "account.registerDevice · APNs"
        case voip = "PushKit"
        case calls = "account.registerDevice · VoIP"
        case push = "Последний замеченный push"
        case processing = "Обработка входящих"
        case failure = "Последняя ошибка"
        case lifecycle = "Приложение"
        case accounts = "Аккаунты"
        case mode = "Выбор режима"
        case history = "Дополнительно"
        case success = "Успех APNs"
        case callSuccess = "Успех VoIP"
        case decoding = "Расшифровка"
    }
    private static let key = "personal.push.v2"
    private static let lock = NSLock()
    public static let retry = Notification.Name("personal.push.retry")
    public static let changed = Notification.Name("personal.push.changed")

    public static func record(_ field: Field, _ text: String, at date: Date = Date(), failed: Bool = false) {
        lock.lock()
        let defaults = UserDefaults.standard
        var state = defaults.dictionary(forKey: key) ?? [:]
        if field == .push {
            if let last = state["lastDate"] as? Date, date <= last {
                lock.unlock()
                return
            }
            state["lastDate"] = date
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: date)
        state[field.rawValue] = "\(text) · \(stamp)"
        let line = "\(stamp)  \(field.rawValue) — \(text)"
        if failed { state[Field.failure.rawValue] = line }
        var events = state["events"] as? [String] ?? []
        events.append(line)
        state["events"] = Array(events.suffix(100))
        defaults.set(state, forKey: key)
        lock.unlock()
        notify()
    }

    private static func notify() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    public static func snapshot() -> (fields: [String], events: [String]) {
        lock.lock()
        defer { lock.unlock() }
        let state = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        return (Field.allCases.map { field in
            field.rawValue + "\n" + (state[field.rawValue] as? String ?? "нет данных")
        }, (state["events"] as? [String] ?? []).reversed().map { $0 })
    }

    public static func export() -> String {
        let report = snapshot()
        return (report.fields + ["События · UTC"] + report.events).joined(separator: "\n")
    }

    public static func clear() {
        lock.lock()
        UserDefaults.standard.removeObject(forKey: key)
        lock.unlock()
        notify()
    }
}
