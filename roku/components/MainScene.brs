' Status screen shown on the TV while the server runs.

Sub init()
    m.statusLabel = m.top.findNode("statusLabel")
    m.logLabel = m.top.findNode("logLabel")
    m.top.setFocus(true)
End Sub

Sub onStatus()
    m.statusLabel.text = m.top.status
End Sub

Sub onLog()
    m.logLabel.text = m.top.log
End Sub

' Back is swallowed so an accidental press does not stop the server.
' The options (*) key requests an immediate save.
Function onKeyEvent(key as String, press as Boolean) as Boolean
    If Not press Then return true
    If key = "options" Then
        m.top.saveRequest = true
        return true
    End If
    If key = "back" Then return true
    return false
End Function
