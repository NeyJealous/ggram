import UIKit
import UserNotifications
import GGCore

final class GGPushScreen: UITableViewController {
    private var permissions = "Проверка разрешения…"
    private var groups = [[String]]()
    private let actions = ["Повторить регистрацию уведомлений", "Обновить диагностические данные",
                           "Экспортировать журнал", "Скопировать журнал", "Очистить журнал"]
    private let headers = ["Состояние", "Действия", "Сборка", "События · UTC"]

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
            bundle.bundleIdentifier ?? "—", "Исходники\n" + value("GGUpstream"),
            "APNs — " + value("GGEnvironment") + " · при подписании",
            "App Groups — " + value("GGGroups"),
            "Notification Service — " + yes(points.contains("com.apple.usernotifications.service")),
            "Notification Content — " + yes(points.contains("com.apple.usernotifications.content-extension")),
            "remote-notification — " + yes(modes.contains("remote-notification")) + " · VoIP — " + yes(modes.contains("voip")),
            "Фоновое обновление iOS — " + yes(app.backgroundRefreshStatus == .available)
        ]
        groups = [[permissions, "iOS зарегистрировала приложение в APNs — " + yes(app.isRegisteredForRemoteNotifications)] + state.fields,
                  actions, environment, state.events]
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { headers[section] }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? "Ответ Telegram не подтверждает доставку. Время push видно, если iOS вызвала приложение или сохранила уведомление в Центре уведомлений." : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "push") ?? UITableViewCell(style: .default, reuseIdentifier: "push")
        var content = cell.defaultContentConfiguration()
        content.text = groups[path.section][path.row]
        content.textProperties.numberOfLines = 0
        content.textProperties.font = .preferredFont(forTextStyle: path.section == 3 ? .footnote : .body)
        content.textProperties.color = path.section == 1 ? (path.row == 4 ? .systemRed : view.tintColor) : .label
        cell.contentConfiguration = content
        cell.selectionStyle = path.section == 1 ? .default : .none
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard path.section == 1 else { return }
        let log = [0, 2, 3].map { headers[$0] + "\n" + groups[$0].joined(separator: "\n") }.joined(separator: "\n\n")
        switch path.row {
        case 0:
            NotificationCenter.default.post(name: GGPushAudit.retry, object: nil)
            refreshStatus()
        case 1: refreshStatus()
        case 2:
            let sheet = UIActivityViewController(activityItems: [log], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = tableView
            sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
            present(sheet, animated: true)
        case 3:
            UIPasteboard.general.setItems([["public.utf8-plain-text": log]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
            let alert = UIAlertController(title: "Журнал скопирован", message: "Буфер будет очищен через 5 минут.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        default:
            let alert = UIAlertController(title: "Очистить журнал?", message: "Удалить события и сохранённые результаты регистрации на этом устройстве?", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
            alert.addAction(UIAlertAction(title: "Очистить", style: .destructive) { _ in GGPushAudit.clear() })
            present(alert, animated: true)
        }
    }
}
