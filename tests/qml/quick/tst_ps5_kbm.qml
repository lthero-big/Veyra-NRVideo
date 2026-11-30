import QtQuick
import QtTest
import Veyra

Item {
    id: fixture
    width: 960
    height: 820

    QtObject {
        id: backend
        property var ps5Kbm: ({
            available: true,
            enabled: true,
            hudEnabled: true,
            xyLocked: true,
            captured: false,
            canCapture: true,
            vehicleMode: false,
            preset: "fps",
            mouseDpi: 1600,
            sensitivityX: 1.20,
            sensitivityY: 1.20,
            invertY: false,
            antiDeadzone: 0.14,
            axialDeadzone: 0.08,
            curveExponent: 0.85,
            maxSpeed: 4200,
            adsMultiplier: 0.60,
            emaAlpha: 1.00,
            stopTimeoutMs: 10,
            carryOverMaxMs: 45,
            flickBoost: 0.0,
            walkScale: 0.50,
            steeringRampRate: 5.0,
            vehicleMouseToBumpers: true,
            vehicleSpaceHandbrake: true,
            autoVehicleOnTriangle: false,
            toggleCaptureKey: 0x40,
            toggleCaptureKeyLabel: "F6",
            cheatsheetKey: 0x3B,
            cheatsheetKeyLabel: "F1",
            toggleModeKey: 0x30,
            toggleModeKeyLabel: "B",
            bindings: {
                cross: { primary: 0x39, secondary: 0, primaryLabel: "Space", secondaryLabel: "" },
                triangle: { primary: 0x21, secondary: 0, primaryLabel: "F", secondaryLabel: "" },
                l3r3: { primary: 0x3A, secondary: 0, primaryLabel: "CapsLock", secondaryLabel: "" },
                moveUp: { primary: 0x11, secondary: 0, primaryLabel: "W", secondaryLabel: "" },
                toggleMode: { primary: 0x30, secondary: 0, primaryLabel: "B", secondaryLabel: "" }
            }
        })
        property bool ps5KbmCheatsheetVisible: false
        property var ps5KbmLive: ({
            leftX: 0, leftY: -0.5, rightX: 0.4, rightY: -0.3,
            l2: 1.0, r2: 0.5, buttons: 1, adsActive: true, slowWalkActive: false,
            vehicleMode: false, turnSpeedCapped: false, saturationRatio: 0.42,
            carryOverRemainingMs: 0, captured: false, inputActive: true
        })
        property bool previewActive: false
        property var previewMoves: []
        property var previewKeys: []
        property var lastBindingCall: null
        signal ps5KbmChanged()
        signal ps5KbmLiveChanged()

        function ps5KbmSet(key, value) {
            const next = Object.assign({}, ps5Kbm)
            next[key] = value
            if (key !== "enabled" && key !== "hudEnabled" && key !== "xyLocked" && key !== "vehicleMode")
                next.preset = "custom"
            ps5Kbm = next
            ps5KbmChanged()
            return true
        }
        function ps5KbmApplyPreset(id) {
            const next = Object.assign({}, ps5Kbm)
            next.preset = id
            if (id === "tps") { next.sensitivityX = 0.95; next.sensitivityY = 0.95; next.antiDeadzone = 0.12; next.curveExponent = 1.05 }
            else if (id === "vehicle") { next.sensitivityX = 1.05; next.sensitivityY = 1.05; next.antiDeadzone = 0.14; next.curveExponent = 0.95 }
            else if (id === "gta_pc") { next.sensitivityX = 1.60; next.sensitivityY = 2.40; next.adsMultiplier = 1.40; next.antiDeadzone = 0.14; next.axialDeadzone = 0.10; next.curveExponent = 0.90; next.autoVehicleOnTriangle = true; next.vehicleSpaceHandbrake = true; next.xyLocked = false }
            else { next.sensitivityX = 1.20; next.sensitivityY = 1.20; next.antiDeadzone = 0.14; next.curveExponent = 0.85 }
            ps5Kbm = next
            ps5KbmChanged()
            return true
        }
        function ps5KbmResetDefaults() { return ps5KbmApplyPreset("fps") }
        function ps5KbmSetBinding(actionId, slot, keyCode) {
            lastBindingCall = { actionId: actionId, slot: slot, keyCode: keyCode }
            const next = Object.assign({}, ps5Kbm)
            const b = Object.assign({}, next.bindings)
            const cur = Object.assign({ primary: 0, secondary: 0, primaryLabel: "", secondaryLabel: "" }, b[actionId] || {})
            if (slot === 0) { cur.primary = keyCode; cur.primaryLabel = ps5KbmKeyName(keyCode) }
            else { cur.secondary = keyCode; cur.secondaryLabel = ps5KbmKeyName(keyCode) }
            b[actionId] = cur
            next.bindings = b
            next.preset = "custom"
            ps5Kbm = next
            ps5KbmChanged()
            return true
        }
        function ps5KbmKeyName(code) {
            if (code === 0x39) return "Space"
            if (code === 0x1004) return "Mouse4"
            if (code === 0x1010) return "WheelUp"
            if (code === 0x43) return "F9"
            return code > 0 ? ("Key" + code) : ""
        }
        function ps5KbmSampleCurve(steps) {
            const out = []
            for (let i = 0; i <= steps; ++i) {
                const x = i / steps
                const y = x === 0 ? 0 : ps5Kbm.antiDeadzone + (1 - ps5Kbm.antiDeadzone) * Math.pow(x, ps5Kbm.curveExponent)
                out.push({ x: x, y: y })
            }
            return out
        }
        function ps5KbmSetPreviewActive(active) { previewActive = active }
        function ps5KbmFeedPreviewMove(dx, dy) { previewMoves.push({ dx: dx, dy: dy }) }
        function ps5KbmFeedPreviewKey(code, down) { previewKeys.push({ code: code, down: down }) }
        function ps5KbmFeedPreviewWheel(delta) {}
        function ps5KbmExportJsonDialog() { return true }
        function ps5KbmImportJsonDialog() { return true }
    }

    Item {
        id: host
        anchors.fill: parent
        property string dialog: ""
        property real motionScale: 1
        function close() { dialog = "" }
        function open(key) { dialog = key }
    }

    Ps5KbmSettingsDialog {
        id: dlg
        property var veyra: backend
        dialogHost: host
    }

    Ps5KbmHud {
        id: hud
        kbm: backend.ps5Kbm
        dialogOpen: false
        windowActive: true
        onVideoPage: true
    }

    Ps5KbmCheatsheetOverlay {
        id: cheatsheet
        kbm: backend.ps5Kbm
        shown: backend.ps5KbmCheatsheetVisible
        onCloseRequested: backend.ps5KbmCheatsheetVisible = false
    }

    TestCase {
        name: "Ps5KbmComponents"
        when: windowShown
        property bool oldMotion: false

        function initTestCase() {
            oldMotion = Theme.reduced
            Theme.reduced = true
        }
        function cleanupTestCase() {
            host.dialog = ""
            backend.ps5KbmCheatsheetVisible = false
            Theme.reduced = oldMotion
        }

        function test_hud_states_and_click_through() {
            compare(hud.videoCover, true)
            compare(hud.passiveVideoCover, true)
            compare(hud.enabled, false)
            verify(hud.active)
            verify(hud.statusLabel.indexOf("F6") >= 0)

            backend.ps5KbmSet("captured", true)
            verify(hud.statusLabel.indexOf("FPS") >= 0)
            verify(hud.statusLabel.indexOf("F6") >= 0)

            backend.ps5KbmSet("vehicleMode", true)
            verify(hud.statusLabel.indexOf("B") >= 0)

            backend.ps5KbmSet("hudEnabled", false)
            compare(hud.active, false)

            backend.ps5KbmSet("hudEnabled", true)
            backend.ps5KbmSet("vehicleMode", false)
            backend.ps5KbmSet("captured", false)
        }

        function test_cheatsheet_overlay_pass_through() {
            compare(cheatsheet.videoCover, true)
            compare(cheatsheet.passiveVideoCover, false)
            compare(cheatsheet.enabled, true)

            backend.ps5KbmCheatsheetVisible = true
            wait(20)
            compare(cheatsheet.visible, true)

            backend.ps5KbmSet("captured", true)
            compare(cheatsheet.passiveVideoCover, true)
            compare(cheatsheet.enabled, false)

            backend.ps5KbmSet("captured", false)
            backend.ps5KbmCheatsheetVisible = false
        }

        function test_dialog_preview_lifecycle_and_xy_lock() {
            compare(backend.previewActive, false)
            host.open("ps5-kbm")
            wait(20)
            compare(backend.previewActive, true)

            dlg.setSensitivity("x", 2.50)
            compare(backend.ps5Kbm.sensitivityX, 2.50)
            compare(backend.ps5Kbm.sensitivityY, 2.50)

            backend.ps5KbmSet("xyLocked", false)
            dlg.setSensitivity("x", 3.10)
            compare(backend.ps5Kbm.sensitivityX, 3.10)
            compare(backend.ps5Kbm.sensitivityY, 2.50)

            host.close()
            wait(20)
            compare(backend.previewActive, false)
        }

        function test_recording_and_binding_commit() {
            host.open("ps5-kbm")
            wait(20)
            dlg.startRecordBinding("cross", 1)
            compare(dlg.recording, true)
            dlg.commitRecordedCode(0x1004)
            compare(dlg.recording, false)
            compare(backend.lastBindingCall.actionId, "cross")
            compare(backend.lastBindingCall.slot, 1)
            compare(backend.lastBindingCall.keyCode, 0x1004)
            host.close()
        }
    }
}
