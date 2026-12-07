import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

// Photo-quality render of the car (Tesla configurator image, cached locally) with
// status badges on top. Falls back to the drawn top-down view if no image.
Item {
    id: card
    property string source: ""          // file:// URL of the cached render
    property var openings: []           // [{key, label}]
    property var tires: ({})            // fl/fr/rl/rr -> "42"
    property string tireUnit: "psi"
    property bool tireWarn: false
    property bool locked: true
    property bool known: true
    property bool plugged: false
    property bool charging: false
    property bool sentry: false
    property color carColor: "#5f6266"
    property int rev: 0

    readonly property bool haveImage: img.status === Image.Ready

    // Car bounding box inside the 1440x810 STUD_3QTR render (with a little margin).
    readonly property rect clip: Qt.rect(300, 200, 860, 390)

    ColumnLayout {
        anchors.fill: parent
        spacing: Kirigami.Units.smallSpacing

        // ---- top badges: lock / sentry / plug ----
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: card.haveImage
            Badge {
                visible: card.known
                icon: card.locked ? "object-locked" : "object-unlocked"
                text: card.locked ? i18n("Locked") : i18n("Unlocked")
                tone: card.locked ? "normal" : "warn"
            }
            Badge { visible: card.sentry; icon: "camera-video"; text: i18n("Sentry"); tone: "normal" }
            Badge {
                visible: card.plugged
                icon: "battery-full-charging"
                text: card.charging ? i18n("Charging") : i18n("Plugged in")
                tone: card.charging ? "good" : "normal"
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Image {
                id: img
                anchors.fill: parent
                source: card.source
                sourceClipRect: card.clip
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                asynchronous: true
                visible: card.haveImage
            }
            CarTopView {
                anchors.fill: parent
                visible: !card.haveImage
                rev: card.rev
                carColor: card.carColor
                locked: card.locked
                known: card.known
                plugged: card.plugged
                charging: card.charging
                open: {
                    let o = {}
                    for (const x of card.openings) o[x.key] = true
                    return o
                }
                tires: card.tires
            }
        }

        // ---- open items ----
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: card.haveImage && card.openings.length > 0
            Repeater {
                model: card.openings
                Badge { icon: "dialog-warning"; text: i18n("%1 open", modelData.label); tone: "warn" }
            }
        }

        // ---- tire pressures ----
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            visible: card.haveImage && Object.keys(card.tires).length > 0
            spacing: Kirigami.Units.largeSpacing
            Repeater {
                model: [["fl", i18n("FL")], ["fr", i18n("FR")], ["rl", i18n("RL")], ["rr", i18n("RR")]]
                RowLayout {
                    spacing: 2
                    PlasmaComponents3.Label { text: modelData[1]; font: Kirigami.Theme.smallFont; opacity: 0.6 }
                    PlasmaComponents3.Label {
                        text: card.tires[modelData[0]] || "–"
                        font: Kirigami.Theme.smallFont
                        color: card.tireWarn ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
                    }
                }
            }
            PlasmaComponents3.Label { text: card.tireUnit; font: Kirigami.Theme.smallFont; opacity: 0.6 }
        }
    }

    component Badge: Rectangle {
        property string icon
        property string text
        property string tone: "normal"      // normal | warn | good
        readonly property color fg: tone === "warn" ? Kirigami.Theme.neutralTextColor
            : tone === "good" ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
        implicitWidth: row.implicitWidth + Kirigami.Units.largeSpacing
        implicitHeight: row.implicitHeight + Kirigami.Units.smallSpacing
        radius: height / 2
        color: Qt.rgba(fg.r, fg.g, fg.b, tone === "normal" ? 0.10 : 0.18)
        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing / 2
            Kirigami.Icon {
                source: parent.parent.icon
                Layout.preferredWidth: Kirigami.Units.iconSizes.small * 0.8
                Layout.preferredHeight: Layout.preferredWidth
                color: parent.parent.fg
                isMask: true
            }
            PlasmaComponents3.Label { text: parent.parent.text; font: Kirigami.Theme.smallFont; color: parent.parent.fg }
        }
    }
}
