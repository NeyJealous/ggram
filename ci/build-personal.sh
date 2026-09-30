#!/bin/bash
set -euo pipefail
umask 077

: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_RUN_NUMBER:?GITHUB_RUN_NUMBER is required}"
: "${P12_BASE64:?Missing P12_BASE64 secret}"
: "${MAIN_PROFILE_BASE64:?Missing MAIN_PROFILE_BASE64 secret}"
: "${P12_PASSWORD:?Missing P12_PASSWORD secret}"

SOURCE_DIR="/Users/Shared/telegram-ios"
SIGN_DIR="$RUNNER_TEMP/personal-sign"
OUT_DIR="$RUNNER_TEMP/personal-output"
KEYCHAIN="$RUNNER_TEMP/personal-ghostgram.keychain-db"
CONFIG_PATH="$SOURCE_DIR/build-system/personal-configuration.json"

echo "::group::Environment"
sudo xcode-select -s /Applications/Xcode_26.2.app/Contents/Developer
xcodebuild -version
echo "Ensuring Xcode Metal Toolchain is installed and discoverable..."
sudo xcodebuild -runFirstLaunch >/dev/null 2>&1 || true
sudo xcodebuild -downloadComponent metalToolchain
sudo xcrun --kill-cache >/dev/null 2>&1 || true

metal_ready=0
for attempt in {1..12}; do
  if xcrun --sdk iphoneos metal -v >/dev/null 2>&1; then
    metal_ready=1
    break
  fi
  echo "Waiting for Metal Toolchain registration (attempt $attempt/12)..."
  sleep 5
  sudo xcrun --kill-cache >/dev/null 2>&1 || true
done

if [[ "$metal_ready" != "1" ]]; then
  echo "Metal is still unavailable; forcing export/import registration..."
  METAL_EXPORT="$RUNNER_TEMP/metal-export"
  mkdir -p "$METAL_EXPORT"
  xcodebuild -downloadComponent metalToolchain -exportPath "$METAL_EXPORT"
  COMPONENT_PATH="$(find "$METAL_EXPORT" -maxdepth 2 \( -name '*.dmg' -o -name '*.exportedBundle' \) -print -quit)"
  if [[ -z "$COMPONENT_PATH" ]]; then
    echo "::error::Metal Toolchain export completed but no importable component was found"
    exit 1
  fi
  sudo xcodebuild -importComponent metalToolchain "$COMPONENT_PATH"
  sudo xcrun --kill-cache >/dev/null 2>&1 || true
fi

xcrun --sdk iphoneos metal -v
sw_vers
df -h /
echo "::endgroup::"

echo "::group::Clone pinned Ghostgram"
sudo rm -rf "$SOURCE_DIR"
sudo mkdir -p /Users/Shared
sudo chown "$(id -u):$(id -g)" /Users/Shared
git clone --filter=blob:none --no-checkout https://github.com/ichmagmaus111/ghostgram.git "$SOURCE_DIR"
cd "$SOURCE_DIR"
git checkout --detach 13a43b9068cbbaf432d4f59b8412d1d81224939b
git config -f .gitmodules submodule.submodules/rlottie/rlottie.url https://github.com/TelegramMessenger/rlottie.git
git config -f .gitmodules submodule.submodules/TgVoipWebrtc/tgcalls.url https://github.com/TelegramMessenger/tgcalls.git
git submodule sync --recursive
git submodule update --init --recursive --jobs 4
echo "Pinned source: $(git rev-parse HEAD)"
echo "::endgroup::"

echo "::group::Decode and validate signing data"
mkdir -p "$SIGN_DIR/profiles" "$SIGN_DIR/certs" "$OUT_DIR"
export SOURCE_DIR SIGN_DIR OUT_DIR
python3 - <<'PY'
import base64, datetime, hashlib, json, os, pathlib, plistlib, subprocess, sys
sign = pathlib.Path(os.environ["SIGN_DIR"])
source = pathlib.Path(os.environ["SOURCE_DIR"])

def decode_env(name, dest):
    value = os.environ.get(name, "").strip()
    if not value:
        raise SystemExit(f"Missing {name}")
    try:
        data = base64.b64decode("".join(value.split()), validate=True)
    except Exception as exc:
        raise SystemExit(f"{name} is not valid Base64: {exc}")
    dest.write_bytes(data)
    dest.chmod(0o600)

decode_env("P12_BASE64", sign / "certs" / "personal.p12")
profile_path = sign / "profiles" / "Telegram.mobileprovision"
decode_env("MAIN_PROFILE_BASE64", profile_path)

profile = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", str(profile_path)]))
ent = profile["Entitlements"]
team = ent.get("com.apple.developer.team-identifier")
app_id = ent.get("application-identifier")
if not team or not app_id or not app_id.startswith(team + "."):
    raise SystemExit("Provisioning profile has an invalid Team/App identifier")
bundle = app_id[len(team) + 1:]
if "*" in bundle:
    raise SystemExit("An explicit Bundle ID is required")
