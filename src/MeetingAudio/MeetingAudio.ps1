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
$release='0.3.13'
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
function Show-InstallProgress([string]$phase,[string]$detail,[int]$completed) {
    $progressHeading.Text = $phase
    $progressDetail.Text = $detail
    $progressBar.Value = $completed
    $progressPercent.Text = ('{0}%' -f [math]::Floor(100 * $completed / $progressBar.Maximum))
    $progressWindow.Refresh()
    [Windows.Forms.Application]::DoEvents()
}
function Install-Ma {
    Add-Type -AssemblyName System.Drawing
    $progressWindow = New-Object Windows.Forms.Form
    try {
        $progressWindow.Text = 'Meeting Audio '+$release+' | Setup'
        $progressWindow.StartPosition = 'CenterScreen'
        $progressWindow.FormBorderStyle = 'FixedDialog'
        $progressWindow.ControlBox = $false
        $progressWindow.Font = New-Object Drawing.Font('Segoe UI',10)
        $progressWindow.ClientSize = New-Object Drawing.Size(580,232)
        $progressWindow.BackColor = [Drawing.Color]::White
        $progressHeading = New-Object Windows.Forms.Label
        $progressHeading.SetBounds(24,20,450,39)
        $progressHeading.Font = New-Object Drawing.Font('Segoe UI Semibold',15)
        $progressPercent = New-Object Windows.Forms.Label
        $progressPercent.SetBounds(475,27,80,28)
        $progressPercent.TextAlign = 'TopRight'
        $progressBar = New-Object Windows.Forms.ProgressBar
        $progressBar.SetBounds(25,73,530,18)
        $progressBar.Maximum = $programFiles.Count + 3
        $progressDetail = New-Object Windows.Forms.Label
        $progressDetail.SetBounds(24,107,530,40)
        $where = New-Object Windows.Forms.Label
        $where.SetBounds(24,156,530,64)
        $where.ForeColor = [Drawing.Color]::DimGray
        $where.Text = "Installing to`r`n"+$installDir
        foreach ($part in @($progressHeading,$progressPercent,$progressBar,$progressDetail,$where)) { $progressWindow.Controls.Add($part) }
        $progressWindow.Show()
        Show-InstallProgress 'Preparing Meeting Audio' 'Checking the installer files and existing settings...' 0
        Install-ProgramFiles
        Show-InstallProgress 'Installation complete' 'Opening Meeting Audio from your Windows account...' $progressBar.Maximum
        $hold = [Diagnostics.Stopwatch]::StartNew()
        while ($hold.ElapsedMilliseconds -lt 700) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    } finally { $progressWindow.Dispose() }
}
function Install-ProgramFiles {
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
    $written = 0
    foreach ($item in $programFiles) {
        $phase = switch -Regex ($item) {
            '^player\\' { 'Installing the phone player'; break }
            'caption|speech' { 'Installing caption support'; break }
            'https' { 'Installing HTTPS setup'; break }
            'WifiCard|QrEncoder' { 'Installing QR code tools'; break }
            'server|ComputerSound|mp3' { 'Installing audio support'; break }
            'updates' { 'Installing the update checker'; break }
            'txt$' { 'Installing the guides'; break }
            default { 'Installing broadcast controls' }
        }
        Show-InstallProgress $phase ('File {0} of {1}    {2}' -f ($written+1),$programFiles.Count,$item) ($written+1)
        Copy-MaFile (Join-Path $PSScriptRoot $item) (Join-Path $installDir $item)
        $written++
    }
    Show-InstallProgress 'Setting up shortcuts' 'Adding Meeting Audio to the Windows Start menu...' ($written+1)
    Set-MaLink $newMenu $false
    if (Test-AppLink $startupPath) { Set-MaLink $startupPath $true }
    Show-InstallProgress 'Finishing setup' 'Saving the installed version and checking the launch path...' ($written+2)
    if (!(Test-Path -LiteralPath (Join-Path $installDir 'Panel.ps1'))) { throw 'The broadcast panel was not installed.' }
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
