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
    <key>GGTeam</key><string>6W5YZYQ73R</string>\n    <key>GGEnvironment</key><string>production</string>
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
def block(name, start, end, new):
    s = files[root/name]
    left = s.index(start)
    right = s.index(end, left)
    edit(name, s[left:right], new.rstrip() + "\n\n")

# All call sites share one in-flight request. PushKit retains its iOS callbacks
# even in APNs-only mode so that its server registration can be withdrawn.
block(a, '    func requestNotificationTokenInvalidation() {', '    private func registerForNotifications(context:', '''    @objc private func ggRetryPush(_ notification: Notification) {
        let reset = (notification.object as? Bool) == true
        GGPushDriver.shared.begin(force: true, reset: reset)
    }''')
edit(a, 'UIApplication.shared.registerForRemoteNotifications()', 'GGPushDriver.shared.begin()', 2)
edit(a, '        self.buildConfig = buildConfig', '''        self.buildConfig = buildConfig
        GGPushDriver.shared.apiId = buildConfig.apiId
        GGPushDriver.shared.requestSystem = { [weak self] reset in
            if reset {
                self?.regularDeviceToken.set(.single(nil))
                UIApplication.shared.unregisterForRemoteNotifications()
            } else {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        GGPushAudit.record(.mode, GGPushDriver.shared.modeDescription)''')
edit(a, '        pushRegistry.delegate = self', '        // Delegate is installed before desiredPushTypes.')
edit(a, '        let pushRegistry = PKPushRegistry(queue: .main)', '''        let pushRegistry = PKPushRegistry(queue: .main)
        pushRegistry.delegate = self''')
edit(a, '        self.notificationTokenPromise.set(.single(deviceToken))',
     '''        guard GGPushDriver.shared.acceptsAPS, !deviceToken.isEmpty else { return }
        self.notificationTokenPromise.set(.single(deviceToken))
        GGPushDriver.shared.received(deviceToken, voip: false)''')
edit(a, '                self.voipTokenPromise.set(.single(credentials.token))',
     '''                self.voipTokenPromise.set(.single(credentials.token))
                GGPushDriver.shared.received(credentials.token, voip: true)''')
edit(a, 'didInvalidatePushTokenFor type: PKPushType) {', '''didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP {
            self.voipDeviceToken.set(.single(nil))
            GGPushDriver.shared.invalidateCalls()
        }''')
edit(a, '        if userInfo["p"] == nil {', '''        if userInfo["p"] == nil {
            GGPushAudit.record(.decoding, "Нет поля p · обработка без расшифровки")''')
edit(a, 'notificationCenter.requestAuthorization(options: authorizationOptions, completionHandler: { result, _ in',
     '''GGPushAudit.record(.permission, "requestAuthorization")
                    notificationCenter.requestAuthorization(options: authorizationOptions, completionHandler: { result, issue in
                        GGPushAudit.record(.permission, result ? "Разрешено" : "Нет разрешения", failed: issue != nil)''')
# Never pass a payload, a raw error description, or a token to the log.
for needle, replacement, n in [
    ('didRegisterForRemoteNotificationsWithDeviceToken (deviceToken:', '// Recorded without token data by GGPushDriver.', 1),
    ('didFailToRegisterForRemoteNotificationsWithError (error:', 'GGPushDriver.shared.failed((error as NSError).code)', 1),
    ('remoteNotification: \\(redactedPayload)', 'GGPushAudit.record(.push, "didReceiveRemoteNotification")', 1),
    ('pushRegistry credentials:', '// Recorded by GGPushDriver.', 1),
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

# Observe both decryption attempts and successfully decoded JSON.
manager = "submodules/TelegramUI/Sources/SharedNotificationManager.swift"
edit(manager, 'import Foundation\n', 'import Foundation\nimport GGCore\n')
edit(manager, '        for notification in self.notifications {', '''        var ggEncrypted = 0
        var ggDecrypted = 0
        var ggParsed = 0
        for notification in self.notifications {''')
edit(manager, 'if var encryptedPayload = notification.dict["p"] as? String {', 'if var encryptedPayload = notification.dict["p"] as? String {\n                    ggEncrypted += 1')
edit(manager, 'if let decryptedData = decryptedNotificationPayload(key: key, data: data) {', 'if let decryptedData = decryptedNotificationPayload(key: key, data: data) {\n                                ggDecrypted += 1')
edit(manager, 'decryptedNotifications.append((account, isCurrent, decryptedDict))', 'ggParsed += 1\n                                    decryptedNotifications.append((account, isCurrent, decryptedDict))')
edit(manager, '        self.notifications.removeAll()', r"""        if !self.notifications.isEmpty {
            if ggEncrypted > 0 {
                GGPushAudit.record(.decoding, "Получено \(ggEncrypted) · расшифровано \(ggDecrypted) · JSON \(ggParsed)", failed: ggParsed != ggEncrypted)
            }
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
block(s, '        let updatedApsToken = self.apsNotificationToken', '    public func beginNewAuth(',
      '        ' + (here / 'RegistrationAccounts.swift').read_text(encoding="utf-8").lstrip())
edit(s, '    private var invalidatedApsToken: Data?', '    // GGPushDriver serializes registration per account and channel.')

r = 'submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift'
files[root/r] = (root/r).read_text(encoding='utf-8').rstrip() + '\n\n' + (here/'RegistrationRPC.swift').read_text(encoding='utf-8')

# Do not include raw systemCode (which contains device metadata) in MTProto logs.
edit('submodules/MtProtoKit/Sources/MTRequestMessageService.m',
     'MTLog(@"apiEnvironment: %@", [_apiEnvironment apiInitializationHash]);',
     'MTLog(@"apiEnvironment updated");')

m = 'Ghostgram/GGSettingsUI/Sources/Screens/GGMenuScreen.swift'
edit(m, '        case let .link(id):', '''        case let .link(id):
            if id == "personal.push" {
                menuContext.presentNative(UINavigationController(rootViewController: GGPushScreen(style: .insetGrouped)))
                return
            }''')
edit(m, '    var categoryEntries: [GGMenuEntry] = []', '''    result.entries.append(GGMenuEntry(id: .link("personal.push"), key: GGMenuSortKey(section: 2, rank: 1, order: 0, tie: ""), section: 2, payload: .navigation(title: "Диагностика уведомлений", subtitle: "APNs · Telegram · VoIP", label: nil, icon: .bundle("Chat/Context Menu/Info"), enabled: true, destructive: false), menuContext: menuContext))
    var categoryEntries: [GGMenuEntry] = []''')
for module, name in [('GGCore', 'GGPushAudit.swift'), ('GGCore', 'GGPushDriver.swift'), ('GGSettingsUI', 'GGPushScreen.swift')]:
    target = root / 'Ghostgram' / module / 'Sources' / name
    if target.exists() or not target.parent.is_dir():
        raise SystemExit("Unexpected overlay destination")
    files[target] = (here / name).read_text(encoding="utf-8")

if "--check" not in sys.argv:
    for path, data in files.items():
        path.write_bytes(data.encode("utf-8"))
print("Lite overlay validated:", len(files), "files")
