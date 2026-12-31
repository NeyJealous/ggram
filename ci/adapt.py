"""Apply a checked Lite overlay only to the pinned Ghostgram source."""
import json
from pathlib import Path
import sys

PIN = "3d21282cdfde03d8f0abf18cb98a35954b87b256"
here = Path(__file__).resolve().parent
root = Path(sys.argv[1])
files = {}

def edit(name, old, new, count=1):
    p = root / name
    s = files.get(p) or p.read_text(encoding="utf-8")
    if s.count(old) != count:
        raise SystemExit(f"{name}: expected {count} matches for {old[:55]!r}, got {s.count(old)}")
    files[p] = s.replace(old, new)

versions = json.loads((root / "versions.json").read_text())
if (versions["app"], versions["xcode"], versions["bazel"].split(":")[0]) != ("13.5", "27.1", "9.2.0"):
    raise SystemExit("Toolchain drift")

b = "Telegram/BUILD"
edit(b, 'name = "disableExtensions",\n    build_setting_default = False,',
     'name = "disableExtensions",\n    build_setting_default = True,')
edit(b, """    <key>com.apple.security.application-groups</key>
    <array>
        <string>group.{telegram_bundle_id}</string>
    </array>
    <key>application-identifier</key>""", """    <key>keychain-access-groups</key>
    <array>
        <string>{telegram_team_id}.{telegram_bundle_id}</string>
    </array>
    <key>com.apple.developer.usernotifications.time-sensitive</key>
    <true/>
    <key>com.apple.developer.team-identifier</key>
    <string>{telegram_team_id}</string>
    <key>application-identifier</key>""")
edit(b, 'telegram_bundle_id == "org.ghostgram.app"', 'telegram_bundle_id == "app.desert4117.clementine4062"')
edit(b, '<key>CFBundleDisplayName</key>\n    <string>Ghostgram</string> <!-- GHOST: app name -->', '<key>CFBundleDisplayName</key>\n    <string>Ghostgram Personal</string>', 2)
edit(b, '<key>UIBackgroundModes</key>',
     f"""<key>GGUpstream</key><string>{PIN}</string>
    <key>GGEnvironment</key><string>production</string>
    <key>GGGroups</key><string>отключены · Documents (Lite)</string>\n    <key>UIBackgroundModes</key>""")

# Keep the existing Documents root, app-specific keychain and private biometric service.
# The shared passcode store must also use the authorised private access group in Lite.
edit("submodules/PasscodeCore/Sources/Passcode.swift",
     'try account.hasPrefix("biometric.") ? self.environment.privateAccessGroup() : self.environment.sharedAccessGroup()',
     'try self.environment.privateAccessGroup() // GHOST: single-process Lite')
a = "submodules/TelegramUI/Sources/AppDelegate.swift"
edit(a, "import GGHooks //", "import GGCore\nimport GGHooks //")
edit(a, r'''        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let appGroupName = "group.\(baseAppBundleId)"

        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sharedContainerIdentifier = appGroupName''',
     '''        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sharedContainerIdentifier = nil // GHOST: Lite''')
edit(a, 'let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)',
     'let maybeAppGroupUrl = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first // GHOST: #14')
edit(a, '        ggApplicationDidLaunch(appGroupPath: appGroupUrl.path)', '''        ggApplicationDidLaunch(appGroupPath: appGroupUrl.path)
        NotificationCenter.default.addObserver(self, selector: #selector(ggRetryPush(_:)), name: GGPushAudit.retry, object: nil)''')
edit(a, '    func requestNotificationTokenInvalidation() {', '''    // GHOST: subscribe again even when APNs returns the same token (distinctUntilChanged).
    @objc private func ggRetryPush(_ notification: Notification) {
        guard let context = self.contextValue?.context else {
            GGPushAudit.record(.registration, "Нет активного аккаунта", failed: true)
            return
        }
        GGPushAudit.record(.registration, "Повтор вручную")
        context.sharedContext.updateNotificationTokensRegistration()
        self.registerForNotifications(context: context, authorize: true)
        UIApplication.shared.registerForRemoteNotifications()
    }

    func requestNotificationTokenInvalidation() {
        GGPushAudit.record(.registration, "Telegram отклонил токен")''')
edit(a, 'UIApplication.shared.registerForRemoteNotifications()', 'GGPushAudit.record(.registration, "registerForRemoteNotifications"); UIApplication.shared.registerForRemoteNotifications()', 4)
edit(a, 'notificationCenter.requestAuthorization(options: authorizationOptions, completionHandler: { result, _ in',
     '''GGPushAudit.record(.permission, "requestAuthorization")
                    notificationCenter.requestAuthorization(options: authorizationOptions, completionHandler: { result, issue in
                        GGPushAudit.record(.permission, result ? "Разрешено" : "Нет разрешения", failed: issue != nil)''')
# Never pass a payload, a raw error description, or a token to the log.
for needle, replacement, n in [
    ('didRegisterForRemoteNotificationsWithDeviceToken (deviceToken:', r'GGPushAudit.record(.token, "Получен, \(deviceToken.count) байт")', 1),
    ('didFailToRegisterForRemoteNotificationsWithError (error:', r'GGPushAudit.record(.token, "Ошибка APNs \((error as NSError).code)", failed: true)', 1),
    ('remoteNotification: \\(redactedPayload)', 'GGPushAudit.record(.push, "didReceiveRemoteNotification")', 1),
    ('pushRegistry credentials:', r'GGPushAudit.record(.voip, "Токен \(credentials.token.count) байт")', 1),
    ('pushRegistry didReceiveIncomingPushWith \\(', 'GGPushAudit.record(.voip, "Входящий VoIP push")', 2),
    ('pushRegistry payload: \\(', '// GHOST: omit payload', 2)
]:
    lines = [line.strip() for line in files[root/a].splitlines() if 'Logger.shared.log' in line and needle in line]
    if len(lines) != n:
        raise SystemExit("Push logger mismatch: " + needle)
    edit(a, lines[0], replacement, n)
