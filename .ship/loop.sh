#!/bin/bash
# Keeps a GitHub Mac on and uploads every new commit on chore/ship to TestFlight.
set -u
ROOT=$PWD; K=$RUNNER_TEMP/keys; SRC=$RUNNER_TEMP/src; DD=$RUNNER_TEMP/dd; S=$RUNNER_TEMP/status
mkdir -p "$K"; (umask 077; printf '%s\n' "$PRIVATE" > "$K/AuthKey_$KEY.p8")
AUTH=(-allowProvisioningUpdates -authenticationKeyID "$KEY" -authenticationKeyIssuerID "$ISSUER" -authenticationKeyPath "$K/AuthKey_$KEY.p8")
python3 -m venv "$RUNNER_TEMP/py" && "$RUNNER_TEMP/py/bin/pip" -q install "pyjwt[crypto]" || exit 1
ASC=("$RUNNER_TEMP/py/bin/python" "$ROOT/.ship/asc.py")
git config user.name "$(git log -1 --format=%an)"; git config user.email "$(git log -1 --format=%ae)"
say() { # state, commit, text. One line per step, and the newest lines win
  printf '%s %s %s %s\n' "$2" "$(date -u +%T)" "$1" "$(printf '%s' "${3:-}" | tr '\n' ';' | sed "s/$TEAM/TEAM/g; s/$KEY/KEY/g; s/$ISSUER/ISSUER/g")" >> "$S"; tail -1 "$S"
  tree=$(printf '100644 blob %s\tstatus.txt\n' "$(git hash-object -w "$S")" | git mktree)
  git push -qf origin "$(git commit-tree "$tree" -m status):refs/heads/lab/ship-mac-status"
}
entitled() { codesign -d --entitlements - --xml "$1" 2> /dev/null | plutil -convert json -o - - | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin))))'; }
build() { # commit, upload
  (sleep 200; say slow "$1" "$(tail -c 600 "$RUNNER_TEMP/build.txt"; tail -c 600 "$RUNNER_TEMP/export.txt"; ps -Ao etime,command | grep -E "xcodebuild|swift-frontend|altool|codesign" | grep -v grep | cut -c1-90 | head -8)") > /dev/null 2>&1 & dog=$!
  make "$@"; r=$?; kill $dog 2> /dev/null; return $r
}
make() {
  t=$(date +%s); took() { echo "$1 $(($(date +%s) - t))s"; say "$1" "$NOW" "$(($(date +%s) - t))s" >&2; }
  git -C "$SRC" fetch -q origin "$1" && git -C "$SRC" checkout -qf "$1" || return 1
  [ "$2" = edit ] && echo 'private let warmed = 1' >> "$SRC/src/ui/MonetaApp/Calendar/TimeGrid.swift"
  echo "DEVELOPMENT_TEAM = $TEAM" > "$SRC/src/ui/Team.xcconfig"
  n=$("${ASC[@]}" next) || { echo "No build number"; return 1; }
  took "numbered $n"
  rm -rf "$RUNNER_TEMP/out" "$RUNNER_TEMP/Moneta.xcarchive"
  xcodebuild -quiet -project "$SRC/src/ui/Moneta.xcodeproj" -scheme MonetaApp -configuration Release -destination generic/platform=iOS \
    -derivedDataPath "$DD" -archivePath "$RUNNER_TEMP/Moneta.xcarchive" CURRENT_PROJECT_VERSION="$n" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES SWIFT_COMPILATION_MODE=singlefile DEBUG_INFORMATION_FORMAT=dwarf COMPILER_INDEX_STORE_ENABLE=NO archive > "$RUNNER_TEMP/build.txt" 2>&1 \
    || { grep -E 'error:' "$RUNNER_TEMP/build.txt" | sed "s#$SRC/##" | sort -u | head -30; return 1; }
  took archived
  xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/Moneta.xcarchive" -exportPath "$RUNNER_TEMP/out" -exportOptionsPlist "$RUNNER_TEMP/export.plist" "${AUTH[@]}" > "$RUNNER_TEMP/export.txt" 2>&1 \
    || { grep -iE 'error' "$RUNNER_TEMP/export.txt" | head; return 1; }
  took signed
  rm -rf "$RUNNER_TEMP/ipa"; mkdir "$RUNNER_TEMP/ipa"; unzip -q "$RUNNER_TEMP"/out/*.ipa -d "$RUNNER_TEMP/ipa"
  app=$(echo "$RUNNER_TEMP"/ipa/Payload/*.app); have="$(entitled "$app")"
  for e in $(plutil -convert json -o - "$SRC/src/ui/Moneta.entitlements" | python3 -c 'import json,sys; print(" ".join(json.load(sys.stdin)))'); do
    case " $have " in *" $e "*) ;; *) echo "Not uploaded: the signed app is missing $e"; return 1 ;; esac
  done
  [ "$2" = yes ] || { echo "checked, not uploaded"; return 0; }
  API_PRIVATE_KEYS_DIR=$K xcrun altool --upload-app -t ios -f "$RUNNER_TEMP"/out/*.ipa --apiKey "$KEY" --apiIssuer "$ISSUER" > "$RUNNER_TEMP/upload.txt" 2>&1 \
    || { grep -iE 'error' "$RUNNER_TEMP/upload.txt" | head -5; return 1; }
  took uploaded; echo "$n" > "$RUNNER_TEMP/number"
}
cat > "$RUNNER_TEMP/export.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$TEAM</string>
<key>uploadSymbols</key><false/>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>testFlightInternalTestingOnly</key><true/>
</dict></plist>
P
git clone -q --filter=blob:none "https://github.com/$GITHUB_REPOSITORY" "$SRC"
tip() { git ls-remote origin refs/heads/chore/ship | cut -f1; }
NOW=$(tip)
say warming "$NOW" "$(sysctl -n hw.ncpu) cores"
if out=$(build "$NOW" no); then say ready "$NOW" "$out"; else say failed "$NOW" "$out"; fi
idle=$(date +%s)
while [ $(($(date +%s) - idle)) -lt 5400 ]; do
  new=$(tip)
  # Xcode Cloud already has it
  if [ -n "$new" ] && [ "$new" != "$NOW" ] && [ "$new" = "$(git ls-remote origin refs/heads/chore/testflight | cut -f1)" ]; then NOW=$new; idle=$(date +%s); fi
  if [ -n "$new" ] && [ "$new" != "$NOW" ]; then
    NOW=$new; begin=$(date +%s); say building "$NOW"
    if out=$(build "$NOW" yes); then
      say uploaded "$NOW" "$out"
      (c=$NOW; n=$(cat "$RUNNER_TEMP/number")
      if w=$("${ASC[@]}" wait "$n" 2>&1); then say done "$c" "build $n on TestFlight, $(($(date +%s) - begin))s in all"; else say failed "$c" "$w"; fi) &
    else say failed "$NOW" "$out"; fi
    idle=$(date +%s)
  fi
  sleep 2
done
say off none
