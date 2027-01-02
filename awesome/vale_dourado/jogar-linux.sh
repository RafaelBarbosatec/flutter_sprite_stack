#!/bin/sh
set -eu
cd "$(dirname "$0")"
export FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=enable-flutter-gpu
if [ -x ./vale_dourado ]; then exec ./vale_dourado; fi
flutter build linux --profile
exec build/linux/x64/profile/bundle/vale_dourado
