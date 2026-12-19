/* BOS installer slideshow */
import QtQuick 2.15
import io.calamares.ui 1.0

Presentation {
    id: presentation

    Slide {
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            color: "#2e3440"

            Column {
                anchors.centerIn: parent
                spacing: 20

                Text {
                    text: "Bread Operating System"
                    color: "#eceff4"
                    font.pointSize: 28
                    font.bold: true
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Text {
                    text: "Installing your system…"
                    color: "#88c0d0"
                    font.pointSize: 16
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Text {
                    text: "Hyprland · bread · bakery · snapshots"
                    color: "#616e88"
                    font.pointSize: 12
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }
    }

    Slide {
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            color: "#2e3440"

            Column {
                anchors.centerIn: parent
                spacing: 20
                width: parent.width * 0.8

                Text {
                    text: "Secure Boot"
                    color: "#eceff4"
                    font.pointSize: 28
                    font.bold: true
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Text {
                    text: "If your firmware was in Setup Mode (Secure Boot keys cleared) before this install, BOS enrolls its own Secure Boot keys automatically and keeps GRUB and kernels signed across updates."
                    color: "#88c0d0"
                    font.pointSize: 16
                    wrapMode: Text.WordWrap
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                }

                Text {
                    text: "Otherwise BOS installs with Secure Boot off. After installing, clear the Secure Boot keys in firmware setup, boot BOS, and run: sudo bos-secureboot-enable"
                    color: "#616e88"
                    font.pointSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                }
            }
        }
    }
}
