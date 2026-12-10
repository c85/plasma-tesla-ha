# Plasma 6 in a container, for tools/screenshots.sh on a Mac (or anywhere with Docker):
#   docker build -t tesla-plasma tools/plasma-docker
#   docker run --rm -v "$PWD":/repo tesla-plasma /repo/tools/plasma-docker/run.sh
# Breeze Dark, as the README's Linux screenshots. Fedora 45's Qt has no QML WebSocket module;
# qmlstub stands in for it (the demo car never connects).
FROM fedora:45
RUN dnf -y install --setopt=install_weak_deps=False \
      plasma-sdk plasma-desktop plasma-workspace breeze-icon-theme plasma-breeze \
      qt6-qtdeclarative qt6-qtdeclarative-devel qt6-qtwebsockets kf6-kcmutils \
      xorg-x11-server-Xvfb dbus-x11 dbus-daemon google-noto-sans-fonts glibc-langpack-en python3 procps-ng \
    && dnf clean all && ln -s /usr/lib64/qt6/bin/qml /usr/local/bin/qml6
COPY qmlstub /opt/qmlstub
ENV QT_QPA_PLATFORM=xcb LANG=en_US.UTF-8 XDG_RUNTIME_DIR=/tmp/runtime \
    QML_IMPORT_PATH=/opt/qmlstub QML2_IMPORT_PATH=/opt/qmlstub
