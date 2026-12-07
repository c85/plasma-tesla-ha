import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_haUrl: haUrl.text
    property alias cfg_vehiclePrefix: prefix.text
    property alias cfg_secretService: secretService.text
    property string cfg_paintColor
    property string cfg_paintCode
    property alias cfg_useRender: useRender.checked
    property string cfg_trimCode
    property string cfg_wheelCode
    property string cfg_interiorCode
    property alias cfg_panelShowRange: showRange.checked
    property alias cfg_showMap: showMap.checked
    property alias cfg_electricityRate: rateSpin.realValue
    property alias cfg_homelinkRadius: homelinkRadius.value
    property alias cfg_confirmUnlock: confirmUnlock.checked
    property alias cfg_notifyChargeDone: notifyCharge.checked
    property alias cfg_notifyLeftOpen: notifyOpen.checked
    property alias cfg_notifyHotCabin: notifyHot.checked
    property alias cfg_hotCabinThreshold: hotThreshold.value

    // [name, colour for the drawn fallback, Tesla configurator paint code]
    readonly property var paints: [
        ["Stealth Grey", "#5f6266", "PN01"], ["Diamond Black", "#1c1d20", "PX02"],
        ["Pearl White", "#e9e9e6", "PPSW"], ["Quicksilver", "#a7a9ac", "PN00"],
        ["Ultra Red", "#9e1b22", "PR01"]
    ]

    Kirigami.FormLayout {
        QQC2.TextField {
            id: haUrl
            Kirigami.FormData.label: i18n("Home Assistant URL:")
            placeholderText: "http://homeassistant.local:8123"
        }
        QQC2.TextField {
            id: prefix
            Kirigami.FormData.label: i18n("Vehicle entity prefix:")
            placeholderText: "my_car"
        }
        QQC2.Label {
            text: i18n("e.g. \"my_car\" for sensor.my_car_battery_level")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }
        QQC2.TextField {
            id: secretService
            Kirigami.FormData.label: i18n("Token keyring service:")
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: i18n("The long-lived access token is read from KWallet / Secret Service, never stored in the widget config. To replace it run:\nsecret-tool store --label='HA token' service %1", secretService.text)
        }

        Item { Kirigami.FormData.isSection: true }

        RowLayout {
            Kirigami.FormData.label: i18n("Paint:")
            QQC2.ComboBox {
                id: paintCombo
                model: paints.map(p => p[0]).concat([i18n("Custom…")])
                currentIndex: {
                    const i = paints.findIndex(p => p[2] === cfg_paintCode)
                    return i >= 0 ? i : paints.length
                }
                onActivated: idx => {
                    if (idx < paints.length) { cfg_paintColor = paints[idx][1]; cfg_paintCode = paints[idx][2] }
                    else colorDialog.open()
                }
            }
            Rectangle {
                width: Kirigami.Units.gridUnit * 1.4; height: width; radius: width / 4
                color: cfg_paintColor || "#5f6266"
                border.color: Kirigami.Theme.textColor; border.width: 1
                MouseArea { anchors.fill: parent; onClicked: colorDialog.open() }
            }
        }
        ColorDialog {
            id: colorDialog
            selectedColor: cfg_paintColor
            onAccepted: { cfg_paintColor = selectedColor.toString(); cfg_paintCode = "" }
        }
        QQC2.CheckBox {
            id: useRender
            Kirigami.FormData.label: i18n("Car image:")
            text: i18n("Use Tesla's configurator render (2025+ Model Y)")
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Render options:")
            enabled: useRender.checked
            QQC2.TextField { text: cfg_trimCode; onTextEdited: cfg_trimCode = text; placeholderText: "MTY48"; Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
            QQC2.TextField { text: cfg_wheelCode; onTextEdited: cfg_wheelCode = text; placeholderText: "WY19P"; Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
            QQC2.TextField { text: cfg_interiorCode; onTextEdited: cfg_interiorCode = text; placeholderText: "IPB7"; Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
        }
        QQC2.Label {
            text: i18n("Trim · wheels · interior option codes. A custom paint colour uses the drawn car instead.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }

        QQC2.CheckBox { id: showRange; Kirigami.FormData.label: i18n("Panel:"); text: i18n("Show range instead of percentage") }
        QQC2.CheckBox { id: showMap; Kirigami.FormData.label: i18n("Map:"); text: i18n("Show map tab (OpenStreetMap tiles)") }

        QQC2.SpinBox {
            id: rateSpin
            Kirigami.FormData.label: i18n("Home electricity rate:")
            property real realValue: value / 1000
            from: 0; to: 2000; stepSize: 5; editable: true
            value: Math.round(realValue * 1000)
            onValueModified: realValue = value / 1000
            textFromValue: (v, locale) => "$" + (v / 1000).toFixed(3) + "/kWh"
            valueFromText: (text, locale) => Math.round(parseFloat(text.replace(/[^0-9.]/g, "")) * 1000)
        }
        QQC2.SpinBox {
            id: homelinkRadius
            Kirigami.FormData.label: i18n("Show garage button within:")
            from: 50; to: 2000; stepSize: 50; editable: true
            textFromValue: (v, locale) => v + " m"
            valueFromText: (text, locale) => parseInt(text)
        }

        Item { Kirigami.FormData.isSection: true }

        QQC2.CheckBox { id: confirmUnlock; Kirigami.FormData.label: i18n("Safety:"); text: i18n("Require a second click to unlock") }
        QQC2.CheckBox { id: notifyCharge; Kirigami.FormData.label: i18n("Notify when:"); text: i18n("Charging completes or stops early") }
        QQC2.CheckBox { id: notifyOpen; text: i18n("Car left unlocked or something open while away") }
        RowLayout {
            QQC2.CheckBox { id: notifyHot; text: i18n("Cabin is hotter than") }
            QQC2.SpinBox {
                id: hotThreshold
                enabled: notifyHot.checked
                from: 80; to: 140; editable: true
                textFromValue: (v, locale) => v + "°"
                valueFromText: (text, locale) => parseInt(text)
            }
            QQC2.Label { text: i18n("with climate off") }
        }
    }
}
