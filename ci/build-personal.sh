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

cleanup() {
  security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "::group::Environment"
for tool in git python3 openssl security xcodebuild xcrun codesign shasum zip gh; do
  command -v "$tool" >/dev/null 2>&1 || { echo "::error::Required tool is missing: $tool"; exit 1; }
done
[[ -d /Applications/Xcode_26.6.app/Contents/Developer ]] || { echo "::error::Xcode 26.6 is not installed on this runner"; exit 1; }
[[ -d /Applications/Xcode_26.2.app/Contents/Developer ]] || { echo "::error::Pinned Xcode 26.2 is not installed on this runner"; exit 1; }

# GitHub's macOS 26 image can fail to mount the Xcode 26.2 Metal Toolchain when
# 26.2 is selected first. Prime the downloadable Metal toolchain through 26.6,
# then switch back to Ghostgram's exact pinned Xcode 26.2.
echo "Priming Metal Toolchain through Xcode 26.6..."
sudo xcode-select -s /Applications/Xcode_26.6.app/Contents/Developer
xcodebuild -version
xcrun --sdk iphoneos --find metal
xcrun --sdk iphoneos metal -v

echo "Switching to Ghostgram pinned Xcode 26.2..."
sudo xcode-select -s /Applications/Xcode_26.2.app/Contents/Developer
xcrun --kill-cache >/dev/null 2>&1 || true
xcodebuild -version
if ! xcrun --sdk iphoneos --find metal >/dev/null 2>&1; then
  echo "::error::Metal compiler is unavailable under pinned Xcode 26.2 after priming"
  exit 1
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
git checkout --detach 2a6b08272b7da893f88986846022bafd0727df89
git config -f .gitmodules submodule.submodules/rlottie/rlottie.url https://github.com/TelegramMessenger/rlottie.git
git config -f .gitmodules submodule.submodules/TgVoipWebrtc/tgcalls.url https://github.com/TelegramMessenger/tgcalls.git
git submodule sync --recursive
git submodule update --init --recursive --jobs 4
echo "Pinned source: $(git rev-parse HEAD)"
echo "::endgroup::"

echo "::group::Decode and validate signing data"
mkdir -p "$SIGN_DIR/profiles" "$SIGN_DIR/certs" "$OUT_DIR"
: > "$OUT_DIR/build.log"
: > "$OUT_DIR/build-error-summary.txt"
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
app_groups = ent.get("com.apple.security.application-groups", [])
keychain_groups = ent.get("keychain-access-groups", [])

print("=== Signing capabilities ===")
print("APNs:", ent.get("aps-environment", "missing"))
print("App Groups:", app_groups)
print("Keychain Groups:", keychain_groups)
print("Communication Notifications:",
      ent.get("com.apple.developer.usernotifications.communication", False))
print("Time Sensitive Notifications:",
      ent.get("com.apple.developer.usernotifications.time-sensitive", False))
print("============================")
team = ent.get("com.apple.developer.team-identifier")
app_id = ent.get("application-identifier")
if not team or not app_id or not app_id.startswith(team + "."):
    raise SystemExit("Provisioning profile has an invalid Team/App identifier")
bundle = app_id[len(team) + 1:]
from fnmatch import fnmatchcase

if not any(fnmatchcase(app_id, group) for group in keychain_groups):
    raise SystemExit("Profile does not authorize app-specific Keychain group")

print("Keychain entitlement authorized:", app_id)
if "*" in bundle:
    raise SystemExit("An explicit Bundle ID is required")
expiry = profile.get("ExpirationDate")
now = datetime.datetime.now(datetime.timezone.utc)
if not expiry or expiry.replace(tzinfo=datetime.timezone.utc) <= now:
    raise SystemExit("Provisioning profile is expired")
if not profile.get("ProvisionedDevices"):
    raise SystemExit("Provisioning profile has no registered devices")
if ent.get("get-task-allow") is not False:
    raise SystemExit("Provisioning profile is not a distribution/Ad Hoc profile (get-task-allow must be false)")
if ent.get("aps-environment") != "production":
    raise SystemExit("Provisioning profile must provide production APS entitlement for this build")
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
    <key>keychain-access-groups</key>
    <array>
        <string>{telegram_team_id}.{telegram_bundle_id}</string>
    </array>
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
# APNs diagnostics without exposing the device token
replace_once(delegate,
    r'didRegisterForRemoteNotificationsWithDeviceToken (deviceToken: \(hexString(deviceToken)))',
    r'didRegisterForRemoteNotificationsWithDeviceToken (token received, bytes: \(deviceToken.count))')
# Telegram push registration diagnostics
push_registration = "submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift"

replace_once(push_registration,
'''        |> map { _ -> Bool in
            return true
        }''',
'''        |> map { result -> Bool in
            NSLog("[GhostgramPush] registerDevice response: %@", String(describing: result))
            return true
        }''')

replace_once(push_registration,
'''            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {''',
'''            NSLog("[GhostgramPush] registerDevice error: %@", error.errorDescription)
            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {''')
# Log the APNs registration environment
replace_once(push_registration,
    '        var flags: Int32 = 0',
    '''        NSLog("[GhostgramPush] sandbox=%@, tokenType=%d", String(sandbox), mappedType)
        var flags: Int32 = 0''')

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

# Xcode 26.6/Clang 21 tightened C++ thread-safety diagnostics in Texture/AsyncDisplayKit.
# The upstream code is unchanged and this diagnostic is non-functional for our build,
# so keep it as a warning instead of letting the target-wide -Werror abort compilation.
replace_once("submodules/AsyncDisplayKit/BUILD",
    '        "-std=c++17",\n    ],',
    '        "-std=c++17",\n        "-Wno-error=thread-safety-analysis",\n        "-Wno-error=reorder-init-list",\n    ],')

# Clang 21 also rejects [[clang::lifetimebound]] on parameters of void-returning
# setters in the pinned WebRTC snapshot. Removing it from this setter preserves
# runtime behavior; it is only a static lifetime-analysis annotation.
replace_once("third-party/webrtc/webrtc/api/candidate.h",
    'void set_type(absl::string_view type ABSL_ATTRIBUTE_LIFETIME_BOUND) {',
    'void set_type(absl::string_view type) {')

# Clang 21 promotes enum-vs-floating-point comparisons in the old
# FLAnimatedImage code to an error because LegacyComponents uses -Werror.
replace_once("submodules/LegacyComponents/BUILD",
    '    copts = [\n        "-Werror",\n    ],',
    '    copts = [\n        "-Werror",\n        "-Wno-error=enum-float-conversion",\n        "-Wno-error=enum-enum-conversion",\n    ],')

# Comprehensive compiler-compatibility sweep.
# We ultimately build with the exact pinned Xcode 26.2, but hosted runner images
# can still differ in SDK/toolchain packaging. Disable only warning promotion in
# source Starlark files; real compiler errors remain fatal.
starlark_files = {
    p for p in (set(root.rglob("BUILD")) | set(root.rglob("BUILD.bazel")) | set(root.rglob("*.bzl")))
    if p.is_file()
}
werror_count = 0
swift_werror_count = 0
for candidate in sorted(starlark_files):
    try:
        lines = candidate.read_text().splitlines(keepends=True)
    except UnicodeDecodeError:
        continue
    changed = False
    out_lines = []
    for line in lines:
        stripped = line.strip()
        indent = line[:len(line) - len(line.lstrip())]
        newline = "\n" if line.endswith("\n") else ""
        if stripped in {'"-Werror",', "'-Werror',"}:
            quote = stripped[0]
            out_lines.append(f"{indent}{quote}-Wno-error{quote}," + newline)
            werror_count += 1
            changed = True
        elif stripped in {'"-warnings-as-errors",', "'-warnings-as-errors',"}:
            out_lines.append(f"{indent}# {stripped}  # Ghostgram Personal: Xcode 26.6 compatibility" + newline)
            swift_werror_count += 1
            changed = True
        else:
            out_lines.append(line)
    if changed:
        candidate.write_text("".join(out_lines))

remaining = []
for candidate in sorted(starlark_files):
    try:
        for lineno, line in enumerate(candidate.read_text().splitlines(), 1):
            stripped = line.strip()
            if stripped in {'"-Werror",', "'-Werror',", '"-warnings-as-errors",', "'-warnings-as-errors',"}:
                remaining.append(f"{candidate.relative_to(root)}:{lineno}:{stripped}")
    except UnicodeDecodeError:
        pass
if remaining:
    raise SystemExit("Active warning-as-error flags remain:\n" + "\n".join(remaining[:100]))

# Hard-error compatibility checks that warning normalization cannot fix.
candidate_text = (root / "third-party/webrtc/webrtc/api/candidate.h").read_text()
if 'void set_type(absl::string_view type ABSL_ATTRIBUTE_LIFETIME_BOUND)' in candidate_text:
    raise SystemExit("WebRTC lifetimebound compatibility patch was not applied")

telegram_build = (root / "Telegram/BUILD").read_text()
if 'name = "disableExtensions",\n    build_setting_default = True,' not in telegram_build:
    raise SystemExit("Extensions are not disabled")
try:
    app_group_body = telegram_build.split('app_groups_fragment = """', 1)[1].split('"""', 1)[0]
except IndexError:
    raise SystemExit("Could not inspect main app App Group entitlement fragment")
if '<key>com.apple.security.application-groups</key>' in app_group_body:
    raise SystemExit("Main app entitlement still requests an unsupported App Group")

print(f"Compatibility sweep: neutralized {werror_count} C/ObjC/C++ and {swift_werror_count} Swift warning-as-error flags")
print("Static build preflight: OK")
print("Lite source patches complete")
PY
echo "::endgroup::"

echo "::group::Import signing identity"
# Validate the original PKCS#12 with OpenSSL first. Some third-party .p12 files
# use modern PBES2/AES protection that Apple's Security.framework misleadingly
# reports as a wrong password. Re-wrap the same identity into a temporary
# legacy-compatible PKCS#12 only inside the ephemeral GitHub runner.
openssl pkcs12 -in "$SIGN_DIR/certs/personal.p12" -passin env:P12_PASSWORD -noout >/dev/null
CERT_CHECK="$SIGN_DIR/certs/personal-cert-check.pem"
openssl pkcs12 -in "$SIGN_DIR/certs/personal.p12" -passin env:P12_PASSWORD -clcerts -nokeys -out "$CERT_CHECK" >/dev/null 2>&1
openssl x509 -in "$CERT_CHECK" -checkend 0 -noout >/dev/null || { echo "::error::Signing certificate is expired"; exit 1; }
rm -f "$CERT_CHECK"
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
set +e
python3 -u build-system/Make/Make.py \
  --cacheDir="$RUNNER_TEMP/ghostgram-bazel-cache" \
  build \
  --continueOnError \
  --configurationPath="$CONFIG_PATH" \
  --codesigningInformationPath="$SIGN_DIR" \
  --buildNumber="$GITHUB_RUN_NUMBER" \
  --configuration=release_arm64 \
  --outputBuildArtifactsPath="$OUT_DIR" 2>&1 | tee "$OUT_DIR/build.log"
BUILD_STATUS=${PIPESTATUS[0]}
set -e

if [[ "$BUILD_STATUS" -ne 0 ]]; then
  python3 - <<'PY'
import os, pathlib, re
log = pathlib.Path(os.environ["OUT_DIR"]) / "build.log"
summary = pathlib.Path(os.environ["OUT_DIR"]) / "build-error-summary.txt"
lines = log.read_text(errors="replace").splitlines()
interesting = []
seen = set()
patterns = (
    " error:",
    "fatal error:",
    "ERROR:",
    "Traceback (most recent call last):",
    "Provisioning profile",
    "codesign",
)
for line in lines:
    if any(p in line for p in patterns):
        clean = re.sub(r"^.*?Z ", "", line)
        if clean not in seen:
            seen.add(clean)
            interesting.append(clean)
summary.write_text("\n".join(interesting[-500:]) + "\n")
print(f"Build failed; diagnostic summary saved with {len(interesting)} unique error lines")
PY
  exit "$BUILD_STATUS"
fi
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
        signed_ent = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", ":-", str(app)],
            stderr=subprocess.DEVNULL
        ))

        print("=== Signed application capabilities ===")
        print("APNs:", signed_ent.get("aps-environment", "missing"))
        print("Application ID:", signed_ent.get("application-identifier"))
        print("App Groups:", signed_ent.get(
            "com.apple.security.application-groups", []))
        print("Keychain Groups:", signed_ent.get(
            "keychain-access-groups", []))
        print("Background modes:", info.get("UIBackgroundModes", []))

        if signed_ent.get("aps-environment") != "production":
            print("WARNING: Production APNs entitlement missing")

        print("=======================================")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)], check=True)
dest = out / f"Ghostgram-Lite-{os.environ['GITHUB_RUN_NUMBER']}.ipa"
ipa.rename(dest)
sha = subprocess.check_output(["shasum", "-a", "256", str(dest)], text=True).split()[0]
(out / "SHA256SUMS.txt").write_text(f"{sha}  {dest.name}\n")
print("Verified:", dest.name)
PY
echo "::endgroup::"

echo "Ghostgram Personal Lite build completed successfully."
