// Live Gamepad Visualizer & Offline Feel Tester.
// Draws real-time DualSense left/right stick discs (with radial anti-deadzone reference ring),
// L2/R2 analog trigger bars, and button highlight badges. Supports offline mouse/keyboard
// preview directly inside the test pad without connecting to a PS5.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    objectName: "ps5-kbm-visualizer"
    property var live: ({})
    property real antiDeadzone: 0.14
    property real axialDeadzone: 0.08
    property bool captured: false
    property bool recordingKey: false

    // Callbacks / signals for offline preview input
    signal previewMove(real dx, real dy)
    signal previewKey(int keyCode, bool down)
    signal previewWheel(int delta)

    // Resolved telemetry with safe defaults
    readonly property real leftX: Number(live.leftX || 0)
    readonly property real leftY: Number(live.leftY || 0)
    readonly property real rightX: Number(live.rightX || 0)
    readonly property real rightY: Number(live.rightY || 0)
    readonly property real l2: Math.max(0, Math.min(1, Number(live.l2 || 0)))
    readonly property real r2: Math.max(0, Math.min(1, Number(live.r2 || 0)))
    readonly property int buttons: Number(live.buttons || 0)
    readonly property bool adsActive: live.adsActive === true
    readonly property bool slowWalkActive: live.slowWalkActive === true
    readonly property bool vehicleMode: live.vehicleMode === true
    readonly property bool turnSpeedCapped: live.turnSpeedCapped === true
    readonly property real saturationRatio: Math.max(0, Number(live.saturationRatio || 0))
    readonly property real carryOverRemainingMs: Math.max(0, Number(live.carryOverRemainingMs || 0))
    readonly property bool capAlertActive: turnSpeedCapped || saturationRatio > 1.0 || carryOverRemainingMs > 0.5
    readonly property real rightMagnitude: Math.min(1, Math.hypot(rightX, rightY))

    // Track keys pressed during offline keyboard testing so none stay stuck on focus loss
    property var heldPreviewCodes: ({})

    function releaseAllPreviewKeys() {
        const keys = Object.keys(heldPreviewCodes)
        if (keys.length === 0) return
        heldPreviewCodes = ({})
        for (let i = 0; i < keys.length; ++i) {
            previewKey(Number(keys[i]), false)
        }
    }

    // Fallback PC Scan Code Set 1 table when nativeScanCode is 0 (e.g. synthetic test events)
    function scanCodeFromEvent(event) {
        const nativeCode = Number(event.nativeScanCode || 0) & 0x1FF
        if (nativeCode > 0) return nativeCode
        const map = {}
        map[Qt.Key_Escape] = 0x01; map[Qt.Key_1] = 0x02; map[Qt.Key_2] = 0x03; map[Qt.Key_3] = 0x04
        map[Qt.Key_4] = 0x05; map[Qt.Key_5] = 0x06; map[Qt.Key_6] = 0x07; map[Qt.Key_7] = 0x08
        map[Qt.Key_8] = 0x09; map[Qt.Key_9] = 0x0A; map[Qt.Key_0] = 0x0B; map[Qt.Key_Tab] = 0x0F
        map[Qt.Key_Q] = 0x10; map[Qt.Key_W] = 0x11; map[Qt.Key_E] = 0x12; map[Qt.Key_R] = 0x13
        map[Qt.Key_T] = 0x14; map[Qt.Key_Y] = 0x15; map[Qt.Key_U] = 0x16; map[Qt.Key_I] = 0x17
        map[Qt.Key_O] = 0x18; map[Qt.Key_P] = 0x19; map[Qt.Key_Return] = 0x1C; map[Qt.Key_Enter] = 0x1C
        map[Qt.Key_Control] = 0x1D; map[Qt.Key_A] = 0x1E; map[Qt.Key_S] = 0x1F; map[Qt.Key_D] = 0x20
        map[Qt.Key_F] = 0x21; map[Qt.Key_G] = 0x22; map[Qt.Key_H] = 0x23; map[Qt.Key_J] = 0x24
        map[Qt.Key_K] = 0x25; map[Qt.Key_L] = 0x26; map[Qt.Key_Shift] = 0x2A; map[Qt.Key_Z] = 0x2C
        map[Qt.Key_X] = 0x2D; map[Qt.Key_C] = 0x2E; map[Qt.Key_V] = 0x2F; map[Qt.Key_B] = 0x30
        map[Qt.Key_N] = 0x31; map[Qt.Key_M] = 0x32; map[Qt.Key_Alt] = 0x38; map[Qt.Key_Space] = 0x39
        map[Qt.Key_CapsLock] = 0x3A; map[Qt.Key_F1] = 0x3B; map[Qt.Key_F2] = 0x3C; map[Qt.Key_F3] = 0x3D
        map[Qt.Key_F4] = 0x3E; map[Qt.Key_F5] = 0x3F; map[Qt.Key_F6] = 0x40; map[Qt.Key_F7] = 0x41
        map[Qt.Key_F8] = 0x42; map[Qt.Key_F9] = 0x43; map[Qt.Key_F10] = 0x44; map[Qt.Key_F11] = 0x57
        map[Qt.Key_F12] = 0x58; map[Qt.Key_Home] = 0x147; map[Qt.Key_Up] = 0x148
        map[Qt.Key_PageUp] = 0x149; map[Qt.Key_Left] = 0x14B; map[Qt.Key_Right] = 0x14D
        map[Qt.Key_End] = 0x14F; map[Qt.Key_Down] = 0x150; map[Qt.Key_PageDown] = 0x151
        map[Qt.Key_Insert] = 0x152; map[Qt.Key_Delete] = 0x153
        return map[event.key] || 0
    }

    function mouseCodeFromButton(button) {
        if (button === Qt.LeftButton) return 0x1001
        if (button === Qt.MiddleButton) return 0x1002
        if (button === Qt.RightButton) return 0x1003
        if (button === Qt.BackButton || button === Qt.XButton1) return 0x1004
        if (button === Qt.ForwardButton || button === Qt.XButton2) return 0x1005
        return 0
    }

    onLeftXChanged: leftStickCanvas.requestPaint()
    onLeftYChanged: leftStickCanvas.requestPaint()
    onRightXChanged: rightStickCanvas.requestPaint()
    onRightYChanged: rightStickCanvas.requestPaint()
    onAntiDeadzoneChanged: rightStickCanvas.requestPaint()
    onAxialDeadzoneChanged: rightStickCanvas.requestPaint()
    onAdsActiveChanged: rightStickCanvas.requestPaint()
    onSlowWalkActiveChanged: leftStickCanvas.requestPaint()
    onVehicleModeChanged: leftStickCanvas.requestPaint()

    Connections {
        target: Theme
        function onPaletteNameChanged() { leftStickCanvas.requestPaint(); rightStickCanvas.requestPaint() }
        function onAccentNameChanged() { leftStickCanvas.requestPaint(); rightStickCanvas.requestPaint() }
    }

    radius: 12
    color: Theme.card2
    border.width: 1
    border.color: previewInput.activeFocus ? Theme.accent : Theme.stroke
    implicitHeight: 248

    // DualSense semantic button definitions matching ControllerState::Button bitmask
    readonly property var buttonBadges: [
        { label: "L1", bit: 1 << 8 },
        { label: "R1", bit: 1 << 9 },
        { label: "L3", bit: 1 << 10 },
        { label: "R3", bit: 1 << 11 },
        { label: "✕", bit: 1 << 0 },
        { label: "○", bit: 1 << 1 },
        { label: "□", bit: 1 << 2 },
        { label: "△", bit: 1 << 3 },
        { label: "↑", bit: 1 << 6 },
        { label: "↓", bit: 1 << 7 },
        { label: "←", bit: 1 << 4 },
        { label: "→", bit: 1 << 5 },
        { label: "Sh", bit: 1 << 13 },
        { label: "Op", bit: 1 << 12 },
        { label: "Pad", bit: 1 << 14 },
        { label: "PS", bit: 1 << 15 }
    ]

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("实时手柄可视化")
                color: Theme.t1
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsBody
                font.weight: Font.DemiBold
                font.variableAxes: Theme.axesDemiBold
            }
            Item { Layout.fillWidth: true }
            VTag {
                visible: root.adsActive
                text: "ADS"
                kind: "ok"
            }
            VTag {
                visible: root.slowWalkActive
                text: qsTr("静步")
                kind: "exp"
            }
            VTag {
                text: root.vehicleMode ? qsTr("驾驶") : "FPS"
                kind: root.vehicleMode ? "warn" : "acc"
            }
            VTag {
                text: root.captured ? qsTr("实机捕获") : previewInput.activeFocus ? qsTr("试手感中") : qsTr("离线预览")
                kind: root.captured || previewInput.activeFocus ? "ok" : ""
            }
        }

        // Interactive live preview surface: sticks + triggers
        Rectangle {
            id: previewInput
            objectName: "ps5-kbm-preview-pad"
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 8
            color: Theme.dusk ? "#110F1E" : "#101014"
            border.width: 1
            border.color: activeFocus ? Theme.accent : Theme.stroke
            focus: false
            activeFocusOnTab: true

            onActiveFocusChanged: if (!activeFocus) root.releaseAllPreviewKeys()

            Keys.onShortcutOverride: event => {
                if (activeFocus && !root.recordingKey) event.accepted = true
            }
            Keys.onPressed: event => {
                if (root.recordingKey || root.captured || event.isAutoRepeat) return
                if (event.key === Qt.Key_Escape) {
                    focus = false
                    event.accepted = true
                    return
                }
                const code = root.scanCodeFromEvent(event)
                if (code > 0) {
                    const next = Object.assign({}, root.heldPreviewCodes)
                    next[code] = true
                    root.heldPreviewCodes = next
                    root.previewKey(code, true)
                    event.accepted = true
                }
            }
            Keys.onReleased: event => {
                if (root.recordingKey || root.captured || event.isAutoRepeat) return
                const code = root.scanCodeFromEvent(event)
                if (code > 0) {
                    const next = Object.assign({}, root.heldPreviewCodes)
                    delete next[code]
                    root.heldPreviewCodes = next
                    root.previewKey(code, false)
                    event.accepted = true
                }
            }

            MouseArea {
                id: previewMouse
                anchors.fill: parent
                enabled: !root.recordingKey && !root.captured
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton | Qt.BackButton | Qt.ForwardButton
                cursorShape: Qt.CrossCursor
                property bool hasLast: false
                property real lastX: 0
                property real lastY: 0

                onEntered: hasLast = false
                onExited: hasLast = false
                onPositionChanged: mouse => {
                    if (hasLast) {
                        const dx = mouse.x - lastX
                        const dy = mouse.y - lastY
                        if (Math.abs(dx) > 0.01 || Math.abs(dy) > 0.01) {
                            root.previewMove(dx, dy)
                        }
                    }
                    lastX = mouse.x
                    lastY = mouse.y
                    hasLast = true
                }
                onPressed: mouse => {
                    previewInput.forceActiveFocus()
                    const code = root.mouseCodeFromButton(mouse.button)
                    if (code > 0) {
                        const next = Object.assign({}, root.heldPreviewCodes)
                        next[code] = true
                        root.heldPreviewCodes = next
                        root.previewKey(code, true)
                    }
                }
                onReleased: mouse => {
                    const code = root.mouseCodeFromButton(mouse.button)
                    if (code > 0) {
                        const next = Object.assign({}, root.heldPreviewCodes)
                        delete next[code]
                        root.heldPreviewCodes = next
                        root.previewKey(code, false)
                    }
                }
                onWheel: wheel => {
                    if (wheel.angleDelta.y !== 0) {
                        root.previewWheel(wheel.angleDelta.y)
                        wheel.accepted = true
                    }
                }
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 10

                // L2 vertical analog trigger gauge
                ColumnLayout {
                    Layout.fillHeight: true
                    spacing: 3
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "L2"
                        color: root.l2 > 0.05 ? Theme.ok : Theme.t3
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.variableAxes: Theme.axesDemiBold
                    }
                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillHeight: true
                        width: 10
                        radius: 5
                        color: Qt.rgba(1, 1, 1, 0.08)
                        border.width: 1
                        border.color: Theme.stroke
                        Rectangle {
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: Math.max(0, (parent.height - 2) * root.l2)
                            anchors.margins: 1
                            radius: 4
                            color: root.adsActive ? Theme.ok : Theme.accent
                        }
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: Math.round(root.l2 * 100) + "%"
                        color: Theme.t3
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }

                // Left Stick disc
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 2
                    Canvas {
                        id: leftStickCanvas
                        objectName: "ps5-kbm-left-stick"
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 88
                        Layout.preferredHeight: 88
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            const cx = width / 2
                            const cy = height / 2
                            const r = Math.min(cx, cy) - 6
                            if (r <= 2) return

                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.fillStyle = Theme.dusk ? "rgba(255, 255, 255, 0.03)" : "rgba(255, 255, 255, 0.025)"
                            ctx.fill()
                            ctx.lineWidth = 1.2
                            ctx.strokeStyle = Theme.stroke2
                            ctx.stroke()

                            // Crosshair
                            ctx.strokeStyle = Theme.stroke
                            ctx.lineWidth = 1
                            ctx.beginPath(); ctx.moveTo(cx - r, cy); ctx.lineTo(cx + r, cy); ctx.stroke()
                            ctx.beginPath(); ctx.moveTo(cx, cy - r); ctx.lineTo(cx, cy + r); ctx.stroke()

                            // Live vector (SDL/Chiaki Y axis: Up = negative, Down = positive -> matches Canvas Y-down)
                            const px = cx + Math.max(-1, Math.min(1, root.leftX)) * r
                            const py = cy + Math.max(-1, Math.min(1, root.leftY)) * r
                            const mag = Math.hypot(root.leftX, root.leftY)
                            if (mag > 0.01) {
                                ctx.strokeStyle = root.vehicleMode ? Theme.warn : Theme.ok
                                ctx.lineWidth = 2
                                ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(px, py); ctx.stroke()
                            }
                            ctx.beginPath()
                            ctx.arc(px, py, mag > 0.01 ? 5 : 3.5, 0, Math.PI * 2)
                            ctx.fillStyle = mag > 0.01 ? (root.vehicleMode ? Theme.warn : Theme.ok) : Theme.t3
                            ctx.fill()
                        }
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "LS " + root.leftX.toFixed(2) + ", " + root.leftY.toFixed(2)
                        color: Theme.t3
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                // Right Stick disc (with radial anti-deadzone reference circle)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 2
                    Canvas {
                        id: rightStickCanvas
                        objectName: "ps5-kbm-right-stick"
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 88
                        Layout.preferredHeight: 88
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            const cx = width / 2
                            const cy = height / 2
                            const r = Math.min(cx, cy) - 6
                            if (r <= 2) return

                            // Outer unit disc
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.fillStyle = Theme.dusk ? "rgba(255, 255, 255, 0.035)" : "rgba(255, 255, 255, 0.03)"
                            ctx.fill()
                            ctx.lineWidth = 1.2
                            ctx.strokeStyle = Theme.stroke2
                            ctx.stroke()

                            // Crosshair
                            ctx.strokeStyle = Theme.stroke
                            ctx.lineWidth = 1
                            ctx.beginPath(); ctx.moveTo(cx - r, cy); ctx.lineTo(cx + r, cy); ctx.stroke()
                            ctx.beginPath(); ctx.moveTo(cx, cy - r); ctx.lineTo(cx, cy + r); ctx.stroke()

                            // Axial / cross anti-deadzone reference bands (clipped to unit disc)
                            const ax = Math.max(0, Math.min(0.30, root.axialDeadzone))
                            if (ax > 0.005) {
                                const bw = r * ax
                                ctx.save()
                                ctx.beginPath()
                                ctx.arc(cx, cy, r, 0, Math.PI * 2)
                                ctx.clip()
                                ctx.fillStyle = "rgba(94, 212, 178, 0.09)"
                                ctx.fillRect(cx - r, cy - bw, r * 2, bw * 2)
                                ctx.fillRect(cx - bw, cy - r, bw * 2, r * 2)
                                ctx.setLineDash([2, 3])
                                ctx.strokeStyle = "rgba(94, 212, 178, 0.50)"
                                ctx.lineWidth = 1
                                ctx.beginPath(); ctx.moveTo(cx - r, cy - bw); ctx.lineTo(cx + r, cy - bw); ctx.stroke()
                                ctx.beginPath(); ctx.moveTo(cx - r, cy + bw); ctx.lineTo(cx + r, cy + bw); ctx.stroke()
                                ctx.beginPath(); ctx.moveTo(cx - bw, cy - r); ctx.lineTo(cx - bw, cy + r); ctx.stroke()
                                ctx.beginPath(); ctx.moveTo(cx + bw, cy - r); ctx.lineTo(cx + bw, cy + r); ctx.stroke()
                                ctx.restore()
                            }

                            // Radial anti-deadzone reference circle
                            const ad = Math.max(0, Math.min(0.45, root.antiDeadzone))
                            if (ad > 0.005) {
                                ctx.save()
                                ctx.setLineDash([3, 3])
                                ctx.beginPath()
                                ctx.arc(cx, cy, r * ad, 0, Math.PI * 2)
                                ctx.fillStyle = "rgba(245, 200, 75, 0.10)"
                                ctx.fill()
                                ctx.strokeStyle = "rgba(245, 200, 75, 0.78)"
                                ctx.lineWidth = 1.1
                                ctx.stroke()
                                ctx.restore()
                            }

                            // Live right-stick vector (SDL/Chiaki Y axis: Up = negative -> Canvas Y-down)
                            const px = cx + Math.max(-1, Math.min(1, root.rightX)) * r
                            const py = cy + Math.max(-1, Math.min(1, root.rightY)) * r
                            const mag = Math.hypot(root.rightX, root.rightY)
                            if (mag > 0.01) {
                                ctx.strokeStyle = root.adsActive ? Theme.ok : Theme.accent
                                ctx.lineWidth = 2.2
                                ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(px, py); ctx.stroke()
                                ctx.beginPath()
                                ctx.arc(px, py, 8.5, 0, Math.PI * 2)
                                ctx.fillStyle = root.adsActive ? "rgba(94, 212, 178, 0.25)" : "rgba(242, 135, 167, 0.28)"
                                ctx.fill()
                            }
                            ctx.beginPath()
                            ctx.arc(px, py, mag > 0.01 ? 5 : 3.5, 0, Math.PI * 2)
                            ctx.fillStyle = mag > 0.01 ? (root.adsActive ? Theme.ok : Theme.accent) : Theme.t3
                            ctx.fill()
                        }
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "RS " + root.rightX.toFixed(2) + ", " + root.rightY.toFixed(2)
                        color: Theme.t2
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                // R2 vertical analog trigger gauge
                ColumnLayout {
                    Layout.fillHeight: true
                    spacing: 3
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "R2"
                        color: root.r2 > 0.05 ? Theme.accent : Theme.t3
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.variableAxes: Theme.axesDemiBold
                    }
                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillHeight: true
                        width: 10
                        radius: 5
                        color: Qt.rgba(1, 1, 1, 0.08)
                        border.width: 1
                        border.color: Theme.stroke
                        Rectangle {
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: Math.max(0, (parent.height - 2) * root.r2)
                            anchors.margins: 1
                            radius: 4
                            color: Theme.accent
                        }
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: Math.round(root.r2 * 100) + "%"
                        color: Theme.t3
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }
            }
        }

        // Turn-Speed Cap & Flick Carry-Over saturation meter (XIM-style cap warning)
        RowLayout {
            id: capMeterRow
            objectName: "ps5-kbm-cap-meter"
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: root.capAlertActive ? qsTr("触顶补偿") : qsTr("速度饱和")
                color: root.capAlertActive ? "#FF7373" : Theme.t3
                font.family: Theme.fontUi
                font.pixelSize: 10
                font.weight: root.capAlertActive ? Font.DemiBold : Font.Normal
                font.variableAxes: root.capAlertActive ? Theme.axesDemiBold : ({})
            }
            Rectangle {
                id: capTrack
                Layout.fillWidth: true
                height: 6
                radius: 3
                color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1
                border.color: root.capAlertActive ? Qt.rgba(1, 0.42, 0.42, 0.65) : Theme.stroke
                // Fill scaled across 0%..150% so 100% cap mark sits at 2/3 width
                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 1
                    width: Math.max(0, Math.round((parent.width - 2) * Math.min(1, root.saturationRatio / 1.5)))
                    radius: 2
                    color: root.capAlertActive ? "#FF5D5D"
                         : root.saturationRatio >= 0.85 ? Theme.warn
                         : Theme.accent
                }
                // 100% turn-speed cap reference marker (at 1.0 / 1.5 of bar width)
                Rectangle {
                    x: Math.round((parent.width - 2) * (1.0 / 1.5)) + 1
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 1
                    color: Qt.rgba(1, 1, 1, 0.45)
                }
            }
            Text {
                objectName: "ps5-kbm-cap-readout"
                text: root.carryOverRemainingMs > 0.5
                      ? (Math.round(root.saturationRatio * 100) + "% · +" + Math.round(root.carryOverRemainingMs) + "ms")
                      : (Math.round(root.saturationRatio * 100) + "%")
                color: root.capAlertActive ? "#FF9B9B" : Theme.t3
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.weight: root.capAlertActive ? Font.DemiBold : Font.Normal
                font.variableAxes: root.capAlertActive ? Theme.axesDemiBold : ({})
            }
        }

        // Compact DualSense button highlight strip + offline test hint
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Flow {
                Layout.fillWidth: true
                spacing: 3
                Repeater {
                    model: root.buttonBadges
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: (root.buttons & modelData.bit) !== 0
                        width: Math.max(22, badgeText.implicitWidth + 8)
                        height: 18
                        radius: 4
                        color: active ? Theme.accent : Qt.rgba(1, 1, 1, 0.05)
                        border.width: 1
                        border.color: active ? Theme.accent : Theme.stroke
                        Text {
                            id: badgeText
                            anchors.centerIn: parent
                            text: modelData.label
                            color: active ? Theme.accentInk : Theme.t3
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.weight: active ? Font.DemiBold : Font.Normal
                            font.variableAxes: active ? Theme.axesDemiBold : ({})
                        }
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            text: previewInput.activeFocus
                  ? qsTr("在上方区域移动鼠标 / 按键盘即可离线试手感 · Esc 退出聚焦")
                  : qsTr("鼠标移入上方圆盘可即时预览摇杆，点击圆盘后可叠加键盘离线试手感")
            color: previewInput.activeFocus ? Theme.ok : Theme.t3
            font.family: Theme.fontUi
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }
}