expiry = profile.get("ExpirationDate")
now = datetime.datetime.now(datetime.timezone.utc)
if not expiry or expiry.replace(tzinfo=datetime.timezone.utc) <= now:
    raise SystemExit("Provisioning profile is expired")
if not profile.get("ProvisionedDevices"):
    raise SystemExit("Provisioning profile has no registered devices")
certs = profile.get("DeveloperCertificates") or []
if not certs:
    raise SystemExit("Provisioning profile contains no authorized certificates")
(sign / "authorized-sha1.txt").write_text("\n".join(hashlib.sha1(c).hexdigest().upper() for c in certs))
(sign / "bundle-id.txt").write_text(bundle)

cfg = {
    "bundle_id": bundle,
    "api_id": "8",
    "api_hash": "7245de8e747a0d6fbe11f7cc14fcc0bb",
    "team_id": team,
    "app_center_id": "0",
    "is_internal_build": "false",
    "is_appstore_build": "false",
    "appstore_id": "0",
    "app_specific_url_scheme": "tgghost",
    "premium_iap_product_id": "",
    "enable_siri": False,
    "enable_icloud": False
}
path = source / "build-system" / "personal-configuration.json"
path.write_text(json.dumps(cfg, indent=2))
path.chmod(0o600)
print(f"Profile OK: bundle={bundle}, expiry={expiry.date().isoformat()}, devices={len(profile['ProvisionedDevices'])}")
print("Telegram API: official public sample credentials (test build)")
PY
echo "::endgroup::"

echo "::group::Patch Lite build for one provisioning profile"
python3 - <<'PY'
import os, pathlib, re, sys
root = pathlib.Path(os.environ["SOURCE_DIR"])

def replace_once(path, before, after):
    f = root / path
    text = f.read_text()
    count = text.count(before)
    if count != 1:
        raise SystemExit(f"Patch anchor mismatch in {path}: expected 1, got {count}")
    f.write_text(text.replace(before, after, 1))
    print("Patched", path)

build = "Telegram/BUILD"
replace_once(build,
    'value = "false" if telegram_is_appstore_build == "true" else "true"',
    'value = "false"')
replace_once(build,
    '<key>CFBundleDisplayName</key>\n    <string>Telegram</string>\n    <key>CFBundleIdentifier</key>',
    '<key>CFBundleDisplayName</key>\n    <string>Ghostgram Personal</string>\n    <key>CFBundleIdentifier</key>')
replace_once(build,
    'name = "disableExtensions",\n    build_setting_default = False,',
    'name = "disableExtensions",\n    build_setting_default = True,')

f = root / build
text = f.read_text()
pattern = r'app_groups_fragment = """[\s\S]*?"""\.format\(\n    telegram_team_id=telegram_team_id,\n    telegram_bundle_id=telegram_bundle_id\n\)'
replacement = '''app_groups_fragment = """
    <key>application-identifier</key>
    <string>{telegram_team_id}.{telegram_bundle_id}</string>
""".format(
    telegram_team_id=telegram_team_id,
    telegram_bundle_id=telegram_bundle_id
)'''
text, n = re.subn(pattern, replacement, text)
if n != 1:
    raise SystemExit(f"App Group entitlement patch mismatch: {n}")
f.write_text(text)

delegate = "submodules/TelegramUI/Sources/AppDelegate.swift"
replace_once(delegate,
'''        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let appGroupName = "group.\(baseAppBundleId)"

        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sharedContainerIdentifier = appGroupName''',
'''        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sharedContainerIdentifier = nil // Ghostgram Personal Lite''')
replace_once(delegate,
'''        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let appGroupName = "group.\(baseAppBundleId)"
        let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)''',
'''        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let maybeAppGroupUrl = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first // Ghostgram Personal Lite''')

logger = root / "Swiftgram/SGLogging/Sources/SGLogger.swift"
text = logger.read_text()
pattern = r'            guard let baseAppBundleId = Bundle\.main\.bundleIdentifier else \{[\s\S]*?            let maybeAppGroupUrl = FileManager\.default\.containerURL\(forSecurityApplicationGroupIdentifier: appGroupName\)'
text, n = re.subn(pattern,
    '            let maybeAppGroupUrl = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first // Ghostgram Personal Lite',
    text)
if n != 1:
    raise SystemExit(f"Swiftgram logger patch mismatch: {n}")
logger.write_text(text)

replace_once("Swiftgram/SGAppGroupIdentifier/Sources/SGAppGroupIdentifier.swift",
    'let result: String = "group.\\(sgBaseBundleIdentifier())"',
    'let result: String = sgBaseBundleIdentifier() // Ghostgram Personal Lite')
print("Lite source patches complete")
PY
echo "::endgroup::"

