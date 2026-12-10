import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as P5Support

KCM.SimpleKCM {
    id: page
    property string cfg_backend
    property alias cfg_haUrl: haUrl.text
    property alias cfg_vehiclePrefix: prefix.text
    property alias cfg_vehicleId: vehicleId.text
    property int cfg_tokenRev
    property alias cfg_secretService: secretService.text
    property string cfg_homeLat
    property string cfg_homeLon
    property string cfg_paintColor
    property string cfg_paintCode
    property alias cfg_useRender: useRender.checked
    property string cfg_carModel
    property string cfg_trimCode
    property string cfg_wheelCode
    property string cfg_interiorCode
    property alias cfg_panelShowRange: showRange.checked
    property alias cfg_showMap: showMap.checked
    property string cfg_appearance
    property alias cfg_electricityRate: rateSpin.realValue
    property alias cfg_homelinkRadius: homelinkRadius.value
    property alias cfg_confirmUnlock: confirmUnlock.checked
    property alias cfg_notifyChargeDone: notifyCharge.checked
    property alias cfg_notifyLeftOpen: notifyOpen.checked
    property alias cfg_notifyHotCabin: notifyHot.checked
    property alias cfg_hotCabinThreshold: hotThreshold.value

    // [label, key, where to get a token]
    readonly property var sources: [
        [i18n("Home Assistant"), "ha", i18n("In Home Assistant: your profile → Security → Long-lived access tokens → Create token. Works with the Tesla Fleet, Teslemetry and Tessie integrations.")],
        [i18n("Tessie"), "tessie", i18n("Tessie subscription required. Create a token at dash.tessie.com → Settings → API.")],
        [i18n("Teslemetry"), "teslemetry", i18n("Teslemetry subscription required. Create a token at teslemetry.com → Console. Commands need Teslemetry's virtual key installed on the car.")]
    ]
    readonly property int sourceIndex: Math.max(0, sources.findIndex(x => x[1] === (cfg_backend || "ha")))
    readonly property bool isHA: (cfg_backend || "ha") === "ha"
    readonly property string keyring: secretService.text || "plasma-tesla-ha"

    // [name, colour for the drawn fallback, Tesla configurator paint code]
    readonly property var paints: [
        ["Stealth Grey", "#5f6266", "PN01"], ["Diamond Black", "#1c1d20", "PX02"],
        ["Pearl White", "#e9e9e6", "PPSW"], ["Quicksilver", "#a7a9ac", "PN00"],
        ["Ultra Red", "#9e1b22", "PR01"], ["Deep Blue", "#1f3a63", "PPSB"],
        ["Solid Black", "#121212", "PBSB"], ["Midnight Silver", "#4b4e52", "PMNG"]
    ]
    readonly property var models: [["Model Y", "my"], ["Model 3", "m3"], ["Model S", "ms"], ["Model X", "mx"]]

    // ---- keyring access (secret-tool) ----
    property string tokenStatus: ""
    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
    P5Support.DataSource {
        id: sh
        engine: "executable"
        connectedSources: []
        property var handlers: ({})
        property int seq: 0
        onNewData: (source, data) => {
            const h = handlers[source]
            delete handlers[source]
            disconnectSource(source)
            if (h) h(data["exit code"], (data["stdout"] || "").trim())
        }
        function run(cmd, cb) { const c = cmd + " #" + (seq++); handlers[c] = cb; connectSource(c) }
    }
    function checkToken() {
        let cmd = "secret-tool lookup service " + shq(keyring) + " backend " + shq(cfg_backend || "ha")
        if (isHA) cmd += " || secret-tool lookup service " + shq(keyring)
        sh.run("{ " + cmd + "; } | wc -c", (code, out) => {
            tokenStatus = Number(out) > 20 ? i18n("A token is saved in the keyring.") : i18n("No token saved yet.")
        })
    }
    function saveToken() {
        const t = tokenField.text.trim()
        if (!t) return
        // secret-tool reads the token from stdin. (The short-lived sh running this
        // line does carry it in its command line, visible only to local processes.)
        sh.run("printf %s " + shq(t) + " | secret-tool store --label=" + shq("Tesla widget: " + sources[sourceIndex][0])
               + " service " + shq(keyring) + " backend " + shq(cfg_backend || "ha"), (code) => {
            if (code === 0) {
                tokenField.text = ""
                cfg_tokenRev = cfg_tokenRev + 1
                tokenStatus = i18n("Saved. Click Apply to connect.")
            } else {
                tokenStatus = i18n("Couldn't save to the keyring. Is secret-tool (libsecret) installed?")
            }
        })
    }
    onCfg_backendChanged: checkToken()
    Component.onCompleted: checkToken()

    Kirigami.FormLayout {
        QQC2.ComboBox {
            Kirigami.FormData.label: i18n("Data source:")
            model: sources.map(x => x[0])
            currentIndex: sourceIndex
            onActivated: idx => cfg_backend = sources[idx][1]
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: sources[sourceIndex][2]
        }
        QQC2.TextField {
            id: haUrl
            visible: isHA
            Kirigami.FormData.label: i18n("Home Assistant URL:")
            placeholderText: "http://homeassistant.local:8123"
        }
        RowLayout {
            Kirigami.FormData.label: i18n("API token:")
            Kirigami.PasswordField {
                id: tokenField
                Layout.preferredWidth: Kirigami.Units.gridUnit * 14
                placeholderText: i18n("Paste a new token")
                onAccepted: saveToken()
            }
            QQC2.Button {
                text: i18n("Save to keyring")
                icon.name: "document-save"
                enabled: tokenField.text.trim().length > 0
                onClicked: saveToken()
            }
        }
        QQC2.Label {
            text: tokenStatus
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }
        QQC2.TextField {
            id: prefix
            visible: isHA
            Kirigami.FormData.label: i18n("Vehicle entity prefix:")
            placeholderText: i18n("Automatic")
        }
        QQC2.Label {
            visible: isHA
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            text: i18n("Leave empty to find the car automatically. With several cars, enter e.g. \"my_car\" for sensor.my_car_battery_level.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }
        QQC2.TextField {
            id: vehicleId
            visible: !isHA
            Kirigami.FormData.label: i18n("Vehicle VIN:")
            placeholderText: i18n("First car on the account")
        }
        RowLayout {
            visible: !isHA
            Kirigami.FormData.label: i18n("Home location:")
            QQC2.Label {
                text: cfg_homeLat ? Number(cfg_homeLat).toFixed(4) + ", " + Number(cfg_homeLon).toFixed(4) : i18n("Not set")
            }
            QQC2.Button {
                visible: cfg_homeLat !== ""
                text: i18n("Clear")
                onClicked: { cfg_homeLat = ""; cfg_homeLon = "" }
            }
        }
        QQC2.Label {
            visible: !isHA
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: i18n("To set it, park at home, right-click the widget and choose \"Set home to the car's current location\". Used for the garage button and home charging cost.")
        }
        QQC2.TextField {
            id: secretService
            Kirigami.FormData.label: i18n("Keyring service name:")
            placeholderText: "plasma-tesla-ha"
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
            text: i18n("Use Tesla's configurator render")
        }
        QQC2.ComboBox {
            Kirigami.FormData.label: i18n("Model:")
            enabled: useRender.checked
            model: models.map(m => m[0])
            currentIndex: Math.max(0, models.findIndex(m => m[1] === (cfg_carModel || "my")))
            onActivated: idx => cfg_carModel = models[idx][1]
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Option codes:")
            enabled: useRender.checked
            QQC2.TextField { text: cfg_trimCode; onTextEdited: cfg_trimCode = text; placeholderText: i18n("Trim"); Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
            QQC2.TextField { text: cfg_wheelCode; onTextEdited: cfg_wheelCode = text; placeholderText: i18n("Wheels"); Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
            QQC2.TextField { text: cfg_interiorCode; onTextEdited: cfg_interiorCode = text; placeholderText: i18n("Interior"); Layout.preferredWidth: Kirigami.Units.gridUnit * 4.5 }
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            text: i18n("Optional Tesla option codes (e.g. MTY48 · WY19P · IPB7). Without a paint code, or with a custom colour, the drawn car is used. See the README for how to find your codes.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }

        QQC2.CheckBox { id: showRange; Kirigami.FormData.label: i18n("Panel:"); text: i18n("Show range instead of percentage") }
        QQC2.CheckBox { id: showMap; Kirigami.FormData.label: i18n("Map:"); text: i18n("Show map tab (OpenStreetMap tiles)") }
        QQC2.ComboBox {
            readonly property var modes: [["system", i18n("Same as the Plasma theme")], ["light", i18n("Light")], ["dark", i18n("Dark")]]
            Kirigami.FormData.label: i18n("Appearance:")
            model: modes.map(m => m[1])
            currentIndex: Math.max(0, modes.findIndex(m => m[0] === (cfg_appearance || "system")))
            onActivated: idx => cfg_appearance = modes[idx][0]
        }

        QQC2.SpinBox {
            id: rateSpin
            Kirigami.FormData.label: i18n("Home electricity rate:")
            property real realValue: value / 1000
            from: 0; to: 2000; stepSize: 5; editable: true
            value: Math.round(realValue * 1000)
            onValueModified: realValue = value / 1000
            textFromValue: (v, locale) => (Qt.locale().currencySymbol(Locale.CurrencySymbol) || "$") + (v / 1000).toFixed(3) + "/kWh"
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
                // stored in °F; shown in both units
                from: 80; to: 140; editable: true
                textFromValue: (v, locale) => v + "°F / " + Math.round((v - 32) * 5 / 9) + "°C"
                valueFromText: (text, locale) => {
                    const n = parseFloat(text)
                    return /c\s*$/i.test(text.trim()) && !/f/i.test(text) ? Math.round(n * 9 / 5 + 32) : Math.round(n)
                }
            }
            QQC2.Label { text: i18n("with climate off") }
        }
    }
}
