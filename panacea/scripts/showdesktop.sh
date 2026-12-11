#!/bin/sh
# «Показать рабочий стол», как на macOS: убирает все окна текущего стола,
# второй вызов возвращает их на место.
#
#   showdesktop.sh          переключить
#   showdesktop.sh spread   жест «разведение четырьмя пальцами»: сперва
#                           закрывает открытый оверлей Panacea (Launchpad,
#                           обзор, пилюлю), и только если закрывать нечего —
#                           переключает рабочий стол. Так тот же жест, что
#                           на Mac закрывает Launchpad, закрывает его и тут.
#
# Окна прячутся на свой специальный стол для каждого обычного стола
# (special:desktop-<id>), поэтому столы друг другу не мешают, а вернуть окна
# можно и после перезагрузки конфига: всё состояние живёт в самом Hyprland.

if [ "$1" = "spread" ]; then
    res=$(qs -c "$HOME/.config/panacea" ipc call pill smartClose 2>/dev/null)
    [ "$res" = "closed_overlay" ] && exit 0
fi

command -v jq >/dev/null 2>&1 || exit 1

ws=$(hyprctl activeworkspace -j | jq -r '.id')
# Спецстол или что-то пошло не так — прятать нечего
case "$ws" in ''|null|-*) exit 0 ;; esac
hidden="special:desktop-$ws"

# Новый парсер конфига принимает только Lua-форму диспетчеров, а старый —
# только прежнюю; оба при отказе выходят с нулевым кодом, поэтому смотрим на
# ответ (как в focusapp.sh).
move() { # move <адрес> <стол>
    case "$2" in
        special:*) lua_ws="\"$2\"" ;;
        *)         lua_ws="$2" ;;
    esac
    out=$(hyprctl dispatch "hl.dsp.window.move({ workspace = $lua_ws, follow = false, window = \"address:$1\" })" 2>&1)
    case "$out" in
        ok*) ;;
        *) hyprctl dispatch movetoworkspacesilent "$2,address:$1" >/dev/null 2>&1 ;;
    esac
}

clients=$(hyprctl clients -j)
back=$(printf '%s' "$clients" | jq -r --arg h "$hidden" '.[] | select(.workspace.name == $h) | .address')

if [ -n "$back" ]; then
    # Окна спрятаны — возвращаем
    for a in $back; do move "$a" "$ws"; done
else
    # Прячем всё, что стоит на текущем столе
    for a in $(printf '%s' "$clients" | jq -r --argjson w "$ws" '.[] | select(.workspace.id == $w) | .address'); do
        move "$a" "$hidden"
    done
fi