echo "::group::Import signing identity"
# Validate the original PKCS#12 with OpenSSL first. Some third-party .p12 files
# use modern PBES2/AES protection that Apple's Security.framework misleadingly
# reports as a wrong password. Re-wrap the same identity into a temporary
# legacy-compatible PKCS#12 only inside the ephemeral GitHub runner.
openssl pkcs12 -in "$SIGN_DIR/certs/personal.p12" -passin env:P12_PASSWORD -noout >/dev/null
LEGACY_KEY="$SIGN_DIR/certs/personal-key.pem"
LEGACY_CERT="$SIGN_DIR/certs/personal-cert.pem"
LEGACY_P12="$SIGN_DIR/certs/personal-apple-compatible.p12"
LEGACY_PASS="$(openssl rand -hex 24)"
openssl pkcs12 -in "$SIGN_DIR/certs/personal.p12" -passin env:P12_PASSWORD -nocerts -nodes -out "$LEGACY_KEY" >/dev/null 2>&1
openssl pkcs12 -in "$SIGN_DIR/certs/personal.p12" -passin env:P12_PASSWORD -clcerts -nokeys -out "$LEGACY_CERT" >/dev/null 2>&1
openssl pkcs12 -export -legacy -inkey "$LEGACY_KEY" -in "$LEGACY_CERT" -out "$LEGACY_P12" -passout pass:"$LEGACY_PASS" >/dev/null 2>&1
chmod 600 "$LEGACY_KEY" "$LEGACY_CERT" "$LEGACY_P12"

KEYCHAIN_PASS="$(openssl rand -hex 24)"
security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
security import "$LEGACY_P12" -k "$KEYCHAIN" -P "$LEGACY_PASS" -T /usr/bin/codesign -T /usr/bin/security
rm -f "$LEGACY_KEY" "$LEGACY_CERT" "$LEGACY_P12"
if [[ -f "$SOURCE_DIR/build-system/AppleWWDRCAG3.cer" ]]; then
  security import "$SOURCE_DIR/build-system/AppleWWDRCAG3.cer" -k "$KEYCHAIN" -T /usr/bin/codesign >/dev/null 2>&1 || true
fi
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN"
security default-keychain -s "$KEYCHAIN"
security find-identity -v -p codesigning "$KEYCHAIN" > "$SIGN_DIR/identities.txt"
python3 - <<'PY'
import os, pathlib, re
sign = pathlib.Path(os.environ["SIGN_DIR"])
authorized = set((sign / "authorized-sha1.txt").read_text().splitlines())
actual = set(re.findall(r"\b[A-F0-9]{40}\b", (sign / "identities.txt").read_text()))
if not authorized.intersection(actual):
    raise SystemExit("P12 certificate is not authorized by the provisioning profile")
print("P12/profile cryptographic match: OK")
PY
echo "::endgroup::"

echo "::group::Build Ghostgram IPA"
cd "$SOURCE_DIR"
python3 -u build-system/Make/Make.py \
  --cacheDir="$RUNNER_TEMP/ghostgram-bazel-cache" \
  build \
  --configurationPath="$CONFIG_PATH" \
  --codesigningInformationPath="$SIGN_DIR" \
  --buildNumber="$GITHUB_RUN_NUMBER" \
  --configuration=release_arm64 \
  --outputBuildArtifactsPath="$OUT_DIR"
echo "::endgroup::"

echo "::group::Verify IPA"
python3 - <<'PY'
import os, pathlib, plistlib, subprocess, tempfile, zipfile
out = pathlib.Path(os.environ["OUT_DIR"])
sign = pathlib.Path(os.environ["SIGN_DIR"])
bundle = (sign / "bundle-id.txt").read_text()
ipa = out / "Telegram.ipa"
if not ipa.exists():
    raise SystemExit("Telegram.ipa was not produced")
with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
    plist_names = [n for n in names if n.startswith("Payload/") and n.endswith(".app/Info.plist") and n.count("/") == 2]
    if len(plist_names) != 1:
        raise SystemExit(f"Expected one main app, found {len(plist_names)}")
    plist_name = plist_names[0]
    base = plist_name[:-len("Info.plist")]
    info = plistlib.loads(z.read(plist_name))
    if info.get("CFBundleIdentifier") != bundle:
        raise SystemExit("Built IPA Bundle ID does not match provisioning profile")
    if base + "embedded.mobileprovision" not in names:
        raise SystemExit("Built IPA does not contain embedded.mobileprovision")
    if any(n.startswith(base + "PlugIns/") and n.endswith(".appex/Info.plist") for n in names):
        raise SystemExit("Lite IPA unexpectedly contains app extensions")
    with tempfile.TemporaryDirectory() as td:
        z.extractall(td)
        app = pathlib.Path(td) / base
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)], check=True)
dest = out / f"Ghostgram-Lite-{os.environ['GITHUB_RUN_NUMBER']}.ipa"
ipa.rename(dest)
sha = subprocess.check_output(["shasum", "-a", "256", str(dest)], text=True).split()[0]
(out / "SHA256SUMS.txt").write_text(f"{sha}  {dest.name}\n")
print("Verified:", dest.name)
PY
echo "::endgroup::"

security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
echo "Ghostgram Personal Lite build completed successfully."
