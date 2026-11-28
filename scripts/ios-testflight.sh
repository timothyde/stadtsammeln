#!/usr/bin/env bash
# Baut die iOS-App gegen Supabase auf dem Hetzner-Server und lädt sie zu TestFlight hoch, wie die Factory:
# xcodebuild archive und -exportArchive mit Ziel „upload“, signiert über den
# API-Schlüssel von App Store Connect.
#
#   scripts/ios-testflight.sh           archivieren, prüfen, hochladen, auf Verarbeitung warten
#   scripts/ios-testflight.sh --probe   nur archivieren und prüfen, nichts hochladen
#
# Die Build-Nummer ist die höchste in App Store Connect plus eins, die Version
# MARKETING_VERSION aus ios/project.yml. Archiv und Export liegen in .build-ios/testflight
# (ignoriert). Der API-Schlüssel kommt aus ~/.config/factory/asc_api_key.json (oder
# ASC_KEY_JSON) und liegt nur für die Dauer des Laufs als .p8 in einem Ordner mit
# Rechten 0700 unter $TMPDIR.
set -euo pipefail
cd "$(dirname "$0")/.."

bundle=de.timkrechel.stadtsammeln
team=FAE33P42H2
probe=0
[[ "${1:-}" == "--probe" ]] && probe=1
work="$PWD/.build-ios/testflight"
asc() { python3 -I scripts/asc.py "$@"; }

# 1. Verbindung: nur der Server über https, nie lokal.
[[ -f ios/Config/Secrets.xcconfig ]] || scripts/ios-config.sh
grep -q '^SUPABASE_SCHEME = https$' ios/Config/Secrets.xcconfig \
  && grep -q '^SUPABASE_HOST = api\.stadtsammeln\.timothy\.de$' ios/Config/Secrets.xcconfig \
  || { echo "Secrets.xcconfig zeigt nicht auf den Server: scripts/ios-config.sh ausführen." >&2; exit 1; }

# 2. App-Eintrag und Build-Nummer aus App Store Connect.
app_id=$(asc app "$bundle")
[[ -n "$app_id" ]] || { echo "Kein App-Eintrag für $bundle in App Store Connect." >&2; exit 1; }
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"$/\1/p' ios/project.yml)
build=$(asc next-build "$app_id")
echo "Stadtsammeln $version ($build), App $app_id"

umask 077
keydir=$(mktemp -d)
trap 'rm -rf "$keydir"' EXIT
read -r keypath keyid issuer < <(asc write-key "$keydir")
auth=(-authenticationKeyPath "$keypath" -authenticationKeyID "$keyid" -authenticationKeyIssuerID "$issuer")
# xcodebuild druckt seine Kommandozeile; Key-ID und Issuer-ID erscheinen dort als ***.
mask() { sed -e "s/$keyid/***/g" -e "s/$issuer/***/g"; }

# 3. Archiv für Geräte, Release.
(cd ios && xcodegen generate --quiet)
rm -rf "$work"
mkdir -p "$work"
xcodebuild -project ios/Stadtsammeln.xcodeproj -scheme Stadtsammeln -configuration Release \
  -destination generic/platform=iOS -archivePath "$work/Stadtsammeln.xcarchive" \
  archive DEVELOPMENT_TEAM="$team" MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
  -allowProvisioningUpdates "${auth[@]}" -quiet 2>&1 | mask

# 4. Archiv prüfen: Bundle-ID, Version, Build, Server-Adresse, keine ATS-Ausnahmen, Manifest.
app="$work/Stadtsammeln.xcarchive/Products/Applications/Stadtsammeln.app"
python3 -I - "$app" "$bundle" "$version" "$build" <<'PY'
import plistlib, sys, os, re
app, bundle, version, build = sys.argv[1:]
info = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
problems = []
def expect(key, value):
    if info.get(key) != value: problems.append(f"{key} ist {info.get(key)!r}, erwartet {value!r}")
expect("CFBundleIdentifier", bundle)
expect("CFBundleShortVersionString", version)
expect("CFBundleVersion", build)
expect("ITSAppUsesNonExemptEncryption", False)
if info.get("SupabaseURL", "") != "https://api.stadtsammeln.timothy.de":
    problems.append("SupabaseURL zeigt nicht auf den Server")
if not info.get("SupabaseAnonKey"): problems.append("SupabaseAnonKey fehlt")
if "NSAppTransportSecurity" in info: problems.append("NSAppTransportSecurity hat Ausnahmen")
for key in ("NSLocationWhenInUseUsageDescription", "NSCameraUsageDescription"):
    if not info.get(key): problems.append(f"{key} fehlt")
if not info.get("CFBundleIcons"): problems.append("kein kompiliertes App-Icon")
if not os.path.exists(os.path.join(app, "PrivacyInfo.xcprivacy")): problems.append("PrivacyInfo.xcprivacy fehlt")
if problems:
    print("Archiv nicht in Ordnung:\n  " + "\n  ".join(problems), file=sys.stderr); sys.exit(1)
print("Archiv geprüft.")
PY

if [[ $probe == 1 ]]; then echo "Nur geprüft, nichts hochgeladen ($work)."; exit 0; fi

# 5. Export mit Upload. Die Build-Nummer bleibt genau die geprüfte. signingStyle automatic,
# weil Xcode das Archiv wegen des eingebetteten MapLibre.framework sonst für manuell
# signiert hält und ein Distributionszertifikat im Schlüsselbund sucht; automatisch
# nimmt es das cloud-verwaltete Zertifikat über den API-Schlüssel.
cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$work/Stadtsammeln.xcarchive" \
  -exportOptionsPlist "$work/ExportOptions.plist" -exportPath "$work/export" \
  -allowProvisioningUpdates "${auth[@]}" 2>&1 | mask

# 6. Warten, bis App Store Connect den Build verarbeitet hat (höchstens 45 Minuten).
for _ in $(seq 1 90); do
  state=$(asc build "$app_id" "$version" "$build")
  echo "$(date +%H:%M:%S) Build $build: $state"
  case "$state" in
    VALID) echo "Fertig: Stadtsammeln $version ($build) steht in TestFlight."; exit 0 ;;
    INVALID|FAILED) echo "App Store Connect hat den Build abgelehnt, Mail von Apple prüfen." >&2; exit 1 ;;
  esac
  sleep 30
done
echo "Nach 45 Minuten noch nicht verarbeitet." >&2
exit 1
