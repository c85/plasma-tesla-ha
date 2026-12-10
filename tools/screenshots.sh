#!/bin/sh
# Regenerate docs/screenshots/*.png from the widget itself, using the built-in
# demo car (backend=demo: made-up data, no account or network for vehicle data).
# Needs plasmoidviewer (plasma-sdk) and Qt's qml tool. Run from the repo root.
set -e
repo=$(pwd)
work=$(mktemp -d)
qml=$(command -v qml6 || command -v qml || echo /usr/lib/qt6/bin/qml)
trap 'rm -rf "$work"' EXIT
mkdir -p "$repo/docs/screenshots"

for pair in 0:overview 0:overview-asleep 1:climate 2:schedule 3:history 4:map; do
    tab=${pair%%:*}; name=${pair#*:}
    rm -rf "$work/pkg"; cp -R "$repo/package" "$work/pkg"
    if [ "$name" = overview-asleep ]; then
        # The demo car asleep, which shows the Wake button: offline, parked and
        # unplugged (a car doesn't sleep while it charges).
        sed -i 's/^\( *\)online = true$/\1online = false/' "$work/pkg/contents/ui/RestBackend.qml"
        sed -i -e 's/charging_state: "Charging"/charging_state: "Disconnected"/' \
               -e 's/charger_power: 11, charger_voltage: 240, charger_actual_current: 46/charger_power: 0, charger_voltage: 0, charger_actual_current: 0/' \
               -e 's/charge_rate: 36.2, time_to_full_charge: 1.2, charge_port_door_open: true/charge_rate: 0, time_to_full_charge: 0, charge_port_door_open: false/' \
               -e 's/power: -11 }/power: 0 }/' \
               "$work/pkg/contents/ui/DemoData.js"
        if ! grep -q 'online = false' "$work/pkg/contents/ui/RestBackend.qml" ||
           ! grep -q '"Disconnected"' "$work/pkg/contents/ui/DemoData.js"; then
            echo "couldn't put the demo car to sleep" >&2; exit 1
        fi
    fi
    # demo data, a configured car picture, and open on this tab
    sed -i -e 's#<entry name="backend" type="String"><default>[^<]*<#<entry name="backend" type="String"><default>demo<#' \
           -e 's#<entry name="paintCode" type="String"><default>[^<]*<#<entry name="paintCode" type="String"><default>PPSW<#' \
           -e 's#<entry name="trimCode" type="String"><default>[^<]*<#<entry name="trimCode" type="String"><default>MTY48<#' \
           -e 's#<entry name="wheelCode" type="String"><default>[^<]*<#<entry name="wheelCode" type="String"><default>WY19P<#' \
           -e 's#<entry name="interiorCode" type="String"><default>[^<]*<#<entry name="interiorCode" type="String"><default>IPB7<#' \
           "$work/pkg/contents/config/main.xml"
    # Open on this tab, paint the popup background, and save an image after 9 s.
    python3 - "$work/pkg/contents/ui/FullView.qml" "$tab" "$work/raw.png" <<'PY'
import sys
p, tab, out = sys.argv[1:4]
s = open(p).read()
s = s.replace("            id: tabs\n", "            id: tabs\n            currentIndex: %s\n" % tab, 1)
s = s.replace("    // ---------- not connected states ----------",
    "    Rectangle { anchors.fill: parent; z: -1; color: Kirigami.Theme.backgroundColor }\n"
    # The viewer stretches the popup to fill its window, so also log the height
    # Plasma would give it; frame.qml crops to that.
    "    Timer { running: true; interval: 9000; onTriggered: { console.warn(\"POPUP_HEIGHT \" + Math.ceil(full.Layout.preferredHeight)); full.grabToImage(r => r.saveToFile(\"%s\")) } }\n"
    "    // ---------- not connected states ----------" % out, 1)
open(p, "w").write(s)
PY
    rm -f "$work/raw.png" "$work/viewer.log"
    export QT_FORCE_STDERR_LOGGING=1  # console output to the log, not the journal
    # The panel containment, not plasmoidviewer's default desktop one: on Plasma
    # 6.8 the desktop containment calls corona.isScreenUiReady(), which
    # plasmoidviewer's shell doesn't have, so the widget never loads.
    plasmoidviewer -c org.kde.panel -l floating -a "$work/pkg" -f application -s 470x720 >"$work/viewer.log" 2>&1 &
    pid=$!
    # The widget saves its picture 9 s after it opens; allow up to 30 s.
    i=0
    while [ ! -s "$work/raw.png" ] && [ $i -lt 30 ]; do sleep 1; i=$((i + 1)); done
    sleep 1
    kill $pid 2>/dev/null || true
    [ -s "$work/raw.png" ] || { echo "no image for $name" >&2; exit 1; }
    height=$(sed -n 's/.*POPUP_HEIGHT \([0-9]*\).*/\1/p' "$work/viewer.log" | tail -n 1)
    QT_QPA_PLATFORM=offscreen "$qml" "$repo/tools/frame.qml" -- "${height:-0}" "$work/raw.png" "$repo/docs/screenshots/$name.png" >/dev/null 2>&1
    echo "docs/screenshots/$name.png"
done
