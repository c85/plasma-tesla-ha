// Frames a raw widget capture: padding and rounded corners in the widget's own
// background colour. Used by tools/screenshots.sh.
import QtQuick
Item {
    id: top
    readonly property string src: Qt.application.arguments[Qt.application.arguments.length - 2]
    readonly property string out: Qt.application.arguments[Qt.application.arguments.length - 1]
    property color bg: "#202326"
    width: img.implicitWidth + 32; height: img.implicitHeight + 32
    Rectangle { id: card; anchors.fill: parent; radius: 14; color: top.bg; border.color: Qt.rgba(1, 1, 1, 0.08); border.width: 1 }
    Image { id: img; source: "file://" + top.src; x: 16; y: 16 }
    Canvas {
        id: probe; width: 4; height: 4; visible: false
        onPaint: {
            const ctx = getContext("2d"); ctx.drawImage("file://" + top.src, -2, -(img.implicitHeight - 4))
            const d = ctx.getImageData(0, 0, 1, 1).data
            top.bg = Qt.rgba(d[0] / 255, d[1] / 255, d[2] / 255, 1)
            grab.start()
        }
        Component.onCompleted: loadImage("file://" + top.src)
        onImageLoaded: requestPaint()
    }
    Timer { id: grab; interval: 300; onTriggered: top.grabToImage(r => { r.saveToFile(top.out); Qt.quit() }) }
}
