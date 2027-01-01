"""Run on the actual generated sources before Bazel. Uses only synthetic config data."""
import ast
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile
from unittest.mock import patch

ci = Path(__file__).resolve().parent
root = Path(sys.argv[1]).resolve()

def check(value, label):
    if not value:
        raise SystemExit('Preflight: ' + label)

def read(name):
    return (root/name).read_text(encoding='utf-8')

for p in ci.glob('*.py'):
    ast.parse(p.read_text(encoding='utf-8'))
ui = 'submodules/TelegramUI/Sources/'
a = read(ui+'AppDelegate.swift')
s = read(ui+'SharedAccountContext.swift')
r = read('submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift')
screen = read('Ghostgram/GGSettingsUI/Sources/GGPushScreen.swift')
driver = read('Ghostgram/GGCore/Sources/GGPushDriver.swift')
check(a.count('UIApplication.shared.registerForRemoteNotifications()') == 1, 'one iOS register path')
check(a.count('UIApplication.shared.unregisterForRemoteNotifications()') == 1, 'one iOS reset path')
check('self.invalidatedApsToken' not in s and 'requestNotificationTokenInvalidation()' not in s+a, 'legacy reset')
check('updateNotificationTokensRegistration()' not in a, 'no replay on button')
check('GGPushDriver.shared.apiId = buildConfig.apiId' in a, 'active API ID')
check('GGPushDriver.shared.received(deviceToken, voip: false)' in a and 'GGPushDriver.shared.received(credentials.token, voip: true)' in a, 'missing callback')
check('GGPushDriver.shared.update(targets)' in s and 'ggPersonalNotificationRPC' in s, 'account routing')
check('register && encrypted' in r and 'return execute(Data())' in r and 'return (false, 0, "")' in r, 'RPC path')
check('GGPushAudit.export()' in screen and 'groups[$0]' not in screen, 'export must not include local status')
check('SHA256.hash(data: token).prefix(8)' in driver and 'deviceOwnerAuthentication' in screen and 'localOnly: true' in screen, 'local token access')
check('ggParsed += 1' in read(ui+'SharedNotificationManager.swift'), 'decryption metrics')
check('GGTeam' in read('Telegram/BUILD') and 'NSFaceIDUsageDescription' in read('Telegram/BUILD'), 'identity and Face ID')
for text in [driver,screen,a,s]:
    for line in text.splitlines():
        if 'GGPushAudit.record(' in line:
            check(not any(bad in line for bad in ['localToken(', 'localFingerprint', 'apiHash', 'errorDescription', 'userInfo)', 'hexString(', 'deviceToken)', 'credentials.token)']), 'sensitive log')

configure = runpy.run_path(str(ci/'profile.py'))['configure']
cwd = os.getcwd()
test = dict(GG_API_MODE='test', GG_TEST_API_HASH='a' * 32)
own = dict(GG_API_MODE='personal', TG_API_ID='123456', TG_API_HASH='b' * 32)
with tempfile.TemporaryDirectory() as td:
    try:
        os.chdir(td)
        Path('build-system').mkdir()
        Path('build-system/ghostgram-configuration.example.json').write_text('{}')
        dest = Path('build-system/ghostgram-configuration.json')
        for env, expected in [(test,'8'),(own,'123456'),({},None),({'GG_API_MODE':'personal'},None),
                              ({**own,'TG_API_HASH':''},None),({**own,'TG_API_ID':'8'},None),
                              ({**test,'GG_TEST_API_HASH':'bad'},None),({**own,'TG_API_ID':'0'},None)]:
            with patch.dict(os.environ,env,clear=True):
                try:
                    configure()
                except SystemExit:
                    check(expected is None, 'valid API profile rejected')
                    continue
                check(expected and json.loads(dest.read_text())['api_id'] == expected,'unexpected API selection')
    finally:
        os.chdir(cwd)
print('Push integration guards and API configuration tests passed')
