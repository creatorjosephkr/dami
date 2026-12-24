#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.3.1}"
APP_NAME="ShotCraft"
BUNDLE_NAME="담이"
CERT_NAME="ShotCraft Local Dev"
NOTARY_PROFILE="${NOTARY_PROFILE:-dami-notary}"
BG_IMAGE="assets/dmg_background.png"
BUILD_DIR="build"

DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"

build_app_for_arch() {
    local ARCH="$1"
    local OUT_DIR="${BUILD_DIR}/${ARCH}"
    local APP_BUNDLE="${OUT_DIR}/${BUNDLE_NAME}.app"
    local CONTENTS="${APP_BUNDLE}/Contents"
    local MACOS="${CONTENTS}/MacOS"
    local RESOURCES="${CONTENTS}/Resources"

    echo "==> Building ${APP_NAME} (${ARCH})..."
    swift build -c release --arch "${ARCH}"
    local BIN_PATH
    BIN_PATH="$(swift build -c release --arch "${ARCH}" --show-bin-path)/${APP_NAME}"

    rm -rf "${APP_BUNDLE}"
    mkdir -p "${MACOS}" "${RESOURCES}"
    cp "${BIN_PATH}" "${MACOS}/${APP_NAME}"
    chmod +x "${MACOS}/${APP_NAME}"

    # Icons
    if [ -f "assets/AppIcon.icns" ]; then
        cp -f "assets/AppIcon.icns" "${RESOURCES}/AppIcon.icns"
    fi
    if [ -f "assets/ProjectIcon.icns" ]; then
        cp -f "assets/ProjectIcon.icns" "${RESOURCES}/ProjectIcon.icns"
    fi

    # Sponsor assets
    if [ -d "spon" ]; then
        mkdir -p "${RESOURCES}/Spon"
        cp -f spon/spon.svg "${RESOURCES}/Spon/" 2>/dev/null || true
        cp -f spon/kakaobank.png "${RESOURCES}/Spon/" 2>/dev/null || true
        cp -f spon/paypal.png "${RESOURCES}/Spon/" 2>/dev/null || true
    fi

    # Embedded fonts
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

    cat > "${CONTENTS}/Info.plist" << EOF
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
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>6</string>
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

    if [ -n "${DEV_ID}" ]; then
        echo "==> Signing ${APP_BUNDLE} with ${DEV_ID} (Hardened Runtime)..."
        codesign --force --deep --options runtime --timestamp --sign "${DEV_ID}" --identifier "com.shotcraft.app" "${APP_BUNDLE}"
    elif security find-certificate -c "${CERT_NAME}" "${HOME}/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
        codesign --force --deep --sign "${CERT_NAME}" --identifier "com.shotcraft.app" "${APP_BUNDLE}"
    else
        codesign --force --deep --sign - --identifier "com.shotcraft.app" "${APP_BUNDLE}"
    fi
}

render_dmg_background() {
    local SRC="$1"
    local DST="$2"
    local VER="$3"
    swift - "$SRC" "$DST" "$VER" << 'SWIFTEOF'
import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
let srcPath = args[1]
let dstPath = args[2]
let version = args[3]

guard let data = try? Data(contentsOf: URL(fileURLWithPath: srcPath)),
      let rep = NSBitmapImageRep(data: data),
      let srcCG = rep.cgImage else {
    fputs("Failed to load \(srcPath)\n", stderr)
    exit(1)
}

let w = srcCG.width
let h = srcCG.height
let cs = CGColorSpaceCreateDeviceRGB()
var buf = [UInt8](repeating: 0, count: w * h * 4)
guard let ctx = CGContext(
    data: &buf,
    width: w,
    height: h,
    bitsPerComponent: 8,
    bytesPerRow: w * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    exit(1)
}

ctx.draw(srcCG, in: CGRect(x: 0, y: 0, width: w, height: h))

let x0 = 440, x1 = 880
let yTop = 166, yBot = 212
for y in yTop...yBot {
    let t = Double(y - yTop) / Double(yBot - yTop)
    for x in x0...x1 {
        let iTop = (yTop * w + x) * 4
        let iBot = (yBot * w + x) * 4
        let iDst = (y * w + x) * 4
        for c in 0..<4 {
            let v = Double(buf[iTop + c]) * (1.0 - t) + Double(buf[iBot + c]) * t
            buf[iDst + c] = UInt8(min(255, max(0, v.rounded())))
        }
    }
}

guard let cleanCG = ctx.makeImage(),
      let outRep = NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: w,
          pixelsHigh: h,
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0,
          bitsPerPixel: 0
      ) else {
    exit(1)
}
outRep.size = NSSize(width: w, height: h)

