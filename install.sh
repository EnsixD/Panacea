#!/usr/bin/env bash
# Panacea dotfiles installer.
#
# Installs everything: the Quickshell pill, the Hyprland Lua config, the
# terminals, the shell, fastfetch — the whole rice. Nothing is optional here;
# for a pick-and-choose install the pieces are gated inside the shell itself.
#
#   ./install.sh              install everything
#   ./install.sh --no-deps    skip the package step (configs only)
#   ./install.sh --no-backup  replace configs in place, don't keep *.bak copies
#   ./install.sh --no-sddm    don't touch the SDDM login theme
#   ./install.sh --no-grub    don't touch the GRUB boot theme
#   ./install.sh --yes        answer yes to every prompt
#   ./install.sh --print-missing   only name the packages that are absent
#   ./install.sh --print-obsolete  only name the ones no longer used
#
# Whatever already sits at a destination is moved to <name>.bak-<timestamp>
# beside it — nothing is deleted.

set -uo pipefail

SRC="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
CONF="${XDG_CONFIG_HOME:-$HOME/.config}"

# sudo, который никогда не тратит попытки ввода пароля впустую.
#
# Установщик запускают двумя способами: руками из терминала и обновлением
# из панели. Во втором случае терминала нет вовсе, и sudo, пытаясь спросить
# пароль, читает пустоту, считает её неверным паролем и отвечает «Sorry,
# try again». Три таких подряд — и sudo блокирует пользователя на несколько
# минут по всей системе, хотя человек ничего не вводил.
#
# Поэтому: есть терминал — спрашиваем как обычно; нет — работаем только
# там, где права и так есть (-n), а иначе тихо отступаем. Пропущенный шаг
# честнее заблокированного sudo: его можно доделать, запустив установщик
# руками, а разблокировать приходится ожиданием.
if [ -t 0 ]; then SUDO="sudo"; else SUDO="sudo -n"; fi


DO_DEPS=1
# Только назвать, чего не хватает, и выйти — ничего не ставя и не копируя.
# Этим пользуется update.sh: список зависимостей должен жить в одном месте,
# а не расходиться двумя копиями.
PRINT_MISSING=0
PRINT_OBSOLETE=0
DO_SDDM=1
DO_GRUB=1
# Обновлению и проверкам это не нужно: службы уже включены, обои уже скачаны,
# а перезапуск оболочки в песочнице убил бы рабочую.
DO_SERVICES=1
DO_WALLS=1
DO_RESTART=1
# Сохранять ли заменяемое в <имя>.bak-<время>. На первой, ручной установке —
# да: это единственная страховка, если под конфигом лежало чужое. При
# обновлении — нет: своё уже унесено в сторону через KEEP, а всё остальное это
# ровно те же файлы репозитория, и каждый апдейт плодил бы каталоги-двойники в
# ~/.config. update.sh зовёт установщик с --no-backup.
DO_BACKUP=1
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        --no-deps) DO_DEPS=0 ;;
        --no-backup) DO_BACKUP=0 ;;
        --no-sddm) DO_SDDM=0 ;;
        --no-grub) DO_GRUB=0 ;;
        --no-services) DO_SERVICES=0 ;;
        --no-wallpapers) DO_WALLS=0 ;;
        --no-restart) DO_RESTART=0 ;;
        --yes|-y)  ASSUME_YES=1 ;;
        --print-missing) PRINT_MISSING=1 ;;
        --print-obsolete) PRINT_OBSOLETE=1 ;;
        --help|-h) sed -n '2,13p' "$0"; exit 0 ;;
        *) echo "unknown flag: $arg" >&2; exit 1 ;;
    esac
done

# ---------------------------------------------------------------- presentation
if [ -t 1 ]; then
    B=$'\e[1m'; DIM=$'\e[2m'; OK=$'\e[32m'; WARN=$'\e[33m'; ERR=$'\e[31m'; N=$'\e[0m'
else
    B=""; DIM=""; OK=""; WARN=""; ERR=""; N=""
fi
step() { printf '\n%s▍ %s%s\n' "$B" "$*" "$N"; }
ok()   { printf '  %s✓%s %s\n' "$OK" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$WARN" "$N" "$*"; }
die()  { printf '\n%sError:%s %s\n' "$ERR" "$N" "$*" >&2; exit 1; }

ask() {  # ask "question" -> 0 for yes
    [ "$ASSUME_YES" = "1" ] && return 0
    printf '%s%s [y/N]%s ' "$B" "$1" "$N"
    read -r a; case "${a,,}" in y|yes) return 0 ;; *) return 1 ;; esac
}

# ------------------------------------------------------------------ dependencies
# binary|package|what it is for
DEPS=(
    "Hyprland|hyprland|the compositor"
    "qs|quickshell|the pill (AUR)"
    "fish|fish|the shell"
    "foot|foot|terminal"
    "hyprpaper|hyprpaper|wallpaper"
    "hyprsunset|hyprsunset|night colour temperature on Hyprland"
    "wlsunset|wlsunset|night colour temperature on niri"
    # Не ради самой программы — она даже не запускается, и её конфига здесь
    # нет. Пакет кладёт /etc/pam.d/swaylock, а это профиль, которым проверяют
    # пароль экран блокировки и хранилище паролей: без него ни то, ни другое
    # не открывается.
    "swaylock|swaylock|the PAM profile the lock screen and the vault use"
    "jq|jq|JSON in the scripts"
    "wl-copy|wl-clipboard|clipboard access"
    "cliphist|cliphist|clipboard history"
    "grim|grim|screenshots"
    "slurp|slurp|region select"
    "ffmpeg|ffmpeg|media player, trimming, thumbnails"
    "wf-recorder|wf-recorder|screen recording"
    "tesseract|tesseract|OCR text extraction from screenshots"
    # Голос в текст по правому Alt. voxtype — офлайн push-to-talk демон, wtype
    # печатает распознанное в активное поле (виртуальная клавиатура Wayland).
    "voxtype|voxtype-bin|voice-to-text (push-to-talk, offline)"
    "wtype|wtype|typing recognised voice into the focused field"
    "brightnessctl|brightnessctl|brightness keys"
    # На настольной машине внутренней матрицы нет, и яркость монитора идёт по
    # DDC/CI поверх I2C — без ddcutil ползунок яркости показать не из чего.
    "ddcutil|ddcutil|monitor brightness on a desktop"
    "playerctl|playerctl|media keys"
    "wpctl|wireplumber|audio control"
    # Всё, на что опирается config.fish. Без них оболочка запустится, но
    # человек получит голый fish вместо описанного в конфиге: алиасы там
    # стоят под `type -q`, и молча пропускаются вместе с недостающей
    # программой — со стороны это выглядит как «алиасы не поставились».
    "eza|eza|ls replacement"
    "zoxide|zoxide|smarter cd"
    "bat|bat|cat with syntax highlighting"
    "fastfetch|fastfetch|system summary, its config ships with the shell"
    # Super + Shift + E из списка сочетаний: без него биндинг открывал бы
    # пустой терминал. Браузер и заметки сюда не входят нарочно — это выбор
    # человека, а не часть оболочки
    "yazi|yazi|files in the terminal"
    "python3|python|helper scripts"
    "rfkill|util-linux|Bluetooth soft-unblock"
    "openssl|openssl|encrypting the password vault"
    "xdg-open|xdg-utils|opening files and links from the pill"
    "gio|glib2|trash and launching desktop entries"
    "upower|upower|battery state and the battery page"
    "lsblk|util-linux|disks and removable media in the file manager"
    "cava|cava|the audio spectrum in the pill"
    "mpvpaper|mpvpaper|live video wallpapers (AUR)"
    "curl|curl|downloading the wallpaper pack"
    "file|file|sanity-checking downloaded wallpapers"
    # обновление оболочки из репозитория и сведения о железе на вкладке System
    "git|git|updating the shell from the repository"
    "lspci|pciutils|naming the graphics card on the System page"
    "timedatectl|systemd|time zone and clock on the Clock & Date page"
)
FILE_DEPS=(
    "/usr/lib/qt6/qml/QtWebEngine/qmldir|qt6-webengine|embedded AI websites"
    "/usr/lib/qt6/qml/QtMultimedia/qmldir|qt6-multimedia|video playback"
    "/usr/lib/qt6/qml/QtQuick/Controls/qmldir|qt6-declarative|UI controls"
    # MultiEffect — скруглённые маски превью обоев и макетов настроек,
    # Shapes — вогнутые уголки примыкания острова на макетах
    "/usr/lib/qt6/qml/QtQuick/Effects/qmldir|qt6-declarative|rounded image masks"
    "/usr/lib/qt6/qml/QtQuick/Shapes/qmldir|qt6-declarative|island notch corners"
)
EXTRA_PKGS=(
            # Питание: TLP экономит батарею заметно лучше power-profiles-daemon
            # (порог заряда, ASPM, runtime PM, Wi-Fi, звук), а tlp-pd отдаёт
            # тот же D-Bus API net.hadess.PowerProfiles — переключатель
            # профилей в быстрых настройках работает без изменений.
            tlp tlp-pd tesseract-data-eng tesseract-data-rus
            bluez bluez-utils iwd cava pipewire-audio
            ttf-jetbrains-mono-nerd papirus-icon-theme
            # Эмодзи и всё остальное, чего нет в Nerd Font. Без них система
            # рисует пустые прямоугольники везде, где такие символы
            # встречаются, — в названиях каналов Discord, в заголовках писем,
            # в чужих никах. Выглядит как поломка приложения, хотя не хватает
            # всего лишь шрифта.
            #
            # Одними эмодзи дело не ограничивается: базовый noto-fonts, cjk и
            # extra закрывают иероглифы, редкие символы и ту половину Unicode,
            # которая всплывает в чужих именах. Ставится один раз и снимает
            # целый класс «непонятных квадратиков».
            noto-fonts noto-fonts-emoji noto-fonts-cjk noto-fonts-extra
            # курсор: чёрный, без обводки и теней — под тёмную оболочку
            bibata-cursor-theme-bin
            # носители в проводнике: udisks2 монтирует, udiskie делает это
            # автоматически при подключении — без него раздел «Съёмные»
            # появится только после ручного монтирования
            udisks2 udiskie
            # телефоны по MTP: без gvfs они не монтируются и раздел
            # «Съёмные» их не увидит
            gvfs gvfs-mtp
            # необязательные: без них импорт паролей из браузеров просто
            # пропускает соответствующее семейство, всё остальное работает
            python-secretstorage python-cryptography
            # дуалбут: GRUB найдёт Windows и другие системы только с ним
            os-prober)
FONT_PKG="ttf-jetbrains-mono-nerd"

# Пакеты, которые Panacea ставила раньше и больше не использует. Установщик
# их не трогает: человек мог поставить waybar или tofi для себя, и удалять
# чужое за него — не дело обновления. Оно только называет их, а решает он.
#
# Формат: пакет|версия, в которой он перестал быть нужен. Версия — не
# украшение: список имеет смысл, только пока есть копии старше неё, а потом
# сам превращается в тот же мусор, ради уборки которого заведён. Чтобы это
# не держалось на чьей-то памяти, panacea/scripts/check.sh сверяет её с
# текущей версией оболочки и напоминает выкинуть просроченное.
OBSOLETE_PKGS=(
    # режим энергосбережения больше не подменяет оболочку вторым набором
    # панелей — пилюля остаётся и просто гасит эффекты
    "waybar|1.0.7"
    "wob|1.0.7"
    "tofi|1.0.7"
    # экран блокировки давно свой, на quickshell (lock.qml)
    "hyprlock|1.0.7"
)