for needle, injection in [
    ("willPresent notification:", 'if notification.request.trigger is UNPushNotificationTrigger { GGPushAudit.record(.push, "На экране", at: notification.date) }'),
    ("didReceive response:", 'if response.notification.request.trigger is UNPushNotificationTrigger { GGPushAudit.record(.push, "Открыто", at: response.notification.date) }')
]:
    line, = [line for line in files[root/a].splitlines() if 'func userNotificationCenter' in line and needle in line]
    edit(a, line, line + "\n        " + injection)

# Observe the count after the app processes its queue, without serializing decrypted messages.
manager = "submodules/TelegramUI/Sources/SharedNotificationManager.swift"
edit(manager, 'import Foundation\n', 'import Foundation\nimport GGCore\n')
edit(manager, '        self.notifications.removeAll()', r"""        if !self.notifications.isEmpty {
            GGPushAudit.record(.processing, "Обработано приложением \(decryptedNotifications.count) из \(self.notifications.count)")
        }
        self.notifications.removeAll()""")
edit(manager, r"""            var redactedPayload = payload
            if var aps = redactedPayload["aps"] as? [AnyHashable: Any] {
                if Logger.shared.redactSensitiveData {
                    if aps["alert"] != nil {
                        aps["alert"] = "[[redacted]]"
                    }
                    if aps["body"] != nil {
                        aps["body"] = "[[redacted]]"
                    }
                }
                redactedPayload["aps"] = aps
            }
            Logger.shared.log("Apns \(self.episodeId)", "\(redactedPayload)")""",
     r'            Logger.shared.log("Apns \(self.episodeId)", "Notification processed")')

h = 'Ghostgram/GGHooks/TelegramUI/GGTelegramUIHooks.swift'
for name, label in [('DidLaunch(appGroupPath: String)', 'Запуск'), ('DidBecomeActive()', 'Активно'),
                    ('WillResignActive()', 'Пауза'), ('DidEnterBackground()', 'В фоне')]:
    anchor = 'func ggApplication' + name + ' {'
    edit(h, anchor, anchor + '\n    GGPushAudit.record(.lifecycle, "' + label + '")')

s = 'submodules/TelegramUI/Sources/SharedAccountContext.swift'
edit(s, 'import Foundation\n', 'import Foundation\nimport GGCore\n')
anchor = 'let (primary, activeAccounts, _) = activeAccountsAndInfo'
edit(s, anchor, anchor + r'''
            GGPushAudit.record(.accounts, "Активных \(activeAccounts.count), все \(settings.allAccounts), sandbox \(sandbox)")''')

r = 'submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift'
edit(r, 'import Foundation\n', 'import Foundation\nimport GGCore\n')
edit(r, '        return account.network.request(Api.functions.account.registerDevice(',
     r'''        // GHOST: observe the raw response before Telegram's token invalidation policy.
        let field: GGPushAudit.Field = mappedType == 1 ? .telegram : .calls
        GGPushAudit.record(field, "Запрос type \(mappedType), sandbox \(sandbox), secret \(!keyData.isEmpty), flags \(flags), other \(otherAccountUserIds.count)")
        return account.network.request(Api.functions.account.registerDevice(''')
edit(r, '        |> map { _ -> Bool in', '''        |> map { response -> Bool in
            if case .boolTrue = response {
                GGPushAudit.record(field, "boolTrue")
            } else {
                GGPushAudit.record(field, "boolFalse", failed: true)
            }''')
edit(r, '            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {', r'''            let known = ["TOKEN_WAS_INVALIDATED", "TOKEN_INVALID", "TOKEN_TYPE_INVALID", "API_ID_INVALID", "AUTH_KEY_UNREGISTERED", "INPUT_REQUEST_TOO_LONG"]
            let reason = known.first(where: { $0 == error.errorDescription }) ?? "RPC"
            GGPushAudit.record(field, "\(reason) \(error.errorCode)", failed: true)
            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {''')

m = 'Ghostgram/GGSettingsUI/Sources/Screens/GGMenuScreen.swift'
edit(m, '        case let .link(id):', '''        case let .link(id):
            if id == "personal.push" {
                menuContext.presentNative(UINavigationController(rootViewController: GGPushScreen(style: .insetGrouped)))
                return
            }''')
edit(m, '    var categoryEntries: [GGMenuEntry] = []', '''    result.entries.append(GGMenuEntry(id: .link("personal.push"), key: GGMenuSortKey(section: 2, rank: 1, order: 0, tie: ""), section: 2, payload: .navigation(title: "Диагностика уведомлений", subtitle: "APNs · Telegram · VoIP", label: nil, icon: .bundle("Chat/Context Menu/Info"), enabled: true, destructive: false), menuContext: menuContext))
    var categoryEntries: [GGMenuEntry] = []''')
for module, name in [('GGCore', 'GGPushAudit.swift'), ('GGSettingsUI', 'GGPushScreen.swift')]:
    target = root / 'Ghostgram' / module / 'Sources' / name
    if target.exists() or not target.parent.is_dir():
        raise SystemExit("Unexpected overlay destination")
    files[target] = (here / name).read_text(encoding="utf-8")

if "--check" not in sys.argv:
    for path, data in files.items():
        path.write_bytes(data.encode("utf-8"))
print("Lite overlay validated:", len(files), "files")
