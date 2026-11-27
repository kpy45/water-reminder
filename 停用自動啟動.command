#!/bin/zsh
set -e
LOGIN_PLIST="$HOME/Library/LaunchAgents/local.water-reminder.yushi.plist"
launchctl bootout "gui/$(id -u)/local.water-reminder.yushi" 2>/dev/null || true
if [[ -f "$LOGIN_PLIST" ]]; then
  rm "$LOGIN_PLIST"
fi
echo '已停止雨時並移除登入自動啟動設定。'
