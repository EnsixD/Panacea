#!/bin/bash
# Обёртка над voxtype для пилюли: запись голоса и превращение его в текст,
# который voxtype сам вставляет в активное поле (wtype). Здесь только запуск и
# остановка записи да индикатор в острове, чтобы было видно, что идёт.
#
#   voxtype.sh start   -> начать запись (удержание кнопки/клавиши)
#   voxtype.sh stop    -> закончить: voxtype расшифрует и напечатает текст
#   voxtype.sh toggle  -> один раз старт, второй — стоп
#   voxtype.sh available -> yes|no, установлен ли voxtype
#
# Само распознавание, модель и вставка текста — на стороне voxtype. Клавишу
# (правый Alt) он слушает своим evdev-хоткеем; эта обёртка нужна кнопке в
# быстрых настройках и любому, кто хочет показать индикатор.

# PATH при запуске из оболочки бывает урезан — добавляем обычные места.
PATH="$PATH:/usr/bin:/usr/local/bin:$HOME/.local/bin:/bin:/opt/bin"
export PATH

CFG="$HOME/.config/panacea"
ipc() { qs -c "$CFG" ipc call pill "$@" >/dev/null 2>&1; }

find_vox() {
    local p
    p=$(command -v voxtype 2>/dev/null) && { printf '%s\n' "$p"; return 0; }
    for p in /usr/bin/voxtype /usr/local/bin/voxtype "$HOME/.local/bin/voxtype"; do
        [ -x "$p" ] && { printf '%s\n' "$p"; return 0; }
    done
    return 1
}

RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
STATE_FILE="$RUNTIME/voxtype/state"
PID_FILE="$RUNTIME/voxtype/pid"
state() { cat "$STATE_FILE" 2>/dev/null; }
daemon_alive() {
    local pid
    pid=$(cat "$PID_FILE" 2>/dev/null) || return 1
    [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null
}
fail() {
    ipc voxDone
    command -v notify-send >/dev/null && notify-send "Голосовой ввод" "$1"
    printf '%s\n' "$1" >&2
}

case "${1:-}" in
    available)
        find_vox >/dev/null 2>&1 && echo yes || echo no
        ;;
    start)
        VOX=$(find_vox) || { ipc voxUnavailable; exit 1; }
        # Не ставим новое нажатие в очередь за текущим распознаванием.
        exec 9>"$RUNTIME/panacea-voxtype.lock"
        flock -n 9 || exit 0
        [ "$(state)" = "transcribing" ] && exit 0
        if ! daemon_alive; then
            systemctl --user start voxtype 2>/dev/null || { fail "Не удалось запустить voxtype"; exit 1; }
            for ((i=0; i<100; i++)); do
                daemon_alive && break
                sleep 0.05
            done
            daemon_alive || { fail "voxtype не запустился"; exit 1; }
        fi
        if [ "$(state)" != "recording" ]; then
            "$VOX" record start >/dev/null 2>&1 || { fail "Не удалось начать запись"; exit 1; }
        fi
        # Команда отправляет сигнал и возвращается до фактического начала записи.
        for ((i=0; i<100; i++)); do
            if [ "$(state)" = "recording" ]; then ipc voxListening; exit 0; fi
            daemon_alive || break
            sleep 0.05
        done
        fail "voxtype не начал запись"
        exit 1
        ;;
    stop)
        VOX=$(find_vox) || { ipc voxUnavailable; exit 1; }
        exec 9>"$RUNTIME/panacea-voxtype.lock"
        flock -w 6 9 || exit 0
        # Отпускание может прийти после отклонённого нажатия.
        [ "$(state)" = "recording" ] || exit 0
        ipc voxTranscribing
        "$VOX" record stop >/dev/null 2>&1 || { fail "Не удалось остановить запись"; exit 1; }
        # Ждём настоящего завершения, а не фиксированное число секунд.
        # recording после SIGUSR2 допустим: демон обрабатывает сигнал асинхронно.
        while :; do
            s=$(state)
            case "$s" in
                idle) ipc voxDone; exit 0 ;;
                recording|transcribing) ;;
                *) fail "Потеряно состояние voxtype"; exit 1 ;;
            esac
            daemon_alive || { fail "voxtype остановился во время распознавания"; exit 1; }
            sleep 0.1
        done
        ;;
    toggle)
        VOX=$(find_vox) || { ipc voxUnavailable; exit 1; }
        if [ "$(state)" = "recording" ]; then exec "$0" stop; else exec "$0" start; fi
        ;;
    *)
        echo "usage: voxtype.sh start|stop|toggle|available" >&2
        exit 1
        ;;
esac
