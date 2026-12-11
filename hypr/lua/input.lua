local input_ok, input_data = pcall(require, "lua.input_data")
if not input_ok or type(input_data) ~= "table" then input_data = {} end

hl.config({
    input = {
        kb_layout  = input_data.layouts or "us,ru",
        kb_variant = input_data.variants or ",",
        kb_model   = "",
        -- Alt+Shift переключает раскладку
        kb_options = input_data.options or "grp:alt_shift_toggle",
        kb_rules   = "",
        follow_mouse = 1,
        sensitivity = 0,
        touchpad = {
            -- natural_scroll = true: содержимое следует за пальцами.
            -- Пальцы вверх => страница листается вниз.
            -- Если ощущается наоборот — поставь false, это единственная строка.
            natural_scroll = true,
            scroll_factor = 1.0,
            disable_while_typing = true,
            tap_to_click = true,
            -- drag_lock оставлял кнопку «нажатой» после отпускания пальца:
            -- выделение продолжалось само по себе, пока не тапнешь ещё раз
            drag_lock = false,
            clickfinger_behavior = true,
        },
    },
})

-- ---------------------------------------------------------------- жесты
--
-- Используем ВСТРОЕННЫЕ действия Hyprland, а не свои Lua-обработчики.
-- Разница принципиальная: обработчик срабатывает один раз, когда пальцы уже
-- отпущены, поэтому окно до последнего стояло на месте. Встроенные жесты
-- (CCloseTrackpadGesture, CFullscreenTrackpadGesture и другие) обновляются
-- на каждом движении, и окно едет за пальцами в реальном времени.
--
-- Обратный ход тоже работает: не довёл жест до конца — окно вернётся на место.

-- Какой жест что делает, выбирается в настройках (Super+I -> Устройства ->
-- Жесты) и попадает сюда через lua/gestures_data.lua (scripts/gengestures.sh).
-- Без этого файла — заводские значения ниже.
local g_ok, gdata = pcall(require, "lua.gestures_data")
if not g_ok or type(gdata) ~= "table" then gdata = {} end
local gslots = type(gdata.slots) == "table" and gdata.slots or {}

local GESTURE_DEFAULTS = {
    swipe3h = "workspace", swipe3u = "fullscreen", swipe3d = "close",
    swipe4h = "move",      swipe4u = "none",       swipe4d = "float",
    pinchIn = "launchpad", pinchOut = "showdesktop",
}

-- Направления в настройках — как их видит человек. Hyprland же (с
-- natural_scroll) видит вертикаль и щипок наоборот: пальцы вверх приходят как
-- «down», сходящиеся пальцы — как «pinchout». Проверено на тачпаде MacBook.
-- gesturesInvert в настройках — для тачпадов, где это не так.
local inv = gdata.invert == true
local GESTURE_DIRS = {
    swipe3h = { 3, "horizontal" },
    swipe3u = { 3, inv and "up" or "down" },
    swipe3d = { 3, inv and "down" or "up" },
    swipe4h = { 4, "horizontal" },
    swipe4u = { 4, inv and "up" or "down" },
    swipe4d = { 4, inv and "down" or "up" },
    pinchIn  = { 4, inv and "pinchin" or "pinchout" },
    pinchOut = { 4, inv and "pinchout" or "pinchin" },
}

local PANACEA = os.getenv("HOME") .. "/.config/panacea"
local QS = "qs -c " .. PANACEA .. " ipc call pill "
local function run(cmd)
    return function() hl.dispatch(hl.dsp.exec_cmd(cmd)) end
end

-- Встроенные действия (строкой) едут за пальцами и откатываются, если жест не
-- довести. Свои (функцией) срабатывают один раз, когда пальцы отпущены, —
-- для оверлеев этого и достаточно. Обзор и Launchpad — переключатели: тот же
-- жест закрывает. «Показать рабочий стол» сперва закрывает открытый оверлей.
local GESTURE_ACTIONS = {
    workspace     = "workspace",
    move          = "move",
    close         = "close",
    fullscreen    = "fullscreen",
    float         = "float",
    overview      = run(QS .. "overview"),
    launchpad     = run(QS .. "launchpad"),
    launcher      = run(QS .. "launcher"),
    controls      = run(QS .. "controls"),
    notifications = run(QS .. "notifications"),
    showdesktop   = run(PANACEA .. "/scripts/showdesktop.sh spread"),
    scratchpad    = function() hl.dispatch(hl.dsp.workspace.toggle_special("magic")) end,
}

if gdata.enabled ~= false then
    for _, slot in ipairs({ "swipe3h", "swipe3u", "swipe3d", "swipe4h",
                            "swipe4u", "swipe4d", "pinchIn", "pinchOut" }) do
        local name = gslots[slot] or GESTURE_DEFAULTS[slot]
        if name == "launchpad" and gdata.launchpad == false then name = "none" end
        local action = GESTURE_ACTIONS[name]
        if action then
            local d = GESTURE_DIRS[slot]
            hl.gesture({ fingers = d[1], direction = d[2], action = action })
        end
    end
end

-- Блок hl.device({ name = "epic-mouse-v1", ... }) убран намеренно: это
-- устройство из примера в стоковом конфиге Hyprland, которого нет ни у кого.
-- Зато настройка устройства перебивает общую — и у того, чья мышь однажды
-- назвалась бы так же, ползунок скорости в настройках молча ничего не делал
-- бы. Скорость и разгон теперь живут в окне настроек (раздел Mouse).
