import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from profile import require, TEAM, APP, BUNDLE, CAPS, LEAF, PROFILE

out = Path(sys.argv[1])
pin = sys.argv[2]
ipa = Path('build-output/ipa/Ghostgram.ipa')
number = os.environ['GITHUB_RUN_NUMBER']
def read(*cmd):
    return subprocess.check_output(cmd, stderr=subprocess.DEVNULL)

with tempfile.TemporaryDirectory() as td:
    subprocess.run(['ditto','-x','-k',ipa,td], check=True)
    app, = (Path(td)/'Payload').glob('*.app')
    info = plistlib.loads((app/'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == BUNDLE and info['GGUpstream'] == pin, 'bundle and pin')
    require(info['CFBundleVersion'] == number and info['CFBundleShortVersionString'] == '13.5', 'version')
    require(info['DTPlatformName'] == 'iphoneos', 'physical device')
    require(not list(app.rglob('*.appex')) and not list(app.rglob('*.app')), 'unexpected extensions')
    require(hashlib.sha256((app/'embedded.mobileprovision').read_bytes()).hexdigest() == PROFILE, 'embedded profile')
    require({'remote-notification', 'voip'} <= set(info['UIBackgroundModes']), 'background modes')
    ent = plistlib.loads(read('codesign','-d','--entitlements',':-',app))
    require(ent['application-identifier'] == APP and ent['com.apple.developer.team-identifier'] == TEAM, 'signed identity')
    require(ent['keychain-access-groups'] == [APP] and not ent.get('com.apple.security.application-groups'), 'Lite storage')
    require(ent['aps-environment'] == info['GGEnvironment'] == 'production', 'APNs')
    require(all(ent.get(k) is True for k in CAPS) and not ent.get('get-task-allow'), 'signed capabilities')
    core = app/'Frameworks/GGXrayCore.framework'
    for target, binary in [(core,core/'GGXrayCore'), (app,app/info['CFBundleExecutable'])]:
        require(read('lipo','-archs',binary).strip() == b'arm64', 'ARM64')
        prefix = str(Path(td)/target.name)
        read('codesign','-d','--extract-certificates',prefix,target)
        require(hashlib.sha256(Path(prefix+'0').read_bytes()).hexdigest() == LEAF, 'signing certificate')
        subprocess.run(['codesign','--verify','--strict','--deep',target], check=True)
        print(target.name, 'arm64, signature verified, binary bytes', binary.stat().st_size)
    with zipfile.ZipFile(ipa) as z:
        print('Xray compressed bytes', sum(i.compress_size for i in z.infolist() if '/GGXrayCore.framework/' in i.filename))
    print('Verified', BUNDLE, TEAM, 'production, communication, time sensitive, private Keychain, no groups, no extensions')
dest = out / f'Ghostgram-Lite-{number}.ipa'
ipa.rename(dest)
sha = hashlib.sha256(dest.read_bytes()).hexdigest()
(out/'SHA256SUMS.txt').write_text(f'{sha}  {dest.name}\n')
print(dest.name, dest.stat().st_size, sha)
