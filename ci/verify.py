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
def read(*cmd, cwd=None):
    return subprocess.check_output(cmd, cwd=cwd)

def verify_signature(target, binary):
    require(read('lipo','-archs',binary).strip() == b'arm64', 'ARM64')
    subprocess.run(['codesign','--verify','--strict','--deep',target], check=True)
    with tempfile.TemporaryDirectory() as certdir:
        read('codesign','-d','--extract-certificates',target.resolve(),cwd=certdir)
        require(hashlib.sha256((Path(certdir)/'codesign0').read_bytes()).hexdigest() == LEAF, 'signing certificate')
    details = subprocess.check_output(['codesign','-dv','--verbose=4',target],stderr=subprocess.STDOUT)
    require(('TeamIdentifier=' + TEAM).encode() in details.splitlines(), 'signature TeamIdentifier')
    print(target.name, 'arm64, signature verified, binary bytes', binary.stat().st_size)

if '--probe' in sys.argv:
    # Check actual macOS codesign and extraction on a throwaway copy of the bundled library.
    with tempfile.TemporaryDirectory() as td:
        archive = Path('Ghostgram/Features/Vless/Core/build/ios_arm64/GGXrayCore.framework.zip')
        subprocess.run(['ditto','-x','-k',archive,td],check=True)
        core = Path(td)/'GGXrayCore.framework'
        identity = (Path(os.environ['RUNNER_TEMP'])/'personal-sign/identity').read_text().strip()
        subprocess.run(['codesign','--force','--sign',identity,'--timestamp=none',core], check=True)
        verify_signature(core,core/'GGXrayCore')
    sys.exit(0)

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
    print('Signed entitlement names:', sorted(ent))
    require(ent.get('application-identifier') == APP and ent.get('com.apple.developer.team-identifier') == TEAM, 'signed identity')
    require(ent.get('keychain-access-groups') == [APP] and not ent.get('com.apple.security.application-groups'), 'Lite storage')
    require(ent.get('aps-environment') == info['GGEnvironment'] == 'production', 'APNs')
    require(all(ent.get(k) is True for k in CAPS) and not ent.get('get-task-allow'), 'signed capabilities')
    require(info['GGTeam'] == TEAM and info.get('NSFaceIDUsageDescription'), 'Team and biometric purpose')
    frameworks = sorted((app/'Frameworks').glob('*.framework'))
    require(any(f.name == 'GGXrayCore.framework' for f in frameworks), 'Xray')
    for target in [app] + frameworks:
        binary = target/plistlib.loads((target/'Info.plist').read_bytes())['CFBundleExecutable']
        verify_signature(target, binary)
    with zipfile.ZipFile(ipa) as z:
        require(z.testzip() is None and len(z.namelist()) == len(set(z.namelist())), 'IPA CRC and unique entries')
        print('Xray compressed bytes', sum(i.compress_size for i in z.infolist() if '/GGXrayCore.framework/' in i.filename))
    print('Verified', BUNDLE, TEAM, 'production, communication, time sensitive, private Keychain, no groups, no extensions')
dest = out / f'Ghostgram-Lite-{number}.ipa'
ipa.rename(dest)
sha = hashlib.sha256(dest.read_bytes()).hexdigest()
(out/'SHA256SUMS.txt').write_text(f'{sha}  {dest.name}\n')
print(dest.name, dest.stat().st_size, sha)