NSGraphicsContext.saveGraphicsState()
if let nsCtx = NSGraphicsContext(bitmapImageRep: outRep) {
    NSGraphicsContext.current = nsCtx
    nsCtx.cgContext.draw(cleanCG, in: CGRect(x: 0, y: 0, width: w, height: h))

    let text = "Mac OS Screen Shot · v\(version)" as NSString
    let font = NSFont.systemFont(ofSize: 27.0, weight: .bold)
    let color = NSColor(srgbRed: 107.0 / 255.0, green: 84.0 / 255.0, blue: 117.0 / 255.0, alpha: 1.0)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let size = text.size(withAttributes: attrs)
    let drawX = (CGFloat(w) - size.width) / 2.0
    let baselineY = CGFloat(h) - 198.0
    text.draw(at: NSPoint(x: drawX, y: baselineY + font.descender), withAttributes: attrs)
}
NSGraphicsContext.restoreGraphicsState()

guard let pngData = {
    let targetPointSize = (rep.size.width > 0 && rep.size.width < CGFloat(w))
        ? rep.size
        : NSSize(width: CGFloat(w) / 2.0, height: CGFloat(h) / 2.0)
    outRep.size = targetPointSize
    return outRep.representation(using: .png, properties: [:])
}() else {
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: dstPath))
SWIFTEOF
}

create_styled_dmg() {
    local APP_BUNDLE="$1"
    local DMG_NAME="$2"
    local FINAL_DMG="${BUILD_DIR}/${DMG_NAME}"
    local VOL_NAME="담이 (Dami)"
    local STAGING="${BUILD_DIR}/dmg_staging_$$"
    local RW_DMG="${BUILD_DIR}/temp_rw_$$.dmg"

    echo "==> Creating styled DMG: ${FINAL_DMG}..."
    rm -rf "${STAGING}" "${RW_DMG}" "${FINAL_DMG}"
    mkdir -p "${STAGING}/.background"

    cp -R "${APP_BUNDLE}" "${STAGING}/담이.app"
    ln -s /Applications "${STAGING}/Applications"
    render_dmg_background "${BG_IMAGE}" "${STAGING}/.background/background.png" "${VERSION}"

    # Calculate needed size + generous headroom
    local SIZE_MB
    SIZE_MB="$(du -sm "${STAGING}" | awk '{print $1 + 40}')"

    hdiutil create \
        -srcfolder "${STAGING}" \
        -volname "${VOL_NAME}" \
        -fs HFS+ \
        -format UDRW \
        -size "${SIZE_MB}m" \
        "${RW_DMG}" >/dev/null

    local MOUNT_DIR="/Volumes/${VOL_NAME}"
    if [ -d "${MOUNT_DIR}" ]; then
        hdiutil detach "${MOUNT_DIR}" -force >/dev/null 2>&1 || true
        sleep 1
    fi

    local DEVICE
    DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "${RW_DMG}" | grep -E '^/dev/' | head -n 1 | awk '{print $1}')"
    sleep 1

    # Style Finder window layout via AppleScript
    osascript << EOF || true
tell application "Finder"
    tell disk "${VOL_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 140, 860, 588}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:background.png"
        set position of item "담이.app" of container window to {175, 222}
        set position of item "Applications" of container window to {485, 222}
        close
        open
        update without registering applications
        delay 1
    end tell
end tell
EOF

    sync
    sleep 1
    hdiutil detach "${DEVICE}" >/dev/null 2>&1 || hdiutil detach "${MOUNT_DIR}" -force >/dev/null 2>&1 || true
    sleep 1

    hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -o "${FINAL_DMG}" >/dev/null
    rm -rf "${STAGING}" "${RW_DMG}"

    if [ -n "${DEV_ID}" ]; then
        echo "==> Signing DMG ${FINAL_DMG}..."
        codesign --force --timestamp --sign "${DEV_ID}" "${FINAL_DMG}"

        if [ "${SKIP_NOTARIZE:-0}" != "1" ]; then
            echo "==> Notarizing ${FINAL_DMG} with profile '${NOTARY_PROFILE}'..."
            xcrun notarytool submit "${FINAL_DMG}" \
                --keychain-profile "${NOTARY_PROFILE}" \
                --wait
            echo "==> Stapling notarization ticket to ${FINAL_DMG}..."
            xcrun stapler staple "${FINAL_DMG}"
            xcrun stapler validate "${FINAL_DMG}"
            spctl -a -vv -t open --context context:primary-signature "${FINAL_DMG}" || true
        fi
    fi

    ls -lh "${FINAL_DMG}"
}

build_app_for_arch "arm64"
build_app_for_arch "x86_64"

create_styled_dmg "${BUILD_DIR}/arm64/담이.app" "Dami-${VERSION}-macOS-ARM.dmg"
create_styled_dmg "${BUILD_DIR}/x86_64/담이.app" "Dami-${VERSION}-macOS-intel.dmg"
