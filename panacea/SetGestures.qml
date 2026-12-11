pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

// Жесты тачпада. Каждый слот — свой выпадающий список действий; выбор
// уходит в settings.json, а scripts/gengestures.sh собирает из него
// hypr/lua/gestures_data.lua, который читает hypr/lua/input.lua.
//
// Направления подписаны так, как их видит человек: «вверх» — пальцы идут
// вверх. Как это переводится на язык Hyprland, решает input.lua.
ColumnLayout {
    id: page

    property var sys

    Layout.fillWidth: true
    spacing: 12

    readonly property bool on: page.sys.cfg.gesturesEnabled

    // Горизонталь — только встроенные действия Hyprland: стол и окно едут за
    // пальцами. Для них нужен жест «влево-вправо» целиком.
    readonly property var horizontalActions: [
        { id: "none",      text: page.sys.tr("Ничего") },
        { id: "workspace", text: page.sys.tr("Переключить стол") },
        { id: "move",      text: page.sys.tr("Двигать окно") }
    ]
    readonly property var singleActions: [
        { id: "none",          text: page.sys.tr("Ничего") },
        { id: "overview",      text: page.sys.tr("Обзор столов") },
        { id: "launchpad",     text: page.sys.cfg.featLaunchpad
                                     ? "Launchpad" : page.sys.tr("Launchpad (выключен)"),
          disabled: !page.sys.cfg.featLaunchpad },
        { id: "showdesktop",   text: page.sys.tr("Показать рабочий стол") },
        { id: "launcher",      text: page.sys.tr("Поиск приложений") },
        { id: "controls",      text: page.sys.tr("Быстрые настройки") },
        { id: "notifications", text: page.sys.tr("Уведомления") },
        { id: "scratchpad",    text: page.sys.tr("Спецстол") },
        { id: "close",         text: page.sys.tr("Закрыть окно") },
        { id: "fullscreen",    text: page.sys.tr("Во весь экран") },
        { id: "float",         text: page.sys.tr("Плавающее окно") }
    ]

    function setSlot(slot, id) {
        page.sys.cfg["gesture_" + slot] = id;
        page.sys.applyGestures();
    }

    // Строки слотов. Repeater, а не inline-компонент: делегатам нужен id
    // страницы, а inline-компоненту id окружающего файла не видны.
    readonly property var threeFinger: [
        { slot: "swipe3h", horizontal: true,  label: page.sys.tr("Влево и вправо") },
        { slot: "swipe3u", horizontal: false, label: page.sys.tr("Вверх") },
        { slot: "swipe3d", horizontal: false, label: page.sys.tr("Вниз") }
    ]
    readonly property var fourFinger: [
        { slot: "swipe4h",  horizontal: true,  label: page.sys.tr("Влево и вправо") },
        { slot: "swipe4u",  horizontal: false, label: page.sys.tr("Вверх") },
        { slot: "swipe4d",  horizontal: false, label: page.sys.tr("Вниз") },
        { slot: "pinchIn",  horizontal: false, label: page.sys.tr("Сведение большого и трёх пальцев") },
        { slot: "pinchOut", horizontal: false, label: page.sys.tr("Разведение большого и трёх пальцев") }
    ]

    Component {
        id: rowDelegate
        SetPick {
            id: row
            required property var modelData
            sys: page.sys
            enabled: page.on
            opacity: page.on ? 1 : 0.45
            label: row.modelData.label
            options: row.modelData.horizontal ? page.horizontalActions : page.singleActions
            value: page.sys.cfg["gesture_" + row.modelData.slot]
            visibleRows: 11
            onPicked: id => page.setSlot(row.modelData.slot, id)
        }
    }

    Text {
        Layout.fillWidth: true
        visible: !Compositor.isHyprland
        text: page.sys.tr("В Niri жесты задаются в ~/.config/niri/config.kdl.")
        color: page.sys.colMuted
        wrapMode: Text.WordWrap
        font { family: page.sys.fontBody; pixelSize: page.sys.fontSize - 4 }
    }

    SetCard {
        sys: page.sys
        visible: Compositor.isHyprland

        SetToggle {
            sys: page.sys
            label: page.sys.tr("Жесты тачпада")
            sub: page.sys.tr("Свайпы тремя и четырьмя пальцами и щипок. Выключите, если тачпада нет или жесты мешают.")
            on: page.on
            onToggled: v => { page.sys.cfg.gesturesEnabled = v; page.sys.applyGestures(); }
        }

        SetToggle {
            sys: page.sys
            enabled: page.on
            opacity: page.on ? 1 : 0.45
            label: page.sys.tr("Перевернуть направления")
            sub: page.sys.tr("Если вверх срабатывает как вниз, а сведение пальцев — как разведение.")
            on: page.sys.cfg.gesturesInvert
            onToggled: v => { page.sys.cfg.gesturesInvert = v; page.sys.applyGestures(); }
        }
    }

    SetCard {
        sys: page.sys
        visible: Compositor.isHyprland

        SetLabel { sys: page.sys; text: page.sys.tr("Три пальца") }
        Repeater { model: page.threeFinger; delegate: rowDelegate }
    }

    SetCard {
        sys: page.sys
        visible: Compositor.isHyprland

        SetLabel { sys: page.sys; text: page.sys.tr("Четыре пальца") }
        Repeater { model: page.fourFinger; delegate: rowDelegate }

        Text {
            Layout.fillWidth: true
            text: page.sys.tr("Обзор и Launchpad закрываются тем же жестом. «Показать рабочий стол» сначала закрывает открытый Launchpad или обзор, повторный жест возвращает окна.")
            color: page.sys.colMuted
            wrapMode: Text.WordWrap
            font { family: page.sys.fontBody; pixelSize: page.sys.fontSize - 4 }
        }
    }

    SetCard {
        sys: page.sys
        visible: Compositor.isHyprland

        SetLabel { sys: page.sys; text: page.sys.tr("Сброс") }

        SetButton {
            sys: page.sys
            text: page.sys.tr("Вернуть заводские")
            onClicked: {
                var d = { swipe3h: "workspace", swipe3u: "fullscreen", swipe3d: "close",
                          swipe4h: "move", swipe4u: "none", swipe4d: "float",
                          pinchIn: "launchpad", pinchOut: "showdesktop" };
                for (var k in d) page.sys.cfg["gesture_" + k] = d[k];
                page.sys.cfg.gesturesEnabled = true;
                page.sys.cfg.gesturesInvert = false;
                page.sys.applyGestures();
            }
        }
    }
}
