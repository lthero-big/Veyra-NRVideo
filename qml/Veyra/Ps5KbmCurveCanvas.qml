// Real-time stepless mouse response curve preview canvas.
// Plots normalized mouse input speed (0..100%) -> right-stick output magnitude (0..100%),
// highlighting the radial anti-deadzone floor, exponent curvature, ADS scale preview,
// and live stick output dot while testing or captured.
import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    objectName: "ps5-kbm-curve-card"
    property real antiDeadzone: 0.14
    property real curveExponent: 0.85
    property real flickBoost: 0.0
    property real adsMultiplier: 0.60
    property bool adsActive: false
    property real liveMagnitude: 0.0
    property var samples: []

    radius: 12
    color: Theme.card2
    border.width: 1
    border.color: Theme.stroke
    implicitHeight: 248

    function evalMagnitude(speed) {
        let s = Math.max(0, Math.min(1, speed))
        if (s <= 0) return 0
        const ad = Math.max(0, Math.min(0.45, antiDeadzone))
        const exp = Math.max(0.30, Math.min(3.00, curveExponent))
        const fb = Math.max(0, Math.min(1.5, flickBoost))
        if (fb > 0 && s > 0.35) {
            const t = (s - 0.35) / 0.65
            s = Math.min(1, s * (1 + fb * t * t))
        }
        return Math.max(0, Math.min(1, ad + (1 - ad) * Math.pow(s, exp)))
    }

    function repaintCurve() { canvas.requestPaint() }
    onAntiDeadzoneChanged: repaintCurve()
    onCurveExponentChanged: repaintCurve()
    onFlickBoostChanged: repaintCurve()
    onAdsMultiplierChanged: repaintCurve()
    onAdsActiveChanged: repaintCurve()
    onLiveMagnitudeChanged: repaintCurve()
    onSamplesChanged: repaintCurve()

    Connections {
        target: Theme
        function onPaletteNameChanged() { root.repaintCurve() }
        function onAccentNameChanged() { root.repaintCurve() }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("无极响应曲线")
                color: Theme.t1
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsBody
                font.weight: Font.DemiBold
                font.variableAxes: Theme.axesDemiBold
            }
            Item { Layout.fillWidth: true }
            VTag {
                text: qsTr("反死区 %1%").arg((root.antiDeadzone * 100).toFixed(1))
                kind: root.antiDeadzone > 0.001 ? "warn" : ""
            }
            VTag {
                text: qsTr("指数 %1").arg(root.curveExponent.toFixed(2))
                kind: "acc"
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 8
            color: Theme.dusk ? "#110F1E" : "#101014"
            border.width: 1
            border.color: Theme.stroke

            Canvas {
                id: canvas
                objectName: "ps5-kbm-curve-canvas"
                anchors.fill: parent
                anchors.leftMargin: 30
                anchors.rightMargin: 12
                anchors.topMargin: 10
                anchors.bottomMargin: 22
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const w = width
                    const h = height
                    if (w <= 2 || h <= 2) return

                    const ad = Math.max(0, Math.min(0.45, root.antiDeadzone))
                    const adY = h * (1 - ad)

                    // Anti-deadzone floor band
                    if (ad > 0.001) {
                        ctx.fillStyle = "rgba(245, 200, 75, 0.09)"
                        ctx.fillRect(0, adY, w, h - adY)
                    }

                    // 4x4 subtle coordinate grid
                    ctx.strokeStyle = Theme.dusk ? "rgba(224, 214, 255, 0.08)" : "rgba(255, 255, 255, 0.07)"
                    ctx.lineWidth = 1
                    for (let i = 0; i <= 4; ++i) {
                        const gx = Math.round(w * i / 4) + 0.5
                        const gy = Math.round(h * i / 4) + 0.5
                        ctx.beginPath(); ctx.moveTo(gx, 0); ctx.lineTo(gx, h); ctx.stroke()
                        ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(w, gy); ctx.stroke()
                    }

                    // Linear diagonal reference (y = x)
                    ctx.save()
                    ctx.setLineDash([4, 4])
                    ctx.strokeStyle = Theme.dusk ? "rgba(224, 214, 255, 0.18)" : "rgba(255, 255, 255, 0.16)"
                    ctx.lineWidth = 1
                    ctx.beginPath()
                    ctx.moveTo(0, h)
                    ctx.lineTo(w, 0)
                    ctx.stroke()

                    // Anti-deadzone threshold line
                    if (ad > 0.001) {
                        ctx.strokeStyle = "rgba(245, 200, 75, 0.65)"
                        ctx.beginPath()
                        ctx.moveTo(0, adY)
                        ctx.lineTo(w, adY)
                        ctx.stroke()
                    }
                    ctx.restore()

                    // Resolve sample points (bridge samples or local fallback)
                    const pts = []
                    if (root.samples && root.samples.length >= 2) {
                        for (let i = 0; i < root.samples.length; ++i) {
                            const s = root.samples[i]
                            pts.push({ x: Math.max(0, Math.min(1, Number(s.x))), y: Math.max(0, Math.min(1, Number(s.y))) })
                        }
                    } else {
                        const steps = 64
                        for (let i = 0; i <= steps; ++i) {
                            const sx = i / steps
                            pts.push({ x: sx, y: root.evalMagnitude(sx) })
                        }
                    }

                    // Soft gradient fill under response curve
                    const areaGrad = ctx.createLinearGradient(0, 0, 0, h)
                    areaGrad.addColorStop(0, Theme.dusk ? "rgba(242, 135, 167, 0.24)" : "rgba(255, 138, 61, 0.24)")
                    areaGrad.addColorStop(1, "rgba(242, 135, 167, 0.0)")
                    ctx.beginPath()
                    ctx.moveTo(0, h)
                    for (let i = 0; i < pts.length; ++i) {
                        const px = pts[i].x * w
                        const py = (1 - pts[i].y) * h
                        if (i === 0) ctx.lineTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.lineTo(w, h)
                    ctx.closePath()
                    ctx.fillStyle = areaGrad
                    ctx.fill()

                    // ADS preview curve (dashed secondary line when adsMultiplier differs from 1.0, supports 0.10x ~ 3.00x)
                    const clampedAds = Math.max(0.10, Math.min(3.00, root.adsMultiplier))
                    if (Math.abs(clampedAds - 1.0) > 0.01) {
                        ctx.save()
                        ctx.setLineDash([3, 3])
                        ctx.strokeStyle = root.adsActive ? Theme.ok : "rgba(94, 212, 178, 0.55)"
                        ctx.lineWidth = root.adsActive ? 2.0 : 1.3
                        ctx.beginPath()
                        const adsSteps = 96
                        for (let i = 0; i <= adsSteps; ++i) {
                            const sx = i / adsSteps
                            const eff = Math.max(0, Math.min(1, sx * clampedAds))
                            const sy = sx === 0 ? 0 : Math.max(0, Math.min(1, root.evalMagnitude(eff)))
                            const px = sx * w
                            const py = Math.max(1, Math.min(h - 1, (1 - sy) * h))
                            if (i === 0) ctx.moveTo(px, py)
                            else ctx.lineTo(px, py)
                        }
                        ctx.stroke()
                        ctx.restore()
                    }

                    // Primary response curve stroke
                    const lineGrad = ctx.createLinearGradient(0, h, w, 0)
                    if (Theme.accentGradient) {
                        lineGrad.addColorStop(0, Theme.accentFrom)
                        lineGrad.addColorStop(0.65, Theme.accentTo)
                        lineGrad.addColorStop(1, Theme.accentFar)
                    } else {
                        lineGrad.addColorStop(0, Theme.accent)
                        lineGrad.addColorStop(1, Theme.accent)
                    }
                    ctx.strokeStyle = lineGrad
                    ctx.lineWidth = 2.4
                    ctx.lineJoin = "round"
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    for (let i = 0; i < pts.length; ++i) {
                        const px = pts[i].x * w
                        const py = (1 - pts[i].y) * h
                        if (i === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.stroke()

                    // Anti-deadzone start dot at x=0+
                    if (ad > 0.001) {
                        ctx.beginPath()
                        ctx.arc(0, adY, 3.5, 0, Math.PI * 2)
                        ctx.fillStyle = Theme.warn
                        ctx.fill()
                    }

                    // Live magnitude indicator along the curve
                    const mag = Math.max(0, Math.min(1, root.liveMagnitude))
                    if (mag > 0.005) {
                        const norm = ad < 0.999 ? Math.max(0, Math.min(1, (mag - ad) / (1 - ad))) : 0
                        const estX = Math.pow(norm, 1 / Math.max(0.30, Math.min(3.00, root.curveExponent)))
                        const lx = estX * w
                        const ly = (1 - mag) * h
                        ctx.beginPath()
                        ctx.arc(lx, ly, 6.5, 0, Math.PI * 2)
                        ctx.fillStyle = root.adsActive ? "rgba(94, 212, 178, 0.28)" : "rgba(242, 135, 167, 0.30)"
                        ctx.fill()
                        ctx.beginPath()
                        ctx.arc(lx, ly, 3.6, 0, Math.PI * 2)
                        ctx.fillStyle = root.adsActive ? Theme.ok : "#FFFFFF"
                        ctx.fill()
                    }
                }
            }

            // Y-axis ticks
            Text {
                x: 4; y: 6
                text: "100"
                color: Theme.t3
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
            Text {
                x: 8; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -6
                text: "50"
                color: Theme.t3
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
            Text {
                x: 13; anchors.bottom: parent.bottom; anchors.bottomMargin: 20
                text: "0"
                color: Theme.t3
                font.family: Theme.fontMono
                font.pixelSize: 10
            }

            // X-axis caption
            RowLayout {
                anchors.left: parent.left; anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 30; anchors.rightMargin: 12; anchors.bottomMargin: 4
                Text {
                    text: qsTr("输入速度 → 摇杆输出")
                    color: Theme.t3
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                }
                Item { Layout.fillWidth: true }
                Text {
                    visible: Math.abs(root.adsMultiplier - 1.0) > 0.01
                    text: qsTr("虚线: ADS %1×").arg(root.adsMultiplier.toFixed(2))
                    color: root.adsActive ? Theme.ok : Theme.t3
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }
        }
    }
}
