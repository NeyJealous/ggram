#!/bin/bash
set -euo pipefail
umask 077
: "${RUNNER_TEMP:?}" "${GITHUB_WORKSPACE:?}" "${GITHUB_RUN_NUMBER:?}"
ci="$GITHUB_WORKSPACE/ci"
src=/Users/Shared/telegram-ios
out="$RUNNER_TEMP/personal-output"
sign="$RUNNER_TEMP/personal-sign"
chain="$RUNNER_TEMP/ghostgram.keychain-db"
pin=3d21282cdfde03d8f0abf18cb98a35954b87b256
mkdir -p "$out"

preflight() {
  for tool in git python3 openssl security xcodebuild xcrun codesign shasum ditto go; do command -v "$tool"; done
  [[ $(uname -m) == arm64 ]]
  sudo xcode-select -s /Applications/Xcode_27.1.app/Contents/Developer
  xcodebuild -version
  xcodebuild -version | grep -Fx 'Xcode 27.1'
  sw_vers
  df -h /
  python3 --version
  go version
  xcrun --sdk iphoneos --show-sdk-version
  if ! xcrun --sdk iphoneos metal -v; then
    xcodebuild -downloadComponent MetalToolchain
    xcrun --kill-cache
  fi
  echo '#include <metal_stdlib>' > "$RUNNER_TEMP/test.metal"
  xcrun --sdk iphoneos metal -c "$RUNNER_TEMP/test.metal" -o "$RUNNER_TEMP/test.air"
  test -s "$RUNNER_TEMP/test.air"
  git init -q "$src"
  cd "$src"
  git remote add origin https://github.com/ichmagmaus111/ghostgram.git
  git fetch --no-tags --depth=1 origin "$pin"
  git checkout --detach FETCH_HEAD
  [[ $(git rev-parse HEAD) == "$pin" ]]
  git submodule sync --recursive
  git submodule update --init --recursive --depth 1 --jobs 4 || git submodule update --init --recursive --jobs 2
  git submodule status --recursive > "$out/submodules.txt"
  if grep '^[^ ]' "$out/submodules.txt"; then exit 1; fi
  for f in build-system/{GGBuild,GGBuildRelease,GGXcodeConfig}.sh Ghostgram/Features/Vless/Core/build-core.sh; do
    test -x "$f"
    bash -n "$f"
  done
  cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
  GG_PATCHES_ONLY=1 build-system/GGBuild.sh
  git -C build-system/bazel-rules/rules_apple apply --reverse --check "$src/build-system/GGPatches/rules_apple-strip-shell-env.patch"
  git -C submodules/TgVoipWebrtc/tgcalls apply --reverse --check "$src/build-system/GGPatches/tgcalls-call-camera-masks.patch"
  test -s build-system/GGXcode.bazelrc
  python3 "$ci/adapt.py" .
  python3 "$ci/precheck.py" .
  git diff --check --ignore-submodules
  xcrun swiftc -frontend -parse "$ci"/GGPush*.swift submodules/TelegramUI/Sources/{AppDelegate,SharedAccountContext,SharedNotificationManager}.swift submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift
  xcrun swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios15.0 -warnings-as-errors -emit-module -module-name GGCore "$ci/GGPushAudit.swift" "$ci/GGPushDriver.swift" -emit-module-path "$RUNNER_TEMP/GGCore.swiftmodule"
  xcrun swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios15.0 -warnings-as-errors -typecheck -I "$RUNNER_TEMP" "$ci/GGPushScreen.swift"
  xcrun swiftc -warnings-as-errors "$ci/GGPushAudit.swift" "$ci/GGPushDriver.swift" "$ci/AuditTests.swift" -o "$RUNNER_TEMP/test-audit"
  "$RUNNER_TEMP/test-audit"
  (cd Ghostgram/Features/Vless/Core/go && go mod download && go mod verify)
  Ghostgram/Features/Vless/Core/build-core.sh
  test -s Ghostgram/Features/Vless/Core/build/ios_arm64/GGXrayCore.framework.zip
  df -h /
}

prepare_keys() {
  cd "$src"
  mkdir -p "$sign" build-system/ghostgram-codesigning/{profiles,certs}
  python3 "$ci/profile.py" "$sign"
  unset MAIN_PROFILE_BASE64 P12_BASE64 TG_API_ID TG_API_HASH GG_TEST_API_HASH
  local pass code ssl
  ssl=/opt/homebrew/opt/openssl@3/bin/openssl
  test -x "$ssl"
  pass=$("$ssl" rand -hex 24)
  code=$("$ssl" rand -hex 24)
  security create-keychain -p "$code" "$chain"
  security set-keychain-settings -lut 21600 "$chain"
  security unlock-keychain -p "$code" "$chain"
  # Read the leaf separately. Only the encrypted private key crosses the pipe.
  "$ssl" pkcs12 -in "$sign/input.p12" -passin env:P12_PASSWORD -clcerts -nokeys -out "$sign/leaf.pem"
  "$ssl" x509 -in "$sign/leaf.pem" -checkend 0 -noout
  GG_WRAP="$pass" "$ssl" pkcs12 -in "$sign/input.p12" -passin env:P12_PASSWORD -nocerts -passout env:GG_WRAP |
    GG_WRAP="$pass" "$ssl" pkcs12 -export -legacy -inkey /dev/stdin -passin env:GG_WRAP -in "$sign/leaf.pem" -out "$sign/temp.p12" -passout env:GG_WRAP
  unset P12_PASSWORD
  security import "$sign/temp.p12" -k "$chain" -P "$pass" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  rm -f "$sign/input.p12" "$sign/temp.p12" "$sign/leaf.pem"
  if [[ -f build-system/AppleWWDRCAG3.cer ]]; then
    security import build-system/AppleWWDRCAG3.cer -k "$chain" >/dev/null
  fi
  security set-key-partition-list -S apple-tool:,apple: -s -k "$code" "$chain" >/dev/null
  security list-keychains -d user -s "$chain"
  security default-keychain -s "$chain"
  security find-identity -v -p codesigning "$chain" | grep -F "$(cat "$sign/identity")" >/dev/null
  echo "Signing identity verified"
}

case "$1" in
  preflight)
    preflight 2>&1 | python3 -u "$ci/filter.py" | tee "$out/preflight.log"
    ;;
  release)
    trap 'security delete-keychain "$chain" >/dev/null 2>&1 || true; rm -f "$sign/"*.p12 "$sign/leaf.pem" "$RUNNER_TEMP/raw.log" "$src/build-system/ghostgram-configuration.json" "$src/build-system/ghostgram-codesigning/profiles/Telegram.mobileprovision"' EXIT
    prepare_keys
    python3 "$ci/verify.py" "$out" "$pin" --probe
    export GG_BUILD_LOG="$RUNNER_TEMP/raw.log"
    build-system/GGBuildRelease.sh "$GITHUB_RUN_NUMBER" 2>&1 | python3 -u "$ci/filter.py" | tee "$out/build.log"
    python3 "$ci/verify.py" "$out" "$pin" 2>&1 | tee "$out/verification.log"
    ;;
  *) exit 2 ;;
esac
