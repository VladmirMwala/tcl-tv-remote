' Starts the TCL TV Remote app (TvRemote.ps1) without a console window.
Set shell = CreateObject("WScript.Shell")
folder = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
shell.Run "powershell.exe -NoProfile -STA -WindowStyle Hidden -File """ & folder & "\TvRemote.ps1""", 0, False