# ------------------------------------------------------------------- distro detection
detect_distro() {
    DISTRO="unknown"
    PKG_MGR="unknown"

    if [ -f /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        DISTRO="${ID:-unknown}"
        DISTRO_LIKE="${ID_LIKE:-}"
    fi

    if command -v pacman >/dev/null 2>&1; then
        PKG_MGR="pacman"
        [ "$DISTRO" = "unknown" ] && DISTRO="arch"
    elif command -v apt-get >/dev/null 2>&1 || command -v apt >/dev/null 2>&1; then
        PKG_MGR="apt"
        [ "$DISTRO" = "unknown" ] && DISTRO="debian"
    elif command -v dnf >/dev/null 2>&1; then
        PKG_MGR="dnf"
        [ "$DISTRO" = "unknown" ] && DISTRO="fedora"
    elif command -v zypper >/dev/null 2>&1; then
        PKG_MGR="zypper"
        [ "$DISTRO" = "unknown" ] && DISTRO="opensuse"
    elif command -v apk >/dev/null 2>&1; then
        PKG_MGR="apk"
        [ "$DISTRO" = "unknown" ] && DISTRO="alpine"
    elif command -v xbps-install >/dev/null 2>&1; then
        PKG_MGR="xbps"
        [ "$DISTRO" = "unknown" ] && DISTRO="void"
    fi
}

# ------------------------------------------------------------------- drivers
detect_drivers() {
    DRIVERS=()
    DRIVER_NOTES=()

    local cpu; cpu=$(grep -m1 '^vendor_id' /proc/cpuinfo | cut -d: -f2 | tr -d ' ')
    case "$cpu" in
        AuthenticAMD) DRIVERS+=(amd-ucode);   DRIVER_NOTES+=("amd-ucode — AMD CPU microcode") ;;
        GenuineIntel) DRIVERS+=(intel-ucode); DRIVER_NOTES+=("intel-ucode — Intel CPU microcode") ;;
    esac

    local gpus; gpus=$(lspci -nn 2>/dev/null | grep -iE 'vga|3d controller|display controller')

    if printf '%s' "$gpus" | grep -q '\[1002:'; then
        DRIVERS+=(mesa vulkan-radeon libva-mesa-driver)
        DRIVER_NOTES+=("mesa, vulkan-radeon, libva-mesa-driver — AMD graphics")
    fi
    if printf '%s' "$gpus" | grep -q '\[8086:'; then
        DRIVERS+=(mesa vulkan-intel intel-media-driver)
        DRIVER_NOTES+=("mesa, vulkan-intel, intel-media-driver — Intel graphics")
    fi
    if printf '%s' "$gpus" | grep -q '\[10de:'; then
        if [ "$PKG_MGR" = "pacman" ]; then
            local k
            for k in linux linux-lts linux-zen linux-hardened; do
                pacman -Qq "$k" >/dev/null 2>&1 && DRIVERS+=("$k-headers")
            done
            DRIVER_NOTES+=("kernel headers — needed to build the driver module")

            if printf '%s' "$gpus" | grep -qiE 'rtx|gtx 16'; then
                DRIVERS+=(nvidia-open-dkms nvidia-utils egl-wayland)
                DRIVER_NOTES+=("nvidia-open-dkms, nvidia-utils, egl-wayland — Nvidia graphics (Turing and newer)")
            else
                DRIVERS+=(nvidia-dkms nvidia-utils egl-wayland)
                DRIVER_NOTES+=("nvidia-dkms, nvidia-utils, egl-wayland — Nvidia graphics (pre-Turing)")
            fi
        else
            DRIVER_NOTES+=("Nvidia graphics drivers")
        fi
    fi
}

install_drivers() {
    detect_distro
    detect_drivers
    if [ "${#DRIVERS[@]}" -eq 0 ] && [ "${#DRIVER_NOTES[@]}" -eq 0 ]; then
        warn "could not tell what hardware this is — skipping drivers"
        return
    fi
    printf '  found:\n'
    printf '    %s\n' "${DRIVER_NOTES[@]}"
    ask "Install graphics & microcode drivers?" || { ok "drivers skipped"; return; }

    local gpus; gpus=$(lspci -nn 2>/dev/null | grep -iE 'vga|3d controller|display controller')

    case "$PKG_MGR" in
        pacman)
            local uniq; mapfile -t uniq < <(printf '%s\n' "${DRIVERS[@]}" | sort -u)
            $SUDO pacman -S --needed "${uniq[@]}" || { warn "driver install failed"; return; }
            ;;
        apt)
            if printf '%s' "$gpus" | grep -q '\[10de:'; then
                $SUDO ubuntu-drivers install 2>/dev/null || $SUDO apt-get install -y nvidia-driver-550 2>/dev/null || true
            elif printf '%s' "$gpus" | grep -q '\[1002:'; then
                $SUDO apt-get install -y mesa-vulkan-drivers libgl1-mesa-dri 2>/dev/null || true
            elif printf '%s' "$gpus" | grep -q '\[8086:'; then
                $SUDO apt-get install -y mesa-vulkan-drivers intel-media-va-driver 2>/dev/null || true
            fi
            $SUDO apt-get install -y intel-microcode amd64-microcode 2>/dev/null || true
            ;;
        dnf)
            if printf '%s' "$gpus" | grep -q '\[10de:'; then
                $SUDO dnf install -y akmod-nvidia xorg-x11-drv-nvidia-cuda 2>/dev/null || true
            elif printf '%s' "$gpus" | grep -q '\[1002:'; then
                $SUDO dnf install -y mesa-dri-drivers mesa-vulkan-drivers 2>/dev/null || true
            elif printf '%s' "$gpus" | grep -q '\[8086:'; then
                $SUDO dnf install -y mesa-dri-drivers mesa-vulkan-drivers intel-media-driver 2>/dev/null || true
            fi
            $SUDO dnf install -y microcode_ctl 2>/dev/null || true
            ;;
        *)
            ok "drivers skipped for $DISTRO"
            return
            ;;
    esac
    ok "drivers in place"

    # Nvidia Wayland setup
    if printf '%s' "$gpus" | grep -q '\[10de:'; then
        printf 'options nvidia_drm modeset=1\n' | $SUDO tee /etc/modprobe.d/nvidia-panacea.conf >/dev/null
        if command -v dkms >/dev/null 2>&1; then $SUDO dkms autoinstall >/dev/null 2>&1 || true; fi
        if command -v mkinitcpio >/dev/null 2>&1; then $SUDO mkinitcpio -P >/dev/null 2>&1 || true; fi
        if command -v update-initramfs >/dev/null 2>&1; then $SUDO update-initramfs -u >/dev/null 2>&1 || true; fi
        if command -v dracut >/dev/null 2>&1; then $SUDO dracut --force >/dev/null 2>&1 || true; fi
        ok "Nvidia DRM modeset configured"
    fi
}

MISSING=()
check_deps() {
    detect_distro
    for row in "${DEPS[@]}"; do
        IFS='|' read -r bin pkg why <<<"$row"
        if command -v "$bin" >/dev/null 2>&1; then ok "$bin"
        else warn "missing $bin — $why"; MISSING+=("$pkg"); fi
    done
    for row in "${FILE_DEPS[@]}"; do
        IFS='|' read -r path pkg why <<<"$row"
        if [ -e "$path" ]; then ok "$pkg"
        else warn "missing $pkg — $why"; MISSING+=("$pkg"); fi
    done
    if fc-list 2>/dev/null | grep -i "JetBrainsMono.*Nerd" >/dev/null; then ok "JetBrainsMono Nerd Font"
    else warn "missing the Nerd Font — every icon is a glyph"; MISSING+=("$FONT_PKG"); fi
    if [ "$PKG_MGR" = "pacman" ]; then
        MISSING+=("${EXTRA_PKGS[@]}")
    fi
}

aur_helper() {
    for h in yay paru pikaur; do command -v "$h" >/dev/null 2>&1 && { echo "$h"; return; }; done
}

install_aur_helper() {
    ask "quickshell и ещё пара пакетов живут в AUR, а помощника в системе нет. Собрать yay?" || return 1

    $SUDO pacman -S --needed --noconfirm base-devel git >/dev/null 2>&1 || {
        warn "could not install base-devel and git — yay needs both"; return 1; }

    local tmp; tmp="$(mktemp -d)" || return 1
    (
        cd "$tmp" || exit 1
        git clone -q --depth 1 https://aur.archlinux.org/yay-bin.git || exit 1
        cd yay-bin || exit 1
        makepkg -si --noconfirm
    ) >/dev/null 2>&1
    local rc=$?
    rm -rf "$tmp"

    if [ $rc -eq 0 ] && command -v yay >/dev/null 2>&1; then
        ok "yay built and installed"; return 0
    fi
    warn "could not build yay — install it by hand, then rerun"
    return 1
}

check_aur_helper() {
    local h; h=$(aur_helper)
    if [ -n "$h" ]; then
        ok "AUR helper: $h — skipping"
        return 0
    fi
    install_aur_helper || warn "no AUR helper — packages from the AUR will be skipped"
}

# ------------------------------------------------------------------- standalone helpers
ensure_nerd_font() {
    if fc-list 2>/dev/null | grep -i "JetBrainsMono.*Nerd" >/dev/null; then
        ok "JetBrainsMono Nerd Font present"
        return 0
    fi
    step "Installing JetBrains Mono Nerd Font..."
    local font_dir="$HOME/.local/share/fonts/JetBrainsMono"
    mkdir -p "$font_dir"
    if command -v curl >/dev/null 2>&1; then
        local tmp_font; tmp_font="$(mktemp -d)"
        if curl -sL "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz" -o "$tmp_font/jb.tar.xz"; then
            tar -xf "$tmp_font/jb.tar.xz" -C "$font_dir" 2>/dev/null
            fc-cache -f "$font_dir" >/dev/null 2>&1 || true
            rm -rf "$tmp_font"
            ok "JetBrains Mono Nerd Font installed to ~/.local/share/fonts"
            return 0
        fi
        rm -rf "$tmp_font"
    fi
    warn "could not download JetBrains Mono Nerd Font"
    return 1
}

ensure_yazi() {
    command -v yazi >/dev/null 2>&1 && return 0
    step "Installing Yazi (file manager for terminal)..."
    mkdir -p "$HOME/.local/bin"
    local tmp_yazi; tmp_yazi="$(mktemp -d)"
    if curl -sL "https://github.com/sxyazi/yazi/releases/latest/download/yazi-x86_64-unknown-linux-musl.zip" -o "$tmp_yazi/yazi.zip" 2>/dev/null; then
        if command -v unzip >/dev/null 2>&1; then
            unzip -q "$tmp_yazi/yazi.zip" -d "$tmp_yazi"
            cp "$tmp_yazi"/yazi-*/yazi "$HOME/.local/bin/" 2>/dev/null || cp "$tmp_yazi"/yazi "$HOME/.local/bin/" 2>/dev/null
            chmod +x "$HOME/.local/bin/yazi"
            ok "Yazi installed to ~/.local/bin/yazi"
        fi
    fi
    rm -rf "$tmp_yazi"
}

ensure_bat_symlink() {
    if ! command -v bat >/dev/null 2>&1 && command -v batcat >/dev/null 2>&1; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
        ok "bat alias linked to batcat"
    fi
}

ensure_bibata_cursor() {
    local icon_dir="$HOME/.local/share/icons/Bibata-Modern-Classic"
    [ -d "$icon_dir" ] || [ -d "/usr/share/icons/Bibata-Modern-Classic" ] && return 0
    mkdir -p "$HOME/.local/share/icons"
    local tmp_cur; tmp_cur="$(mktemp -d)"
    if curl -sL "https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Classic.tar.xz" -o "$tmp_cur/bibata.tar.xz" 2>/dev/null; then
        tar -xf "$tmp_cur/bibata.tar.xz" -C "$HOME/.local/share/icons/" 2>/dev/null
        ok "Bibata Modern Classic cursor installed"
    fi
    rm -rf "$tmp_cur"
}

