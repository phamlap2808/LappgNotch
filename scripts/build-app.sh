#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Đóng gói dist/LappgNotch.app. Đặt SIGN_IDENTITY để chọn chứng chỉ ký ("-" là ký ad-hoc).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product LappgNotch
bin="$(swift build -c release --show-bin-path)"
app="dist/LappgNotch.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/LappgNotch" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"

# Chữ ký ổn định giúp macOS nhớ quyền Full Disk Access sau mỗi lần build.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
fi
# Quyền vị trí: macOS chỉ cho xem tên Wi-Fi khi có nó.
codesign --force --options runtime --entitlements Resources/LappgNotch.entitlements --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Đã tạo $app"
