import QtQuick
import org.kde.kirigami as Kirigami

// Ring showing battery level, with a tick at the charge limit.
Canvas {
    id: ring
    property real level: 0          // 0..100
    property real limit: NaN        // 0..100
    property bool charging: false
    property color trackColor: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)
    property color fillColor: charging ? Kirigami.Theme.positiveTextColor
        : level <= 10 ? Kirigami.Theme.negativeTextColor
        : level <= 20 ? Kirigami.Theme.neutralTextColor
        : Kirigami.Theme.highlightColor
    property color tickColor: Kirigami.Theme.textColor
    readonly property real thickness: Math.max(6, width * 0.075)

    onLevelChanged: requestPaint()
    onLimitChanged: requestPaint()
    onFillColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    // start at 135°, sweep 270°
    readonly property real a0: Math.PI * 0.75
    readonly property real sweep: Math.PI * 1.5

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const r = Math.min(width, height) / 2 - thickness / 2 - 1
        const cx = width / 2, cy = height / 2
        ctx.lineCap = "round"
        ctx.lineWidth = thickness

        ctx.strokeStyle = trackColor
        ctx.beginPath(); ctx.arc(cx, cy, r, a0, a0 + sweep, false); ctx.stroke()

        if (level > 0) {
            ctx.strokeStyle = fillColor
            ctx.beginPath(); ctx.arc(cx, cy, r, a0, a0 + sweep * Math.min(100, level) / 100, false); ctx.stroke()
        }

        if (!isNaN(limit)) {
            const a = a0 + sweep * limit / 100
            ctx.lineCap = "butt"
            ctx.lineWidth = 2
            ctx.strokeStyle = tickColor
            ctx.beginPath()
            ctx.moveTo(cx + Math.cos(a) * (r - thickness * 0.85), cy + Math.sin(a) * (r - thickness * 0.85))
            ctx.lineTo(cx + Math.cos(a) * (r + thickness * 0.85), cy + Math.sin(a) * (r + thickness * 0.85))
            ctx.stroke()
        }
    }
}
