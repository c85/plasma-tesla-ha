#!/bin/sh
# Build "Tesla Status.app" (Apple silicon) and zip it.
# Needs Xcode or the Xcode command line tools on macOS 14+.
#   macos/build.sh                 ->   macos/build/TeslaStatus-macOS.zip (VERSION=2.2.0 to set it;
#                                        the default is the version in package/metadata.json)
#   macos/build.sh --install       ->   also copy it to /Applications and restart it
#   macos/build.sh --make-cert     ->   first make a local signing certificate (once)
#
# Signing: with SIGN_IDENTITY set, or a "Tesla Status Local Signing"
# certificate in your keychain (see --make-cert), the app is signed with it.
# Its identity then stays the same from build to build, so macOS stops asking
# whether it may read its keychain item after every rebuild. Otherwise the app
# gets an ad-hoc signature, as release builds do.
set -eu
INSTALL=0
MAKE_CERT=0
for a in "$@"; do
    case "$a" in
        --install) INSTALL=1 ;;
        --make-cert) MAKE_CERT=1 ;;
        *) echo "usage: $0 [--install] [--make-cert]" >&2; exit 2 ;;
    esac
done
cd "$(dirname "$0")"
CERT_NAME="Tesla Status Local Signing"
LOGIN_KC="$HOME/Library/Keychains/login.keychain-db"

have_cert() { security find-certificate -c "$CERT_NAME" "$LOGIN_KC" >/dev/null 2>&1; }

# A self-signed code-signing certificate, valid only on this Mac. Free, no
# Apple account; it doesn't get past Gatekeeper on other Macs.
make_cert() {
    if have_cert; then echo "signing certificate \"$CERT_NAME\" already in your keychain"; return; fi
    tmp=$(mktemp -d)
    cat > "$tmp/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    pass=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "$CERT_NAME" \
        -out "$tmp/cert.p12" -passout "pass:$pass"
    # -T: codesign may use the key without asking each time.
    security import "$tmp/cert.p12" -k "$LOGIN_KC" -P "$pass" -T /usr/bin/codesign >/dev/null
    echo "Trusting the certificate for code signing: macOS asks for your password."
    security add-trusted-cert -p codeSign -k "$LOGIN_KC" "$tmp/cert.pem"
    rm -rf "$tmp"
    echo "made signing certificate \"$CERT_NAME\" (Keychain Access > login > My Certificates)"
}
[ "$MAKE_CERT" = 1 ] && make_cert
# Without VERSION (a local build), use the repo's current version, as the
# Windows app and the Plasma widget do, so About shows it. CI passes 0.0.0
# for builds that aren't releases ("Development build").
if [ -z "${VERSION:-}" ]; then
    VERSION=$(sed -n 's/.*"Version": *"\([^"]*\)".*/\1/p' ../package/metadata.json)
fi
VERSION=${VERSION:-0.0.0}
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/TeslaStatus"

# The bundle is put together and signed outside the repo: in ~/Documents, iCloud Drive tags
# new files with extended attributes faster than xattr -cr can clear them, and codesign
# refuses those ("resource fork, Finder information... not allowed"). It's copied to build/ after.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Tesla Status.app"
rm -rf build
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TeslaStatus"
sed "s/__VERSION__/$VERSION/g" Info.plist > "$APP/Contents/Info.plist"

# App icon, drawn by the app's own code (no image files in the repo).
if "$BIN" --render-icon build/icon.png; then
    mkdir -p build/AppIcon.iconset
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
        d=$((s * 2))
        sips -z $d $d build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
else
    echo "warning: no app icon" >&2
fi

# Not notarized either way, so the first launch needs Open Anyway (see README).
xattr -cr "$APP"
if [ -n "${SIGN_IDENTITY:-}" ]; then ID=$SIGN_IDENTITY
elif have_cert; then ID=$CERT_NAME
else ID=-; fi
codesign --force --sign "$ID" "$APP"
[ "$ID" = - ] && echo "signed ad-hoc" || echo "signed with \"$ID\""
ditto -c -k --keepParent "$APP" build/TeslaStatus-macOS.zip
ditto --noextattr --noqtn "$APP" "build/Tesla Status.app"
echo "built macos/build/TeslaStatus-macOS.zip"

if [ "$INSTALL" = 1 ]; then
    DEST="/Applications/Tesla Status.app"
    pkill -x TeslaStatus 2>/dev/null && sleep 1 || true
    rm -rf "$DEST"
    # Copy without iCloud/Finder attributes, which break the signature check.
    ditto --noextattr --noqtn "$APP" "$DEST"
    xattr -cr "$DEST"
    codesign --verify --strict "$DEST"
    open "$DEST"
    echo "installed and started $DEST"
fi
