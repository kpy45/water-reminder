#!/bin/zsh
set -e
cd "${0:A:h}"
APP_EXECUTABLE="/Applications/雨時.app/Contents/MacOS/WaterReminder"
if [[ ! -x "$APP_EXECUTABLE" ]]; then
  APP_EXECUTABLE="$PWD/build/雨時.app/Contents/MacOS/WaterReminder"
  [[ -x "$APP_EXECUTABLE" ]] || ./build.command
fi
LOGIN_PLIST="$HOME/Library/LaunchAgents/local.water-reminder.yushi.plist"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
# 用 plistlib 正確處理路徑中的空白、中文與 XML 特殊字元。
APP_EXECUTABLE="$APP_EXECUTABLE" LOGIN_PLIST="$LOGIN_PLIST" /usr/bin/python3 - <<'PYTHON'
import os, plistlib
from pathlib import Path
home = Path.home()
config = {
    "Label": "local.water-reminder.yushi",
    "ProgramArguments": [os.environ["APP_EXECUTABLE"]],
    "RunAtLoad": True, "KeepAlive": False,
    "LimitLoadToSessionType": "Aqua", "ProcessType": "Interactive",
    "StandardOutPath": str(home / "Library/Logs/WaterReminder.log"),
    "StandardErrorPath": str(home / "Library/Logs/WaterReminder.log"),
}
with open(os.environ["LOGIN_PLIST"], "wb") as f:
    plistlib.dump(config, f)
PYTHON
launchctl bootout "gui/$(id -u)/local.water-reminder.yushi" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$LOGIN_PLIST"
echo '已啟用雨時登入自動啟動。移動雨時.app 後請重新執行本腳本。'