ensure_quickshell() {
    command -v qs >/dev/null 2>&1 || command -v quickshell >/dev/null 2>&1 && return 0
    step "Installing Quickshell..."
    if [ "$PKG_MGR" = "apt" ]; then
        local qt_dir="$HOME/Qt/6.7.3/gcc_64"
        if [ ! -d "$qt_dir" ]; then
            step "Installing Qt 6.7.3 via aqtinstall for Quickshell..."
            pip3 install --quiet --break-system-packages aqtinstall 2>/dev/null || pip install --quiet aqtinstall 2>/dev/null || true
            python3 -m aqt install-qt linux desktop 6.7.3 linux_gcc_64 -O "$HOME/Qt" -m qtshadertools qtmultimedia >/dev/null 2>&1 || true
        fi
        if [ -d "$qt_dir" ]; then
            local build_tmp; build_tmp="$(mktemp -d)"
            (
                cd "$build_tmp" || exit 1
                git clone --depth 1 -q https://github.com/quickshell-mirror/quickshell.git || exit 1
                cd quickshell || exit 1
                cmake -GNinja -B build -DCMAKE_BUILD_TYPE=Release \
                  -DCMAKE_PREFIX_PATH="$qt_dir" \
                  -DCMAKE_CXX_COMPILER=clang++ \
                  -DCRASH_HANDLER=OFF -DX11=OFF -DI3=OFF -DI3_IPC=OFF \
                  -DSERVICE_PAM=ON -DSERVICE_POLKIT=ON -DSCREENCOPY=ON \
                  -DNO_PCH=ON \
                  -DINSTALL_QMLDIR="$qt_dir/qml" >/dev/null 2>&1 || exit 1
                cmake --build build >/dev/null 2>&1 || exit 1
                $SUDO cmake --install build >/dev/null 2>&1 || exit 1
            )
            rm -rf "$build_tmp"
            if command -v qs >/dev/null 2>&1 || command -v quickshell >/dev/null 2>&1; then
                ok "Quickshell built and installed successfully"
                return 0
            fi
        fi
    fi
    warn "Quickshell not found — see docs/other-distros.md for instructions"
    return 1
}

# ------------------------------------------------------------------- distro package installers
install_deps_arch() {
    local uniq; mapfile -t uniq < <(printf '%s\n' "${MISSING[@]}" | sort -u)
    local repo=() aur=()
    for p in "${uniq[@]}"; do
        if pacman -Si "$p" >/dev/null 2>&1; then repo+=("$p"); else aur+=("$p"); fi
    done
    # tlp-pd конфликтует с power-profiles-daemon: pacman спросит про замену,
    # а ответ по умолчанию «нет» сорвёт всю установку. Убираем его заранее.
    if printf '%s\n' "${repo[@]}" | grep -qx tlp-pd \
        && pacman -Q power-profiles-daemon >/dev/null 2>&1; then
        $SUDO systemctl disable --now power-profiles-daemon.service >/dev/null 2>&1 || true
        $SUDO pacman -Rdd --noconfirm power-profiles-daemon >/dev/null 2>&1 \
            && ok "power-profiles-daemon replaced by TLP"
    fi
    if [ ${#repo[@]} -gt 0 ]; then
        printf '  installing from the repos: %s\n' "${repo[*]}"
        $SUDO pacman -S --needed "${repo[@]}" || return 1
    fi
    if [ ${#aur[@]} -gt 0 ]; then
        local h; h=$(aur_helper)
        [ -z "$h" ] && { install_aur_helper && h=$(aur_helper); }
        [ -z "$h" ] && { warn "these are in the AUR — install yay or paru first: ${aur[*]}"; return 1; }
        printf '  installing from the AUR via %s: %s\n' "$h" "${aur[*]}"
        "$h" -S --needed "${aur[@]}" || return 1
    fi
    ok "dependencies in place"
}

install_deps_debian() {
    step "Updating package lists (apt)..."
    $SUDO apt-get update -qq || true

    local deb_pkgs=(
        hyprland fish foot swaylock jq wl-clipboard cliphist grim slurp ffmpeg wf-recorder
        wtype brightnessctl wlsunset ddcutil playerctl wireplumber eza zoxide bat fastfetch python3
        openssl xdg-utils libglib2.0-bin upower util-linux cava curl file git pciutils unzip
        qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-shapes
        qml6-module-qtquick-effects qml6-module-qtmultimedia power-profiles-daemon bluez
        iwd papirus-icon-theme fonts-noto-core fonts-noto-color-emoji fonts-noto-cjk
        fonts-noto-extra udisks2 udiskie gvfs gvfs-backends python3-secretstorage
        python3-cryptography os-prober
        cmake ninja-build pkg-config clang qt6-base-dev qt6-declarative-dev qt6-shadertools-dev
        qt6-wayland-dev libqt6svg6-dev qt6-declarative-private-dev qt6-base-private-dev
        qt6-wayland-private-dev libdrm-dev libwayland-dev wayland-protocols libwayland-bin
        libxkbcommon-dev libpipewire-0.3-dev spirv-tools libcli11-dev libjemalloc-dev
        libpam0g-dev libpolkit-agent-1-dev libglib2.0-dev libgbm-dev
    )

    printf '  installing packages via apt...\n'
    $SUDO apt-get install -y --no-install-recommends "${deb_pkgs[@]}" 2>/dev/null || {
        for p in "${deb_pkgs[@]}"; do
            $SUDO apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 || true
        done
    }

    ensure_bat_symlink
    ensure_nerd_font
    ensure_yazi
    ensure_quickshell
    ensure_bibata_cursor
    ok "dependencies in place for $DISTRO"
}

install_deps_fedora() {
    step "Setting up packages (dnf)..."
    $SUDO dnf copr enable -y solopasha/hyprland 2>/dev/null || true

    local fedora_pkgs=(
        hyprland quickshell fish foot hyprpaper hyprsunset wlsunset swaylock jq wl-clipboard cliphist
        grim slurp ffmpeg wf-recorder wtype brightnessctl ddcutil playerctl wireplumber
        eza zoxide bat fastfetch yazi python3 openssl xdg-utils glib2 upower util-linux
        cava curl file git pciutils unzip qt6-qtmultimedia qt6-qtdeclarative power-profiles-daemon
        bluez iwd papirus-icon-theme google-noto-fonts-common google-noto-emoji-fonts
        google-noto-cjk-fonts udisks2 udiskie gvfs gvfs-mtp python3-secretstorage
        python3-cryptography os-prober
    )

    printf '  installing packages via dnf...\n'
    $SUDO dnf install -y "${fedora_pkgs[@]}" 2>/dev/null || {
        for p in "${fedora_pkgs[@]}"; do
            $SUDO dnf install -y "$p" >/dev/null 2>&1 || true
        done
    }

    ensure_nerd_font
    ensure_yazi
    ensure_quickshell
    ensure_bibata_cursor
    ok "dependencies in place for $DISTRO"
}

install_deps_opensuse() {
    local suse_pkgs=(
        hyprland fish foot swaylock jq wl-clipboard cliphist grim slurp ffmpeg wf-recorder
        wtype brightnessctl wlsunset ddcutil playerctl wireplumber eza zoxide bat fastfetch python3
        openssl xdg-utils glib2-tools upower util-linux cava curl file git pciutils unzip
        libqt6-multimedia libqt6-declarative power-profiles-daemon bluez iwd papirus-icon-theme
        noto-sans-fonts noto-coloremoji-fonts udisks2 udiskie gvfs gvfs-backend-mtp
        python3-SecretStorage python3-cryptography os-prober
    )
    $SUDO zypper --non-interactive install --no-recommends "${suse_pkgs[@]}" 2>/dev/null || {
        for p in "${suse_pkgs[@]}"; do
            $SUDO zypper --non-interactive install --no-recommends "$p" >/dev/null 2>&1 || true
        done
    }
    ensure_nerd_font
    ensure_yazi
    ensure_quickshell
    ensure_bibata_cursor
    ok "dependencies in place for $DISTRO"
}

install_deps_generic() {
    warn "generic/unsupported distribution ($DISTRO) — attempting standalone setup"
    ensure_nerd_font
    ensure_yazi
    ensure_bibata_cursor
    ensure_quickshell
}

install_deps() {
    detect_distro
    step "Installing dependencies for $DISTRO (using $PKG_MGR)..."

    case "$PKG_MGR" in
        pacman) install_deps_arch ;;
        apt)    install_deps_debian ;;
        dnf)    install_deps_fedora ;;
        zypper) install_deps_opensuse ;;
        *)      install_deps_generic ;;
    esac
}

# --------------------------------------------------------------------- copying
# Сколько копий одного каталога хранить. Смысл копии — вернуть чужой конфиг,
# если установка не понравилась, и для этого нужна последняя, а не история.
# Без предела копии копятся молча: при разработке установка гоняется по
# десять раз в день, и вместе с каталогом обоев это выходит в сотни мегабайт
# в ~/.config, о которых никто не просил.
BACKUP_KEEP=3

backup() {
    [ -e "$1" ] || [ -L "$1" ] || return 0
    # Обновление: своё уже сохранено через KEEP, остальное — файлы репозитория.
    # Делаем резервную копию в *.bak-update на случай, если пользователь правил
    # файлы напрямую. Две предыдущие копии храним на случай, если правки
    # заметят потерянными только после следующего обновления.
    if [ "$DO_BACKUP" = "0" ]; then
        if [ -e "$1.bak-update" ] || [ -L "$1.bak-update" ]; then
            mv "$1.bak-update" "$1.bak-update-$STAMP-$$" || return 1
        fi
        cp -a "$1" "$1.bak-update" || return 1
        rm -rf -- "$1" || return 1
        local old_update
        while IFS= read -r old_update; do
            [ -n "$old_update" ] && rm -rf -- "$old_update"
        done < <(ls -d "$1".bak-update-* 2>/dev/null | sort | head -n -2)
        return 0
    fi
    mv "$1" "$1.bak-$STAMP" || return 1
    warn "existing $(basename "$1") saved as $(basename "$1").bak-$STAMP"

    # Копии названы по времени, поэтому обычная сортировка — она же
    # хронологическая: свежие в хвосте, всё до них под снос.
    local old
    while IFS= read -r old; do
        [ -n "$old" ] && rm -rf -- "$old"
    done < <(ls -d "$1".bak-* 2>/dev/null | grep -v -F "$1.bak-update" | sort | head -n "-$BACKUP_KEEP")
}

