param([switch]$AutoStart,[switch]$SetupOnly)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
[Windows.Forms.Application]::EnableVisualStyles()
$title='Kingdom Hall Audio'
$profileDir=Join-Path $env:LOCALAPPDATA 'KingdomHallAudio'
$installDir=Join-Path $profileDir 'App'
$startupPath=Join-Path ([Environment]::GetFolderPath('Startup')) 'Kingdom Hall Audio.lnk'
$ready=Join-Path $installDir 'installed.txt'
$pending=Join-Path $installDir 'updating.tmp'
$release='0.3.11'
# Only packaged source and assets are replaced. Never mirror an entire directory.
$programFiles=@(
'KingdomHallAudio.ps1','Panel.ps1','ComputerSound.cs','HttpsPanel.ps1',
'Launch-Kingdom-Hall-Audio.cmd','Open Kingdom Hall Audio.vbs','PWA-SETUP.txt',
'QrEncoder.cs','READ-ME.txt','Sound-check.mp3','WifiCard.ps1','https-setup.cjs',
'updates.cjs','server.cjs','player\app.webmanifest','player\apple-touch-icon.png',
'player\icon-192.png','player\icon-512.png','player\index.html','player\player.js',
'player\style.css','player\sw.js','player\captions.js','CaptionPanel.ps1',
'captions.cjs','speech-install.cjs','speech.py','speech-models.json'
)
$legacyFiles=@('settings.json','player-host.txt','tools\ffmpeg\ffmpeg.exe',
 'tools\mediamtx\mediamtx.exe','tools\mediamtx\mediamtx.yml','tools\node\node.exe',
 'tls\fullchain.pem','tls\privkey.pem')

function Copy-KhaFile($from,$to) {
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
function Test-Previous($folder) {
    if (!$folder -or $folder -eq $installDir) { return $false }
    if (![IO.File]::Exists((Join-Path $folder 'KingdomHallAudio.ps1'))) { return $false }
    foreach ($item in $legacyFiles) {
        if ([IO.File]::Exists((Join-Path $folder $item))) { return $true }
    }
    return $false
}
function Select-Previous {
    $candidate=$PSScriptRoot
    if (!(Test-Previous $candidate) -and [IO.File]::Exists($startupPath)) {
        $candidate=$wsh.CreateShortcut($startupPath).WorkingDirectory
    }
    if (Test-Previous $candidate) {
        $answer=[Windows.Forms.MessageBox]::Show("Reuse the tools and settings from this folder? Only import a copy you trust.$([Environment]::NewLine)$candidate$([Environment]::NewLine)Choose No to select a different folder or start fresh.",$title,'YesNoCancel','Question')
        if ($answer -eq 'Yes') { return $candidate }
        if ($answer -eq 'Cancel') { throw 'Setup canceled.' }
    }
    $answer=[Windows.Forms.MessageBox]::Show("Do you have an older Kingdom Hall Audio installation? Choose Yes to select its KingdomHallAudio folder and reuse the tools and settings. Choose No for a fresh setup.",$title,'YesNoCancel','Question')
    if ($answer -eq 'Cancel') { throw 'Setup canceled.' }
    if ($answer -eq 'No') { return }
    $picker=New-Object Windows.Forms.FolderBrowserDialog
    $picker.Description='Select your trusted old KingdomHallAudio folder containing the tools or settings.'
    $picker.ShowNewFolderButton=$false
    try {
        while ($picker.ShowDialog() -eq 'OK') {
            if (Test-Previous $picker.SelectedPath) { return $picker.SelectedPath }
            [void][Windows.Forms.MessageBox]::Show('No previous setup found here. Select the folder containing KingdomHallAudio.ps1 and tools or settings.json.',$title)
        }
        throw 'Setup canceled.'
    } finally { $picker.Dispose() }
}
function Set-KhaLink($path,[bool]$automatic) {
    $lnk=$wsh.CreateShortcut($path)
    $lnk.TargetPath=Join-Path $PSHOME 'powershell.exe'
    $lnk.Arguments='-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $installDir 'KingdomHallAudio.ps1')+'"'
    if ($automatic) { $lnk.Arguments=$lnk.Arguments+' -AutoStart' }
    $lnk.WorkingDirectory=$installDir
    $lnk.Description='Kingdom Hall Audio'
    $lnk.Save()
}
function Install-Kha {
    foreach ($item in $programFiles) {
        if (![IO.File]::Exists((Join-Path $PSScriptRoot $item))) { throw 'The installation is incomplete. Download and run the installer again.' }
    }
    $first=![IO.File]::Exists($ready)
    if (!$first -and ([version]([IO.File]::ReadAllText($ready).Trim()) -gt [version]$release)) {
        throw 'A newer version is installed. Open Kingdom Hall Audio from the Start menu.'
    }
    $wsh=New-Object -ComObject WScript.Shell
    $old=$null
    if ($first) { $old=Select-Previous }
    [void][IO.Directory]::CreateDirectory($installDir)
    [IO.File]::WriteAllText($pending,$release)
    if ($old) {
        foreach ($item in $legacyFiles) {
            $from=Join-Path $old $item
            $to=Join-Path $installDir $item
            if ([IO.File]::Exists($from) -and ![IO.File]::Exists($to)) { Copy-KhaFile $from $to }
        }
    }
    $hostFile=Join-Path $installDir 'player-host.txt'
    $bundle=Join-Path $profileDir 'khaudio.stream\active.json'
    if ($first -and ![IO.File]::Exists($hostFile) -and [IO.File]::Exists($bundle)) {
        $answer=[Windows.Forms.MessageBox]::Show('Use the existing khaudio.stream HTTPS profile saved under this Windows account? This does not change DNS.',$title,'YesNoCancel','Question')
        if ($answer -eq 'Cancel') { throw 'Setup canceled. Run the installer again to resume.' }
        if ($answer -eq 'Yes') { [IO.File]::WriteAllText($hostFile,'managed:khaudio.stream') }
    }
    if ($first -and !$old -and ![IO.File]::Exists($hostFile) -and ![IO.File]::Exists((Join-Path $installDir 'settings.json')) -and ![IO.File]::Exists($bundle)) {
        [IO.File]::WriteAllText((Join-Path $installDir 'first-run.pending'),'new')
    }
    foreach ($item in $programFiles) {
        Copy-KhaFile (Join-Path $PSScriptRoot $item) (Join-Path $installDir $item)
    }
    Set-KhaLink (Join-Path ([Environment]::GetFolderPath('Programs')) 'Kingdom Hall Audio.lnk') $false
    if ([IO.File]::Exists($startupPath)) { Set-KhaLink $startupPath $true }
    [IO.File]::WriteAllText($ready,$release)
    [IO.File]::Delete($pending)
}
$guard=New-Object System.Threading.Mutex($false,'Local\KingdomHallAudioControl')
$global:KhaPendingUpdate=$null
$owned=$false
try {
    try { $owned=$guard.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned=$true }
    if (!$owned) { throw 'Kingdom Hall Audio is already open. Close the existing panel before updating.' }
    if ($PSScriptRoot -ne $installDir) { Install-Kha }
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

if ($global:KhaPendingUpdate -and $owned -and !$SetupOnly) {
    try {
        $candidate=$global:KhaPendingUpdate
        if ((Get-FileHash -LiteralPath $candidate.file -Algorithm SHA256).Hash -ne $candidate.item.sha) { throw 'Installer changed. Reopen the app and try again.' }
        Start-Process -FilePath $candidate.file
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,$title,'OK','Warning') }
}
