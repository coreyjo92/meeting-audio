param([switch]$AutoStart,[switch]$SetupOnly)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
[Windows.Forms.Application]::EnableVisualStyles()
$title='Meeting Audio'
$profileDir=Join-Path $env:LOCALAPPDATA 'MeetingAudio'
$installDir=Join-Path $profileDir 'App'
$startupPath=Join-Path ([Environment]::GetFolderPath('Startup')) 'Meeting Audio.lnk'
$ready=Join-Path $installDir 'installed.txt'
$pending=Join-Path $installDir 'updating.tmp'
$release='0.3.12'
# Only packaged source and assets are replaced. Never mirror an entire directory.
$programFiles=@(
'MeetingAudio.ps1','Panel.ps1','ComputerSound.cs','HttpsPanel.ps1',
'Launch-Meeting-Audio.cmd','Open Meeting Audio.vbs','PWA-SETUP.txt',
'QrEncoder.cs','READ-ME.txt','Sound-check.mp3','WifiCard.ps1','https-setup.cjs',
'updates.cjs','server.cjs','player\app.webmanifest','player\apple-touch-icon.png',
'player\icon-192.png','player\icon-512.png','player\index.html','player\player.js',
'player\style.css','player\sw.js','player\captions.js','CaptionPanel.ps1',
'captions.cjs','speech-install.cjs','speech.py','speech-models.json'
)
function Copy-MaFile($from,$to) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
    $temp=$to+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::Copy($from,$temp)
        [IO.File]::SetAttributes($temp,[IO.FileAttributes]::Normal)
        if ([IO.File]::Exists($to)) {
            $backup=$temp+'.bak'
            [IO.File]::Replace($temp,$to,$backup)
            [IO.File]::Delete($backup)
        } else { [IO.File]::Move($temp,$to) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Set-MaLink($path,[bool]$automatic) {
    $lnk=$wsh.CreateShortcut($path)
    $lnk.TargetPath=Join-Path $PSHOME 'powershell.exe'
    $lnk.Arguments='-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $installDir 'MeetingAudio.ps1')+'"'
    if ($automatic) { $lnk.Arguments=$lnk.Arguments+' -AutoStart' }
    $lnk.WorkingDirectory=$installDir
    $lnk.Description='Meeting Audio'
    $lnk.Save()
}
function Test-AppLink($file) {
    if (![IO.File]::Exists($file)) { return $false }
    $existing = $wsh.CreateShortcut($file)
    $expected = Join-Path $installDir 'MeetingAudio.ps1'
    $pattern = '(?i)(?:^|\s)-File\s+"?' + [regex]::Escape($expected) + '"?(?:\s+-AutoStart)?\s*$'
    return ($existing.WorkingDirectory -eq $installDir -and $existing.Arguments -match $pattern)
}
function Install-Ma {
    foreach ($item in $programFiles) {
        if (![IO.File]::Exists((Join-Path $PSScriptRoot $item))) { throw 'The installation is incomplete. Download and run the installer again.' }
    }
    $first=![IO.File]::Exists($ready)
    if (!$first -and ([version]([IO.File]::ReadAllText($ready).Trim()) -gt [version]$release)) {
        throw 'A newer version is installed. Open Meeting Audio from the Start menu.'
    }
    $wsh=New-Object -ComObject WScript.Shell
    $newMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Meeting Audio.lnk'
    foreach ($file in @($newMenu,$startupPath)) {
        if ([IO.File]::Exists($file) -and !(Test-AppLink $file)) { throw 'An unrelated Meeting Audio shortcut already exists. Rename that shortcut before updating.' }
    }
    [void][IO.Directory]::CreateDirectory($installDir)
    [IO.File]::WriteAllText($pending,$release)
    if ($first -and ![IO.File]::Exists((Join-Path $installDir 'settings.json'))) {
        [IO.File]::WriteAllText((Join-Path $installDir 'first-run.pending'),'new')
    }
    foreach ($item in $programFiles) {
        Copy-MaFile (Join-Path $PSScriptRoot $item) (Join-Path $installDir $item)
    }
    Set-MaLink $newMenu $false
    if (Test-AppLink $startupPath) { Set-MaLink $startupPath $true }
    [IO.File]::WriteAllText($ready,$release)
    [IO.File]::Delete($pending)
}
$guard=New-Object System.Threading.Mutex($false,'Local\MeetingAudioControl')
$global:MaPendingUpdate=$null
$owned=$false
try {
    try { $owned=$guard.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned=$true }
    if (!$owned) { throw 'Meeting Audio is already open. Close the existing panel before updating.' }
    if ($PSScriptRoot -ne $installDir) { Install-Ma }
    if ([IO.File]::Exists($pending) -or ![IO.File]::Exists($ready)) { throw 'Setup is incomplete. Run the installer again to finish.' }
    if ($SetupOnly) { return }
    Set-Location -LiteralPath $installDir
    [Environment]::CurrentDirectory=$installDir
    & (Join-Path $installDir 'Panel.ps1') -AutoStart:$AutoStart
} catch {
    if ($_.Exception.Message -notlike 'Setup canceled*') { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,$title,'OK','Warning') }
    if ($SetupOnly) { exit 2 }
} finally {
    if ($owned) { $guard.ReleaseMutex() }
    $guard.Dispose()
}

if ($global:MaPendingUpdate -and $owned -and !$SetupOnly) {
    try {
        $candidate=$global:MaPendingUpdate
        if ((Get-FileHash -LiteralPath $candidate.file -Algorithm SHA256).Hash -ne $candidate.item.sha) { throw 'Installer changed. Reopen the app and try again.' }
        Start-Process -FilePath $candidate.file
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,$title,'OK','Warning') }
}