# ------------------------------------------------------------- своё состояние
# Что принадлежит человеку, а не репозиторию. Установщик уносит каталоги
# целиком и кладёт свежие — вместе со старым каталогом уезжали настройки из
# окна Super+I, сочетания клавиш и обои, и после каждой переустановки человек
# получал заводскую оболочку. Уносим своё в сторону до копирования и
# возвращаем после. Список тот же, что в scripts/update.sh.
KEEP_FILES=(
    "panacea/settings.json"
    "panacea/clipboard_pins.json"
    "panacea/last_wifi_ssid"
    "hypr/lua/binds_data.lua"
    "hypr/lua/input_data.lua"
    "hypr/input_data.conf"
    "hypr/lua/gestures_data.lua"
    # Настройки экрана: разрешение, частота, масштаб. binds_data.lua здесь уже
    # есть, а эти его собратья — нет, и после обновления масштаб панели молча
    # возвращался к 100%. monitors_data.lua читает компоновщик на старте (путь
    # Lua), monitors.conf — запасной конфиг для Hyprland без Lua; оба
    # производны от settings.json, но пережить обновление обязаны сами: пока
    # оболочка на старте накатит своё, монитор успеет подняться в "preferred".
    "hypr/lua/monitors_data.lua"
    "hypr/monitors.conf"
    # Прозрачность терминала: генерируется из settings.json, читается
    # windowrules.lua на старте. Без него — заводская непрозрачность.
    "hypr/lua/term_data.lua"
    # Цифровая интенсивность (digital vibrance): значение живёт здесь, из него
    # vibrance.sh restore пересобирает шейдер.
    "panacea/.vibrance"
    # Сам шейдер насыщенности. Репозиторий его не поставляет (он генерируется),
    # поэтому свежий hypr/ приезжает без него — а компоновщик до перезапуска
    # оболочки держит ссылку decoration:screen_shader на этот путь и ругается
    # баннером «Failed to check screen shader path». Сохраняем файл сами.
    "hypr/shaders/vibrance.frag"
    # Выбранные обои. В репозитории лежит свой wallpaper.conf, и он ложился
    # поверх — после каждого обновления стол возвращался к ember_stripes,
    # хотя сама картинка никуда не девалась: сохранялся каталог с обоями, но
    # не запись о том, какая из них выбрана.
    "hypr/wallpaper.conf"
    # Живые обои из того же ряда: их путь тоже помнит отдельный файл.
    "hypr/hyprpaper.conf"
    # Цвет фона терминала под текущую тему: пишет его оболочка при смене
    # темы, а в репозитории лежит пустая заготовка (она нужна только чтобы
    # include в foot.ini не падал до первого запуска). Без сохранения
    # обновление возвращало бы терминалу общий фон палитры.
    "foot/panacea-theme"
    # Пользовательские настройки терминала foot
    "foot/foot.ini"
    "foot/custom.ini"
    # Пользовательский конфиг Niri
    "niri/config.kdl"
    # Пользовательские настройки shell fish
    "fish/config.fish"
    "fish/custom.fish"
    "fish/fish_variables"
    # Пользовательские настройки fastfetch
    "fastfetch/config.jsonc"
    "fastfetch/custom.jsonc"
    # Пользовательский конфиг voxtype
    "voxtype/config.toml"
)
KEEP_DIRS=(
    "hypr/wallpaper"
    "hypr/custom"
    "niri/custom"
    "foot/custom"
    "fish/custom"
    "fish/functions"
    "fish/conf.d"
    "fastfetch/custom"
    "panacea/custom"
    "panacea/scripts/custom"
    "panacea/assets"
)
KEEP_STASH=""

# Стэш кладём рядом с конфигом, а не в /tmp, и каталоги переносим, а не
# копируем.
#
# /tmp почти везде tmpfs, то есть оперативная память. У того, кто скачал
# набор обоев, в hypr/wallpaper лежат сотни мегабайт: они уезжали в память
# целиком, да ещё дважды — свой стэш делает и update.sh. На машине, где
# памяти не с запасом, это уходило в подкачку, и обновление вставало на
# ровном месте на минуты.
#
# Внутри одного раздела перенос — это переименование: он не зависит от
# объёма вовсе. На четырёхстах мегабайтах замерено 164 мс против 1 мс.
#
# Файлы (их единицы килобайт) по-прежнему копируются: перенос вернул бы их
# на место только при удачном исходе, а настройки должны пережить и сбой.
keep_stash() {
    KEEP_STASH="$CONF/.panacea-stash-$$"
    rm -rf "$KEEP_STASH"
    mkdir -p "$KEEP_STASH" || { KEEP_STASH=""; return 0; }
    local f
    for f in "${KEEP_FILES[@]}"; do
        [ -e "$CONF/$f" ] || [ -L "$CONF/$f" ] || continue
        mkdir -p "$KEEP_STASH/$(dirname "$f")"
        cp -a "$CONF/$f" "$KEEP_STASH/$f"
    done
    for f in "${KEEP_DIRS[@]}"; do
        [ -d "$CONF/$f" ] || continue
        mkdir -p "$KEEP_STASH/$(dirname "$f")"
        mv "$CONF/$f" "$KEEP_STASH/$f" 2>/dev/null \
            || cp -a "$CONF/$f" "$KEEP_STASH/$f"
    done
    # Оборвётся установка — унесённое вернём на место: без этого обои
    # остались бы лежать в скрытом каталоге, а человек решил бы, что их
    # стёрли.
    trap 'keep_restore' EXIT INT TERM
}

