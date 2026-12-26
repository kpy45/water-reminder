#!/bin/zsh
cd "${0:A:h}"
if [[ -x "/Applications/雨時.app/Contents/MacOS/WaterReminder" ]]; then
  exec open "/Applications/雨時.app"
fi
if [[ ! -d "build/雨時.app" ]]; then
  ./build.command || exit $?
fi
open "build/雨時.app"
