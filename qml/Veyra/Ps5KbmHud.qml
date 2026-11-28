// Lightweight translucent click-through corner HUD capsule for PS5 Stepless KBM mapping.
// Displayed only while PS5 KBM mapping is enabled and a PS5 stream or capture-card PS5
// control session is active. Never blocks the center crosshair or steals pointer clicks.
import QtQuick
import QtQuick.Layouts

Rectangle {
    id: hud
    objectName: "ps5-kbm-hud"
    property var kbm: ({})
    property bool dialogOpen: false
    property bool windowActive: true
    property bool onVideoPage: true

    readonly property bool available: kbm.available === true
    readonly property bool enabledFlag: kbm.enabled === true
    readonly property bool hudEnabled: kbm.hudEnabled !== false
    readonly property bool canCapture: kbm.canCapture === true
    readonly property bool captured: kbm.captured === true
    readonly property bool vehicleMode: kbm.vehicleMode === true
    readonly property string captureKeyLabel: (kbm.toggleCaptureKeyLabel || "F8")
    readonly property string modeKeyLabel: (kbm.toggleModeKeyLabel || "")

    readonly property bool active: available && enabledFlag && hudEnabled && canCapture && onVideoPage && !dialogOpen
    readonly property string statusLabel: {
        if (captured) {
            if (vehicleMode) {
                return modeKeyLabel.length > 0
                    ? qsTr("键鼠已捕获 · 驾驶模式 · %1 切换").arg(modeKeyLabel)
                    : qsTr("键鼠已捕获 · 驾驶模式 · %1 释放").arg(captureKeyLabel)
            }
            return qsTr("键鼠已捕获 · FPS · %1 释放").arg(captureKeyLabel)
        }
        return qsTr("键鼠未捕获 · %1 捕获").arg(captureKeyLabel)
    }

    // Cut out of the native D3D12 video HWND so the capsule renders cleanly above video,
    // while passiveVideoCover + enabled:false keeps it 100% click-through.
    readonly property bool videoCover: true
    readonly property bool passiveVideoCover: true
    property real coverRadius: height / 2
    enabled: false

    opacity: !active ? 0
           : captured ? 0.90
           : windowActive ? 0.62 : 0.34
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: Theme.d(220) } }

    implicitWidth: row.implicitWidth + 22
    implicitHeight: 28
    width: implicitWidth
    height: implicitHeight
    radius: height / 2
    color: Theme.dusk ? Qt.rgba(0.07, 0.06, 0.13, 0.80) : Qt.rgba(0.05, 0.05, 0.07, 0.80)
    border.width: 1
    border.color: captured
        ? (vehicleMode ? Qt.rgba(0.961, 0.784, 0.294, 0.45) : Qt.rgba(0.369, 0.831, 0.698, 0.45))
        : Theme.stroke2

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 7

        Rectangle {
            width: 7
            height: 7
            radius: 3.5
            color: hud.captured ? (hud.vehicleMode ? Theme.warn : Theme.ok) : Theme.t3
        }

        Text {
            id: label
            objectName: "ps5-kbm-hud-text"
            text: hud.statusLabel
            color: hud.captured ? Theme.t1 : Theme.t2
            font.family: Theme.fontUi
            font.pixelSize: 11.5
            font.weight: hud.captured ? Font.DemiBold : Font.Normal
            font.variableAxes: hud.captured ? Theme.axesDemiBold : ({})
        }
    }
}
