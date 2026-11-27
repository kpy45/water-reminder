#!/bin/zsh
cd "${0:A:h}"
if [[ ! -d "build/雨時.app" ]]; then
  ./build.command || exit $?
fi
open "build/雨時.app"
