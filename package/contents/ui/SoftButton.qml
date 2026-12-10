import QtQuick
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

// A button with a soft gray fill and no border. Turns the highlight colour
// when it's switched on or pressed. accent: a light highlight tint instead of gray.
PlasmaComponents3.Button {
    id: b
    property bool accent: false
    // With light or dark picked in the widget, follow the panel's colours: Plasma's button
    // colours come from the desktop theme and would be the other mode's.
    Kirigami.Theme.inherit: Plasmoid.configuration.appearance === "light" || Plasmoid.configuration.appearance === "dark"
    topPadding: Kirigami.Units.smallSpacing * 1.5
    bottomPadding: Kirigami.Units.smallSpacing * 1.5
    leftPadding: Kirigami.Units.largeSpacing
    rightPadding: Kirigami.Units.largeSpacing
    background: Rectangle {
        readonly property color tint: (b.checked || b.down || b.accent) ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
        readonly property real amount: (b.checked || b.down) ? 0.35 : b.accent ? (b.hovered ? 0.25 : 0.15) : (b.hovered ? 0.18 : 0.10)
        implicitHeight: Kirigami.Units.gridUnit * 2
        radius: 6
        color: Qt.rgba(tint.r, tint.g, tint.b, amount)
        opacity: b.enabled ? 1 : 0.5
        Behavior on color { ColorAnimation { duration: Kirigami.Units.shortDuration } }
    }
}
