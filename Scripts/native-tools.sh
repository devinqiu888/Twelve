#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
volume=/Volumes/External
tools="$volume/Twelve-Toolchains"
if [ ! -d "$tools" ] && [ -d "$volume/PartyPic-Toolchains" ]; then
    tools="$volume/PartyPic-Toolchains"
fi
external_mounted() {
    [ -d "$tools" ] && [ "$(stat -f %d "$volume")" != "$(stat -f %d /Volumes)" ]
}
host=${TWELVE_NATIVE_HOST:-${PARTYPIC_NATIVE_HOST:-auto}}
if [ "$host" = auto ]; then
    if external_mounted; then host=external; else host=local; fi
fi
case "$host" in
    external)
        external_mounted || { echo "External is not mounted or configured" >&2; exit 1; }
        android_studio="$volume/Android Studio.app"
        export ANDROID_HOME="$tools/Android/sdk" GRADLE_USER_HOME="$tools/Android/gradle"
        export ANDROID_USER_HOME="$tools/Android/user"
        export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd" ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
        studio="$volume/DevEco-Studio.app/Contents"
        if [ -d "$tools/HarmonyOS/DevEco-Studio.app/Contents/sdk" ]; then studio="$tools/HarmonyOS/DevEco-Studio.app/Contents"; fi
        cli="$tools/HarmonyOS/command-line-tools"
        export HVIGOR_USER_HOME="$tools/HarmonyOS/hvigor-home" npm_config_cache="$tools/HarmonyOS/npm-cache"
        ;;
    local)
        android_studio="/Applications/Android Studio.app"
        export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
        deveco_home=${TWELVE_DEVECO_HOME:-${PARTYPIC_DEVECO_HOME:-}}
        studio="${deveco_home:-/Applications/DevEco-Studio.app/Contents}"
        cli="$studio"
        if [ -z "$deveco_home" ] && [ -d "$HOME/Library/Huawei/command-line-tools/sdk" ]; then
            cli="$HOME/Library/Huawei/command-line-tools"
        fi
        ;;
    *) echo "TWELVE_NATIVE_HOST must be auto, external or local" >&2; exit 2 ;;
esac
mode=${1:-}
[ "$#" -eq 0 ] || shift
case "$mode" in
    android|adb|emulator)
        export ANDROID_SDK_ROOT="$ANDROID_HOME"
        case "$mode" in
            adb) exec "$ANDROID_HOME/platform-tools/adb" "$@" ;;
            emulator) exec "$ANDROID_HOME/emulator/emulator" "$@" ;;
        esac
        export JAVA_HOME="$android_studio/Contents/jbr/Contents/Home"
        cd "$root/Client/Android"
        exec ./gradlew "$@"
        ;;
    harmony|hdc)
        [ -d "$cli/sdk" ] || cli="$studio"
        cli=${TWELVE_HARMONY_CLI:-${PARTYPIC_HARMONY_CLI:-$cli}}
        export DEVECO_SDK_HOME="$cli/sdk"
        if [ "$mode" = hdc ]; then exec "$cli/sdk/default/openharmony/toolchains/hdc" "$@"; fi
        hvigor="$cli/bin/hvigorw"
        [ -x "$hvigor" ] || hvigor="$cli/tools/hvigor/bin/hvigorw"
        export PATH="$cli/bin:$cli/node/bin:$cli/tools/node/bin:$cli/tool/node/bin:$cli/sdk/default/openharmony/toolchains:$PATH"
        if [ -x "$studio/jbr/Contents/Home/bin/java" ]; then
            export JAVA_HOME="$studio/jbr/Contents/Home" PATH="$studio/jbr/Contents/Home/bin:$PATH"
        elif [ "$host" = external ]; then
            export JAVA_HOME="$android_studio/Contents/jbr/Contents/Home"
        fi
        cd "$root/Client/Harmony"
        exec "$hvigor" "$@"
        ;;
    harmony-instances)
        if [ "$host" = external ]; then set -- -instancePath "$tools/HarmonyOS/instances"; else set --; fi
        exec "$studio/tools/emulator/Emulator" -list -details "$@"
        ;;
    qa-temp)
        case "${1:-}" in Android|HarmonyOS) ;; *) exit 2 ;; esac
        dir=${TMPDIR:-/tmp}
        [ "$host" = local ] || dir="$tools/$1"
        mktemp -d "${dir%/}/member-qa-XXXXXXXX"
        ;;
    *) echo "Usage: sh Scripts/native-tools.sh android|adb|emulator|harmony|hdc|harmony-instances|qa-temp ..." >&2; exit 2 ;;
esac
