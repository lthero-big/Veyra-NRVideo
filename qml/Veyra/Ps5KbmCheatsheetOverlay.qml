// In-app dynamic keybinding cheatsheet overlay for PS5 Stepless KBM mapping (default F1).
// Uses videoCover: true to render above native D3D12 video, and switches to passiveVideoCover
// + click-through while captured so it never steals focus or interrupts game mouse capture.
import QtQuick
import QtQuick.Layouts

Rectangle {
    id: overlay
    objectName: "ps5-kbm-cheatsheet"

    property var kbm: ({})
    property bool shown: false
    property int maxWidth: 840
    property int maxHeight: 620
    signal closeRequested()

    readonly property bool available: kbm.available === true
    readonly property bool captured: kbm.captured === true
    readonly property bool vehicleMode: kbm.vehicleMode === true
    readonly property var bindings: kbm.bindings || ({})
    readonly property string captureKeyLabel: kbm.toggleCaptureKeyLabel || "F6"
    readonly property string cheatsheetKeyLabel: kbm.cheatsheetKeyLabel || "F1"
    readonly property string modeKeyLabel: kbm.toggleModeKeyLabel || "B"
    readonly property bool vehicleMouseToBumpers: kbm.vehicleMouseToBumpers !== false
    readonly property bool vehicleSpaceHandbrake: kbm.vehicleSpaceHandbrake !== false
    readonly property bool autoVehicleOnTriangle: kbm.autoVehicleOnTriangle === true

    function presetLabel(id) {
        switch (id) {
        case "fps": return qsTr("通用 FPS")
        case "tps": return qsTr("通用 TPS")
        case "vehicle": return qsTr("载具双模式")
        case "gta_pc": return qsTr("GTA (PC 键位)")
        default: return qsTr("自定义")
        }
    }

    function keyText(actionId, fallback) {
        const pair = bindings[actionId]
        if (!pair) return fallback || "—"
        const p = String(pair.primaryLabel || "")
        const s = String(pair.secondaryLabel || "")
        if (p.length > 0 && s.length > 0) return p + " / " + s
        if (p.length > 0) return p
        if (s.length > 0) return s
        return fallback || "—"
    }

    // Cut out of the native D3D12 video HWND so the overlay renders cleanly over the picture.
    // While captured, passiveVideoCover + enabled:false makes it 100% mouse pass-through.
    readonly property bool videoCover: true
    readonly property bool passiveVideoCover: captured
    property real coverRadius: 16
    enabled: !captured

    opacity: (shown && available) ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: Theme.d(160) } }

    width: Math.max(520, Math.min(maxWidth, 820))
    height: Math.min(maxHeight, contentCol.implicitHeight + 36)
    clip: true
    radius: 16
    color: Theme.dusk ? Qt.rgba(0.08, 0.07, 0.15, 0.92) : Qt.rgba(0.06, 0.06, 0.08, 0.92)
    border.width: 1
    border.color: vehicleMode ? Qt.rgba(0.961, 0.784, 0.294, 0.50) : Theme.stroke2

    component BindingRow: RowLayout {
        id: rowRoot
        property string badge: ""
        property string label: ""
        property string keys: "—"
        property bool highlight: false
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            implicitWidth: Math.max(40, badgeText.implicitWidth + 10)
            implicitHeight: 20
            radius: 5
            color: rowRoot.highlight ? Theme.warnGlow : Qt.rgba(1, 1, 1, 0.07)
            border.width: 1
            border.color: rowRoot.highlight ? Qt.rgba(0.961, 0.784, 0.294, 0.45) : Theme.stroke
            Text {
                id: badgeText
                anchors.centerIn: parent
                text: rowRoot.badge
                color: rowRoot.highlight ? Theme.warn : Theme.t2
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.variableAxes: Theme.axesDemiBold
            }
        }

        Text {
            Layout.fillWidth: true
            text: rowRoot.label
            color: rowRoot.highlight ? Theme.t1 : Theme.t2
            font.family: Theme.fontUi
            font.pixelSize: 12
            elide: Text.ElideRight
        }

        Rectangle {
            implicitWidth: Math.max(44, keyCapText.implicitWidth + 12)
            implicitHeight: 22
            radius: 6
            color: Theme.card3
            border.width: 1
            border.color: Theme.stroke2
            Text {
                id: keyCapText
                anchors.centerIn: parent
                text: rowRoot.keys
                color: Theme.t1
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.weight: Font.Medium
            }
        }
    }

    ColumnLayout {
        id: contentCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 18
        spacing: 12

        // Header bar
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                implicitWidth: 28
                implicitHeight: 28
                radius: 8
                color: Theme.accentSoft
                VIcon {
                    anchors.centerIn: parent
                    name: "key"
                    color: Theme.accent
                }
            }

            Text {
                text: qsTr("PS5 键鼠键位速查表")
                color: Theme.t1
                font.family: Theme.fontUi
                font.pixelSize: 16
                font.weight: Font.DemiBold
                font.variableAxes: Theme.axesDemiBold
            }

            VTag {
                objectName: "ps5-kbm-cheatsheet-mode-tag"
                text: overlay.vehicleMode ? qsTr("当前：驾驶模式") : qsTr("当前：步行模式")
                kind: overlay.vehicleMode ? "warn" : "ok"
            }

            VTag {
                text: overlay.captured ? qsTr("捕获中 · 鼠标穿透") : qsTr("未捕获")
                kind: overlay.captured ? "acc" : ""
            }

            Item { Layout.fillWidth: true }

            Text {
                text: overlay.captured
                    ? qsTr("再按 %1 收起").arg(overlay.cheatsheetKeyLabel)
                    : qsTr("按 %1 或 Esc 收起").arg(overlay.cheatsheetKeyLabel)
                color: Theme.t3
                font.family: Theme.fontUi
                font.pixelSize: 12
            }

            VButton {
                objectName: "ps5-kbm-cheatsheet-close"
                visible: !overlay.captured
                text: qsTr("关闭")
                ghost: true
                fontSize: 12
                onClicked: overlay.closeRequested()
            }
        }

        // Section 1: Global hotkeys & current parameter summary
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: summaryCol.implicitHeight + 18
            radius: 10
            color: Theme.card2
            border.width: 1
            border.color: Theme.stroke

            ColumnLayout {
                id: summaryCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 9
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Text {
                        text: qsTr("1. 全局热键与当前参数")
                        color: Theme.accent
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.variableAxes: Theme.axesDemiBold
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: qsTr("预设：%1 · %2 DPI · 灵敏度 %3 / %4 · ADS %5×")
                            .arg(overlay.presetLabel(String(overlay.kbm.preset || "fps")))
                            .arg(Math.round(Number(overlay.kbm.mouseDpi !== undefined ? overlay.kbm.mouseDpi : 1600)))
                            .arg(Number(overlay.kbm.sensitivityX !== undefined ? overlay.kbm.sensitivityX : 1.2).toFixed(2))
                            .arg(Number(overlay.kbm.sensitivityY !== undefined ? overlay.kbm.sensitivityY : 1.2).toFixed(2))
                            .arg(Number(overlay.kbm.adsMultiplier !== undefined ? overlay.kbm.adsMultiplier : 0.6).toFixed(2))
                        color: Theme.t2
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    VTag {
                        text: qsTr("捕获 / 释放：%1").arg(overlay.captureKeyLabel)
                        kind: "acc"
                    }
                    VTag {
                        text: qsTr("步行 / 驾驶：%1").arg(overlay.modeKeyLabel)
                        kind: overlay.vehicleMode ? "warn" : ""
                    }
                    VTag {
                        text: qsTr("键位速查表：%1").arg(overlay.cheatsheetKeyLabel)
                        kind: "ok"
                    }
                    VTag {
                        text: qsTr("紧急释放：Ctrl+Alt+Shift+Z")
                        kind: ""
                    }
                    Item { Layout.fillWidth: true }
                }
            }
        }

        // Sections 2, 3, 4 in a balanced 2-column grid
        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            rowSpacing: 12

            // Left column: Section 2 (Movement & Vehicle) + Section 4 (D-Pad & System)
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.alignment: Qt.AlignTop
                spacing: 12

                // Section 2: Movement & Vehicle
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: moveCol.implicitHeight + 20
                    radius: 10
                    color: Theme.card2
                    border.width: 1
                    border.color: overlay.vehicleMode ? Qt.rgba(0.961, 0.784, 0.294, 0.45) : Theme.stroke

                    ColumnLayout {
                        id: moveCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                text: qsTr("2. 移动与载具模式")
                                color: Theme.t1
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                font.variableAxes: Theme.axesDemiBold
                            }
                            Item { Layout.fillWidth: true }
                            VTag {
                                text: qsTr("步行")
                                kind: !overlay.vehicleMode ? "ok" : ""
                            }
                            VTag {
                                text: qsTr("驾驶")
                                kind: overlay.vehicleMode ? "warn" : ""
                            }
                        }

                        BindingRow {
                            badge: "LS"
                            label: qsTr("步行移动（左摇杆）")
                            keys: overlay.keyText("moveUp", "W") + " / " + overlay.keyText("moveLeft", "A") + " / "
                                + overlay.keyText("moveDown", "S") + " / " + overlay.keyText("moveRight", "D")
                        }
                        BindingRow {
                            badge: "Walk"
                            label: qsTr("步行静步按住")
                            keys: overlay.keyText("walkSlow", "LAlt")
                        }
                        BindingRow {
                            badge: "R2/L2"
                            label: qsTr("驾驶油门 / 刹车倒车")
                            keys: overlay.keyText("moveUp", "W") + " = R2 · " + overlay.keyText("moveDown", "S") + " = L2"
                            highlight: overlay.vehicleMode
                        }
                        BindingRow {
                            badge: "Steer"
                            label: qsTr("驾驶渐进转向")
                            keys: overlay.keyText("moveLeft", "A") + " / " + overlay.keyText("moveRight", "D")
                            highlight: overlay.vehicleMode
                        }
                        BindingRow {
                            badge: "R1"
                            label: overlay.vehicleSpaceHandbrake
                                ? qsTr("驾驶手刹（已启用）")
                                : qsTr("驾驶手刹（已关闭）")
                            keys: overlay.vehicleSpaceHandbrake ? "Space" : qsTr("关闭")
                            highlight: overlay.vehicleMode && overlay.vehicleSpaceHandbrake
                        }
                        BindingRow {
                            badge: "△↔"
                            label: overlay.autoVehicleOnTriangle
                                ? qsTr("上/下车自动切驾驶（已开启）")
                                : qsTr("上/下车自动切驾驶（已关闭）")
                            keys: overlay.keyText("triangle", "F") + " / " + overlay.modeKeyLabel
                            highlight: overlay.autoVehicleOnTriangle
                        }
                    }
                }

                // Section 4: D-Pad & System
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: sysCol.implicitHeight + 20
                    radius: 10
                    color: Theme.card2
                    border.width: 1
                    border.color: Theme.stroke

                    ColumnLayout {
                        id: sysCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 6

                        Text {
                            text: qsTr("4. 十字键与系统功能")
                            color: Theme.t1
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            font.variableAxes: Theme.axesDemiBold
                        }

                        BindingRow { badge: "↑"; label: qsTr("十字键 上（手机 / 道具）"); keys: overlay.keyText("dpadUp") }
                        BindingRow { badge: "↓"; label: qsTr("十字键 下（切角色 / 地图）"); keys: overlay.keyText("dpadDown") }
                        BindingRow { badge: "←"; label: qsTr("十字键 左（投掷 / 电台）"); keys: overlay.keyText("dpadLeft") }
                        BindingRow { badge: "→"; label: qsTr("十字键 右（互动 / 车灯）"); keys: overlay.keyText("dpadRight") }
                        BindingRow { badge: "Pad"; label: qsTr("触摸板（视角 / 地图）"); keys: overlay.keyText("touchpad") }
                        BindingRow { badge: "Opt"; label: qsTr("Options（暂停菜单）"); keys: overlay.keyText("options") }
                        BindingRow { badge: "Shr/PS"; label: qsTr("Share / PS 主页键"); keys: overlay.keyText("share") + " · " + overlay.keyText("ps") }
                    }
                }
            }

            // Right column: Section 3 (Combat & Core Actions)
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.alignment: Qt.AlignTop
                implicitHeight: combatCol.implicitHeight + 20
                radius: 10
                color: Theme.card2
                border.width: 1
                border.color: Theme.stroke

                ColumnLayout {
                    id: combatCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 6

                    Text {
                        text: qsTr("3. 战斗与核心动作")
                        color: Theme.t1
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.variableAxes: Theme.axesDemiBold
                    }

                    BindingRow {
                        badge: "R2"
                        label: overlay.vehicleMode && overlay.vehicleMouseToBumpers
                            ? qsTr("开火（驾驶态映射 R1）")
                            : qsTr("开火 / 主扳机")
                        keys: overlay.keyText("r2", "LMB")
                    }
                    BindingRow {
                        badge: "L2"
                        label: overlay.vehicleMode && overlay.vehicleMouseToBumpers
                            ? qsTr("瞄准 ADS（驾驶态映射 L1）")
                            : qsTr("瞄准 / ADS 扳机")
                        keys: overlay.keyText("l2", "RMB")
                    }
                    BindingRow { badge: "L1"; label: qsTr("L1（武器轮盘 / 战术）"); keys: overlay.keyText("l1") }
                    BindingRow { badge: "R1"; label: qsTr("R1（掩体 / 副技能）"); keys: overlay.keyText("r1") }
                    BindingRow { badge: "L3"; label: qsTr("L3（潜行 / 鸣笛 / 疾跑）"); keys: overlay.keyText("l3") }
                    BindingRow { badge: "R3"; label: qsTr("R3（向后看 / 近战）"); keys: overlay.keyText("r3") }
                    BindingRow { badge: "L3+R3"; label: qsTr("慢时间 / 特殊能力组合键"); keys: overlay.keyText("l3r3", "CapsLock") }
                    BindingRow { badge: "✕"; label: qsTr("Cross（冲刺 / 跳跃 / 确认）"); keys: overlay.keyText("cross") }
                    BindingRow { badge: "○"; label: qsTr("Circle（换弹 / 蹲伏 / 近战）"); keys: overlay.keyText("circle") }
                    BindingRow { badge: "□"; label: qsTr("Square（跳跃 / 翻越 / 交互）"); keys: overlay.keyText("square") }
                    BindingRow { badge: "△"; label: qsTr("Triangle（上/下车 / 切枪）"); keys: overlay.keyText("triangle") }
                }
            }
        }
    }
}
