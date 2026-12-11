import QtQuick
import QtQuick.Shapes

// The GitHub or LinkedIn mark for the About view, in the text colour. The same 24-unit paths as
// the Mac and Windows apps: GitHub's from Simple Icons (CC0), LinkedIn's "in" square drawn for this app.
Shape {
    id: logo
    property string name: "github"
    property color color: "black"
    property real size: 16          // sets the size (the path's scale can't follow width: a binding loop)
    readonly property var paths: ({
        github: "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12",
        linkedin: "M2.5 0H21.5C22.88 0 24 1.12 24 2.5V21.5C24 22.88 22.88 24 21.5 24H2.5C1.12 24 0 22.88 0 21.5V2.5C0 1.12 1.12 0 2.5 0ZM3.56 9H7.12V20.45H3.56ZM5.34 3.31C6.48 3.31 7.4 4.23 7.4 5.37C7.4 6.51 6.48 7.43 5.34 7.43C4.2 7.43 3.28 6.51 3.28 5.37C3.28 4.23 4.2 3.31 5.34 3.31ZM9.35 9H12.76V10.56H12.81C13.29 9.63 14.45 8.46 16.18 8.46C19.78 8.46 20.45 10.83 20.45 13.35V20.45H16.89V14.88C16.89 13.55 16.87 11.85 15.04 11.85C13.19 11.85 12.9 13.29 12.9 14.79V20.45H9.35Z"
    })
    width: size
    height: size
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        fillColor: logo.color
        strokeWidth: -1
        fillRule: ShapePath.OddEvenFill
        scale: Qt.size(logo.size / 24, logo.size / 24)
        PathSvg { path: logo.paths[logo.name] }
    }
}
