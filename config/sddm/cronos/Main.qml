import QtQuick 2.15
import QtQuick.Window 2.15
import SddmComponents 2.0

Rectangle {
    id: root
    width: Screen.width
    height: Screen.height
    color: "#080b13"

    property int sessionIndex: sessionSelector.index
    property color accentColor: "#9bbcff"
    property color accentTextColor: "#101a2c"
    property color accentOutlineColor: "#eff4ff"

    function isValidHexColor(value) {
        return typeof value === "string" && /^#[0-9a-fA-F]{6}$/.test(value)
    }

    function loadAccentPalette() {
        var paletteRequest = new XMLHttpRequest()
        try {
            paletteRequest.open("GET", "file:///var/tmp/cronos-sddm-palette.json", false)
            paletteRequest.send()
            if (paletteRequest.status !== 0 && paletteRequest.status !== 200)
                return
            var palette = JSON.parse(paletteRequest.responseText)
            if (isValidHexColor(palette.accent))
                root.accentColor = palette.accent
            if (isValidHexColor(palette.accentText))
                root.accentTextColor = palette.accentText
            if (isValidHexColor(palette.outline))
                root.accentOutlineColor = palette.outline
        } catch (error) {
            // Keep the built-in accessible fallback if the palette is missing or invalid.
        }
    }

    TextConstants { id: textConstants }

    function attemptLogin() {
        if (userField.text.length === 0) {
            statusMessage.text = textConstants.promptUser
            userField.forceActiveFocus()
            return
        }
        if (passwordField.text.length === 0) {
            statusMessage.text = textConstants.emptyPassword
            passwordField.forceActiveFocus()
            return
        }
        statusMessage.text = ""
        sddm.login(userField.text, passwordField.text, sessionIndex)
    }

    Connections {
        target: sddm

        function onLoginSucceeded() {
            statusMessage.text = textConstants.loginSucceeded
        }

        function onLoginFailed() {
            passwordField.text = ""
            statusMessage.text = textConstants.loginFailed
            passwordField.forceActiveFocus()
        }

        function onInformationMessage(message) {
            statusMessage.text = message
        }
    }

    Image {
        id: wallpaper
        anchors.fill: parent
        source: Qt.resolvedUrl(config.background)
        fillMode: Image.PreserveAspectCrop
        cache: false
        asynchronous: false

        onStatusChanged: {
            if (status === Image.Error && source !== Qt.resolvedUrl(config.defaultBackground)) {
                source = Qt.resolvedUrl(config.defaultBackground)
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#85040a14"
    }

    Rectangle {
        anchors.fill: parent
        color: "transparent"
        border.width: 1
        border.color: "#22ffffff"
    }

    Column {
        anchors.centerIn: parent
        width: 510
        spacing: 22

        Column {
            width: parent.width
            spacing: 7

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                id: clockText
                text: Qt.formatDateTime(new Date(), "HH:mm")
                color: "#f5f7ff"
                font.pixelSize: 64
                font.weight: Font.Light
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                id: dateText
                text: Qt.formatDateTime(new Date(), "dddd, dd MMMM yyyy")
                color: "#c4cbe0"
                font.pixelSize: 16
            }
        }

        Rectangle {
            id: loginCard
            width: parent.width
            height: 580
            radius: 24
            color: "#c00b1020"
            border.width: 1
            border.color: "#55ffffff"

            Column {
                anchors.fill: parent
                anchors.margins: 34
                spacing: 17

                Text {
                    text: "CRONOS"
                    color: "#f5f7ff"
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    font.letterSpacing: 4
                }

                Text {
                    text: "Welcome back"
                    color: "#f5f7ff"
                    font.pixelSize: 30
                    font.weight: Font.Medium
                }

                Text {
                    text: sddm.hostName
                    color: "#aeb8d0"
                    font.pixelSize: 14
                }

                Column {
                    width: parent.width
                    spacing: 7

                    Text {
                        text: textConstants.userName
                        color: "#dce3f5"
                        font.pixelSize: 13
                    }

                    Rectangle {
                        width: parent.width
                        height: 52
                        radius: 10
                        color: "#6610182a"
                        border.width: userField.activeFocus ? 2 : 1
                        border.color: userField.activeFocus ? root.accentColor : "#447f91b2"

                        TextInput {
                            id: userField
                            anchors.fill: parent
                            anchors.leftMargin: 15
                            anchors.rightMargin: 15
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#f5f7ff"
                            selectedTextColor: "#07101e"
                            selectionColor: root.accentColor
                            font.pixelSize: 16
                            text: userModel.lastUser
                            activeFocusOnTab: true
                            KeyNavigation.tab: passwordField
                        }
                    }
                }

                Column {
                    width: parent.width
                    spacing: 7

                    Text {
                        text: textConstants.password
                        color: "#dce3f5"
                        font.pixelSize: 13
                    }

                    Rectangle {
                        width: parent.width
                        height: 52
                        radius: 10
                        color: "#6610182a"
                        border.width: passwordField.activeFocus ? 2 : 1
                        border.color: passwordField.activeFocus ? root.accentColor : "#447f91b2"

                        TextInput {
                            id: passwordField
                            anchors.fill: parent
                            anchors.leftMargin: 15
                            anchors.rightMargin: 15
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#f5f7ff"
                            selectedTextColor: "#07101e"
                            selectionColor: root.accentColor
                            font.pixelSize: 16
                            echoMode: TextInput.Password
                            activeFocusOnTab: true
                            KeyNavigation.backtab: userField
                            KeyNavigation.tab: sessionSelector

                            Keys.onPressed: function(event) {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    root.attemptLogin()
                                    event.accepted = true
                                }
                            }
                        }
                    }
                }

                Row {
                    width: parent.width
                    height: 40
                    spacing: 12

                    Text {
                        width: 78
                        anchors.verticalCenter: parent.verticalCenter
                        text: textConstants.session
                        color: "#c4cbe0"
                        font.pixelSize: 13
                    }

                    ComboBox {
                        id: sessionSelector
                        width: parent.width - 90
                        anchors.verticalCenter: parent.verticalCenter
                        model: sessionModel
                        index: sessionModel.lastIndex
                        font.pixelSize: 14
                        KeyNavigation.backtab: passwordField
                        KeyNavigation.tab: layoutSelector
                    }
                }

                Row {
                    width: parent.width
                    height: 36
                    spacing: 12
                    visible: keyboard.enabled && keyboard.layouts.length > 0

                    Text {
                        width: 78
                        anchors.verticalCenter: parent.verticalCenter
                        text: textConstants.layout
                        color: "#c4cbe0"
                        font.pixelSize: 13
                    }

                    LayoutBox {
                        id: layoutSelector
                        width: parent.width - 90
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: 14
                        KeyNavigation.backtab: sessionSelector
                        KeyNavigation.tab: userField
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 48
                    radius: 10
                    color: root.accentColor
                    border.width: 1
                    border.color: root.accentOutlineColor

                    Text {
                        anchors.centerIn: parent
                        text: textConstants.login
                        color: root.accentTextColor
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: root.attemptLogin()
                    }
                }

                Text {
                    id: statusMessage
                    width: parent.width
                    height: 24
                    horizontalAlignment: Text.AlignHCenter
                    color: "#ffb7c5"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 14

            Rectangle {
                width: 112
                height: 38
                radius: 9
                color: "#660b1020"
                border.width: 1
                border.color: "#44ffffff"

                Text {
                    anchors.centerIn: parent
                    text: textConstants.reboot
                    color: "#dce3f5"
                    font.pixelSize: 13
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: sddm.reboot()
                }
            }

            Rectangle {
                width: 112
                height: 38
                radius: 9
                color: "#660b1020"
                border.width: 1
                border.color: "#44ffffff"

                Text {
                    anchors.centerIn: parent
                    text: textConstants.shutdown
                    color: "#dce3f5"
                    font.pixelSize: 13
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: sddm.powerOff()
                }
            }
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: {
            clockText.text = Qt.formatDateTime(new Date(), "HH:mm")
            dateText.text = Qt.formatDateTime(new Date(), "dddd, dd MMMM yyyy")
        }
    }

    Component.onCompleted: {
        root.loadAccentPalette()
        if (userField.text.length === 0)
            userField.forceActiveFocus()
        else
            passwordField.forceActiveFocus()
    }
}
