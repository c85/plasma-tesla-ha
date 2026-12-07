import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_haUrl: haUrl.text
    property alias cfg_vehiclePrefix: prefix.text
    property alias cfg_secretService: secretService.text
    property alias cfg_panelShowRange: showRange.checked
    property alias cfg_confirmUnlock: confirmUnlock.checked
    property alias cfg_notifyChargeDone: notifyCharge.checked
    property alias cfg_notifyLeftOpen: notifyOpen.checked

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

        QQC2.CheckBox { id: showRange; Kirigami.FormData.label: i18n("Panel:"); text: i18n("Show range instead of percentage") }
        QQC2.CheckBox { id: confirmUnlock; Kirigami.FormData.label: i18n("Safety:"); text: i18n("Require a second click to unlock") }
        QQC2.CheckBox { id: notifyCharge; Kirigami.FormData.label: i18n("Notify when:"); text: i18n("Charging completes or stops early") }
        QQC2.CheckBox { id: notifyOpen; text: i18n("Car left unlocked or something open while away") }
    }
}
