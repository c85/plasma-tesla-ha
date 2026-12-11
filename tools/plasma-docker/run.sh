#!/bin/sh
# Inside the container (see Dockerfile): Breeze Dark, a virtual display and a session bus, then
# tools/screenshots.sh, which writes docs/screenshots/*.png in the mounted repo.
set -e
mkdir -p /tmp/runtime && chmod 700 /tmp/runtime
mkdir -p ~/.config
cp /usr/share/color-schemes/BreezeDark.colors ~/.config/kdeglobals
printf '[Theme]\nname=breeze-dark\n' > ~/.config/plasmarc
Xvfb :99 -screen 0 1280x1024x24 >/tmp/xvfb.log 2>&1 &
export DISPLAY=:99
sleep 2
cd /repo
dbus-run-session -- sh tools/screenshots.sh
