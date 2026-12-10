// Stand-in for Qt's WebSocket, only for screenshots in this container (Fedora 45 ships no QML
// module for it). The demo car never connects, so it does nothing.
import QtQuick
QtObject {
    enum Status { Connecting, Open, Closing, Closed, Error }
    property bool active: false
    property url url
    property int status: 3
    property string errorString: ""
    signal textMessageReceived(string message)
    function sendTextMessage(m) { return 0 }
}
