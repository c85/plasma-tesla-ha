import QtQuick
import org.kde.kirigami as Kirigami

// Simple top-down outline of the car (front at top). Open parts glow in the
// warning colour; tire pressures are drawn beside each wheel when available.
Canvas {
    id: car
    property var open: ({})          // key -> true  (front_driver_door, trunk, frunk, ...)
    property var tires: ({})         // fl/fr/rl/rr -> "41"
    property bool locked: true
    property bool known: true
    property bool plugged: false
    property bool charging: false
    property int rev: 0
    property color carColor: "#5f6266"
    onCarColorChanged: requestPaint()

    property color line: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.55)
    property color trim: Qt.lighter(carColor, 1.7)
    property color glass: Qt.rgba(0.05, 0.07, 0.09, 0.75)
    property color warn: Kirigami.Theme.neutralTextColor
    property color good: Kirigami.Theme.positiveTextColor
    property color text: Kirigami.Theme.textColor

    onRevChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function rr(ctx, x, y, w, h, r) {
        ctx.beginPath()
        ctx.moveTo(x + r, y)
        ctx.arcTo(x + w, y, x + w, y + h, r)
        ctx.arcTo(x + w, y + h, x, y + h, r)
        ctx.arcTo(x, y + h, x, y, r)
        ctx.arcTo(x, y, x + w, y, r)
        ctx.closePath()
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const H = height * 0.92
        const W = Math.min(width * 0.46, H * 0.45)
        const x = (width - W) / 2, y = (height - H) / 2
        const fontPx = Math.max(9, Kirigami.Theme.smallFont.pixelSize)

        // wheels
        const ww = W * 0.13, wh = H * 0.16
        const wheels = { fl: [x - ww * 0.55, y + H * 0.16], fr: [x + W - ww * 0.45, y + H * 0.16],
                         rl: [x - ww * 0.55, y + H * 0.70], rr: [x + W - ww * 0.45, y + H * 0.70] }
        ctx.fillStyle = line
        for (const k in wheels) { rr(ctx, wheels[k][0], wheels[k][1], ww, wh, ww * 0.35); ctx.fill() }

        // body
        rr(ctx, x, y, W, H, W * 0.32)
        const g = ctx.createLinearGradient(x, 0, x + W, 0)
        g.addColorStop(0, Qt.darker(carColor, 1.25)); g.addColorStop(0.5, Qt.lighter(carColor, 1.15)); g.addColorStop(1, Qt.darker(carColor, 1.25))
        ctx.fillStyle = g; ctx.fill()
        ctx.lineWidth = 1.5; ctx.strokeStyle = trim; ctx.stroke()

        // frunk / trunk
        const fH = H * 0.17, tH = H * 0.13
        ctx.lineWidth = open.frunk ? 2.5 : 1
        ctx.strokeStyle = open.frunk ? warn : trim
        ctx.fillStyle = open.frunk ? Qt.rgba(warn.r, warn.g, warn.b, 0.25) : "transparent"
        rr(ctx, x + W * 0.12, y + H * 0.03, W * 0.76, fH, W * 0.22); ctx.fill(); ctx.stroke()
        ctx.lineWidth = open.trunk ? 2.5 : 1
        ctx.strokeStyle = open.trunk ? warn : trim
        ctx.fillStyle = open.trunk ? Qt.rgba(warn.r, warn.g, warn.b, 0.25) : "transparent"
        rr(ctx, x + W * 0.12, y + H - tH - H * 0.03, W * 0.76, tH, W * 0.2); ctx.fill(); ctx.stroke()

        // glass roof
        ctx.fillStyle = glass
        rr(ctx, x + W * 0.2, y + H * 0.27, W * 0.6, H * 0.5, W * 0.16); ctx.fill()

        // doors (as thick side strokes) + windows (inner strokes)
        const doors = [["front_driver_door", 0, 0.30, 0.48], ["rear_driver_door", 0, 0.49, 0.67],
                       ["front_passenger_door", 1, 0.30, 0.48], ["rear_passenger_door", 1, 0.49, 0.67]]
        for (const d of doors) {
            const isOpen = !!open[d[0]]
            const xs = d[1] === 0 ? x + 1 : x + W - 1
            ctx.lineWidth = isOpen ? 4 : 1.5
            ctx.strokeStyle = isOpen ? warn : trim
            ctx.beginPath()
            if (isOpen) {
                // swing the door out a bit
                const dx = d[1] === 0 ? -W * 0.22 : W * 0.22
                ctx.moveTo(xs, y + H * d[2]); ctx.lineTo(xs + dx, y + H * (d[2] + 0.08))
            } else {
                ctx.moveTo(xs, y + H * d[2]); ctx.lineTo(xs, y + H * d[3])
            }
            ctx.stroke()
            const win = d[0].replace("door", "window")
            if (open[win]) {
                const xi = d[1] === 0 ? x + W * 0.2 : x + W * 0.8
                ctx.lineWidth = 3; ctx.strokeStyle = warn
                ctx.beginPath(); ctx.moveTo(xi, y + H * (d[2] + 0.01)); ctx.lineTo(xi, y + H * (d[3] - 0.01)); ctx.stroke()
            }
        }

        // charge port (rear left on Model 3/Y)
        if (plugged || open.charge_port) {
            ctx.fillStyle = charging ? good : (open.charge_port ? warn : line)
            ctx.beginPath(); ctx.arc(x + 2, y + H * 0.80, Math.max(3, W * 0.05), 0, Math.PI * 2); ctx.fill()
        }

        // tire pressures
        ctx.font = fontPx + "px sans-serif"
        ctx.fillStyle = text
        ctx.textBaseline = "middle"
        for (const k in wheels) {
            const p = tires[k]
            if (!p) continue
            const left = k.endsWith("l")
            ctx.textAlign = left ? "right" : "left"
            ctx.fillText(p, left ? wheels[k][0] - 4 : wheels[k][0] + ww + 4, wheels[k][1] + wh / 2)
        }
    }

    Kirigami.Icon {
        visible: car.known
        anchors.centerIn: parent
        width: Kirigami.Units.iconSizes.small
        height: width
        source: car.locked ? "object-locked" : "object-unlocked"
        color: car.locked ? "#e8e8e8" : Kirigami.Theme.neutralTextColor
        isMask: true
        opacity: 0.8
    }
}
