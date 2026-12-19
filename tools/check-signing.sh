#!/bin/bash
#
# check-signing.sh -- is each bundle signed with a certificate its own embedded
# profile lists? If not, AMFI ignores the profile, the entitlements stop being
# authorised and the app is SIGKILLed at launch.
#
#   ./check-signing.sh [ReDrobo.app]
#
# NOTE: nothing else catches this. codesign, the notary service, stapler and
# spctl are all perfectly happy with a mismatched pair (ask v1.2.0 how I know).
# Two Developer ID certificates on one team carry the same name, so compare the
# fingerprints and never the names.
#
set -euo pipefail

APP="${1:-/Applications/ReDrobo.app}"
[ -d "$APP" ] || { echo "no such app: $APP"; exit 1; }
APP="$(cd "$APP" && pwd)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

sha1() { openssl x509 -inform der -noout -fingerprint -sha1 | sed 's/.*=//; s/://g'; }

# check <label> <bundle> <embedded profile>
check() {
    local label="$1" bundle="$2" profile="$3" signer count i listed=""

    if [ ! -f "$profile" ]; then
        echo "  no    $label: no embedded profile"; return 1
    fi

    # The leaf comes out as <prefix>0, an ad-hoc signature has none at all.
    rm -f "$TMP"/cert*
    codesign -d --extract-certificates="$TMP/cert" "$bundle" 2>/dev/null || true
    if [ ! -s "$TMP/cert0" ]; then
        echo "  no    $label: not signed with a certificate"; return 1
    fi
    signer="$(sha1 < "$TMP/cert0")"

    security cms -D -i "$profile" > "$TMP/profile.plist" 2>/dev/null
    count="$(plutil -extract DeveloperCertificates raw -o - "$TMP/profile.plist")"
    for ((i = 0; i < count; i++)); do
        listed="$listed $(plutil -extract "DeveloperCertificates.$i" raw -o - "$TMP/profile.plist" \
                          | base64 -d | sha1)"
    done

    case " $listed " in
        *" $signer "*) echo "  ok    $label: $signer" ;;
        *)  echo "  no    $label: signed with $signer"
            echo "        but its profile only lists$listed"
            return 1 ;;
    esac
}

echo "==> is the signing certificate in the embedded profiles ?"
bad=0
found=0
check "$(basename "$APP")" "$APP" "$APP/Contents/embedded.provisionprofile" || bad=1
for dext in "$APP"/Contents/Library/SystemExtensions/*.dext; do
    [ -d "$dext" ] || continue
    found=1
    check "$(basename "$dext")" "$dext" "$dext/embedded.provisionprofile" || bad=1
done
[ "$found" = 1 ] || { echo "  no    there is no driver in there"; bad=1; }

if [ "$bad" = 1 ]; then
    echo "macOS will kill this one at launch. Make the profiles from the certificate"
    echo "you sign with (or pick the right one with SIGN_ID=<SHA-1>), then rebuild."
    exit 1
fi
