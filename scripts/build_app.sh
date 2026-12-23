#!/usr/bin/env bash
set -euo pipefail

# 炁塔 · QiTower 一键编译、打包 QiTower.app 并安装脚本
# 适用环境: Apple Silicon Mac mini / macOS 14+ / Swift 5.10+

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="QiTower.app"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}"
INSTALL_APP="/Applications/${APP_NAME}"
LOCAL_BIN_DIR="${HOME}/.local/bin"

DO_INSTALL=1
DO_INSTALL_HOOKS=0
DO_LAUNCH=0
DO_SELF_TEST=1

for arg in "$@"; do
  case "$arg" in
    --no-install) DO_INSTALL=0 ;;
    --install-hooks) DO_INSTALL_HOOKS=1 ;;
    --launch) DO_LAUNCH=1 ;;
    --skip-tests) DO_SELF_TEST=0 ;;
    -h|--help)
      cat <<'EOF'
用法: ./scripts/build_app.sh [选项]

选项:
  --no-install     仅编译打包到 dist/QiTower.app，不复制到 /Applications
  --install-hooks  安装完成后自动挂载 Claude Code Hooks（自动创建 .bak 备份）
  --launch         安装完成后立即启动 QiTower.app
  --skip-tests     跳过内置 qitower-hook self-test 核心自检
  -h, --help       显示帮助
EOF
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误: QiTower 为原生 macOS 应用，请在 macOS 14+ (Apple Silicon) 上运行本脚本。" >&2
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "错误: 未找到 swift 工具链，请先安装 Xcode 或 Command Line Tools (xcode-select --install)。" >&2
  exit 1
fi

echo "[1/5] 正在以 Release 模式编译 QiTower 与 qitower-hook (零第三方依赖 · 支持纯 CLT)..."
cd "${ROOT_DIR}"
swift build -c release --product QiTower
swift build -c release --product qitower-hook

BIN_DIR="$(swift build -c release --show-bin-path 2>/dev/null || true)"
for candidate in "${BIN_DIR}" "${ROOT_DIR}/.build/out/Products/Release" "${ROOT_DIR}/.build/release"; do
  if [[ -n "${candidate}" && -x "${candidate}/QiTower" && -x "${candidate}/qitower-hook" ]]; then
    BIN_DIR="${candidate}"
    break
  fi
done

APP_BIN="${BIN_DIR}/QiTower"
HOOK_BIN="${BIN_DIR}/qitower-hook"

if [[ ! -x "${APP_BIN}" || ! -x "${HOOK_BIN}" ]]; then
  echo "错误: 编译产物缺失 (${BIN_DIR})" >&2
  exit 1
fi

if [[ "${DO_SELF_TEST}" -eq 1 ]]; then
  echo "      正在运行内置内核自检 (qitower-hook self-test)..."
  "${HOOK_BIN}" self-test
fi

echo "[2/5] 正在组装 ${APP_BUNDLE} ..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${APP_BIN}" "${APP_BUNDLE}/Contents/MacOS/QiTower"
cp "${HOOK_BIN}" "${APP_BUNDLE}/Contents/MacOS/qitower-hook"
chmod +x "${APP_BUNDLE}/Contents/MacOS/QiTower" "${APP_BUNDLE}/Contents/MacOS/qitower-hook"
printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>炁塔 · QiTower</string>
  <key>CFBundleExecutable</key>
  <string>QiTower</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.qitower.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>QiTower</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticTermination</key>
  <false/>
  <key>NSSupportsSuddenTermination</key>
  <false/>
</dict>
</plist>
PLIST

echo "[3/5] 正在纯矢量绘制 AppIcon.icns ..."
ICONSET_DIR="${DIST_DIR}/AppIcon.iconset"
rm -rf "${ICONSET_DIR}"
mkdir -p "${ICONSET_DIR}"

