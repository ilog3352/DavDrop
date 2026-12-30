#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DavDrop"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${ROOT_DIR}"

# 命令行工具链会把 SDK 版本记成最低系统版本，系统会因此套用旧版外观；这里写入实际 SDK 版本
SWIFT_FLAGS=(-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --show-sdk-version)")
SWIFTUI_MACROS_PLUGIN="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
if [[ -f "${SWIFTUI_MACROS_PLUGIN}" ]]; then
  SWIFT_FLAGS+=(-Xswiftc -load-plugin-library -Xswiftc "${SWIFTUI_MACROS_PLUGIN}")
fi

echo "==> 编译 Release 二进制..."
swift build -c release "${SWIFT_FLAGS[@]}"

BIN_PATH="$(swift build -c release "${SWIFT_FLAGS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "未找到编译产物：${BIN_PATH}" >&2
  exit 1
fi

echo "==> 组装 ${APP_BUNDLE} ..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# 生成清晰的 macOS 原生应用图标 (.icns)
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"
swift - "${ICONSET_DIR}" <<'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

for (px, filename) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = s * 0.225
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.28, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.06, green: 0.44, blue: 0.88, alpha: 1.0)
    )!
    gradient.draw(in: bgPath, angle: 55)

    // 顶部柔和玻璃高光层
    NSGraphicsContext.saveGraphicsState()
    bgPath.addClip()
    let glowRect = NSRect(x: -s * 0.05, y: s * 0.45, width: s * 1.1, height: s * 0.7)
    let glowPath = NSBezierPath(ovalIn: glowRect)
    NSColor.white.withAlphaComponent(0.14).setFill()
    glowPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 细腻内描边
    NSColor.white.withAlphaComponent(0.22).setStroke()
    bgPath.lineWidth = max(1, s * 0.014)
    bgPath.stroke()

    // 底部柔和托盘弧线
    NSColor.white.withAlphaComponent(0.95).setStroke()
    let tray = NSBezierPath()
    tray.lineWidth = max(1.5, s * 0.062)
    tray.lineCapStyle = .round
    tray.lineJoinStyle = .round
    tray.move(to: NSPoint(x: s * 0.27, y: s * 0.34))
    tray.line(to: NSPoint(x: s * 0.27, y: s * 0.26))
    tray.line(to: NSPoint(x: s * 0.73, y: s * 0.26))
    tray.line(to: NSPoint(x: s * 0.73, y: s * 0.34))
    tray.stroke()

    // 向上传输箭头
    let arrow = NSBezierPath()
    arrow.lineWidth = max(1.5, s * 0.072)
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: s * 0.50, y: s * 0.38))
    arrow.line(to: NSPoint(x: s * 0.50, y: s * 0.74))
    arrow.move(to: NSPoint(x: s * 0.34, y: s * 0.58))
    arrow.line(to: NSPoint(x: s * 0.50, y: s * 0.74))
    arrow.line(to: NSPoint(x: s * 0.66, y: s * 0.58))
    arrow.stroke()

    NSGraphicsContext.restoreGraphicsState()

    let pngData = rep.representation(using: .png, properties: [:])!
    try pngData.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(filename))
}
SWIFT

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_DIR}")"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>DavDrop</string>
    <key>CFBundleExecutable</key>
    <string>DavDrop</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.davdrop.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DavDrop</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.1</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "${APP_BUNDLE}"
echo "==> 打包完成：${APP_BUNDLE}"
