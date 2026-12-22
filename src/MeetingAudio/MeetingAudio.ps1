param([switch]$AutoStart,[switch]$SetupOnly,[switch]$Uninstall)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
[Windows.Forms.Application]::EnableVisualStyles()
$title='Meeting Audio'
$profileDir=Join-Path $env:LOCALAPPDATA 'MeetingAudio'
$installDir=Join-Path $profileDir 'App'
$startupPath=Join-Path ([Environment]::GetFolderPath('Startup')) 'Meeting Audio.lnk'
$ready=Join-Path $installDir 'installed.txt'
$pending=Join-Path $installDir 'updating.tmp'
$release='0.3.20'
# Only packaged source and assets are replaced. Never mirror an entire directory.
$programFiles=@(
'MeetingAudio.ps1','MeetingAudio.exe','MeetingAudio.ico','Firewall.ps1','Panel.ps1','ComputerSound.cs','HttpsPanel.ps1',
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
    $lnk.TargetPath=Join-Path $installDir 'MeetingAudio.exe'
    $lnk.Arguments=if ($automatic) { '-AutoStart' } else { '' }
    $lnk.IconLocation=(Join-Path $installDir 'MeetingAudio.ico')+',0'
    $lnk.WorkingDirectory=$installDir
    $lnk.Description='Meeting Audio'
    $lnk.Save()
}
function Test-AppLink($file) {
    if (![IO.File]::Exists($file)) { return $false }
    $existing = $wsh.CreateShortcut($file)
    if ($existing.TargetPath -eq (Join-Path $installDir 'MeetingAudio.exe')) {
        return ($existing.WorkingDirectory -eq $installDir -and $existing.Arguments -in @('','-AutoStart'))
    }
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
$uninstallKey='Software\Microsoft\Windows\CurrentVersion\Uninstall\MeetingAudio'
function Register-Ma {
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($uninstallKey)
    try {
        $command='"'+(Join-Path $PSHOME 'powershell.exe')+'" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $installDir 'MeetingAudio.ps1')+'" -Uninstall'
        $key.SetValue('UninstallString',$command)
        $key.SetValue('InstallLocation',$installDir)
        $key.SetValue('DisplayIcon','"'+(Join-Path $installDir 'MeetingAudio.ico')+'",0')
        $key.SetValue('DisplayVersion',$release)
        $key.SetValue('NoModify',1)
        $key.SetValue('NoRepair',1)
        $key.SetValue('DisplayName',$title)
    } finally { $key.Dispose() }
}
function Remove-MaTree([IO.FileSystemInfo]$entry) {
    # Never descend into a directory junction or symbolic link.
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $entry.Delete()
        return
    }
    if ($entry -is [IO.DirectoryInfo]) {
        foreach ($child in $entry.GetFileSystemInfos()) { Remove-MaTree $child }
    } elseif ($entry.IsReadOnly) { $entry.IsReadOnly=$false }
    $entry.Delete()
    if ($clock.ElapsedMilliseconds -gt 120) {
        [Windows.Forms.Application]::DoEvents()
        $clock.Restart()
    }
}
function Remove-MaGroup([string]$folder,[string[]]$names) {
    $base=[IO.DirectoryInfo]::new($folder)
    if (!$base.Exists) { return }
    if ($base.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Cannot safely clean a linked folder: $folder" }
    foreach ($entry in $base.GetFileSystemInfos()) {
        if ($entry.Name -in $names) { Remove-MaTree $entry }
    }
}
function Uninstall-Ma {
    if ($PSScriptRoot -ne $installDir) { throw 'Use Installed apps to remove Meeting Audio.' }
    foreach ($folder in @($profileDir,$installDir)) {
        if ([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint) { throw "Cannot uninstall from a linked folder: $folder" }
    }
    $confirm=[Windows.Forms.Form]::new()
    try {
        $confirm.Icon=$progressWindow.Icon
        $confirm.Text='Uninstall Meeting Audio'
        $confirm.StartPosition='CenterScreen'
        $confirm.FormBorderStyle='FixedDialog'
        $confirm.MaximizeBox=$false
        $confirm.MinimizeBox=$false
        $confirm.Font=$progressWindow.Font
        $confirm.ClientSize=[Drawing.Size]::new(550,230)
        $summary=[Windows.Forms.Label]::new()
        $summary.SetBounds(22,18,506,65)
        $summary.Text='This removes Meeting Audio, its shortcuts, logs, downloaded tools and speech models from your Windows account.'
        $keep=[Windows.Forms.CheckBox]::new()
        $keep.SetBounds(22,86,510,30)
        $keep.Text='Keep settings and certificates for a future installation'
        $keep.Checked=$true
        $hint=[Windows.Forms.Label]::new()
        $hint.SetBounds(43,117,480,45)
        $hint.Text='This also keeps your saved Cloudflare credentials on this PC.'
        $remove=[Windows.Forms.Button]::new()
        $remove.SetBounds(278,175,120,36)
        $remove.Text='Uninstall'
        $remove.DialogResult='OK'
        $cancel=[Windows.Forms.Button]::new()
        $cancel.SetBounds(408,175,120,36)
        $cancel.Text='Cancel'
        $cancel.DialogResult='Cancel'
        $confirm.CancelButton=$cancel
        $confirm.AcceptButton=$cancel
        $confirm.Controls.AddRange([Windows.Forms.Control[]]@($summary,$keep,$hint,$remove,$cancel))
        $confirm.ActiveControl=$cancel
        if ($confirm.ShowDialog() -ne 'OK') { return }
        $purge=!$keep.Checked
    } finally { $confirm.Dispose() }
    if ($purge -and [Windows.Forms.MessageBox]::Show("Permanently delete all local Meeting Audio settings, certificates, private keys and saved tokens as well as the app?`r`n`r`nThis does not change Cloudflare DNS or revoke tokens. You will need to set up Meeting Audio again.",'Delete local setup data?','YesNo','Warning','Button2') -ne 'Yes') { return }
    $wsh=New-Object -ComObject WScript.Shell
    $helper=Join-Path $installDir 'Firewall.ps1'
    if (Test-Path -LiteralPath $helper) {
        . $helper
        try { $cleanup=@(foreach ($spec in (Get-MaPorts 443)) { Get-MaOwned $spec }).Count -gt 0 }
        catch { $cleanup=$true }
        if ($cleanup -or (Test-Path -LiteralPath (Join-Path $installDir 'firewall.pending'))) {
            $answer=[Windows.Forms.MessageBox]::Show('Remove Meeting Audio firewall rules and restore any Private blocks changed by repair? Windows may ask for administrator approval. No leaves the rules in place. Cancel stops uninstall.','Meeting Audio | Firewall','YesNoCancel','Question')
            if ($answer -eq 'Cancel') { return }
            if ($answer -eq 'Yes' -and !(Invoke-MaFirewallAdmin Cleanup)) { throw 'Firewall cleanup did not finish. Uninstall stopped before deleting files.' }
        }
    }
    $where.Text = if ($purge) { 'Removing local settings, certificates and saved credentials.' } else { 'Keeping settings, certificates and saved credentials for reinstallation.' }
    $progressWindow.Show()
    $clock=[Diagnostics.Stopwatch]::StartNew()
    Set-Location -LiteralPath $env:LOCALAPPDATA
    [Environment]::CurrentDirectory=$env:LOCALAPPDATA
    Show-InstallProgress 'Removing caption support' 'Deleting local speech models and the speech runtime...' 0
    Remove-MaGroup $profileDir @('Speech')
    Show-InstallProgress 'Removing downloaded tools' 'Cleaning up audio tools, updates and logs...' 1
    Remove-MaGroup $profileDir @('Updates')
    Remove-MaGroup $installDir @('tools','logs','firewall.pending','stream.yml','first-run.pending','updating.tmp')
    Show-InstallProgress 'Checking local settings' $where.Text 2
    if ($purge) { Remove-MaGroup $installDir @('settings.json','updates.json','captions.json','player-host.txt','tls') }
    foreach ($domain in ([IO.DirectoryInfo]::new($profileDir)).GetDirectories()) {
        if ($domain.Name -notmatch '^([a-z0-9][a-z0-9-]*\.)+[a-z]{2,63}$' -or ($domain.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $files=@($domain.GetFiles() | Where-Object { $_.Name -match '^lego-v[0-9.]+\.exe$' -or ($purge -and $_.Name -match '^staged-[a-f0-9-]{36}\.json$') } | ForEach-Object { $_.Name })
        if ($purge) { $files+=@('active.json','renew.json','acme') }
        Remove-MaGroup $domain.FullName $files
        if (!$domain.GetFileSystemInfos().Length) { $domain.Delete() }
    }
    Show-InstallProgress 'Removing shortcuts' 'Checking the Start menu and automatic startup...' 3
    $menu=Join-Path ([Environment]::GetFolderPath('Programs')) 'Meeting Audio.lnk'
    foreach ($link in @($menu,$startupPath)) { if (Test-AppLink $link) { [IO.File]::Delete($link) } }
    Show-InstallProgress 'Removing Meeting Audio' 'Removing the phone player and broadcast controls...' 4
    $player=Join-Path $installDir 'player'
    Remove-MaGroup $player @($programFiles | Where-Object { $_ -like 'player\*' } | ForEach-Object { [IO.Path]::GetFileName($_) })
    if ([IO.Directory]::Exists($player) -and ![IO.Directory]::GetFileSystemEntries($player).Length) { [IO.Directory]::Delete($player) }
    Remove-MaGroup $installDir @($programFiles | Where-Object { $_ -ne 'MeetingAudio.ps1' -and $_ -notlike 'player\*' })
    [IO.File]::Delete($ready)
    [IO.File]::Delete((Join-Path $installDir 'MeetingAudio.ps1'))
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($uninstallKey,$false)
    foreach ($folder in @($installDir,$profileDir)) {
        if (![IO.Directory]::GetFileSystemEntries($folder).Length) { [IO.Directory]::Delete($folder) }
    }
    Show-InstallProgress 'Uninstall complete' 'Meeting Audio has been removed from your Windows account.' 5
}
function Install-Ma {
    Add-Type -AssemblyName System.Drawing
    $progressWindow = New-Object Windows.Forms.Form
    $iconPath=Join-Path $PSScriptRoot 'MeetingAudio.ico'
    if ([IO.File]::Exists($iconPath)) {
        try { $progressWindow.Icon=[Drawing.Icon]::new($iconPath,32,32) } catch {}
    }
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
        if ($Uninstall) {
            $progressWindow.Text='Meeting Audio | Uninstall'
            $progressBar.Maximum=5
            Uninstall-Ma
            if (!$progressWindow.Visible) { return }
        } else {
            $progressWindow.Show()
            Show-InstallProgress 'Preparing Meeting Audio' 'Checking the installer files and existing settings...' 0
            Install-ProgramFiles
            Show-InstallProgress 'Installation complete' 'Opening Meeting Audio from your Windows account...' $progressBar.Maximum
        }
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
            'firewall' { 'Installing firewall checks'; break }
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
    Register-Ma
    [IO.File]::WriteAllText($ready,$release)
    [IO.File]::Delete($pending)
}
$guard=New-Object System.Threading.Mutex($false,'Local\MeetingAudioControl')
$global:MaPendingUpdate=$null
$owned=$false
try {
    try { $owned=$guard.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned=$true }
    if (!$owned) { throw 'Meeting Audio is already open. Close the existing panel before updating or uninstalling.' }
    if ($Uninstall) { Install-Ma; return }
    if ($PSScriptRoot -ne $installDir) { Install-Ma }
    if ([IO.File]::Exists($pending) -or ![IO.File]::Exists($ready)) { throw 'Setup is incomplete. Run the installer again to finish.' }
    if ($SetupOnly) { return }
    Set-Location -LiteralPath $installDir
    [Environment]::CurrentDirectory=$installDir
    & (Join-Path $installDir 'Panel.ps1') -AutoStart:$AutoStart
} catch {
    if ($Uninstall) {
        [void][Windows.Forms.MessageBox]::Show(('Uninstall could not finish. Close Meeting Audio and retry. If needed, run Setup again to repair the installation. '+$_.Exception.Message),$title,'OK','Warning')
        exit 1
    }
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