keep_restore() {
    [ -n "$KEEP_STASH" ] && [ -d "$KEEP_STASH" ] || return 0
    local f restored=0
    for f in "${KEEP_FILES[@]}"; do
        [ -e "$KEEP_STASH/$f" ] || [ -L "$KEEP_STASH/$f" ] || continue
        mkdir -p "$CONF/$(dirname "$f")"
        if [ "$f" = "panacea/settings.json" ] && command -v jq >/dev/null 2>&1 && [ -f "$CONF/$f" ]; then
            local tmp_json
            tmp_json="$(mktemp)"
            if jq -s '.[0] * .[1]' "$CONF/$f" "$KEEP_STASH/$f" > "$tmp_json" 2>/dev/null; then
                mv "$tmp_json" "$CONF/$f"
                restored=1
            else
                rm -f "$tmp_json"
                cp -a "$KEEP_STASH/$f" "$CONF/$f" && restored=1
            fi
        else
            cp -a "$KEEP_STASH/$f" "$CONF/$f" && restored=1
        fi
    done
    # Каталоги вливаем в свежий, а не заменяем им: в repo-версии лежат свои
    # файлы (логотипы, обои по умолчанию), и `cp -r dir dst` на существующем
    # каталоге положил бы наши внутрь него вложенной копией.
    #
    # Содержимое переносим по одному: в пределах раздела это переименование,
    # и набор обоев на сотни мегабайт возвращается мгновенно. Совпавшие
    # имена перекрываются пользовательскими — так было и раньше.
    #
    # Если перенос не удался (стэш вдруг на другом разделе), падаем на
    # копирование и говорим об этом: на большом наборе обоев оно занимает
    # ощутимое время, и молчащий установщик выглядит зависшим.
    local item base moved_all
    for f in "${KEEP_DIRS[@]}"; do
        [ -d "$KEEP_STASH/$f" ] || continue
        mkdir -p "$CONF/$f"
        moved_all=1
        for item in "$KEEP_STASH/$f"/* "$KEEP_STASH/$f"/.[!.]*; do
            [ -e "$item" ] || [ -L "$item" ] || continue
            base="$(basename "$item")"
            if [ -d "$item" ] && [ -d "$CONF/$f/$base" ]; then
                cp -a "$item/." "$CONF/$f/$base/" || moved_all=0
            else
                rm -rf "$CONF/$f/$base"
                mv "$item" "$CONF/$f/$base" 2>/dev/null || moved_all=0
            fi
        done
        if [ "$moved_all" = "0" ]; then
            printf '  copying %s back (%s) — this can take a while\n' \
                "$f" "$(du -sh "$KEEP_STASH/$f" 2>/dev/null | cut -f1)"
            cp -a "$KEEP_STASH/$f/." "$CONF/$f/"
        fi
        restored=1
    done
    rm -rf "$KEEP_STASH"; KEEP_STASH=""
    trap - EXIT INT TERM
    [ "$restored" = "1" ] && ok "your settings, shortcuts and wallpapers kept"
    return 0
}

copy_into_config() {   # copy_into_config <dir-in-repo>
    local name="$1" dst="$CONF/$1"
    [ -d "$SRC/$name" ] || { warn "no $name in this checkout — skipping"; return; }
    backup "$dst" || return 1
    if ! cp -a "$SRC/$name" "$dst"; then
        rm -rf -- "$dst"
        if [ "$DO_BACKUP" = "0" ]; then
            cp -a "$dst.bak-update" "$dst" 2>/dev/null || true
        else
            mv "$dst.bak-$STAMP" "$dst" 2>/dev/null || true
        fi
        return 1
    fi
    # Чистый клон с GitHub их не содержит (*.bak в .gitignore), но грязный
    # checkout мейнтейнера мог занести — и cp унёс бы их в ~/.config. Не
    # тащим чужой мусор в конфиг.
    find "$dst" -name '*.bak*' -exec rm -rf {} + 2>/dev/null
    ok "$name → $dst"
}

install_configs() {
    mkdir -p "$CONF" "$HOME/.local/bin"
    keep_stash
    for d in panacea hypr niri foot fish fastfetch nano; do
        if [ -d "$SRC/$d" ]; then
            copy_into_config "$d" || die "could not replace $d without losing its backup"
        fi
    done
    keep_restore
    # nanorc lives at ~/.nanorc, not in a directory. Не перезаписываем существующий конфиг
    if [ -f "$SRC/nano/nanorc" ]; then
        if [ ! -f "$HOME/.nanorc" ]; then
            cp "$SRC/nano/nanorc" "$HOME/.nanorc" && ok "nanorc → ~/.nanorc"
        fi
    fi
    if [ -d "$SRC/bin" ]; then
        cp "$SRC"/bin/* "$HOME/.local/bin/" 2>/dev/null
        chmod +x "$HOME"/.local/bin/* 2>/dev/null
        ok "helper scripts → ~/.local/bin"
    fi
    chmod +x "$CONF"/panacea/scripts/*.sh 2>/dev/null
    chmod +x "$CONF"/panacea/scripts/*.py 2>/dev/null
    chmod +x "$CONF"/hypr/scripts/*.sh 2>/dev/null
    chmod +x "$CONF"/niri/scripts/*.sh 2>/dev/null
    # Quickshell ищет конфигурации в ~/.config/quickshell/<имя>/shell.qml, и
    # без этой ссылки простое `qs` отвечает «не найдена конфигурация default»
    # — так и было у всех, кто пробовал запустить оболочку руками. Ссылка
    # даёт штатное `qs -c panacea`, не перенося сам конфиг с привычного места.
    mkdir -p "$CONF/quickshell"
    if [ ! -e "$CONF/quickshell/panacea" ]; then
        ln -sfn "$CONF/panacea" "$CONF/quickshell/panacea" \
            && ok "qs -c panacea → $CONF/panacea"
    fi

    # Терминал запускается сервером, а тот читает свой конфиг один раз, при
    # старте. Свежий foot.ini до работающего сервера не доходит — и, скажем,
    # прозрачность остаётся прежней даже в новых окнах, потому что клиенты
    # наследуют настройки от него. Убивать сервер сами не станем: вместе с
    # ним закроются все открытые терминалы, а в них бывает работа.
    if pgrep -x foot >/dev/null 2>&1; then
        # Именно перезапуск, а не pkill: автозапуск компоновщика отрабатывает
        # один раз за сеанс и убитый сервер заново не поднимет — терминал
        # после этого перестанет открываться вовсе.
        printf '  note: the terminal server holds settings from login; restart it for the new ones:\n'
        printf '        pkill -x foot; setsid -f foot --server\n'
        printf '        (or press "Restart the terminal" in Settings → Appearance)\n'
    fi

    # каталог живых обоев: карусель открывает его кнопкой, и он должен
    # существовать ещё до того, как туда что-то положат
    mkdir -p "$CONF/hypr/wallpaper/live"
    # Небольшой фирменный фон входит в оболочку и доставляется и при
    # обновлении с --no-wallpapers; существующий файл пользователя не менять.
    for wall in nothing_orbit.png nothing_signal.png nothing_slab.png nothing_arc.png; do
        if [ -f "$SRC/wallpapers/$wall" ]; then
            mkdir -p "$CONF/hypr/wallpaper/shell"
            cp -n "$SRC/wallpapers/$wall" "$CONF/hypr/wallpaper/shell/$wall"
        fi
    done

    # Сочетания клавиш Hyprland читает только из lua/binds_data.lua, а окно
    # Super+/ пишет их в settings.json и пересобирает этот файл. Если файла
    # нет, а в настройках сочетания есть — они молча не работают, и человек
    # видит заводские. Собираем его из settings.json, чтобы источником правды
    # остался один файл, а этот был всего лишь производным от него.
    if [ ! -f "$CONF/hypr/lua/binds_data.lua" ] && [ -f "$CONF/panacea/settings.json" ]; then
        if [ -x "$CONF/panacea/scripts/genbinds.sh" ]; then
            "$CONF/panacea/scripts/genbinds.sh" >/dev/null 2>&1 \
                && ok "keyboard shortcuts rebuilt from your settings"
        fi
    fi

    # То же для настроек экрана. Режим обязан стоять в конфиге компоновщика, а
    # не выставляться оболочкой на ходу: Qt привязывает таймер анимаций к
    # частоте обновления в момент создания первого окна, и на мониторе,
    # который поднялся в "preferred" (по HDMI это часто 60 Гц), анимации так и
    # останутся шестидесятикадровыми — на панели, давно ушедшей на 144.
    if [ -x "$CONF/panacea/scripts/genmonitors.sh" ] && [ -f "$CONF/panacea/settings.json" ]; then
        "$CONF/panacea/scripts/genmonitors.sh" >/dev/null 2>&1
        [ -f "$CONF/hypr/lua/monitors_data.lua" ] \
            && ok "screen mode written into the compositor config"
    fi

    if [ -x "$CONF/panacea/scripts/geninput.sh" ] && [ -f "$CONF/panacea/settings.json" ]; then
        "$CONF/panacea/scripts/geninput.sh" >/dev/null 2>&1 \
            && ok "keyboard layouts written into the compositor config"
    fi

    # Жесты тачпада — так же, как сочетания: источник правды settings.json
    if [ -x "$CONF/panacea/scripts/gengestures.sh" ] && [ -f "$CONF/panacea/settings.json" ]; then
        PANACEA_DRYRUN=1 "$CONF/panacea/scripts/gengestures.sh" >/dev/null 2>&1 \
            && ok "trackpad gestures written into the compositor config"
    fi

    # Конфиг voxtype (голос → текст): кладём наш. Правый
    # Alt слушает Hyprland, а не сам voxtype, поэтому в нашем конфиге встроенный
    # хоткей выключен.
    if [ -f "$CONF/panacea/scripts/voxtype.config.toml" ] && [ ! -f "$CONF/voxtype/config.toml" ]; then
        mkdir -p "$CONF/voxtype"
        cp "$CONF/panacea/scripts/voxtype.config.toml" "$CONF/voxtype/config.toml" \
            && ok "voxtype config written (voice-to-text on Right Alt, Russian, VAD, GPU)"
    fi

    # Install optional agent hooks without replacing existing agent settings.
    if command -v python3 >/dev/null 2>&1 && [ -f "$CONF/panacea/scripts/setup-agent-hooks.py" ]; then
        python3 "$CONF/panacea/scripts/setup-agent-hooks.py" || warn "agent hooks need manual setup"
    fi

    stamp_version
    personalize_paths
    # Суммы установленного: по ним следующее обновление поймёт, что человек
    # правил сам, и не затрёт это.
    [ -x "$CONF/panacea/scripts/manifest.sh" ] \
        && "$CONF/panacea/scripts/manifest.sh" write "$SRC" >/dev/null 2>&1
}

# Какую версию поставили. По этой отметке оболочка потом понимает, что на
# GitHub появилось что-то новее, и предлагает обновиться. Ставили из клона —
# берём хеш прямо из него; из архива — спрашиваем конец ветки у GitHub.
stamp_version() {
    local sha="" ver=""
    if [ -f "$SRC/panacea/VERSION" ]; then
        ver="$(tr -d ' \r\n' < "$SRC/panacea/VERSION")"
    elif [ -f "$SRC/VERSION" ]; then
        ver="$(tr -d ' \r\n' < "$SRC/VERSION")"
    elif [ -f "$SRC/panacea/shell.qml" ]; then
        ver="$(grep -oP 'readonly property string version: "\K[^"]+' "$SRC/panacea/shell.qml" 2>/dev/null)"
    fi

    if [ -d "$SRC/.git" ] && command -v git >/dev/null 2>&1; then
        sha="$(git -C "$SRC" rev-parse HEAD 2>/dev/null)"
    fi
    if [ -z "$sha" ] && command -v git >/dev/null 2>&1; then
        sha="$(git ls-remote https://github.com/EnsixD/Panacea.git main 2>/dev/null | cut -f1)"
    fi

    [ -n "$ver" ] && printf '%s\n' "$ver" > "$CONF/panacea/VERSION"

    if [ -n "$sha" ]; then
        printf '%s\n' "$sha" > "$CONF/panacea/.version"
        ok "version stamp ${ver:-${sha:0:7}}"
    elif [ -n "$ver" ]; then
        printf '%s\n' "$ver" > "$CONF/panacea/.version"
        ok "version stamp $ver"
    else
        warn "could not determine version — the shell will not offer updates"
    fi
}

# В репозитории часть путей записана как /home/ensi — так их писал автор.
# На чужой машине это молча ломало обои, темы (тема переставала
# восстанавливаться после перезагрузки) и мультимедийные клавиши.
# После копирования переписываем их на домашний каталог того, кто ставит.
personalize_paths() {
    [ "$HOME" = "/home/ensi" ] && return 0
    local n=0
    while IFS= read -r f; do
        sed -i "s|/home/ensi|$HOME|g" "$f" && n=$((n + 1))
    done < <(grep -rl '/home/ensi' "$CONF" "$HOME/.local/bin" 2>/dev/null)
    [ "$n" -gt 0 ] && ok "paths rewritten to $HOME in $n files"
    return 0
}

# ------------------------------------------------------------------- services
enable_services() {
    command -v systemctl >/dev/null 2>&1 || return 0
    # Bluetooth and power profiles are what the pill talks to; iwd backs Wi-Fi,
    # upower feeds the charge indicator in the pill and the battery page.
    # Power profiles come from tlp-pd on Arch, power-profiles-daemon elsewhere.
    local power_svcs=(power-profiles-daemon)
    if command -v tlp-pd >/dev/null 2>&1; then
        power_svcs=(tlp tlp-pd)
        # TLP сам управляет радиомодулями, systemd-rfkill ему мешает
        $SUDO systemctl mask systemd-rfkill.service systemd-rfkill.socket >/dev/null 2>&1 || true
    fi
    for svc in bluetooth "${power_svcs[@]}" iwd upower; do
        if systemctl list-unit-files "$svc.service" >/dev/null 2>&1; then
            $SUDO systemctl enable --now "$svc.service" >/dev/null 2>&1 \
                && ok "$svc enabled" || warn "could not enable $svc"
        fi
    done

    # NetworkManager + iwd integration (Ubuntu, Mint, Debian, Fedora)
    if systemctl is-active NetworkManager.service >/dev/null 2>&1 || systemctl list-unit-files NetworkManager.service >/dev/null 2>&1; then
        if command -v iwd >/dev/null 2>&1; then
            $SUDO mkdir -p /etc/NetworkManager/conf.d
            printf '[device]\nwifi.backend=iwd\n' | $SUDO tee /etc/NetworkManager/conf.d/wifi_backend.conf >/dev/null 2>&1 \
                && ok "NetworkManager configured to use iwd backend" || true
            $SUDO systemctl restart NetworkManager >/dev/null 2>&1 || true
        fi
    fi

    # soft-unblock radios so Bluetooth/Wi-Fi come up without a manual rfkill
    command -v rfkill >/dev/null 2>&1 && rfkill unblock all 2>/dev/null

    # voxtype (голос → текст): демон принимает `voxtype record start/stop`,
    # которые дёргает Hyprland по правому Alt. Модель нужна одна (medium ~1.5 GB),
    # плюс VAD модель (Silero VAD) для фильтрации фонового шума и тишины.
    local vox_cmd
    vox_cmd="$(command -v voxtype 2>/dev/null || true)"
    [ -z "$vox_cmd" ] && [ -x "/usr/lib/voxtype/voxtype-vulkan" ] && vox_cmd="/usr/lib/voxtype/voxtype-vulkan"
    [ -z "$vox_cmd" ] && [ -x "/usr/bin/voxtype" ] && vox_cmd="/usr/bin/voxtype"

    if [ -n "$vox_cmd" ]; then
        local models_dir="$HOME/.local/share/voxtype/models"
        mkdir -p "$models_dir" "$CONF/systemd/user/voxtype.service.d" "$HOME/.local/bin"

        # GPU acceleration (Vulkan)
        if [ -x "/usr/lib/voxtype/voxtype-vulkan" ]; then
            ln -sf /usr/lib/voxtype/voxtype-vulkan "$HOME/.local/bin/voxtype"
            cat << 'EOF' > "$CONF/systemd/user/voxtype.service.d/override.conf"
[Service]
ExecStart=
ExecStart=/usr/lib/voxtype/voxtype-vulkan -q daemon
Environment="VOXTYPE_VULKAN_DEVICE=amd"
EOF
            systemctl --user daemon-reload >/dev/null 2>&1 || true
        fi

        # Whisper speech model (medium ~1.5 GB)
        if [ ! -f "$models_dir/ggml-medium.bin" ]; then
            step "Downloading Whisper Medium speech model (~1.5 GB) for voxtype..."
            printf '  %sℹ%s Downloading ggml-medium.bin (this may take a few minutes depending on your internet connection)...%s\n' "$DIM" "$N" "$N"
            if command -v curl >/dev/null 2>&1; then
                curl -L --progress-bar "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.bin" -o "$models_dir/ggml-medium.bin" \
                    && ok "Whisper Medium model downloaded" \
                    || warn "Could not download Whisper Medium model via curl"
            else
                "$vox_cmd" setup --download --model medium >/dev/null 2>&1 \
                    && ok "Whisper Medium model downloaded" || warn "voxtype model download failed"
            fi
        else
            ok "Whisper Medium model already present"
        fi

        # Silero VAD model
        if [ ! -f "$models_dir/ggml-silero-vad.bin" ]; then
            if command -v curl >/dev/null 2>&1; then
                curl -sL "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-silero-vad.bin" -o "$models_dir/ggml-silero-vad.bin" 2>/dev/null || true
            fi
        fi

        "$vox_cmd" setup systemd >/dev/null 2>&1 || true
        systemctl --user enable --now voxtype.service >/dev/null 2>&1 \
            && ok "voxtype service enabled and active" \
            || warn "could not enable the voxtype service — enable it by hand: systemctl --user enable --now voxtype"
    fi

    mask_rival_notifiers
}

# Остров сам служит демоном уведомлений, а имя org.freedesktop.Notifications на
# шине может занимать только один процесс. Проигрыш в этой гонке не выглядит
# поломкой: уведомления приходят, просто рисует их не оболочка, а чужой демон —
# своим окном, мимо острова и мимо палитры.
#
# Гонку легко проиграть. Ни dunst, ни mako не надо запускать: их поднимает сама
# шина по запросу, и первое же уведомление, отправленное раньше, чем оболочка
# успела зарегистрироваться, включает чужой демон навсегда — до конца сеанса.
# Поэтому мало остановить процесс, надо закрыть путь к запуску: маска юнита это
# и делает, а dbus-активация без юнита не проходит.
#
# Пакет не трогаем: он мог прийти зависимостью или остаться от прошлой сборки.
# Маска снимается одной командой, и она напечатана рядом.
mask_rival_notifiers() {
    local svc
    for svc in dunst mako; do
        systemctl --user list-unit-files "$svc.service" >/dev/null 2>&1 || continue
        [ "$(systemctl --user is-enabled "$svc.service" 2>/dev/null)" = "masked" ] && continue
        systemctl --user stop "$svc.service" >/dev/null 2>&1
        if systemctl --user mask "$svc.service" >/dev/null 2>&1; then
            ok "$svc masked — the island is the notification daemon"
            printf '        bring it back with: systemctl --user unmask %s\n' "$svc.service"
        else
            warn "$svc is installed and will take notifications away from the island"
        fi
    done
}

# ------------------------------------------------------------- SDDM login theme
# Экран входа обязан подняться до того, как мы отдадим ему свою тему.
#
# SDDM по умолчанию (в том числе на Arch) рисует greeter на X11: [General]
# DisplayServer=x11, и запускает /usr/bin/X. На минимальной установке под
# Wayland-оболочку иксов нет вовсе — и sddm.service молча уходит в цикл
# «запустился, не смог поднять дисплей, перезапустился». Со стороны это
# ровно то, о чём пишут: «система зависает на загрузке, тема не работает».
# Тема здесь ни при чём — до её чтения дело не доходит.
#
# Поэтому: иксы есть — не трогаем ничего, всё и так работает. Иксов нет —
# переводим greeter на Wayland и ставим ему компоновщик (weston, его же
# называет заводской CompositorCommand). Ни того, ни другого — не ставим
# тему и не включаем sddm вслепую, а говорим об этом вслух.
#
# Возвращает 0, если экран входа поднимется.
ensure_sddm_display_server() {
    if [ -x /usr/bin/X ] || [ -x /usr/bin/Xorg ]; then
        return 0
    fi

    warn "no X server here — SDDM would loop on boot with its default X11 greeter"

    if ! command -v weston >/dev/null 2>&1; then
        case "$PKG_MGR" in
            pacman) $SUDO pacman -S --needed --noconfirm weston >/dev/null 2>&1 ;;
            apt)    $SUDO apt-get install -y weston >/dev/null 2>&1 ;;
            dnf)    $SUDO dnf install -y weston >/dev/null 2>&1 ;;
            zypper) $SUDO zypper --non-interactive install weston >/dev/null 2>&1 ;;
            apk)    $SUDO apk add weston >/dev/null 2>&1 ;;
            xbps)   $SUDO xbps-install -y weston >/dev/null 2>&1 ;;
        esac
    fi

    if ! command -v weston >/dev/null 2>&1; then
        warn "could not install weston either — the login screen has nothing to draw on"
        printf '    install one of them and rerun:  weston  (Wayland greeter)  or  xorg-server\n'
        return 1
    fi

    # Своим файлом, а не правкой /etc/sddm.conf: заводской конфиг пакета
    # обновляется вместе с ним, и наши строки бы из него пропали.
    $SUDO mkdir -p /etc/sddm.conf.d
    printf '[General]\nDisplayServer=wayland\n\n[Wayland]\nCompositorCommand=weston --shell=kiosk --no-config\n' \
        | $SUDO tee /etc/sddm.conf.d/05-panacea-wayland.conf >/dev/null
    ok "login screen switched to the Wayland greeter (weston)"
    return 0
}

install_sddm() {
    [ -d "$SRC/sddm/panacea" ] || { warn "no SDDM theme here — skipping"; return; }
    command -v sddm >/dev/null 2>&1 || { warn "SDDM not installed — skipping login theme"; return; }
    detect_distro
    ensure_sddm_display_server || {
        warn "leaving the login screen alone until it can start at all"
        return
    }
    local themes=/usr/share/sddm/themes
    $SUDO rm -rf "$themes/panacea" && $SUDO cp -r "$SRC/sddm/panacea" "$themes/" || { warn "SDDM theme copy failed"; return; }
    $SUDO chown -R root:root "$themes/panacea"
    $SUDO chmod -R a+rX "$themes/panacea"
    $SUDO mkdir -p /etc/sddm.conf.d
    printf '[Theme]\nCurrent=panacea\n' | $SUDO tee /etc/sddm.conf.d/10-panacea.conf >/dev/null

    # Мостик к экрану входа: greeter работает от пользователя sddm и в
    # закрытый ~/ заглянуть не может. Каталог отдаём во владение
    # пользователю — switch_theme.sh кладёт туда размытые обои, palette.sh
    # акцент палитры, пилюля дописывает выбранный язык, а sddm только читает.
    $SUDO mkdir -p /var/lib/panacea
    $SUDO chown "$(id -un):$(id -gn)" /var/lib/panacea
    $SUDO chmod 755 /var/lib/panacea

    # Раскладки экрану входа — те же, что у оболочки.
    #
    # Hyprland задаёт свои раскладки только своему сеансу, а greeter берёт
    # системные X11. Там оставалась одна us: русской для пароля не было, и
    # Alt+Shift нечего было переключать — на экране входа мог висеть индикатор
    # раскладки, который никогда не менялся.
    #
    # The same saved settings drive the compositor and the login screen.
    if command -v localectl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
       && [ -f "$CONF/panacea/settings.json" ]; then
        local kbl kbv kbo
        kbl="$(jq -r '.keyboardLayouts // "us,ru"' "$CONF/panacea/settings.json")"
        kbv="$(jq -r '.keyboardVariants // ","' "$CONF/panacea/settings.json")"
        kbo="$(jq -r '.keyboardOptions // "grp:alt_shift_toggle"' "$CONF/panacea/settings.json")"
        if [ -n "$kbl" ]; then
            $SUDO localectl set-x11-keymap "$kbl" "" "$kbv" "$kbo" 2>/dev/null \
                && ok "login screen keyboard: $kbl${kbo:+ ($kbo)}" \
                || warn "could not set the login screen keyboard layout"
        fi
    fi

    ok "SDDM login theme installed and selected"
}



# ------------------------------------------------------------------------ grub
# Тема загрузчика живёт не в ~/.config, а в /boot — поэтому отдельным шагом и
# под sudo. Раньше каталог grub/ вообще не устанавливался: на диске оставалась
# та версия темы, что попала туда руками, и правки в репозитории ни на что не
# влияли.
install_grub() {
    local src="$SRC/grub/panacea"
    [ -d "$src" ] || { warn "no grub theme in this checkout — skipping"; return; }
    command -v grub-mkconfig >/dev/null 2>&1 || command -v grub2-mkconfig >/dev/null 2>&1 || {
        warn "grub-mkconfig not found — skipping the boot theme"; return; }

    local dst=/boot/grub/themes/panacea
    $SUDO mkdir -p /boot/grub/themes || { warn "cannot write to /boot/grub — skipping"; return; }
    $SUDO rm -rf "$dst" && $SUDO cp -r "$src" "$dst" \
        || { warn "boot theme copy failed"; return; }

    # Прописываем тему и режим меню в /etc/default/grub, если их там ещё нет.
    # Существующие строки правим на месте, чтобы не плодить дубликаты.
    local def=/etc/default/grub
    if [ -f "$def" ]; then
        $SUDO cp "$def" "$def.bak-$STAMP"
        set_grub_key "$def" GRUB_THEME "\"$dst/theme.txt\""
        set_grub_key "$def" GRUB_TIMEOUT_STYLE "menu"
        # 1920x1080 с запасным auto: без явного режима GRUB иногда встаёт в
        # 640x480, и тема с её процентами выглядит растянутой
        set_grub_key "$def" GRUB_GFXMODE "1920x1080,auto"
        set_grub_key "$def" GRUB_GFXPAYLOAD_LINUX "keep"

        # Дуалбут: без os-prober GRUB видит только Linux, и Windows из меню
        # пропадает — при том, что она никуда не делась. Arch отключает его
        # по умолчанию, поэтому включаем явно.
        if command -v os-prober >/dev/null 2>&1; then
            set_grub_key "$def" GRUB_DISABLE_OS_PROBER "false"
            ok "os-prober enabled — other systems will show up in the menu"
        else
            warn "os-prober not installed — other systems won't appear in the boot menu"
        fi
    fi

    local out=/boot/grub/grub.cfg
    if command -v grub-mkconfig >/dev/null 2>&1; then
        $SUDO grub-mkconfig -o "$out" >/dev/null 2>&1 && ok "boot theme installed → $dst"
    else
        $SUDO grub2-mkconfig -o "$out" >/dev/null 2>&1 && ok "boot theme installed → $dst"
    fi

    check_grub_prefix
}

# Всё выше могло отработать вхолостую.
#
# У EFI-образа grubx64.efi внутри зашит prefix — каталог, откуда загрузчик
# берёт grub.cfg, модули и темы. Если он указывает не туда, куда мы только что
# писали, GRUB прочитает совсем другой конфиг, а мы этого не заметим: и копия
# темы, и grub-mkconfig отработают успешно, просто их результат никто не
# откроет. Снаружи это выглядит как «тема не применяется и пункты меню не
# меняются», без единой ошибки, — и ищется такое долго.
#
# Классический случай — ESP, смонтированный в /boot поверх непустого каталога.
# Внутри ESP тема лежит по пути /grub, а prefix при этом остаётся из прошлой
# установки — (,gptN)/boot/grub, то есть в каталоге, спрятанном под точкой
# монтирования. Отсюда и проверка: prefix с /boot/grub при ESP на /boot почти
# наверняка означает именно это.
check_grub_prefix() {
    command -v strings >/dev/null 2>&1 || return 0
    mountpoint -q /boot 2>/dev/null || return 0

    local efi prefix
    for efi in /boot/EFI/*/grubx64.efi /boot/efi/EFI/*/grubx64.efi; do
        [ -f "$efi" ] || continue
        prefix="$($SUDO strings "$efi" 2>/dev/null | grep -m1 -E '^\([^)]*\)/')" || true
        [ -n "$prefix" ] || continue
        case "$prefix" in
            */boot/grub)
                warn "GRUB читает конфиг не оттуда, куда мы пишем"
                printf '        %s → prefix %s\n' "$efi" "$prefix"
                printf '        тема и меню не применятся, пока это не исправлено:\n'
                printf '        $SUDO grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=GRUB\n'
                ;;
        esac
    done
}

