// PS5 Stepless Keyboard & Mouse Tuning, Live Gamepad Visualizer, and Custom Rebinding Dialog.
// Shared between "PS5 串流" and "采集卡 → PS5 手柄控制". All tuning edits apply live
// without reconnecting the PS5 stream.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

DialogLayer {
    id: kbmDialog
    objectName: "ps5-kbm-dialog"
    key: "ps5-kbm"
    glyph: "sliders"
    title: qsTr("PS5 键鼠无极调校与改键")
    sub: qsTr("纯原生 250 Hz 无极映射 · 所有参数实时生效，无需重连 PS5")
    dialogWidth: 820
    foot: qsTr("紧急释放：Ctrl+Alt+Shift+Z · 切窗或失焦自动无残留释放")

    property string returnDialog: ""

    readonly property var kbm: (typeof veyra !== "undefined" && veyra && veyra.ps5Kbm) ? veyra.ps5Kbm : ({})
    readonly property var live: (typeof veyra !== "undefined" && veyra && veyra.ps5KbmLive) ? veyra.ps5KbmLive : ({})
    readonly property var bindings: kbm.bindings || ({})

    property string activeTab: "tuning"
    property string statusMessage: ""
    property bool statusError: false

    // Key/mouse recording state:
    // recordTarget === "toggleCapture" records the capture hotkey (keyboard only);
    // recordTarget === "cheatsheet" records the keybinding cheatsheet hotkey (keyboard only);
    // recordTarget === "binding" records (recordActionId, recordSlot) (keyboard, 5-button mouse, wheel).
    property string recordTarget: ""
    property string recordActionId: ""
    property int recordSlot: 0
    readonly property bool recording: recordTarget.length > 0

    // Sampled curve points refreshed whenever antiDeadzone or curveExponent changes
    property var curveSamples: []
    function refreshCurve() {
        if (typeof veyra !== "undefined" && veyra && typeof veyra.ps5KbmSampleCurve === "function") {
            curveSamples = veyra.ps5KbmSampleCurve(64) || []
        } else {
            curveSamples = []
        }
    }

    function setFeedback(msg, isErr) {
        statusMessage = msg
        statusError = isErr === true
    }

    function cancelRecording() {
        recordTarget = ""
        recordActionId = ""
        recordSlot = 0
        keyRecorder.focus = false
    }

    function startRecordCaptureKey() {
        recordTarget = "toggleCapture"
        recordActionId = ""
        recordSlot = 0
        setFeedback(qsTr("请按下新的捕获开关热键（仅支持键盘按键 · Esc 取消）"), false)
        keyRecorder.forceActiveFocus()
    }

    function startRecordCheatsheetKey() {
        recordTarget = "cheatsheet"
        recordActionId = ""
        recordSlot = 0
        setFeedback(qsTr("请按下新的键位速查表热键（仅支持键盘按键 · Esc 取消）"), false)
        keyRecorder.forceActiveFocus()
    }

    function startRecordBinding(actionId, slot) {
        recordTarget = "binding"
        recordActionId = actionId
        recordSlot = slot
        setFeedback(qsTr("请按下要绑定的键盘按键、鼠标 5 键或滚轮（Esc 取消）"), false)
        keyRecorder.forceActiveFocus()
    }

    function findConflictActionLabel(keyCode, excludeActionId) {
        if (!keyCode || keyCode <= 0) return ""
        for (let g = 0; g < actionGroups.length; ++g) {
            const items = actionGroups[g].items
            for (let j = 0; j < items.length; ++j) {
                const it = items[j]
                if (it.id === excludeActionId) continue
                const pair = bindings[it.id]
                if (pair && (Number(pair.primary) === keyCode || Number(pair.secondary) === keyCode)) {
                    return it.label
                }
            }
        }
        return ""
    }

    function commitRecordedCode(code) {
        if (code <= 0) return
        if (recordTarget === "toggleCapture") {
            if (code >= 0x1000) {
                setFeedback(qsTr("捕获开关热键仅支持键盘按键，请改按键盘键或按 Esc 取消"), true)
                return
            }
            if (code === Number(kbm.cheatsheetKey || 0)) {
                cancelRecording()
                setFeedback(qsTr("捕获开关热键不能与键位速查表热键相同，请改用其他按键"), true)
                return
            }
            const ok = veyra.ps5KbmSet("toggleCaptureKey", code)
            cancelRecording()
            if (ok) {
                const keyLabel = typeof veyra.ps5KbmKeyName === "function" ? veyra.ps5KbmKeyName(code) : String(code)
                setFeedback(qsTr("已将捕获开关热键设为「%1」").arg(keyLabel), false)
            } else {
                setFeedback(qsTr("捕获开关热键设置失败"), true)
            }
            return
        }
        if (recordTarget === "cheatsheet") {
            if (code >= 0x1000) {
                setFeedback(qsTr("键位速查表热键仅支持键盘按键，请改按键盘键或按 Esc 取消"), true)
                return
            }
            if (code === Number(kbm.toggleCaptureKey || 0)) {
                cancelRecording()
                setFeedback(qsTr("键位速查表热键不能与捕获开关热键相同，请改用其他按键"), true)
                return
            }
            const ok = veyra.ps5KbmSet("cheatsheetKey", code)
            cancelRecording()
            if (ok) {
                const keyLabel = typeof veyra.ps5KbmKeyName === "function" ? veyra.ps5KbmKeyName(code) : String(code)
                setFeedback(qsTr("已将键位速查表热键设为「%1」").arg(keyLabel), false)
            } else {
                setFeedback(qsTr("键位速查表热键设置失败"), true)
            }
            return
        }
        if (recordTarget === "binding" && recordActionId.length > 0) {
            const actionId = recordActionId
            const slot = recordSlot
            const conflict = findConflictActionLabel(code, actionId)
            const ok = veyra.ps5KbmSetBinding(actionId, slot, code)
            cancelRecording()
            if (ok) {
                const keyLabel = typeof veyra.ps5KbmKeyName === "function" ? veyra.ps5KbmKeyName(code) : String(code)
                if (conflict.length > 0) {
                    setFeedback(qsTr("已绑定「%1」（原「%2」的冲突绑定已自动移绑）").arg(keyLabel).arg(conflict), false)
                } else {
                    setFeedback(qsTr("已绑定「%1」").arg(keyLabel), false)
                }
            } else {
                setFeedback(qsTr("改键保存失败"), true)
            }
        }
    }

    function setSensitivity(axis, value) {
        const locked = kbm.xyLocked === true
        if (axis === "x") {
            veyra.ps5KbmSet("sensitivityX", value)
            if (locked) veyra.ps5KbmSet("sensitivityY", value)
        } else {
            veyra.ps5KbmSet("sensitivityY", value)
            if (locked) veyra.ps5KbmSet("sensitivityX", value)
        }
    }

    function presetLabel(id) {
        switch (id) {
        case "fps": return qsTr("通用 FPS")
        case "tps": return qsTr("通用 TPS")
        case "vehicle": return qsTr("载具双模式")
        case "gta_pc": return qsTr("GTA (PC 键位)")
        default: return qsTr("自定义")
        }
    }

    actions: returnDialog.length > 0
        ? [{ label: qsTr("返回") }, { label: qsTr("完成"), primary: true }]
        : [{ label: qsTr("完成"), primary: true }]

    onActionTriggered: label => {
        if (label === qsTr("返回") && returnDialog.length > 0) {
            const back = returnDialog
            returnDialog = ""
            dialogHost.open(back)
            return
        }
        returnDialog = ""
        dialogHost.close()
    }

    onShownChanged: {
        if (shown) {
            statusMessage = ""
            statusError = false
            cancelRecording()
            refreshCurve()
            if (typeof veyra !== "undefined" && veyra && typeof veyra.ps5KbmSetPreviewActive === "function") {
                veyra.ps5KbmSetPreviewActive(true)
            }
        } else {
            cancelRecording()
            visualizer.releaseAllPreviewKeys()
            if (typeof veyra !== "undefined" && veyra && typeof veyra.ps5KbmSetPreviewActive === "function") {
                veyra.ps5KbmSetPreviewActive(false)
            }
        }
    }

    Component.onDestruction: {
        if (typeof veyra !== "undefined" && veyra && typeof veyra.ps5KbmSetPreviewActive === "function") {
            veyra.ps5KbmSetPreviewActive(false)
        }
    }

    Connections {
        target: typeof veyra !== "undefined" ? veyra : null
        function onPs5KbmChanged() { kbmDialog.refreshCurve() }
    }

    readonly property var actionGroups: [
        {
            title: qsTr("左摇杆与模式"),
            items: [
                { id: "moveUp", label: qsTr("左摇杆 上 / 前进"), badge: "LS↑" },
                { id: "moveDown", label: qsTr("左摇杆 下 / 后退"), badge: "LS↓" },
                { id: "moveLeft", label: qsTr("左摇杆 左 / 左移"), badge: "LS←" },
                { id: "moveRight", label: qsTr("左摇杆 右 / 右移"), badge: "LS→" },
                { id: "walkSlow", label: qsTr("FPS 静步按住键"), badge: "Walk" },
                { id: "toggleMode", label: qsTr("步行 / 驾驶模式切换"), badge: "Mode" }
            ]
        },
        {
            title: qsTr("扳机与肩键"),
            items: [
                { id: "l2", label: qsTr("L2（瞄准 ADS / 刹车）"), badge: "L2" },
                { id: "r2", label: qsTr("R2（开火 / 油门）"), badge: "R2" },
                { id: "l1", label: qsTr("L1（战术技能）"), badge: "L1" },
                { id: "r1", label: qsTr("R1（投掷 / 副技能）"), badge: "R1" },
                { id: "l3", label: qsTr("L3（左摇杆按压 / 疾跑）"), badge: "L3" },
                { id: "r3", label: qsTr("R3（右摇杆按压 / 近战）"), badge: "R3" },
                { id: "l3r3", label: qsTr("特殊能力 / 慢时间 (L3+R3)"), badge: "L3+R3" }
            ]
        },
        {
            title: qsTr("DualSense 动作按键"),
            items: [
                { id: "cross", label: qsTr("Cross（跳跃 / 确认）"), badge: "✕" },
                { id: "circle", label: qsTr("Circle（蹲伏 / 闪避）"), badge: "○" },
                { id: "square", label: qsTr("Square（换弹 / 交互）"), badge: "□" },
                { id: "triangle", label: qsTr("Triangle（切换武器）"), badge: "△" }
            ]
        },
        {
            title: qsTr("方向键（D-Pad）"),
            items: [
                { id: "dpadUp", label: qsTr("十字键 上"), badge: "↑" },
                { id: "dpadDown", label: qsTr("十字键 下"), badge: "↓" },
                { id: "dpadLeft", label: qsTr("十字键 左"), badge: "←" },
                { id: "dpadRight", label: qsTr("十字键 右"), badge: "→" }
            ]
        },
        {
            title: qsTr("系统与触摸板"),
            items: [
                { id: "options", label: qsTr("Options（菜单）"), badge: "Opt" },
                { id: "share", label: qsTr("Share / Create"), badge: "Shr" },
                { id: "touchpad", label: qsTr("触摸板按压（地图）"), badge: "Pad" },
                { id: "ps", label: qsTr("PS 主页键"), badge: "PS" }
            ]
        }
    ]

    // Hidden focus sink for key/mouse/wheel recording while recording === true
    Item {
        id: keyRecorder
        objectName: "ps5-kbm-key-recorder"
        width: 0; height: 0
        focus: false
        Keys.onShortcutOverride: event => { if (kbmDialog.recording) event.accepted = true }
        Keys.onPressed: event => {
            if (!kbmDialog.recording || event.isAutoRepeat) return
            event.accepted = true
            if (event.key === Qt.Key_Escape) {
                kbmDialog.cancelRecording()
                kbmDialog.setFeedback(qsTr("已取消录制"), false)
                return
            }
            const code = visualizer.scanCodeFromEvent(event)
            if (code > 0) kbmDialog.commitRecordedCode(code)
        }
    }

    // Full-dialog recording overlay (always visible even when scrolled; captures mouse 5 buttons & wheel anywhere)
    Rectangle {
        id: recordBanner
        parent: kbmDialog
        objectName: "ps5-kbm-record-banner"
        visible: kbmDialog.recording
        x: 0; y: 0
        width: kbmDialog.width
        height: kbmDialog.height
        radius: kbmDialog.radius
        z: 50
        color: Qt.rgba(0.05, 0.04, 0.09, 0.68)

        MouseArea {
            id: recordMouseArea
            anchors.fill: parent
            enabled: kbmDialog.recording
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton | Qt.BackButton | Qt.ForwardButton
            onPressed: mouse => {
                const cancelPos = recordCancelBtn.mapFromItem(recordMouseArea, mouse.x, mouse.y)
                if (recordCancelBtn.visible && recordCancelBtn.contains(cancelPos)) {
                    mouse.accepted = false
                    return
                }
                const code = visualizer.mouseCodeFromButton(mouse.button)
                if (code > 0) kbmDialog.commitRecordedCode(code)
            }
            onWheel: wheel => {
                if (wheel.angleDelta.y > 0) kbmDialog.commitRecordedCode(0x1010)
                else if (wheel.angleDelta.y < 0) kbmDialog.commitRecordedCode(0x1011)
                wheel.accepted = true
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 48, 520)
            height: recordCol.implicitHeight + 36
            radius: 14
            color: Theme.dialog
            border.width: 2
            border.color: Theme.accent

            ColumnLayout {
                id: recordCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Rectangle {
                        implicitWidth: 32; implicitHeight: 32; radius: 9
                        color: Theme.accentSoft
                        VIcon { anchors.centerIn: parent; name: "key"; color: Theme.accent }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3
                        Text {
                            Layout.fillWidth: true
                            text: kbmDialog.recordTarget === "toggleCapture"
                                  ? qsTr("正在录制捕获开关热键")
                                  : kbmDialog.recordTarget === "cheatsheet"
                                    ? qsTr("正在录制键位速查表热键")
                                    : qsTr("正在录制自定义按键")
                            color: Theme.t1
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsH3
                            font.weight: Font.DemiBold
                            font.variableAxes: Theme.axesDemiBold
                        }
                        Text {
                            Layout.fillWidth: true
                            text: kbmDialog.recordTarget === "toggleCapture"
                                  ? qsTr("请按下任意键盘按键作为捕获开关热键；按 Esc 取消。")
                                  : kbmDialog.recordTarget === "cheatsheet"
                                    ? qsTr("请按下任意键盘按键作为键位速查表热键；按 Esc 取消。")
                                    : qsTr("请按下任意键盘按键、鼠标 5 键（左/中/右/侧键）或上下滚动滚轮；按 Esc 取消。")
                            color: Theme.t2
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSmall
                            wrapMode: Text.WordWrap
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    VButton {
                        id: recordCancelBtn
                        objectName: "ps5-kbm-record-cancel"
                        text: qsTr("取消录制")
                        onClicked: {
                            kbmDialog.cancelRecording()
                            kbmDialog.setFeedback(qsTr("已取消录制"), false)
                        }
                    }
                }
            }
        }
    }

    // Top control bar: Preset switcher + cheatsheet preview + reset/import/export
    DialogGroup {
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                VSeg {
                    id: presetSeg
                    objectName: "ps5-kbm-presets"
                    options: [
                        { id: "fps", label: qsTr("通用 FPS") },
                        { id: "tps", label: qsTr("通用 TPS") },
                        { id: "vehicle", label: qsTr("载具双模式") },
                        { id: "gta_pc", label: qsTr("GTA (PC 键位)") }
                    ]
                    current: String(kbmDialog.kbm.preset || "fps")
                    onPicked: id => {
                        if (veyra.ps5KbmApplyPreset(id)) {
                            kbmDialog.setFeedback(qsTr("已切换预设：%1（已保留当前 DPI 与热键）").arg(kbmDialog.presetLabel(id)), false)
                        }
                    }
                }
                VTag {
                    visible: String(kbmDialog.kbm.preset || "") === "custom"
                    text: qsTr("自定义")
                    kind: "exp"
                }
                Item { Layout.fillWidth: true }
                VButton {
                    objectName: "ps5-kbm-open-cheatsheet"
                    text: qsTr("键位速查表")
                    iconName: "key"
                    onClicked: {
                        kbmDialog.returnDialog = ""
                        dialogHost.close()
                        if (typeof veyra !== "undefined" && veyra) {
                            veyra.ps5KbmCheatsheetVisible = true
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: qsTr("捕获：%1 · 速查表：%2 · 切换预设自动保留 DPI 与热键")
                        .arg(kbmDialog.kbm.toggleCaptureKeyLabel || "F6")
                        .arg(kbmDialog.kbm.cheatsheetKeyLabel || "F1")
                    color: Theme.t3
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                }
                Item { Layout.fillWidth: true }
                VButton {
                    objectName: "ps5-kbm-import"
                    text: qsTr("导入 JSON")
                    iconName: "import"
                    ghost: true
                    onClicked: {
                        const ok = veyra.ps5KbmImportJsonDialog()
                        if (ok) kbmDialog.setFeedback(qsTr("已导入键鼠配置 JSON"), false)
                    }
                }
                VButton {
                    objectName: "ps5-kbm-export"
                    text: qsTr("导出 JSON")
                    iconName: "upload"
                    ghost: true
                    onClicked: {
                        const ok = veyra.ps5KbmExportJsonDialog()
                        if (ok) kbmDialog.setFeedback(qsTr("已导出键鼠配置 JSON"), false)
                    }
                }
                VButton {
                    objectName: "ps5-kbm-reset"
                    text: qsTr("恢复默认")
                    iconName: "reset"
                    ghost: true
                    onClicked: {
                        if (veyra.ps5KbmResetDefaults()) {
                            kbmDialog.setFeedback(qsTr("已恢复默认 FPS 无极映射配置"), false)
                        }
                    }
                }
            }
        }
    }

    // Main tab switch + quick enable status
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 10
        Layout.bottomMargin: 6
        spacing: 8
        VSeg {
            objectName: "ps5-kbm-tabs"
            options: [
                { id: "tuning", label: qsTr("无极调校与实时预览"), icon: "sliders" },
                { id: "bindings", label: qsTr("自定义改键"), icon: "key" }
            ]
            current: kbmDialog.activeTab
            onPicked: id => {
                kbmDialog.cancelRecording()
                kbmDialog.activeTab = id
            }
        }
        Item { Layout.fillWidth: true }
        Text {
            text: qsTr("启用键鼠映射")
            color: Theme.t2
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSmall
        }
        VSwitch {
            objectName: "ps5-kbm-dialog-enabled"
            checked: kbmDialog.kbm.enabled === true
            onToggled: checked => veyra.ps5KbmSet("enabled", checked)
        }
    }

    // Inline feedback banner (preset applied / import / conflict moved / errors)
    Rectangle {
        visible: kbmDialog.statusMessage.length > 0 && !kbmDialog.recording
        Layout.fillWidth: true
        Layout.bottomMargin: 8
        implicitHeight: feedbackText.implicitHeight + 14
        radius: 8
        color: kbmDialog.statusError ? Theme.errGlow : Theme.okGlow
        border.width: 1
        border.color: kbmDialog.statusError ? Qt.rgba(1, 0.365, 0.365, 0.35) : Qt.rgba(0.369, 0.831, 0.698, 0.35)
        Text {
            id: feedbackText
            anchors.fill: parent
            anchors.margins: 7
            text: kbmDialog.statusMessage
            color: kbmDialog.statusError ? "#FFC9C9" : Theme.t1
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSmall
            wrapMode: Text.WordWrap
        }
    }

    // === TAB 1: STEPLESS TUNING & LIVE PREVIEW ===
    ColumnLayout {
        visible: kbmDialog.activeTab === "tuning"
        Layout.fillWidth: true
        spacing: 0

        // Side-by-side Live Curve + Live Gamepad Visualizer (stacks on narrow windows)
        GridLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            columns: kbmDialog.bodyWidth >= 600 ? 2 : 1
            columnSpacing: 10
            rowSpacing: 10

            Ps5KbmCurveCanvas {
                id: curveCanvas
                Layout.fillWidth: true
                Layout.preferredHeight: 252
                antiDeadzone: Number(kbmDialog.kbm.antiDeadzone !== undefined ? kbmDialog.kbm.antiDeadzone : 0.14)
                curveExponent: Number(kbmDialog.kbm.curveExponent !== undefined ? kbmDialog.kbm.curveExponent : 0.85)
                flickBoost: Number(kbmDialog.kbm.flickBoost !== undefined ? kbmDialog.kbm.flickBoost : 0.0)
                adsMultiplier: Number(kbmDialog.kbm.adsMultiplier !== undefined ? kbmDialog.kbm.adsMultiplier : 0.60)
                adsActive: visualizer.adsActive
                liveMagnitude: visualizer.rightMagnitude
                samples: kbmDialog.curveSamples
            }

            Ps5KbmVisualizer {
                id: visualizer
                Layout.fillWidth: true
                Layout.preferredHeight: 252
                live: kbmDialog.live
                antiDeadzone: Number(kbmDialog.kbm.antiDeadzone !== undefined ? kbmDialog.kbm.antiDeadzone : 0.14)
                axialDeadzone: Number(kbmDialog.kbm.axialDeadzone !== undefined ? kbmDialog.kbm.axialDeadzone : 0.08)
                captured: kbmDialog.kbm.captured === true
                recordingKey: kbmDialog.recording
                onPreviewMove: (dx, dy) => {
                    if (typeof veyra.ps5KbmFeedPreviewMove === "function") veyra.ps5KbmFeedPreviewMove(dx, dy)
                }
                onPreviewKey: (keyCode, down) => {
                    if (typeof veyra.ps5KbmFeedPreviewKey === "function") veyra.ps5KbmFeedPreviewKey(keyCode, down)
                }
                onPreviewWheel: delta => {
                    if (typeof veyra.ps5KbmFeedPreviewWheel === "function") veyra.ps5KbmFeedPreviewWheel(delta)
                }
            }
        }

        DialogSection { text: qsTr("FPS 无极鼠标调校（实时生效）") }
        DialogGroup {
            VRow {
                label: qsTr("鼠标 DPI")
                hint: qsTr("按物理 DPI 归一化转向速度（基准 1600 DPI），不同 DPI 下移动相同距离手感一致（点击右侧数值可直输）")
                value: Math.round(Number(kbmDialog.kbm.mouseDpi !== undefined ? kbmDialog.kbm.mouseDpi : 1600)) + " DPI"
                VSlider {
                    objectName: "ps5-kbm-mouse-dpi"
                    implicitWidth: 210
                    from: 400; to: 16000
                    stepSize: 50
                    valueFromModel: true
                    inputDecimals: 0
                    value: Number(kbmDialog.kbm.mouseDpi !== undefined ? kbmDialog.kbm.mouseDpi : 1600)
                    onMoved: v => veyra.ps5KbmSet("mouseDpi", Math.round(v))
                }
            }
            VRow {
                label: qsTr("常用 DPI 快捷档")
                hint: qsTr("一键匹配常见鼠标硬件 DPI 档位，实时生效")
                RowLayout {
                    spacing: 6
                    Repeater {
                        model: [800, 1600, 2000, 3200]
                        delegate: VButton {
                            required property int modelData
                            objectName: "ps5-kbm-dpi-preset-" + modelData
                            text: String(modelData)
                            fontSize: Theme.fsSmall
                            primary: Math.round(Number(kbmDialog.kbm.mouseDpi !== undefined ? kbmDialog.kbm.mouseDpi : 1600)) === modelData
                            onClicked: veyra.ps5KbmSet("mouseDpi", modelData)
                        }
                    }
                }
            }
            VRow {
                label: qsTr("X / Y 轴灵敏度锁定联动")
                hint: qsTr("开启后调节 X 或 Y 灵敏度时保持两轴同步")
                VSwitch {
                    objectName: "ps5-kbm-xy-locked"
                    checked: kbmDialog.kbm.xyLocked === true
                    onToggled: checked => {
                        veyra.ps5KbmSet("xyLocked", checked)
                        if (checked) {
                            const sx = Number(kbmDialog.kbm.sensitivityX || 1.2)
                            veyra.ps5KbmSet("sensitivityY", sx)
                        }
                    }
                }
            }
            VRow {
                label: qsTr("X 轴灵敏度")
                hint: qsTr("水平视角转向灵敏度（点击右侧数值可精确输入）")
                value: Number(kbmDialog.kbm.sensitivityX !== undefined ? kbmDialog.kbm.sensitivityX : 1.2).toFixed(2)
                VSlider {
                    objectName: "ps5-kbm-sens-x"
                    implicitWidth: 210
                    from: 0.10; to: 10.00
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.sensitivityX !== undefined ? kbmDialog.kbm.sensitivityX : 1.2)
                    onMoved: v => kbmDialog.setSensitivity("x", v)
                }
            }
            VRow {
                label: qsTr("Y 轴灵敏度")
                hint: qsTr("垂直视角俯仰灵敏度；主机游戏垂直俯仰通常偏慢，可关闭 X/Y 锁定并将 Y 轴调至 X 轴的 1.4× ~ 1.8×")
                value: Number(kbmDialog.kbm.sensitivityY !== undefined ? kbmDialog.kbm.sensitivityY : 1.2).toFixed(2)
                VSlider {
                    objectName: "ps5-kbm-sens-y"
                    implicitWidth: 210
                    from: 0.10; to: 10.00
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.sensitivityY !== undefined ? kbmDialog.kbm.sensitivityY : 1.2)
                    onMoved: v => kbmDialog.setSensitivity("y", v)
                }
            }
            VRow {
                label: qsTr("径向反死区")
                hint: qsTr("微动鼠标立即跃过游戏原生摇杆死区（0% ~ 45%，360° 径向保角）")
                value: (Number(kbmDialog.kbm.antiDeadzone !== undefined ? kbmDialog.kbm.antiDeadzone : 0.14) * 100).toFixed(1) + "%"
                VSlider {
                    objectName: "ps5-kbm-anti-deadzone"
                    implicitWidth: 210
                    from: 0.00; to: 0.45
                    valueFromModel: true
                    inputScale: 100
                    inputDecimals: 1
                    value: Number(kbmDialog.kbm.antiDeadzone !== undefined ? kbmDialog.kbm.antiDeadzone : 0.14)
                    onMoved: v => veyra.ps5KbmSet("antiDeadzone", v)
                }
            }
            VRow {
                label: qsTr("轴向反死区（十字死区补偿）")
                hint: qsTr("防止水平拉鼠时轻微上下压枪/抬枪被游戏十字死区吞掉（GTA 等主机游戏建议 8% ~ 15%）")
                value: (Number(kbmDialog.kbm.axialDeadzone !== undefined ? kbmDialog.kbm.axialDeadzone : 0.08) * 100).toFixed(1) + "%"
                VSlider {
                    objectName: "ps5-kbm-axial-deadzone"
                    implicitWidth: 210
                    from: 0.00; to: 0.30
                    valueFromModel: true
                    inputScale: 100
                    inputDecimals: 1
                    value: Number(kbmDialog.kbm.axialDeadzone !== undefined ? kbmDialog.kbm.axialDeadzone : 0.08)
                    onMoved: v => veyra.ps5KbmSet("axialDeadzone", v)
                }
            }
            VRow {
                label: qsTr("响应曲线指数")
                hint: qsTr("1.00 为线性；小于 1.00 抬升低速跟手度，大于 1.00 强化微操细瞄")
                value: Number(kbmDialog.kbm.curveExponent !== undefined ? kbmDialog.kbm.curveExponent : 0.85).toFixed(2)
                VSlider {
                    objectName: "ps5-kbm-curve-exp"
                    implicitWidth: 210
                    from: 0.30; to: 3.00
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.curveExponent !== undefined ? kbmDialog.kbm.curveExponent : 0.85)
                    onMoved: v => veyra.ps5KbmSet("curveExponent", v)
                }
            }
            VRow {
                label: qsTr("ADS 瞄准倍率")
                hint: qsTr("按住 L2 瞄准时的独立精细灵敏度倍率（0.10× ~ 3.00×）")
                value: Number(kbmDialog.kbm.adsMultiplier !== undefined ? kbmDialog.kbm.adsMultiplier : 0.60).toFixed(2) + "×"
                VSlider {
                    objectName: "ps5-kbm-ads-mult"
                    implicitWidth: 210
                    from: 0.10; to: 3.00
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.adsMultiplier !== undefined ? kbmDialog.kbm.adsMultiplier : 0.60)
                    onMoved: v => veyra.ps5KbmSet("adsMultiplier", v)
                }
            }
            VRow {
                label: qsTr("满偏参考速度")
                hint: qsTr("达到 100% 右摇杆满偏的归一化速度参考值（1600 DPI 基准 counts/s）")
                value: Math.round(Number(kbmDialog.kbm.maxSpeed !== undefined ? kbmDialog.kbm.maxSpeed : 4200)) + ""
                VSlider {
                    objectName: "ps5-kbm-max-speed"
                    implicitWidth: 210
                    from: 200; to: 20000
                    stepSize: 50
                    valueFromModel: true
                    inputDecimals: 0
                    value: Number(kbmDialog.kbm.maxSpeed !== undefined ? kbmDialog.kbm.maxSpeed : 4200)
                    onMoved: v => veyra.ps5KbmSet("maxSpeed", v)
                }
            }
            VRow {
                label: qsTr("溢出位移补偿池")
                hint: qsTr("快速甩鼠超出摇杆满偏上限时缓存多余位移并在后续帧补完（0 ms = 关闭，反向拉鼠瞬清零）")
                value: Math.round(Number(kbmDialog.kbm.carryOverMaxMs !== undefined ? kbmDialog.kbm.carryOverMaxMs : 45)) + " ms"
                VSlider {
                    objectName: "ps5-kbm-carry-over"
                    implicitWidth: 210
                    from: 0; to: 120
                    stepSize: 5
                    valueFromModel: true
                    inputDecimals: 0
                    value: Number(kbmDialog.kbm.carryOverMaxMs !== undefined ? kbmDialog.kbm.carryOverMaxMs : 45)
                    onMoved: v => veyra.ps5KbmSet("carryOverMaxMs", Math.round(v))
                }
            }
            VRow {
                label: qsTr("高速甩枪增益")
                hint: qsTr("中高移速平滑叠加额外转向增益，改善慢转身游戏快甩手感（0.00 = 纯线性肌肉记忆）")
                value: Number(kbmDialog.kbm.flickBoost !== undefined ? kbmDialog.kbm.flickBoost : 0.0).toFixed(2)
                VSlider {
                    objectName: "ps5-kbm-flick-boost"
                    implicitWidth: 210
                    from: 0.00; to: 1.50
                    stepSize: 0.05
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.flickBoost !== undefined ? kbmDialog.kbm.flickBoost : 0.0)
                    onMoved: v => veyra.ps5KbmSet("flickBoost", v)
                }
            }
            VRow {
                label: qsTr("EMA 平滑系数")
                hint: qsTr("1.00 = 零平滑原始直出；调低可滤除低 DPI 鼠标阶梯抖动")
                value: Number(kbmDialog.kbm.emaAlpha !== undefined ? kbmDialog.kbm.emaAlpha : 1.00).toFixed(2)
                VSlider {
                    objectName: "ps5-kbm-ema-alpha"
                    implicitWidth: 210
                    from: 0.05; to: 1.00
                    valueFromModel: true
                    inputDecimals: 2
                    value: Number(kbmDialog.kbm.emaAlpha !== undefined ? kbmDialog.kbm.emaAlpha : 1.00)
                    onMoved: v => veyra.ps5KbmSet("emaAlpha", v)
                }
            }
            VRow {
                label: qsTr("Zero-Coast 急停阈值")
                hint: qsTr("鼠标静止超过该时长（ms）后右摇杆立刻清零，消除视角滑行")
                value: Math.round(Number(kbmDialog.kbm.stopTimeoutMs !== undefined ? kbmDialog.kbm.stopTimeoutMs : 10)) + " ms"
                VSlider {
                    objectName: "ps5-kbm-stop-timeout"
                    implicitWidth: 210
                    from: 4; to: 24
                    stepSize: 1
                    valueFromModel: true
                    inputDecimals: 0
                    value: Number(kbmDialog.kbm.stopTimeoutMs !== undefined ? kbmDialog.kbm.stopTimeoutMs : 10)
                    onMoved: v => veyra.ps5KbmSet("stopTimeoutMs", Math.round(v))
                }
            }
            VRow {
                label: qsTr("Y 轴反转")
                hint: qsTr("上下移动鼠标时反转右摇杆垂直方向")
                VSwitch {
                    objectName: "ps5-kbm-invert-y"
                    checked: kbmDialog.kbm.invertY === true
                    onToggled: checked => veyra.ps5KbmSet("invertY", checked)
                }
            }
        }

        DialogSection { text: qsTr("移动、载具双模式与状态 HUD") }
        DialogGroup {
            VRow {
                label: qsTr("FPS 静步速度比例")
                hint: qsTr("按住静步键时的左摇杆推幅比例（20% ~ 90%）")
                value: Math.round(Number(kbmDialog.kbm.walkScale !== undefined ? kbmDialog.kbm.walkScale : 0.50) * 100) + "%"
                VSlider {
                    objectName: "ps5-kbm-walk-scale"
                    implicitWidth: 210
                    from: 0.20; to: 0.90
                    valueFromModel: true
                    inputScale: 100
                    inputDecimals: 0
                    value: Number(kbmDialog.kbm.walkScale !== undefined ? kbmDialog.kbm.walkScale : 0.50)
                    onMoved: v => veyra.ps5KbmSet("walkScale", v)
                }
            }
            VRow {
                label: qsTr("载具模式转向斜坡速度")
                hint: qsTr("驾驶模式下 A/D 转向从回正过渡到打满的速度，越大越灵敏")
                value: Number(kbmDialog.kbm.steeringRampRate !== undefined ? kbmDialog.kbm.steeringRampRate : 5.0).toFixed(1) + "/s"
                VSlider {
                    objectName: "ps5-kbm-steer-ramp"
                    implicitWidth: 210
                    from: 1.0; to: 30.0
                    valueFromModel: true
                    inputDecimals: 1
                    value: Number(kbmDialog.kbm.steeringRampRate !== undefined ? kbmDialog.kbm.steeringRampRate : 5.0)
                    onMoved: v => veyra.ps5KbmSet("steeringRampRate", v)
                }
            }
            VRow {
                label: qsTr("驾驶模式鼠标映射肩键")
                hint: qsTr("开启后驾驶模式下右键为 L1（车内瞄准）、左键为 R1（车内射击），W/S 为 R2/L2 油门刹车")
                VSwitch {
                    objectName: "ps5-kbm-vehicle-bumpers"
                    checked: kbmDialog.kbm.vehicleMouseToBumpers !== false
                    onToggled: checked => veyra.ps5KbmSet("vehicleMouseToBumpers", checked)
                }
            }
            VRow {
                label: qsTr("驾驶模式 Space 手刹（R1）")
                hint: qsTr("开启后驾驶模式下按住 Space 触发 R1 手刹，并抑制该键原本映射的动作，避免误触")
                VSwitch {
                    objectName: "ps5-kbm-vehicle-handbrake"
                    checked: kbmDialog.kbm.vehicleSpaceHandbrake !== false
                    onToggled: checked => veyra.ps5KbmSet("vehicleSpaceHandbrake", checked)
                }
            }
            VRow {
                label: qsTr("按 △ 上/下车自动切换驾驶模式")
                hint: qsTr("开启后每次按下 △（上/下车）自动翻转步行 / 驾驶模式，随时仍可按「%1」手动校正").arg(kbmDialog.kbm.toggleModeKeyLabel || "B")
                VSwitch {
                    objectName: "ps5-kbm-auto-vehicle-triangle"
                    checked: kbmDialog.kbm.autoVehicleOnTriangle === true
                    onToggled: checked => veyra.ps5KbmSet("autoVehicleOnTriangle", checked)
                }
            }
            VRow {
                label: qsTr("当前映射模式")
                hint: qsTr("游戏中可按「%1」瞬切步行 / 驾驶模式").arg(kbmDialog.kbm.toggleModeKeyLabel || "B")
                VSeg {
                    objectName: "ps5-kbm-mode-seg"
                    options: [
                        { id: "fps", label: qsTr("FPS 步行") },
                        { id: "vehicle", label: qsTr("驾驶模式") }
                    ]
                    current: kbmDialog.kbm.vehicleMode === true ? "vehicle" : "fps"
                    onPicked: id => veyra.ps5KbmSet("vehicleMode", id === "vehicle")
                }
            }
            VRow {
                label: qsTr("捕获开关热键")
                hint: qsTr("进入或释放键鼠无限捕获的热键（默认 F6，避开 Veyra F8 录像）；紧急释放固定为 Ctrl+Alt+Shift+Z")
                RowLayout {
                    spacing: 6
                    VButton {
                        objectName: "ps5-kbm-capture-hotkey"
                        text: kbmDialog.recordTarget === "toggleCapture"
                              ? qsTr("请按键…")
                              : (kbmDialog.kbm.toggleCaptureKeyLabel || "F6")
                        primary: kbmDialog.recordTarget === "toggleCapture"
                        onClicked: kbmDialog.startRecordCaptureKey()
                    }
                }
            }
            VRow {
                label: qsTr("键位速查表热键")
                hint: qsTr("游戏捕获中或非捕获态按该键一键弹出/收起动态键位速查表（默认 F1，不中断鼠标捕获）")
                RowLayout {
                    spacing: 6
                    VButton {
                        objectName: "ps5-kbm-cheatsheet-hotkey"
                        text: kbmDialog.recordTarget === "cheatsheet"
                              ? qsTr("请按键…")
                              : (kbmDialog.kbm.cheatsheetKeyLabel || "F1")
                        primary: kbmDialog.recordTarget === "cheatsheet"
                        onClicked: kbmDialog.startRecordCheatsheetKey()
                    }
                }
            }
            VRow {
                label: qsTr("角标状态 HUD 胶囊")
                hint: qsTr("在画面右上角显示半透明点击穿透状态胶囊，不遮挡中心准星")
                VSwitch {
                    objectName: "ps5-kbm-hud-switch"
                    checked: kbmDialog.kbm.hudEnabled !== false
                    onToggled: checked => veyra.ps5KbmSet("hudEnabled", checked)
                }
            }
        }
    }

    // === TAB 2: CUSTOM KEYBINDINGS ===
    ColumnLayout {
        visible: kbmDialog.activeTab === "bindings"
        Layout.fillWidth: true
        spacing: 0

        DialogNote {
            text: qsTr("点击按键胶囊或「+」即可录制键盘扫描码（显示本机布局键名）、鼠标 5 键与滚轮；若与其他动作冲突将自动移绑，点击「×」可清除单键。")
        }

        Repeater {
            model: kbmDialog.actionGroups
            delegate: ColumnLayout {
                id: groupCol
                required property var modelData
                Layout.fillWidth: true
                spacing: 0

                DialogSection { text: groupCol.modelData.title }
                DialogGroup {
                    Repeater {
                        model: groupCol.modelData.items
                        delegate: VRow {
                            id: actionRow
                            required property var modelData
                            readonly property var pair: kbmDialog.bindings[modelData.id] || ({ primary: 0, secondary: 0, primaryLabel: "", secondaryLabel: "" })
                            label: modelData.label
                            hint: ""
                            RowLayout {
                                spacing: 6
                                // DualSense badge
                                VTag {
                                    text: actionRow.modelData.badge
                                    kind: ""
                                }

                                // Primary (slot 0) and Secondary (slot 1) binding chips
                                Repeater {
                                    model: [0, 1]
                                    delegate: Item {
                                        id: slotItem
                                        required property int modelData
                                        readonly property int slot: modelData
                                        readonly property int code: Number(slot === 0 ? (actionRow.pair.primary || 0) : (actionRow.pair.secondary || 0))
                                        readonly property string rawLabel: String(slot === 0 ? (actionRow.pair.primaryLabel || "") : (actionRow.pair.secondaryLabel || ""))
                                        readonly property string keyLabel: rawLabel.length > 0 ? rawLabel
                                            : (code > 0 && typeof veyra !== "undefined" && veyra && typeof veyra.ps5KbmKeyName === "function"
                                               ? veyra.ps5KbmKeyName(code) : (code > 0 ? String(code) : ""))
                                        readonly property bool isRec: kbmDialog.recordTarget === "binding"
                                            && kbmDialog.recordActionId === actionRow.modelData.id
                                            && kbmDialog.recordSlot === slot

                                        implicitWidth: chipRow.implicitWidth
                                        implicitHeight: 28

                                        RowLayout {
                                            id: chipRow
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 3

                                            Rectangle {
                                                objectName: "ps5-kbm-bind-" + actionRow.modelData.id + "-" + slotItem.slot
                                                implicitWidth: Math.max(slotItem.code > 0 || slotItem.isRec ? 74 : 32, chipLabel.implicitWidth + 16)
                                                implicitHeight: 28
                                                radius: 8
                                                color: slotItem.isRec ? Theme.accentSoft
                                                     : slotItem.code > 0 ? (chipHover.hovered ? Theme.card3 : Qt.rgba(1, 1, 1, 0.06))
                                                     : (chipHover.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                                                border.width: 1
                                                border.color: slotItem.isRec ? Theme.accent
                                                            : slotItem.code > 0 ? Theme.stroke2 : Theme.stroke

                                                Text {
                                                    id: chipLabel
                                                    anchors.centerIn: parent
                                                    text: slotItem.isRec ? qsTr("请按键…") : (slotItem.code > 0 ? slotItem.keyLabel : "+")
                                                    color: slotItem.isRec ? Theme.accent : (slotItem.code > 0 ? Theme.t1 : Theme.t3)
                                                    font.family: slotItem.code > 0 && !slotItem.isRec ? Theme.fontMono : Theme.fontUi
                                                    font.pixelSize: slotItem.code > 0 && !slotItem.isRec ? 11 : 12
                                                    font.weight: slotItem.isRec || slotItem.code > 0 ? Font.Medium : Font.Normal
                                                }
                                                HoverHandler { id: chipHover; cursorShape: Qt.PointingHandCursor }
                                                TapHandler {
                                                    gesturePolicy: TapHandler.WithinBounds
                                                    onTapped: kbmDialog.startRecordBinding(actionRow.modelData.id, slotItem.slot)
                                                }
                                            }

                                            // Clear single binding button (only shown when bound)
                                            Rectangle {
                                                objectName: "ps5-kbm-clear-" + actionRow.modelData.id + "-" + slotItem.slot
                                                visible: slotItem.code > 0 && !slotItem.isRec
                                                implicitWidth: 22
                                                implicitHeight: 22
                                                radius: 6
                                                color: clearHover.hovered ? Theme.errGlow : "transparent"
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "×"
                                                    color: clearHover.hovered ? Theme.err : Theme.t3
                                                    font.pixelSize: 13
                                                }
                                                HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
                                                TapHandler {
                                                    gesturePolicy: TapHandler.WithinBounds
                                                    onTapped: {
                                                        veyra.ps5KbmSetBinding(actionRow.modelData.id, slotItem.slot, 0)
                                                        kbmDialog.setFeedback(qsTr("已清除「%1」的按键绑定").arg(actionRow.modelData.label), false)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
