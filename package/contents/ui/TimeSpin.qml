import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

// Time of day as minutes after midnight. Steps of 15 minutes, wraps around
// midnight, shown in the locale's format; any time can be typed ("6:05", "11:30 pm").
PlasmaComponents3.SpinBox {
    id: spin
    from: 0
    to: 1439
    stepSize: 15
    editable: true
    wrap: true
    Layout.preferredWidth: Kirigami.Units.gridUnit * 6.5

    textFromValue: (v, locale) => Qt.formatTime(new Date(2000, 0, 1, Math.floor(v / 60), v % 60),
                                                 Qt.locale().timeFormat(Locale.ShortFormat))
    valueFromText: (text, locale) => {
        const m = /(\d{1,2})(?:[:.h]?(\d{2}))?\s*([ap])?/i.exec(text)
        if (!m) return spin.value
        let h = parseInt(m[1]) % 24, min = m[2] ? parseInt(m[2]) % 60 : 0
        if (m[3]) { h = h % 12; if (/p/i.test(m[3])) h += 12 }
        return h * 60 + min
    }
    validator: RegularExpressionValidator { regularExpression: /.*/ }
}
