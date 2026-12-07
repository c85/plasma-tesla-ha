import QtQuick
import org.kde.kirigami as Kirigami

// 3x3 OpenStreetMap tiles centred on the car, with a marker. Click opens Google Maps.
Item {
    id: map
    property var tiles: null           // root.mapTiles
    property real lat: NaN
    property real lon: NaN
    property color paint: "#5f6266"
    readonly property real tileSize: 256
    clip: true

    Rectangle {
        anchors.fill: parent
        radius: Kirigami.Units.cornerRadius
        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
    }

    Item {
        id: layer
        anchors.fill: parent
        visible: map.tiles !== null
        Repeater {
            model: map.tiles ? 9 : 0
            Image {
                readonly property int dx: (index % 3) - 1
                readonly property int dy: Math.floor(index / 3) - 1
                x: map.width / 2 + (dx - (map.tiles.fx - map.tiles.cx)) * map.tileSize
                y: map.height / 2 + (dy - (map.tiles.fy - map.tiles.cy)) * map.tileSize
                width: map.tileSize
                height: map.tileSize
                smooth: true
                asynchronous: true
                cache: true
                source: "file://" + map.tiles.dir + "/" + map.tiles.style + "_" + map.tiles.z + "_"
                        + (map.tiles.cx + dx) + "_" + (map.tiles.cy + dy) + ".png"
            }
        }
    }

    // dim the light OSM style a little on dark themes
    Rectangle {
        anchors.fill: parent
        visible: map.tiles !== null && Kirigami.Theme.backgroundColor.hslLightness < 0.5
        color: "black"
        opacity: 0.25
    }

    // marker
    Rectangle {
        visible: map.tiles !== null
        anchors.centerIn: parent
        width: Kirigami.Units.gridUnit * 1.1
        height: width
        radius: width / 2
        color: map.paint
        border.width: 3
        border.color: "white"
        Rectangle {
            anchors.centerIn: parent
            width: parent.width * 2.6; height: width; radius: width / 2
            color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.18)
            z: -1
        }
    }

    Text {
        anchors { right: parent.right; bottom: parent.bottom; margins: 2 }
        text: "© OpenStreetMap contributors"
        font.pixelSize: Math.max(8, Kirigami.Theme.smallFont.pixelSize * 0.85)
        color: "#333"
        style: Text.Outline; styleColor: Qt.rgba(1, 1, 1, 0.6)
    }

    Kirigami.Icon {
        visible: map.tiles === null
        anchors.centerIn: parent
        source: "mark-location"
        width: Kirigami.Units.iconSizes.medium; height: width
        opacity: 0.4
    }

    MouseArea {
        anchors.fill: parent
        enabled: !isNaN(map.lat)
        cursorShape: Qt.PointingHandCursor
        onClicked: Qt.openUrlExternally("https://www.google.com/maps?q=" + map.lat + "," + map.lon)
    }
}
