Option Explicit
Dim shell, fs, folder, exe, script, q, command
Set shell = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
folder = fs.GetParentFolderName(WScript.ScriptFullName)
shell.CurrentDirectory = folder
exe = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
script = fs.BuildPath(folder, "KingdomHallAudio.ps1")
q = Chr(34)
If Not fs.FileExists(script) Then
    MsgBox "Extract the entire KingdomHallAudio folder before launching.", 48, "Kingdom Hall Audio"
    WScript.Quit 1
End If
command = q & exe & q & " -NoLogo -NoProfile -NonInteractive -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File " & q & script & q
shell.Run command, 0, False