swift - "${ICONSET_DIR}" <<'SWIFT' || true
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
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
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let bgRect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.18, yRadius: s * 0.18)
    NSColor(calibratedRed: 0.055, green: 0.063, blue: 0.086, alpha: 1.0).setFill()
    bgPath.fill()

    NSColor(calibratedRed: 0.96, green: 0.72, blue: 0.19, alpha: 1.0).setStroke()
    bgPath.lineWidth = max(2.0, s * 0.032)
    bgPath.stroke()

    let cx = s * 0.5
    let pagoda = NSBezierPath()
    pagoda.lineWidth = max(2.0, s * 0.055)
    pagoda.lineCapStyle = .square
    pagoda.move(to: NSPoint(x: cx, y: s * 0.78))
    pagoda.line(to: NSPoint(x: cx, y: s * 0.24))

    pagoda.move(to: NSPoint(x: cx - s * 0.16, y: s * 0.62))
    pagoda.line(to: NSPoint(x: cx, y: s * 0.72))
    pagoda.line(to: NSPoint(x: cx + s * 0.16, y: s * 0.62))

    pagoda.move(to: NSPoint(x: cx - s * 0.23, y: s * 0.46))
    pagoda.line(to: NSPoint(x: cx, y: s * 0.57))
    pagoda.line(to: NSPoint(x: cx + s * 0.23, y: s * 0.46))

    pagoda.move(to: NSPoint(x: cx - s * 0.29, y: s * 0.30))
    pagoda.line(to: NSPoint(x: cx, y: s * 0.42))
    pagoda.line(to: NSPoint(x: cx + s * 0.29, y: s * 0.30))
    pagoda.stroke()

    // Vermilion corner seal square
    let sealSize = s * 0.18
    let sealRect = NSRect(x: s * 0.68, y: s * 0.17, width: sealSize, height: sealSize)
    NSColor(calibratedRed: 0.90, green: 0.22, blue: 0.27, alpha: 1.0).setFill()
    NSBezierPath(roundedRect: sealRect, xRadius: s * 0.025, yRadius: s * 0.025).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for item in sizes {
    if let data = renderIcon(px: item.px) {
        let dest = URL(fileURLWithPath: outDir).appendingPathComponent(item.name)
        try? data.write(to: dest)
    }
}
SWIFT

if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" || true
fi
rm -rf "${ICONSET_DIR}"

echo "[4/5] 正在执行本地 Ad-hoc 代码签名..."
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ "${DO_INSTALL}" -eq 1 ]]; then
  echo "[5/5] 正在安装到 ${INSTALL_APP} 并链接 CLI..."
  if pgrep -x QiTower >/dev/null 2>&1; then
    echo "      检测到运行中的 QiTower，正在安全退出以完成热替换..."
    pkill -TERM -x QiTower || true
    sleep 1
  fi

  rm -rf "${INSTALL_APP}"
  cp -R "${APP_BUNDLE}" "${INSTALL_APP}"

  mkdir -p "${LOCAL_BIN_DIR}"
  ln -sf "${INSTALL_APP}/Contents/MacOS/qitower-hook" "${LOCAL_BIN_DIR}/qitower-hook"

  if [[ -w "/usr/local/bin" ]]; then
    ln -sf "${INSTALL_APP}/Contents/MacOS/qitower-hook" "/usr/local/bin/qitower-hook"
  fi

  if [[ "${DO_INSTALL_HOOKS}" -eq 1 ]]; then
    "${INSTALL_APP}/Contents/MacOS/qitower-hook" install --binary "${INSTALL_APP}/Contents/MacOS/qitower-hook"
  fi

  echo "安装完成:"
  echo "  App: ${INSTALL_APP}"
  echo "  CLI: ${LOCAL_BIN_DIR}/qitower-hook"
  echo "  提示: 可在菜单栏「阵法设置 -> 挂载 Claude Hook」或执行 qitower-hook install 启用符印审批。"

  if [[ "${DO_LAUNCH}" -eq 1 ]]; then
    open "${INSTALL_APP}"
  fi
else
  echo "[5/5] 打包完成 (未安装): ${APP_BUNDLE}"
fi
