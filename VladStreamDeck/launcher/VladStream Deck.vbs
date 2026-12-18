' Starts the VladStream Deck tray app without a console window.
' Pass /nowindow to start quietly (used when starting with Windows).
Set fso = CreateObject("Scripting.FileSystemObject")
here = fso.GetParentFolderName(WScript.ScriptFullName)
args = ""
If WScript.Arguments.Count > 0 Then
  If LCase(WScript.Arguments(0)) = "/nowindow" Then args = " -NoWindow"
End If
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & here & "\VladStreamDeck.ps1""" & args, 0, False
