#!/usr/bin/env bash
# Пересобирает ~/.config/hypr/lua/gestures_data.lua из settings.json и просит
# Hyprland перечитать конфиг. Сами жесты вешает hypr/lua/input.lua.
#
# Ключи: gesturesEnabled, gesturesInvert, gesture_<слот>. Значения сверяются
# со списком допустимых: в Lua уходит только то, что input.lua умеет.
set -uo pipefail

cfg="$HOME/.config/panacea/settings.json"
out="$HOME/.config/hypr/lua/gestures_data.lua"
[ -f "$cfg" ] && command -v jq >/dev/null 2>&1 || exit 1

# Горизонталь — только встроенные действия, которые едут за пальцами
horizontal="none workspace move"
single="none overview launchpad showdesktop launcher controls notifications scratchpad close fullscreen float"

# слот:значение по умолчанию:допустимые
slots=(
    "swipe3h:workspace:$horizontal"
    "swipe3u:fullscreen:$single"
    "swipe3d:close:$single"
    "swipe4h:move:$horizontal"
    "swipe4u:none:$single"
    "swipe4d:float:$single"
    "pinchIn:launchpad:$single"
    "pinchOut:showdesktop:$single"
)

# `//` в jq считает false пустым значением, поэтому булевы читаем через has()
bool() { jq -r --arg k "$1" --argjson d "$2" 'if has($k) and (.[$k] | type) == "boolean" then .[$k] else $d end' "$cfg"; }

enabled=$(bool gesturesEnabled true)
invert=$(bool gesturesInvert false)
launchpad=$(bool featLaunchpad true)

mkdir -p "$(dirname "$out")"
tmp=$(mktemp "$out.XXXXXX")
trap 'rm -f "$tmp"' EXIT

{
    echo "-- Файл создаётся автоматически настройками Panacea (Super+I -> Жесты)."
    echo "-- Правки руками будут затёрты при следующем изменении жестов."
    echo "return {"
    echo "    enabled = $enabled,"
    echo "    invert = $invert,"
    echo "    launchpad = $launchpad,"
    echo "    slots = {"
    for s in "${slots[@]}"; do
        name=${s%%:*}; rest=${s#*:}; def=${rest%%:*}; allowed=" ${rest#*:} "
        val=$(jq -r --arg k "gesture_$name" '.[$k] // empty | strings' "$cfg")
        case "$allowed" in *" $val "*) ;; *) val=$def ;; esac
        [ -n "$val" ] || val=$def
        echo "        $name = \"$val\","
    done
    echo "    },"
    echo "}"
} > "$tmp"
mv -f "$tmp" "$out"

if [ "${PANACEA_DRYRUN:-0}" != "1" ] && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    hyprctl reload >/dev/null 2>&1 || true
fi