# set_grub_key <файл> <ключ> <значение>
set_grub_key() {
    local f="$1" k="$2" v="$3"
    if $SUDO grep -qE "^[[:space:]]*$k=" "$f"; then
        $SUDO sed -i "s|^[[:space:]]*$k=.*|$k=$v|" "$f"
    else
        printf '%s=%s\n' "$k" "$v" | $SUDO tee -a "$f" >/dev/null
    fi
}

# ------------------------------------------------------------------ wallpapers
# Обои поставляются в репозитории в каталоге wallpapers/ (300+ обоев).
# Если каталог есть локально — копируем из него напрямую. Если нет (например,
# скрипт запущен отдельно) — загружаем как раньше через GitHub API.
WALLS_REPO="ilyamiro/shell-wallpapers"
install_wallpapers() {
    local dst="$CONF/hypr/wallpaper/shell"
    mkdir -p "$dst" || return

    if [ -d "$SRC/wallpapers" ]; then
        local n; n=$(find "$SRC/wallpapers" -type f 2>/dev/null | wc -l)
        if [ "$n" -gt 0 ]; then
            printf '  copying %s wallpapers from repository...\n' "$n"
            cp -n "$SRC/wallpapers"/* "$dst/" 2>/dev/null || cp -f "$SRC/wallpapers"/* "$dst/"
            ok "wallpapers → $dst ($n files installed)"
            return
        fi
    fi

    command -v curl >/dev/null 2>&1 || { warn "curl not found — skipping the wallpaper pack"; return; }
    command -v python3 >/dev/null 2>&1 || { warn "python3 not found — skipping the wallpaper pack"; return; }

    mkdir -p "$dst" || return
    local list; list=$(mktemp)
    curl -fsSL "https://api.github.com/repos/$WALLS_REPO/git/trees/master?recursive=1" \
        | python3 -c "
import json, sys, urllib.parse
try:
    tree = json.load(sys.stdin).get('tree', [])
except Exception:
    sys.exit(1)
for e in tree:
    p = e.get('path', '')
    if e.get('type') == 'blob' and p.startswith('images/') \
       and p.lower().endswith(('.jpg', '.jpeg', '.png', '.webp')):
        print('https://raw.githubusercontent.com/$WALLS_REPO/master/' + urllib.parse.quote(p))
" > "$list" || { warn "could not read the wallpaper list"; rm -f "$list"; return; }

    local n; n=$(wc -l < "$list")
    [ "$n" -gt 0 ] || { warn "the wallpaper list came back empty"; rm -f "$list"; return; }
    printf '  downloading %s wallpapers (about 400 MB)\n' "$n"

    # Прогресс считаем со стороны: curl'ов восемь штук разом, и их собственные
    # полоски перебивали бы друг друга. Раз в секунду смотрим, сколько файлов
    # уже лежит в каталоге и сколько это мегабайт, и переписываем одну строку.
    #
    # Без этого 400 МБ выглядели как зависший установщик: он молчал минутами,
    # и понять, идёт закачка или встала, было нельзя.
    # Строку переписываем через \r, поэтому в файл её лить нельзя: в логе
    # установки получилась бы каша из сотни строк. Не терминал — молчим.
    local mon=""
    if [ -t 1 ]; then
        local done_before; done_before=$(find "$dst" -type f 2>/dev/null | wc -l)
        (
            while :; do
                # Считаем не появившиеся файлы, а закончившиеся загрузки: curl
                # создаёт файл в первый же миг, поэтому по файлам счётчик
                # мгновенно упирался в максимум и потом просто стоял, пока шла
                # настоящая закачка. Живые curl — то, что осталось.
                have=$(find "$dst" -type f 2>/dev/null | wc -l)
                busy=$(pgrep -cx curl 2>/dev/null || echo 0)
                done_now=$(( have - done_before - busy ))
                [ "$done_now" -lt 0 ] && done_now=0
                mb=$(du -sm "$dst" 2>/dev/null | cut -f1)
                printf '\r  %s/%s done · %s MB · %s downloading   ' \
                       "$done_now" "$n" "${mb:-0}" "${busy:-0}"
                sleep 1
            done
        ) &
        mon=$!
        # Счётчик не должен пережить установщик, если тот прервали
        trap 'kill "$mon" 2>/dev/null' EXIT INT TERM
    fi

    # --speed-limit/--speed-time обрывают соединение, которое встало: без них
    # одна повисшая закачка держала установщик все --max-time, и со стороны
    # это выглядело как зависание на последнем файле.
    (cd "$dst" && xargs -P 8 -n 1 curl -sfLO --retry 2 --max-time 120 \
                        --speed-limit 2048 --speed-time 20 < "$list")

    if [ -n "$mon" ]; then
        kill "$mon" 2>/dev/null
        trap - EXIT INT TERM
        printf '\r%*s\r' 44 ''   # стираем строку прогресса за собой
    fi
    rm -f "$list"

    # Битые и не-картинки выбрасываем: одна такая ломала бы карусель
    local bad=0
    for f in "$dst"/*; do
        [ -f "$f" ] || continue
        case "$(file -b --mime-type "$f")" in
            image/*) ;;
            *) rm -f "$f"; bad=$((bad + 1)) ;;
        esac
    done
    # Имена с процентами и пробелами ломают file://-пути в Qt
    local before after
    for f in "$dst"/*; do
        [ -f "$f" ] || continue
        before=$(basename "$f")
        after=$(printf '%s' "$before" | tr ' ' '_' | tr -cd '[:alnum:]._-')
        [ -n "$after" ] && [ "$after" != "$before" ] && [ ! -e "$dst/$after" ] \
            && mv -f "$f" "$dst/$after"
    done
    ok "wallpapers → $dst$( [ "$bad" -gt 0 ] && printf ' (%s broken files dropped)' "$bad" )"
}

# ------------------------------------------------------------------------ run

# Список для машины: по одному имени пакета в строке, без украшений и без
# единого вопроса — этим пользуется update.sh, чтобы сказать, чего не хватает
# после обновления. Список зависимостей должен жить в одном месте, а не
# расходиться двумя копиями, поэтому отчёт берётся отсюда же.
#
# EXTRA_PKGS сюда не идут: у них нет бинарника, который можно проверить, и в
# MISSING они попадают всегда — для отчёта это был бы шум.
# То же для пакетов, которые больше не нужны: называем только те, что
# действительно стоят в системе.
if [ "$PRINT_OBSOLETE" = "1" ]; then
    command -v pacman >/dev/null 2>&1 || exit 0
    for row in "${OBSOLETE_PKGS[@]}"; do
        IFS='|' read -r pkg since <<<"$row"
        pacman -Qq "$pkg" >/dev/null 2>&1 && printf '%s\n' "$pkg"
    done
    exit 0
fi

if [ "$PRINT_MISSING" = "1" ]; then
    for row in "${DEPS[@]}"; do
        IFS='|' read -r bin pkg why <<<"$row"
        command -v "$bin" >/dev/null 2>&1 || printf '%s\n' "$pkg"
    done
    for row in "${FILE_DEPS[@]}"; do
        IFS='|' read -r path pkg why <<<"$row"
        [ -e "$path" ] || printf '%s\n' "$pkg"
    done
    fc-list 2>/dev/null | grep -i "JetBrainsMono.*Nerd" >/dev/null || printf '%s\n' "$FONT_PKG"
    exit 0
fi

printf '\n%sPanacea%s — dotfiles installer\n' "$B" "$N"
printf '%sfrom %s%s\n' "$DIM" "$SRC" "$N"
[ "$(id -u)" -eq 0 ] && die "do not run this installer as root — run it as your normal user (it uses sudo when needed)"
[ -d "$SRC/panacea" ] || die "run this from inside the cloned repo"

printf '\n%sThis overwrites ~/.config/hypr, the terminal configs and more.\nEverything replaced is backed up as *.bak-%s next to it.%s\n' "$WARN" "$STAMP" "$N"
ask "Continue?" || { echo "Nothing done."; exit 0; }

step "Checking dependencies"
check_deps
if [ "$DO_DEPS" = "1" ]; then
    step "AUR helper"
    check_aur_helper
    step "Installing packages"
    install_deps || warn "some packages are missing — the shell may be degraded until they are installed"
fi

if [ "$DO_DEPS" = "1" ]; then
    step "Graphics and CPU drivers"
    install_drivers
fi

step "Copying configs"
install_configs

if [ "$DO_SERVICES" = "1" ]; then
    step "Enabling services"
    enable_services
fi

if [ "$DO_WALLS" = "1" ]; then
    walls_msg="Install the wallpaper pack (300+ wallpapers)?"
    [ ! -d "$SRC/wallpapers" ] && walls_msg="Download the wallpaper pack (~400 MB, $WALLS_REPO)?"
    if ask "$walls_msg"; then
        step "Installing wallpapers"
        install_wallpapers
    fi
fi

if [ "$DO_GRUB" = "1" ] && [ -d /boot/grub ]; then
    if ask "Install the Panacea GRUB theme? (writes to /boot, needs root)"; then
        step "Installing the boot theme"; install_grub
    fi
fi

# Помощник для действий от root (часовой пояс, язык, тема входа, загрузка в
# другую систему) и правило polkit к нему: пароль спрашивается один раз, а
# не на каждое действие. Ставим молча, если sudo доступен без вопросов
# (установка уже спросила пароль раньше); иначе оболочка поставит его при
# первом обновлении.
install_root_helper() {
    [ -f "$SRC/panacea/root/panacea-root" ] || return 0
    $SUDO install -Dm755 "$SRC/panacea/root/panacea-root" /usr/local/lib/panacea/panacea-root \
        && $SUDO /usr/local/lib/panacea/panacea-root self "$SRC" \
        && ok "system helper → /usr/local/lib/panacea (one password per few minutes)"
}
if [ "$DO_SERVICES" = "1" ] || [ "$DO_SDDM" = "1" ]; then
    install_root_helper || warn "system helper not installed — the shell will ask for it on update"
fi

if [ "$DO_SDDM" = "1" ] && command -v sddm >/dev/null 2>&1; then
    if ask "Also install the Panacea SDDM login theme? (replaces your current login screen, needs root)"; then
        step "Installing the login theme"; install_sddm
    fi
fi

# Яркость монитора на настольной машине. Внутренней матрицы тут нет, и
# единственный путь к подсветке — DDC/CI поверх шины I2C: ядру нужен модуль
# i2c-dev, а пользователю — доступ к /dev/i2c-*. Свежий ddcutil кладёт своё
# udev-правило и выдаёт доступ владельцу сеанса сам, поэтому в группу i2c
# добавляемся только как запасной путь, если правило почему-то не сработало.
#
# На ноутбуке шаг пропускается целиком: там яркость идёт через backlight,
# и трогать модули ядра незачем.
setup_ddc() {
    ls /sys/class/backlight/* >/dev/null 2>&1 && { ok "internal backlight — DDC/CI not needed"; return; }
    command -v ddcutil >/dev/null 2>&1 || { warn "ddcutil missing — no brightness control for the monitor"; return; }

    if ! lsmod 2>/dev/null | grep -q '^i2c_dev'; then
        $SUDO modprobe i2c-dev 2>/dev/null \
            && ok "i2c-dev loaded" \
            || warn "could not load i2c-dev — brightness over DDC/CI stays unavailable"
    fi
    # чтобы модуль был и после перезагрузки
    if [ ! -f /etc/modules-load.d/i2c-dev.conf ]; then
        echo i2c-dev | $SUDO tee /etc/modules-load.d/i2c-dev.conf >/dev/null 2>&1 \
            && ok "i2c-dev enabled at boot"
    fi
    local target_user="${USER:-$(id -un)}"
    if getent group i2c >/dev/null 2>&1 && ! id -nG "$target_user" | grep -qw i2c; then
        $SUDO usermod -aG i2c "$target_user" 2>/dev/null \
            && warn "added you to the i2c group — takes effect at next login"
    fi

    # Отвечает ли монитор вообще. Ответ важен человеку сразу: DDC/CI на многих
    # мониторах выключен в аппаратном меню, и без этой строки ползунок просто
    # не появился бы без объяснений.
    if ddcutil detect --brief 2>/dev/null | grep -q "I2C bus"; then
        ok "monitor answers over DDC/CI — the brightness slider is in Display"
    else
        warn "no monitor answered over DDC/CI — check that it is enabled in the monitor's own menu"
    fi
}

step "Monitor brightness"
setup_ddc

# Часы в 24 часах. Свои часы оболочка рисует сама, а вот Telegram, календари
# и всё остальное берут формат из LC_TIME — и при en_US показывают 12:02 AM
# вместо 00:02. Меняем ровно формат времени, оставляя язык интерфейса как был:
# en_GB — тот же английский, но 24 часа.
#
# Сессия получает переменную из hypr/lua/env.lua, здесь — системная часть:
# сгенерировать локаль (иначе переменная указывает в никуда) и записать её в
# locale.conf для TTY и входа мимо Hyprland.
setup_time_format() {
    local loc="en_GB.UTF-8"

    if ! locale -a 2>/dev/null | grep -qiE "^en_GB\.?utf-?8$"; then
        if [ -f /etc/locale.gen ]; then
            $SUDO sed -i "s/^#\s*${loc} UTF-8/${loc} UTF-8/" /etc/locale.gen 2>/dev/null
            grep -q "^${loc} UTF-8" /etc/locale.gen 2>/dev/null \
                || echo "${loc} UTF-8" | $SUDO tee -a /etc/locale.gen >/dev/null 2>&1
            $SUDO locale-gen >/dev/null 2>&1
        fi
    fi

    if locale -a 2>/dev/null | grep -qiE "^en_GB\.?utf-?8$"; then
        if ! grep -q "^LC_TIME=" /etc/locale.conf 2>/dev/null; then
            echo "LC_TIME=${loc}" | $SUDO tee -a /etc/locale.conf >/dev/null 2>&1
        fi
        ok "clocks in 24-hour format (LC_TIME=${loc})"
    else
        warn "could not generate ${loc} — clocks stay in the 12-hour format"
    fi
}

# Чем система открывает файлы.
#
# Без этого шага умолчаний нет вовсе, и решают запасные варианты, собранные
# из чужих .desktop: картинки открывались браузером, каталоги — файловым
# менеджером KDE, которым здесь никто не пользуется. При этом у оболочки есть
# и просмотрщик, и проводник, просто система про них не знала.
#
# Три ярлыка кладём в ~/.local/share/applications: они зовут уже работающую
# оболочку через её же ipc, а не запускают вторую копию. @HOME@ подставляем
# при установке — в .desktop нет способа сослаться на домашний каталог, а
# абсолютный путь у каждого свой.
setup_mime() {
    command -v xdg-mime >/dev/null 2>&1 || {
        warn "xdg-mime not found — default applications left as they are"; return; }
    [ -d "$SRC/applications" ] || return

    local dst="$HOME/.local/share/applications"
    mkdir -p "$dst"
    local f name
    for f in "$SRC/applications"/*.desktop; do
        [ -f "$f" ] || continue
        name="$(basename "$f")"
        sed "s|@HOME@|$HOME|g" "$f" > "$dst/$name"
    done
    command -v update-desktop-database >/dev/null 2>&1 &&
        update-desktop-database "$dst" >/dev/null 2>&1

    # Браузер — тем, что и так открывается браузером.
    local browser="firefox.desktop"
    [ -f "/usr/share/applications/$browser" ] || browser=""
    if [ -n "$browser" ]; then
        for m in text/html application/xhtml+xml application/pdf \
                 x-scheme-handler/http x-scheme-handler/https; do
            xdg-mime default "$browser" "$m" 2>/dev/null
        done
    fi

    # Картинки и видео — просмотрщику самой оболочки: он умеет обрезку и
    # кадрирование, а браузер умеет только показать.
    for m in image/png image/jpeg image/gif image/webp image/bmp image/tiff \
             image/svg+xml; do
        xdg-mime default panacea-media.desktop "$m" 2>/dev/null
    done

    # Видео и звук — mpv, если он есть: у него это основная работа.
    if [ -f /usr/share/applications/mpv.desktop ]; then
        for m in video/mp4 video/webm video/x-matroska video/quicktime \
                 audio/mpeg audio/flac audio/ogg audio/x-wav; do
            xdg-mime default mpv.desktop "$m" 2>/dev/null
        done
    else
        for m in video/mp4 video/webm video/x-matroska; do
            xdg-mime default panacea-media.desktop "$m" 2>/dev/null
        done
    fi

    for m in text/plain text/markdown application/x-shellscript text/x-python \
             text/x-lua application/json text/csv; do
        xdg-mime default panacea-text.desktop "$m" 2>/dev/null
    done
    xdg-mime default panacea-files.desktop inode/directory 2>/dev/null

    ok "default applications set"
}

step "Default applications"
setup_mime

step "Clock format"
setup_time_format

# Курсор. Тему знают три разных места, и пропустить любое — значит получить
# разный курсор в разных окнах: Hyprland рисует его сам (переменные из
# hypr/lua/env.lua), программы на GTK спрашивают gsettings, а всё остальное
# читает ~/.icons/default/index.theme. Ставим во все три.
setup_cursor() {
    local theme="Bibata-Modern-Classic" size=24

    if [ ! -d "/usr/share/icons/$theme" ] && [ ! -d "$HOME/.icons/$theme" ]; then
        warn "cursor theme $theme is missing — the default cursor stays"
        return
    fi

    if command -v gsettings >/dev/null 2>&1; then
        gsettings set org.gnome.desktop.interface cursor-theme "$theme" 2>/dev/null
        gsettings set org.gnome.desktop.interface cursor-size "$size" 2>/dev/null
    fi

    mkdir -p "$HOME/.icons/default"
    printf '[Icon Theme]\nName=Default\nComment=Default cursor theme\nInherits=%s\n' \
        "$theme" > "$HOME/.icons/default/index.theme"

    # GTK3 и GTK4 читают ещё и свой ini — без него курсор в диалогах open/save
    # оставался прежним, хотя во всём остальном уже сменился.
    local g
    for g in "$CONF/gtk-3.0/settings.ini" "$CONF/gtk-4.0/settings.ini"; do
        mkdir -p "$(dirname "$g")"
        if [ -f "$g" ] && grep -q '^gtk-cursor-theme-name=' "$g"; then
            sed -i "s|^gtk-cursor-theme-name=.*|gtk-cursor-theme-name=$theme|" "$g"
        else
            grep -q '^\[Settings\]' "$g" 2>/dev/null || echo '[Settings]' >> "$g"
            echo "gtk-cursor-theme-name=$theme" >> "$g"
        fi
    done

    hyprctl setcursor "$theme" "$size" >/dev/null 2>&1
    ok "cursor → $theme"
}

step "Cursor"
setup_cursor

# Оболочка ставит свой config.fish с алиасами (ls → eza, cd → zoxide, c →
# clear) и своей строкой приглашения. Всё это включается только тогда, когда
# fish действительно запускается при входе: у терминалов свои настройки
# оболочки, и в одном окне алиасы были, а в TTY и соседнем терминале — нет.
step "Login shell"
TARGET_USER="${USER:-$(id -un)}"
FISH_BIN=""
if [ -x /usr/bin/fish ] && grep -qxF /usr/bin/fish /etc/shells 2>/dev/null; then
    FISH_BIN="/usr/bin/fish"
else
    FISH_BIN="$(command -v fish 2>/dev/null || true)"
fi
if [ -n "$FISH_BIN" ] && [ "$(getent passwd "$TARGET_USER" | cut -d: -f7)" = "$FISH_BIN" ]; then
    ok "fish is already your login shell"
elif [ -z "$FISH_BIN" ] || [ ! -x "$FISH_BIN" ]; then
    warn "fish is missing — the shell config and aliases stay unused"
elif ! grep -qxF "$FISH_BIN" /etc/shells 2>/dev/null; then
    warn "$FISH_BIN is not listed in /etc/shells — skipping chsh to avoid locking out login"
elif ask "Make fish your login shell? (that is where the aliases and the prompt live)"; then
    $SUDO chsh -s "$FISH_BIN" "$TARGET_USER" 2>/dev/null \
        && ok "login shell → fish (takes effect at next login)" \
        || warn "could not change the login shell — run: chsh -s $FISH_BIN"
else
    warn "login shell left as is — aliases work only where fish is started by hand"
fi

# Палитра одна и лежит в hypr/palette.conf: palette.sh разносит её по
# терминалам, waybar, btop, редакторам и экрану входа. Компоновщик ей не нужен,
# поэтому шаг стоит отдельно: при установке из TTY цвета всё равно встанут, а
# раньше они ждали первого запуска руками.
step "Applying the palette"
if [ -x "$CONF/hypr/scripts/palette.sh" ]; then
    "$CONF/hypr/scripts/palette.sh" >/dev/null 2>&1 && ok "colours → terminals, waybar, btop, editors"
else
    warn "palette.sh missing — colours stay at their defaults"
fi
# Миниатюры обоев — в фоне: карусель показывает их мгновенно, а без прогрева
# первое открытие читало бы исходники по 4K.
[ -x "$CONF/panacea/scripts/thumbs.sh" ] \
    && (setsid "$CONF/panacea/scripts/thumbs.sh" all >/dev/null 2>&1 &) \
    && ok "wallpaper thumbnails warming up in the background"

# Идёт обновление? Тогда перезапуск не наш.
#
# Установщик убивает qs — а update.sh запущен ИЗ оболочки и умирал вместе с
# ней прямо здесь, не успев вернуть настройки, записать список изменений и
# отметить версию. Свежий update.sh теперь сам передаёт нам --no-restart, но
# у людей на руках старые копии, которые про это не знают. Решаем за них:
# идёт обновление — оболочку не трогаем, Quickshell сам перечитает файлы.
if pgrep -f "update\.sh apply" >/dev/null 2>&1; then
    DO_RESTART=0
fi

step "Starting the shell"
if [ "$DO_RESTART" != "1" ]; then
    ok "restart skipped"
elif command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    hyprctl reload >/dev/null 2>&1
    # Обои живут отдельно от палитры: ставим последние выбранные (на чистой
    # установке — те, что лежат в wallpaper.conf репозитория).
    [ -x "$CONF/hypr/scripts/switch_theme.sh" ] \
        && "$CONF/hypr/scripts/switch_theme.sh" --restore >/dev/null 2>&1
    pkill -x qs >/dev/null 2>&1; sleep 1
    # Та же переменная, что и в автозапуске (hypr/lua/programs.lua): без неё
    # Qt на драйвере NVIDIA берёт «basic render loop» и крутит анимации от
    # таймера в 16 мс — 60 кадров на любом мониторе. Здесь она нужна отдельно:
    # оболочку после установки запускает этот скрипт, а не автозапуск, и до
    # следующего входа остров шёл бы рывками.
    (setsid "$CONF/panacea/scripts/start.sh" >/dev/null 2>&1 &)
    ok "reloaded Hyprland and started the pill"
else
    warn "Hyprland isn't running here — everything comes up at next login"
fi

printf '\n%s✓ Done.%s\n' "$OK" "$N"
printf '%sSUPER+A launcher · SUPER+Z quick settings · SUPER+Tab workspaces · SUPER+E files%s\n' "$DIM" "$N"
printf '%sSUPER+I settings · SUPER+/ shortcuts · or hover the pill.%s\n' "$DIM" "$N"
# Алиасы живут в fish и появляются в новой сессии, а не в том окне, из
# которого шла установка: оболочка, уже запущенная, свой конфиг не
# перечитывает. После перезагрузки ниже это перестаёт быть вопросом.
printf '%sls · ll · lt · c (clear) · upd (pacman -Syu) · ins (pacman -S) · ff — in a new terminal.%s\n' "$DIM" "$N"

# ------------------------------------------------------------------- reboot
# Половина установленного подхватывается только при новом входе: сессия видит
# новые группы и службы, портал перечитывает окружение, Hyprland — свой
# конфиг с нуля. Возвращаться в наполовину старую сессию и гадать, почему
# что-то не так, — худший первый опыт, чем одна перезагрузка.
#
# При обновлении сюда не доходит: update.sh зовёт установщик с --no-restart.
if [ "$DO_RESTART" = "1" ]; then
    if [ "$ASSUME_YES" = "1" ]; then
        printf '\n%sRebooting in 10 seconds — Ctrl+C to stay.%s\n' "$B" "$N"
        sleep 10 && systemctl reboot
    elif ask $'\nReboot now? Everything comes up clean after it'; then
        systemctl reboot
    else
        printf '%sLog out and back in when convenient.%s\n' "$DIM" "$N"
    fi
fi
