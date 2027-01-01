import UIKit
import UserNotifications
import GGCore
import LocalAuthentication

final class GGPushScreen: UITableViewController {
    private var permissions = "Проверка разрешения…"
    private var groups = [[String]]()
    private let headers = ["Сейчас", "Режимы и действия", "Последние события по типу", "Сборка", "Журнал · UTC"]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Диагностика уведомлений"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(closeScreen))
        NotificationCenter.default.addObserver(self, selector: #selector(render), name: GGPushAudit.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshStatus), name: UIApplication.didBecomeActiveNotification, object: nil)
        refreshStatus()
    }

    @objc private func closeScreen() { dismiss(animated: true) }

    @objc private func refreshStatus() {
        render()
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            let status: String
            switch settings.authorizationStatus {
            case .authorized: status = "разрешены"
            case .denied: status = "запрещены"
            case .notDetermined: status = "ещё не запрошены"
            case .provisional: status = "тихие"
            case .ephemeral: status = "временные"
            @unknown default: status = "неизвестно"
            }
            let message = "Уведомления — \(status)\nЭкран блокировки — \(settings.lockScreenSetting == .enabled ? "вкл." : "выкл.") · баннеры — \(settings.alertSetting == .enabled ? "вкл." : "выкл.")"
            DispatchQueue.main.async {
                self?.permissions = message
                self?.render()
            }
        }
        center.getDeliveredNotifications { items in
            if let date = items.filter({ $0.request.trigger is UNPushNotificationTrigger }).map({ $0.date }).max() {
                GGPushAudit.record(.push, "Центр уведомлений", at: date)
            }
        }
    }

    @objc private func render() {
        let bundle = Bundle.main
        let info = bundle.infoDictionary ?? [:]
        func value(_ key: String) -> String { info[key] as? String ?? "—" }
        let modes = info["UIBackgroundModes"] as? [String] ?? []
        let plugins = bundle.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let points = plugins.compactMap { (Bundle(url: $0)?.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String }
        func yes(_ flag: Bool) -> String { flag ? "да" : "нет" }
        let app = UIApplication.shared
        let state = GGPushAudit.snapshot()
        let environment = [
            "Ghostgram Personal Lite \(value("CFBundleShortVersionString")) · №\(value("CFBundleVersion"))",
            bundle.bundleIdentifier ?? "—",
            "API ID \(GGPushDriver.shared.apiId) · Team ID \(value("GGTeam"))", "Исходники\n" + value("GGUpstream"),
            "APNs — " + value("GGEnvironment") + " · при подписании",
            "App Groups — " + value("GGGroups"),
            "Notification Service — " + yes(points.contains("com.apple.usernotifications.service")),
            "Notification Content — " + yes(points.contains("com.apple.usernotifications.content-extension")),
            "remote-notification — " + yes(modes.contains("remote-notification")) + " · VoIP — " + yes(modes.contains("voip")),
            "Фоновое обновление iOS — " + yes(app.backgroundRefreshStatus == .available)
        ]
        let driver = GGPushDriver.shared
        let live = app.applicationState == .active ? "foreground" : (app.applicationState == .background ? "background" : "inactive")
        let controls = [
            driver.encrypted ? "APNs · шифрование включено" : "APNs · без шифрования",
            driver.voipEnabled ? "Регистрация · APNs и VoIP" : "Регистрация · только APNs",
            "Повторить регистрацию APNs",
            "Сбросить регистрацию APNs",
            "Обновить диагностические данные",
            "Экспортировать журнал",
            "Скопировать журнал",
            "Получить токен для консоли Apple",
            "Очистить журнал"
        ]
        let local = [
            permissions,
            "iOS зарегистрировала приложение в APNs — " + yes(app.isRegisteredForRemoteNotifications),
            "Состояние · \(live)\n\(driver.modeDescription)",
            "APNs G\(driver.generation) · VoIP G\(driver.callGeneration)\nАвтоповторов APNs \(driver.retries)/1 · ожидают RPC \(driver.pendingCount)",
            "Текущий APNs · " + (driver.waiting ? "ожидание iOS" : (driver.tokenAvailable ? "получен" : "нет токена")),
            "SHA-256 · только на устройстве\n\(driver.localFingerprint)"
        ]
        groups = [local, controls, state.fields, environment, state.events]
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { headers[section] }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "Поколение G меняется при новом запросе, смене токена, аккаунтов или режима. boolTrue подтверждает ответ Telegram. Доставку проверяйте на экране блокировки."
        case 1: return "Экспорт и копирование журнала исключают токены, отпечатки, ключи и данные аккаунта. Токен для Apple доступен отдельно после проверки владельца."
        case 2: return "Последняя ошибка сохраняется даже после успешного ответа. Результаты отдельных запросов смотрите в событиях."
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "push") ?? UITableViewCell(style: .default, reuseIdentifier: "push")
        var content = cell.defaultContentConfiguration()
        content.text = groups[path.section][path.row]
        content.textProperties.numberOfLines = 0
        content.textProperties.font = .preferredFont(forTextStyle: path.section == 4 ? .footnote : .body)
        content.textProperties.color = path.section == 1 ? ([3,8].contains(path.row) ? .systemRed : view.tintColor) : .label
        cell.contentConfiguration = content
        cell.accessoryType = path.section == 1 && path.row < 2 ? .disclosureIndicator : .none
        cell.selectionStyle = path.section == 1 ? .default : .none
        return cell
    }

    private func inform(_ title: String, _ body: String) {
        let alert = UIAlertController(title: title, message: body, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func confirm(_ title: String, _ body: String, _ action: String, _ run: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: body, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in run() })
        present(alert, animated: true)
    }

    private func authorizeToken() {
        let driver = GGPushDriver.shared
        guard driver.tokenAvailable else {
            inform("Нет актуального токена", "Дождитесь получения токена от iOS.")
            return
        }
        let generation = driver.generation
        let context = LAContext()
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Разрешить временное копирование APNs-токена для консоли Apple") { [weak self] ok, _ in
            DispatchQueue.main.async {
                guard let self, self.viewIfLoaded?.window != nil else { return }
                guard ok else {
                    self.inform("Доступ не подтверждён", "Токен не скопирован.")
                    return
                }
                self.confirm("Скопировать локально на 45 секунд?", "Вставляйте токен только в доверенную консоль Apple. Доступ к буферу могут получить другие приложения. Не отправляйте его в переписку.", "Скопировать") {
                    guard UIApplication.shared.applicationState == .active,
                          let token = GGPushDriver.shared.localToken(forGeneration: generation) else {
                        self.inform("Регистрация изменилась", "Запросите токен ещё раз.")
                        return
                    }
                    let hex = token.map { String(format: "%02x", $0) }.joined()
                    UIPasteboard.general.setItems([["public.utf8-plain-text": hex]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(45)])
                }
            }
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard path.section == 1 else { return }
        let driver = GGPushDriver.shared
        let log = ["Ghostgram Personal · сборка \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")",
                   "API ID \(driver.apiId) · production", permissions, driver.modeDescription, GGPushAudit.export()].joined(separator: "\n")
        switch path.row {
        case 0:
            if driver.encrypted {
                confirm("Отключить шифрование payload?", "Эксперимент для APNs type 1. Текст и метаданные уведомлений могут стать доступны оператору доставки. Настройка сохранится после перезапуска. Возвратите шифрование после теста.", "Без шифрования") {
                    driver.configure(encrypted: false, voip: driver.voipEnabled)
                }
            } else {
                driver.configure(encrypted: true, voip: driver.voipEnabled)
            }
        case 1:
            if driver.voipEnabled {
                confirm("Оставить только APNs?", "Будет запрошено отключение VoIP у Telegram. Входящие звонки могут перестать поступать в фоне. Режим сохранится.", "Только APNs") {
                    driver.configure(encrypted: driver.encrypted, voip: false)
                }
            } else {
                driver.configure(encrypted: driver.encrypted, voip: true)
            }
        case 2, 3:
            guard !driver.waiting else {
                inform("Запрос уже выполняется", "Дождитесь ответа iOS.")
                return
            }
            if path.row == 3 {
                confirm("Сбросить APNs?", "Регистрация в iOS будет временно отменена. Новый токен может совпасть с прежним. Звонки не сбрасываются.", "Сбросить") {
                    NotificationCenter.default.post(name: GGPushAudit.retry, object: true)
                }
            } else {
                NotificationCenter.default.post(name: GGPushAudit.retry, object: false)
            }
        case 4: refreshStatus()
        case 5:
            let sheet = UIActivityViewController(activityItems: [log], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = tableView
            sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
            present(sheet, animated: true)
        case 6:
            UIPasteboard.general.setItems([["public.utf8-plain-text": log]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
            inform("Журнал скопирован", "Срок действия в буфере — 5 минут.")
        case 7: authorizeToken()
        default:
            confirm("Очистить журнал?", "Настройки и регистрация сохранятся.", "Очистить") { GGPushAudit.clear() }
        }
    }
}
