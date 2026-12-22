#!/usr/bin/env bash
set -euo pipefail

APP_NAME="ShotCraft"
BUNDLE_NAME="담이"
BUILD_DIR="build"
APP_BUNDLE="${BUILD_DIR}/${BUNDLE_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"

swift build -c release

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS}" "${RESOURCES}"

cp ".build/release/${APP_NAME}" "${MACOS}/${APP_NAME}"
chmod +x "${MACOS}/${APP_NAME}"

# Bundle app & project icons
if [ -f "assets/AppIcon.icns" ]; then
    cp -f "assets/AppIcon.icns" "${RESOURCES}/AppIcon.icns"
fi
if [ -f "assets/ProjectIcon.icns" ]; then
    cp -f "assets/ProjectIcon.icns" "${RESOURCES}/ProjectIcon.icns"
fi

# Bundle sponsor assets
if [ -d "spon" ]; then
    mkdir -p "${RESOURCES}/Spon"
    cp -f spon/spon.svg "${RESOURCES}/Spon/" 2>/dev/null || true
    cp -f spon/kakaobank.png "${RESOURCES}/Spon/" 2>/dev/null || true
    cp -f spon/paypal.png "${RESOURCES}/Spon/" 2>/dev/null || true
fi

# Bundle embedded fonts referenced by fonts.md (skip zip archives)
if [ -d "Fonts" ]; then
    mkdir -p "${RESOURCES}/Fonts"
    cp -f Fonts/*.ttf "${RESOURCES}/Fonts/" 2>/dev/null || true
    cp -f Fonts/*.otf "${RESOURCES}/Fonts/" 2>/dev/null || true
    cp -f Fonts/fonts.md "${RESOURCES}/Fonts/" 2>/dev/null || true
elif [ -d "fonts" ]; then
    mkdir -p "${RESOURCES}/Fonts"
    cp -f fonts/*.ttf "${RESOURCES}/Fonts/" 2>/dev/null || true
    cp -f fonts/*.otf "${RESOURCES}/Fonts/" 2>/dev/null || true
    cp -f fonts/fonts.md "${RESOURCES}/Fonts/" 2>/dev/null || true
fi

# Localized display name (keeps Dami.app ASCII filename safe while displaying "담이" in Finder/Launchpad/Spotlight)
for LANG in ko en; do
    mkdir -p "${RESOURCES}/${LANG}.lproj"
    cat > "${RESOURCES}/${LANG}.lproj/InfoPlist.strings" << 'LOCEOF'
"CFBundleDisplayName" = "담이";
"CFBundleName" = "담이";
LOCEOF
    plutil -convert binary1 "${RESOURCES}/${LANG}.lproj/InfoPlist.strings"
done

cat > "${CONTENTS}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ko</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>ko</string>
        <string>en</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>ShotCraft</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.shotcraft.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleDisplayName</key>
    <string>담이</string>
    <key>CFBundleName</key>
    <string>담이</string>
    <key>LSHasLocalizedDisplayName</key>
    <true/>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSUIElement</key>
    <false/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>화면, 창, 선택 영역을 캡처하기 위해 화면 기록 권한이 필요합니다.</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Dami Project</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>dami</string>
            </array>
            <key>CFBundleTypeIconFile</key>
            <string>ProjectIcon.icns</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.shotcraft.dami-project</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.shotcraft.dami-project</string>
            <key>UTTypeDescription</key>
            <string>담이 프로젝트 파일</string>
            <key>UTTypeIconFile</key>
            <string>ProjectIcon.icns</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>dami</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

xattr -cr "${APP_BUNDLE}" 2>/dev/null || true

CERT_NAME="ShotCraft Local Dev"
DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"
if [ -n "${DEV_ID}" ]; then
    codesign --force --deep --options runtime --timestamp --sign "${DEV_ID}" \
        --identifier "com.shotcraft.app" \
        "${APP_BUNDLE}"
    echo "Signed with Developer ID (Hardened Runtime): ${DEV_ID}"
elif security find-certificate -c "${CERT_NAME}" "${HOME}/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
    codesign --force --deep --sign "${CERT_NAME}" \
        --identifier "com.shotcraft.app" \
        "${APP_BUNDLE}"
    echo "Signed with persistent certificate: ${CERT_NAME}"
else
    codesign --force --deep --sign - \
        --identifier "com.shotcraft.app" \
        "${APP_BUNDLE}"
    echo "Warning: '${CERT_NAME}' not found. Run ./scripts/setup_dev_cert.sh once for persistent TCC permissions."
fi

LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "${LSREG}" ]; then
    "${LSREG}" -f "$(pwd)/${APP_BUNDLE}" >/dev/null 2>&1 || true
    "${LSREG}" -gc >/dev/null 2>&1 || true
fi

USER_CACHE_DIR="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
if [ -n "${USER_CACHE_DIR}" ] && [ -d "${USER_CACHE_DIR}com.apple.iconservices" ]; then
    rm -rf "${USER_CACHE_DIR}com.apple.iconservices/"* 2>/dev/null || true
    killall iconservicesagent >/dev/null 2>&1 || true
fi
qlmanage -r cache >/dev/null 2>&1 || true

echo "Bundled: ${APP_BUNDLE}"
