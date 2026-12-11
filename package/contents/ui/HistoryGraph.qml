import QtQuick
import org.kde.kirigami as Kirigami

// Battery level over time with charging sessions shaded.
Canvas {
    id: g
    property var series: ({ battery: [], charging: [], from: 0, to: 0 })
    property real limit: NaN
    property int hours: 24
    property color lineColor: Kirigami.Theme.highlightColor
    property color chargeColor: Kirigami.Theme.positiveTextColor
    property color gridColor: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)
    property color textColor: Kirigami.Theme.textColor

    // hover readout
    property real hoverX: -1
    readonly property var hovered: {
        if (hoverX < 0 || !series.battery.length) return null
        const t = series.from + (hoverX - padL) / (width - padL - padR) * (series.to - series.from)
        let best = null
        for (const p of series.battery) { if (p.t <= t) best = p; else break }
        return best ? { t: t, v: best.v } : null
    }
    // Axis labels: the small font, but never bigger than the body text (some setups report a
    // small font larger than the normal one). The margins are measured from the labels, so
    // "100%" and "0%" fit whatever the font.
    function fontPixels(f) { return f.pixelSize > 0 ? f.pixelSize : f.pointSize * 4 / 3 }
    readonly property int fontPx: Math.max(9, Math.round(Math.min(fontPixels(Kirigami.Theme.smallFont), fontPixels(Kirigami.Theme.defaultFont))))
    readonly property string fontFamily: Kirigami.Theme.smallFont.family
    TextMetrics { id: yLabel; font.family: g.fontFamily; font.pixelSize: g.fontPx; text: "100%" }
    readonly property real padL: Math.ceil(yLabel.advanceWidth) + 6
    readonly property real padR: Kirigami.Units.smallSpacing
    readonly property real padT: Math.ceil(fontPx / 2) + 2
    readonly property real padB: Math.max(Kirigami.Units.gridUnit * 1.1, fontPx + 6)

    onSeriesChanged: requestPaint()
    onLimitChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onHoverXChanged: requestPaint()
    onPadLChanged: requestPaint()
    onFontPxChanged: requestPaint()

    function px(t) { return padL + (t - series.from) / (series.to - series.from) * (width - padL - padR) }
    function py(v) { return padT + (1 - v / 100) * (height - padT - padB) }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        if (!series.to) return
        ctx.font = fontPx + 'px "' + fontFamily + '"'
        ctx.textBaseline = "middle"

        // charging spans
        ctx.fillStyle = Qt.rgba(chargeColor.r, chargeColor.g, chargeColor.b, 0.16)
        for (const s of series.charging) {
            const x0 = px(s[0]), x1 = px(s[1])
            ctx.fillRect(x0, padT, Math.max(1, x1 - x0), height - padT - padB)
        }

        // gridlines 0/50/100 + labels
        ctx.strokeStyle = gridColor
        ctx.lineWidth = 1
        ctx.fillStyle = Qt.rgba(textColor.r, textColor.g, textColor.b, 0.6)
        ctx.textAlign = "right"
        for (const v of [0, 50, 100]) {
            const y = Math.round(py(v)) + 0.5
            ctx.beginPath(); ctx.moveTo(padL, y); ctx.lineTo(width - padR, y); ctx.stroke()
            ctx.fillText(v + "%", padL - 4, y)
        }
        // charge limit
        if (!isNaN(limit)) {
            const y = Math.round(py(limit)) + 0.5
            ctx.setLineDash([3, 3])
            ctx.strokeStyle = Qt.rgba(textColor.r, textColor.g, textColor.b, 0.35)
            ctx.beginPath(); ctx.moveTo(padL, y); ctx.lineTo(width - padR, y); ctx.stroke()
            ctx.setLineDash([])
        }

        // time axis labels
        ctx.textAlign = "center"
        const ticks = hours <= 24 ? 4 : 7
        for (let i = 0; i <= ticks; i++) {
            const t = series.from + (series.to - series.from) * i / ticks
            const d = new Date(t * 1000)
            const label = hours <= 24 ? Qt.formatTime(d, "h ap").replace(" ", "") : Qt.formatDate(d, "ddd")
            let x = px(t)
            if (i === 0) { ctx.textAlign = "left" } else if (i === ticks) { ctx.textAlign = "right" } else ctx.textAlign = "center"
            ctx.fillText(label, x, height - padB / 2)
        }

        // battery line (step-after, since values only change on update)
        const pts = series.battery
        if (pts.length) {
            ctx.beginPath()
            ctx.moveTo(px(pts[0].t), py(pts[0].v))
            for (let i = 1; i < pts.length; i++) {
                ctx.lineTo(px(pts[i].t), py(pts[i - 1].v))
                ctx.lineTo(px(pts[i].t), py(pts[i].v))
            }
            ctx.lineTo(px(series.to), py(pts[pts.length - 1].v))
            // fill under
            ctx.lineTo(px(series.to), py(0)); ctx.lineTo(px(pts[0].t), py(0)); ctx.closePath()
            const grad = ctx.createLinearGradient(0, padT, 0, height - padB)
            grad.addColorStop(0, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.30))
            grad.addColorStop(1, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.02))
            ctx.fillStyle = grad
            ctx.fill()

            ctx.beginPath()
            ctx.moveTo(px(pts[0].t), py(pts[0].v))
            for (let i = 1; i < pts.length; i++) {
                ctx.lineTo(px(pts[i].t), py(pts[i - 1].v))
                ctx.lineTo(px(pts[i].t), py(pts[i].v))
            }
            ctx.lineTo(px(series.to), py(pts[pts.length - 1].v))
            ctx.strokeStyle = lineColor
            ctx.lineWidth = 2
            ctx.stroke()
        }

        // hover
        if (hovered) {
            const x = px(hovered.t), y = py(hovered.v)
            ctx.strokeStyle = Qt.rgba(textColor.r, textColor.g, textColor.b, 0.4)
            ctx.lineWidth = 1
            ctx.beginPath(); ctx.moveTo(x, padT); ctx.lineTo(x, height - padB); ctx.stroke()
            ctx.fillStyle = lineColor
            ctx.beginPath(); ctx.arc(x, y, 3.5, 0, Math.PI * 2); ctx.fill()
            const d = new Date(hovered.t * 1000)
            const lbl = Math.round(hovered.v) + "% · " + (hours <= 24 ? Qt.formatTime(d, "h:mm ap") : Qt.formatDateTime(d, "ddd h ap"))
            ctx.fillStyle = textColor
            ctx.textAlign = x > width / 2 ? "right" : "left"
            ctx.fillText(lbl, x > width / 2 ? x - 6 : x + 6, padT + fontPx)
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onPositionChanged: mouse => g.hoverX = mouse.x >= g.padL ? mouse.x : -1
        onExited: g.hoverX = -1
    }
}
