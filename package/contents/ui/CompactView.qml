import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

MouseArea {
    id: compact

    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property real lvl: isNaN(root.battery) ? 0 : root.battery
    readonly property color fillColor: root.charging ? Kirigami.Theme.positiveTextColor
        : lvl <= 10 ? Kirigami.Theme.negativeTextColor
        : lvl <= 20 ? Kirigami.Theme.neutralTextColor
        : Kirigami.Theme.textColor

    Layout.minimumWidth: vertical ? -1 : row.implicitWidth
    Layout.preferredWidth: Layout.minimumWidth
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    onClicked: root.expanded = !root.expanded

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: Kirigami.Units.smallSpacing

        // battery glyph
        Item {
            id: glyph
            readonly property real h: Math.min(compact.height * 0.5, Kirigami.Units.iconSizes.smallMedium * 0.75)
            Layout.preferredHeight: h
            Layout.preferredWidth: h * 2.0
            opacity: root.hasData ? 1 : 0.4

            Rectangle {
                id: shell
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: nub.left; rightMargin: 1 }
                radius: height * 0.22
                color: "transparent"
                border.width: Math.max(1, Math.round(glyph.h / 10))
                border.color: Kirigami.Theme.textColor
                opacity: 0.85

                Rectangle {
                    x: shell.border.width + 1
                    anchors.verticalCenter: parent.verticalCenter
                    height: parent.height - 2 * (shell.border.width + 1)
                    width: Math.max(0, (parent.width - 2 * (shell.border.width + 1)) * compact.lvl / 100)
                    radius: Math.max(0, shell.radius - shell.border.width - 1)
                    color: compact.fillColor
                }
                // charge-limit tick
                Rectangle {
                    visible: !isNaN(root.chargeLimit) && root.chargeLimit < 100
                    x: shell.border.width + 1 + (parent.width - 2 * (shell.border.width + 1)) * root.chargeLimit / 100
                    width: 1
                    anchors { top: parent.top; bottom: parent.bottom; margins: shell.border.width }
                    color: Kirigami.Theme.textColor
                    opacity: 0.5
                }
            }
            Rectangle {
                id: nub
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: Math.max(2, glyph.h * 0.12)
                height: glyph.h * 0.4
                radius: width / 2
                color: Kirigami.Theme.textColor
                opacity: 0.85
            }
            Kirigami.Icon {
                visible: root.charging
                anchors.centerIn: shell
                height: glyph.h * 0.9
                width: height
                source: "kt-set-max-upload-speed"
                color: Kirigami.Theme.backgroundColor
                isMask: true
            }
        }

        PlasmaComponents3.Label {
            visible: !compact.vertical
            text: !root.hasData || isNaN(root.battery) ? "–"
                : Plasmoid.configuration.panelShowRange && !isNaN(root.range) ? Math.round(root.range) + " " + root.rangeUnit
                : Math.round(root.battery) + "%"
            font.pixelSize: Math.max(Kirigami.Theme.smallFont.pixelSize, Math.min(compact.height * 0.45, Kirigami.Theme.defaultFont.pixelSize * 1.1))
            color: root.warnings.length ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
        }
    }
}
