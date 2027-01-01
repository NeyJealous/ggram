import base64
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

TEAM = '6W5YZYQ73R'
BUNDLE = 'app.desert4117.clementine4062'
APP = TEAM + '.' + BUNDLE
PROFILE = 'fc7d5d74d95b826d1d10b1b404518f06c8358fb95b1eca009169aa237cc38276'
LEAF = '56f66af7bffb8a45db92330b16bc00bb7090e2d97fa8273fc647fd45f53af311'
CAPS = ['com.apple.developer.usernotifications.' + name for name in ('communication', 'time-sensitive')]

def require(ok, label):
    if not ok:
        raise SystemExit('Validation failed: ' + label)

def validate(raw, profile):
    require(hashlib.sha256(raw).hexdigest() == PROFILE, 'profile differs from attachment')
    ent = profile['Entitlements']
    require(profile['ExpirationDate'].replace(tzinfo=datetime.timezone.utc) > datetime.datetime.now(datetime.timezone.utc), 'expired profile')
    require(profile.get('ProvisionedDevices') and ent['get-task-allow'] is False, 'Ad Hoc')
    require(ent['application-identifier'] == APP and ent['com.apple.developer.team-identifier'] == TEAM, 'identity')
    require(TEAM + '.*' in ent['keychain-access-groups'], 'Keychain')
    require(ent['aps-environment'] == 'production' and all(ent.get(k) is True for k in CAPS), 'notifications')
    authorized = [c for c in profile['DeveloperCertificates'] if hashlib.sha256(c).hexdigest() == LEAF]
    require(len(authorized) == 1, 'leaf certificate')
    return hashlib.sha1(authorized[0]).hexdigest().upper()

def configure():
    mode = os.environ.get('GG_API_MODE')
    require(mode in ('test', 'personal'), 'choose a Telegram API profile')
    if mode == 'test':
        api, key = '8', os.environ.get('GG_TEST_API_HASH', '').strip()
    else:
        api = os.environ.get('TG_API_ID', '').strip()
        key = os.environ.get('TG_API_HASH', '').strip()
        require(api != '8' and api and key, 'supply both personal Telegram secrets')
    require(re.fullmatch('[1-9][0-9]{0,9}', api) and int(api) < 2**31 and re.fullmatch('[a-fA-F0-9]{32}', key), 'Telegram API format')
    cfg = json.loads(Path('build-system/ghostgram-configuration.example.json').read_text())
    cfg.update(bundle_id=BUNDLE, team_id=TEAM, api_id=api, api_hash=key, app_specific_url_scheme='tgghost')
    Path('build-system/ghostgram-configuration.json').write_text(json.dumps(cfg))

if __name__ == '__main__':
    dest = Path('build-system/ghostgram-codesigning/profiles/Telegram.mobileprovision')
    sign = Path(sys.argv[1])
    raw = base64.b64decode(''.join(os.environ['MAIN_PROFILE_BASE64'].split()), validate=True)
    dest.write_bytes(raw)
    profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', str(dest)]))
    (sign/'identity').write_text(validate(raw, profile))
    (sign/'input.p12').write_bytes(base64.b64decode(''.join(os.environ['P12_BASE64'].split()), validate=True))
    configure()
    print('Ad Hoc profile and leaf pinned. APNs production. Communication and Time Sensitive allowed.')
