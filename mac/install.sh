#!/bin/bash
# Usage Dock macOS 설치:  curl -fsSL https://raw.githubusercontent.com/mun9769/UsageDock/main/mac/install.sh | bash
# 제거:                   curl -fsSL https://raw.githubusercontent.com/mun9769/UsageDock/main/mac/install.sh | bash -s -- --uninstall
set -euo pipefail
app_dir="$HOME/Applications"
app="$app_dir/UsageDock.app"
label="io.github.mun9769.usagedock"
agent="$HOME/Library/LaunchAgents/$label.plist"
zip_url="https://github.com/mun9769/UsageDock/raw/refs/heads/main/UsageDock-macOS.zip"

stop_running() {
    pkill -x UsageDock 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x UsageDock >/dev/null || return 0; sleep 0.3; done
}

if [ "${1:-}" = "--uninstall" ]; then
    stop_running
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    rm -f "$agent"
    rm -rf "$app"
    echo "Usage Dock을 제거했습니다. 설정은 ~/Library/Application Support/UsageDock 에 남아 있습니다."
    exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if [ -n "${USAGEDOCK_ZIP:-}" ]; then
    cp "$USAGEDOCK_ZIP" "$tmp/UsageDock.zip"
else
    curl -fsSL "$zip_url" -o "$tmp/UsageDock.zip"
fi
ditto -x -k "$tmp/UsageDock.zip" "$tmp/unpacked"

stop_running
mkdir -p "$app_dir"
rm -rf "$app"
ditto "$tmp/unpacked/UsageDock.app" "$app"
xattr -dr com.apple.quarantine "$app" 2>/dev/null || true

# 다음 로그인 때 자동으로 시작한다.
mkdir -p "$(dirname "$agent")"
cat > "$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>$app</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST

open "$app"
echo "설치했습니다: $app"
echo "메뉴 막대 오른쪽의 초록·주황 막대 아이콘이 Usage Dock입니다."
