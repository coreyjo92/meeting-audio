param([switch]$AutoStart)
# Meeting Audio: local-network audio streaming. Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$script:root = $PSScriptRoot
$script:tools = Join-Path $root 'tools'
$script:settingsPath = Join-Path $root 'settings.json'
$script:logs = Join-Path $root 'logs'
$script:ffmpeg = Join-Path $tools 'ffmpeg\ffmpeg.exe'
$script:mtx = Join-Path $tools 'mediamtx\mediamtx.exe'
$script:baseConfig = Join-Path $tools 'mediamtx\mediamtx.yml'
$script:config = Join-Path $root 'stream.yml'
$script:shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'Meeting Audio.lnk'
$script:saved = $null
$script:server = $null
$script:encoder = $null
$script:playerProcess = $null
$script:playerKey = ''
$script:retryPage = [DateTime]::MinValue
$script:editingPage = $false
$script:airFile = Join-Path $logs ('onair-'+$PID+'.txt')
$script:computerFeed = $null
$script:zoomFeed = $null
$script:nodeExe = Join-Path $tools 'node\node.exe'
$script:playerScript = Join-Path $root 'server.cjs'
$script:domainFile = Join-Path $root 'player-host.txt'
$script:playerDomain = ''
if (Test-Path -LiteralPath $domainFile) {
    $script:playerDomain = ([string](Get-Content -LiteralPath $domainFile -Raw)).Trim().ToLowerInvariant()
}
. (Join-Path $root 'HttpsPanel.ps1')
. (Join-Path $root 'Firewall.ps1')
$script:mode = ''
$script:busy = $false
$script:devices = @()
$script:networks = @()
try {
    if (Test-Path $settingsPath) { $script:saved = Get-Content -Raw -LiteralPath $settingsPath | ConvertFrom-Json }
} catch { $script:saved = $null }

$form = New-Object Windows.Forms.Form
try { $form.Icon = [Drawing.Icon]::new((Join-Path $root 'MeetingAudio.ico'),32,32) } catch {}
$form.Text = 'Meeting Audio 0.3.20 | Broadcast control'
$form.StartPosition = 'CenterScreen'
$form.ClientSize = New-Object Drawing.Size(770,650)
$form.MinimumSize = New-Object Drawing.Size(786,690)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.Font = New-Object Drawing.Font('Segoe UI',10)
$form.BackColor = [Drawing.Color]::White
function Label($value,$x,$y,$w,$h) {
    $c = New-Object Windows.Forms.Label
    $c.Text = $value; $c.SetBounds($x,$y,$w,$h)
    $surface.Controls.Add($c); return $c
}
function Button($value,$x,$y,$w,$h) {
    $c = New-Object Windows.Forms.Button
    $c.Text = $value; $c.SetBounds($x,$y,$w,$h)
    $surface.Controls.Add($c); return $c
}
function Combo($x,$y,$w) {
    $c = New-Object Windows.Forms.ComboBox
    $c.DropDownStyle = 'DropDownList'; $c.SetBounds($x,$y,$w,32)
    $surface.Controls.Add($c); return $c
}
function TextBox($x,$y,$w,$h) {
    $c = New-Object Windows.Forms.TextBox
    $c.SetBounds($x,$y,$w,$h); $c.ReadOnly = $true
    $surface.Controls.Add($c); return $c
}
 . (Join-Path $root 'CaptionPanel.ps1')
$surface = $form
$heading = Label 'Meeting Audio' 24 14 520 46
$heading.Font = New-Object Drawing.Font('Segoe UI Semibold',23)
$tabs = New-Object Windows.Forms.TabControl
$tabs.SetBounds(16,70,738,564)
$tabs.Padding = New-Object Drawing.Point(22,8)
$form.Controls.Add($tabs)
$homeTab = New-Object Windows.Forms.TabPage
$homeTab.Text = 'Meeting'
$settingsTab = New-Object Windows.Forms.TabPage
$settingsTab.Text = 'Settings'
foreach ($page in @($homeTab,$settingsTab)) {
    $page.BackColor = [Drawing.Color]::White
    $tabs.TabPages.Add($page)
}
$surface = $homeTab
$status = Label 'Stopped' 24 20 682 34
$status.Font = New-Object Drawing.Font('Segoe UI Semibold',14)
$desc = Label '' 24 58 682 30
$null = Label 'Audio input' 24 100 660 24
$audio = Combo 24 132 513
$refresh = Button 'Refresh inputs' 550 129 156 34
$checkLevel = Button 'Check level' 24 179 145 38
$meter = New-Object Windows.Forms.ProgressBar
$meter.SetBounds(185,185,521,9)
$meter.Maximum = 60
$meter.Style = 'Continuous'
$meter.AccessibleName = 'Input peak level'
$surface.Controls.Add($meter)
$levelText = Label 'Check the input before going live.' 183 199 522 30
$start = Button 'Start live audio' 24 249 436 54
$start.BackColor = [Drawing.Color]::FromArgb(192,235,218)
$start.Font = New-Object Drawing.Font('Segoe UI Semibold',13)
$stop = Button 'Stop' 474 249 232 54
$null = Label 'Congregation listening link' 24 349 680 26
$url = TextBox 24 381 477 30
$copy = Button 'Copy link' 512 377 100 34
$open = Button 'Open' 622 377 84 34
$qr = Button 'Generate QR code' 24 435 193 42
$hint = Label 'Keep this window open during the meeting.' 235 438 464 63
$surface = $settingsTab
$null = Label 'Kingdom Hall network' 24 18 680 24
$network = Combo 24 48 513
$netRefresh = Button 'Refresh network' 550 45 156 34
$null = Label 'The saved connection is reused each time. Update HTTPS if the address changes.' 24 85 682 32
$auto = New-Object Windows.Forms.CheckBox
$auto.Text = 'Start live audio at Windows sign-in'
$auto.SetBounds(24,121,355,30)
$fastCapture = New-Object Windows.Forms.CheckBox
$fastCapture.Text = 'Fast capture (10 ms)'
$fastCapture.SetBounds(390,121,312,30)
$fastCapture.Checked = $true
if ($saved -and ($null -ne $saved.FastCapture)) { $fastCapture.Checked = [bool]$saved.FastCapture }
$surface.Controls.Add($fastCapture)
$surface.Controls.Add($auto)
$auto.Checked = Test-Path -LiteralPath $shortcut
$save = Button 'Save settings' 24 165 200 38
$wizardButton = Button 'Setup wizard...' 248 165 222 38
$updatesButton = Button 'Updates...' 483 165 223 38
$ccButton=Button 'Live captions...' 24 231 211 40
$ccButton.Add_Click({ Safe { Show-Captions } })
$httpsSetup = Button 'PWA / HTTPS' 248 231 222 40
$tone = Button 'Test audio...' 483 231 223 40
$install = Button 'Install missing tools' 24 292 211 36
$toolsLabel = Label '' 247 289 233 46
$firewallButton = Button 'Check firewall...' 483 292 223 36
$zoom = New-Object Windows.Forms.CheckBox
$zoom.Text = 'Include Zoom audio for this broadcast'
$zoom.SetBounds(24,335,343,30)
$surface.Controls.Add($zoom)
$gain = New-Object Windows.Forms.TrackBar
$gain.SetBounds(365,334,207,34)
$gain.Minimum = 0
$gain.Maximum = 150
$gain.TickFrequency = 25
$gain.SmallChange = 5
$gain.LargeChange = 10
$gain.AutoSize = $false
$gain.AccessibleName = 'Zoom volume percent'
$gain.Value = 100
if ($saved -and $null -ne $saved.ZoomVolume -and [int]$saved.ZoomVolume -in (0..150)) { $gain.Value = [int]$saved.ZoomVolume }
$surface.Controls.Add($gain)
$zoomValue = Label ('Zoom '+$gain.Value+'%') 580 340 126 27
$zoomHelp = Label 'Use only if Zoom comments are missing on phones. If the mixer already includes Zoom, you may hear an echo. Includes all Zoom desktop audio. Resets to off after Stop.' 24 371 682 64
$null = Label 'Activity' 24 434 682 23
$log = TextBox 24 458 682 55
$surface = $form
$log.Multiline = $true
$log.ScrollBars = 'Vertical'
$log.BackColor = [Drawing.Color]::FromArgb(246,248,250)

function Say([string]$s) {
    $log.AppendText(('[{0:HH:mm:ss}] {1}' -f (Get-Date),$s) + [Environment]::NewLine)
}
# The last dropdown item is a session-only choice, never a DirectShow device.
function Test-ComputerInput {
    return ($audio.SelectedIndex -ge 0 -and $audio.SelectedIndex -eq $script:devices.Count)
}
function UpdateUI {
    $testInput = Test-ComputerInput
    $start.Text = if ($testInput) { 'Start computer sound test' } else { 'Start live audio' }
    $installed = (Test-Path $ffmpeg) -and (Test-Path $mtx) -and (Test-Path $baseConfig) -and (Test-Path $nodeExe)
    $running = ($null -ne $script:server)
    $zoom.Enabled = (-not $running) -and (-not $busy)
    $gain.Enabled = $zoom.Checked -and (-not $busy) -and ((-not $running) -or ($null -ne $script:zoomFeed))
    $toolsLabel.Text = if ($installed) {'Audio tools ready.'} else {'Audio tools needed.'}
    $checkLevel.Enabled = (-not $testInput) -and (-not $busy) -and (-not $running) -and (Test-Path $ffmpeg) -and ($audio.SelectedIndex -ge 0)
    $desc.Text = if ($running) { 'Use a phone on the Kingdom Hall network to check playback.' }
        elseif ($testInput) { 'Test only. All Windows sounds, including notifications, will be shared.' }
        elseif ($zoom.Checked) { 'Zoom audio selected. Open the Zoom desktop meeting before starting.' }
        elseif (-not $installed) { 'First time here? Open Settings and choose Install missing tools.' }
        elseif ($network.SelectedIndex -lt 0) { 'Choose your network in Settings.' }
        elseif ($audio.SelectedIndex -lt 0) { 'Select an input below, then check its level while someone speaks.' }
        else { 'When the congregation is ready, select Start live audio.' }
    if (-not $running -and -not $script:probe) { $levelText.Text = 'Check the input before going live.' }
    if ($testInput -and -not $running) { $levelText.Text = 'Play sound on this PC and listen on a separate phone.' }
    if ($running) { $levelText.Text = 'Stop the broadcast to check the input again.' }
    $install.Enabled = (-not $busy) -and (-not $running) -and (-not $installed)
    $refresh.Enabled = (-not $busy) -and (-not $running) -and (Test-Path $ffmpeg)
    $netRefresh.Enabled = (-not $busy) -and (-not $running)
    $audio.Enabled = (-not $busy) -and (-not $running)
    $network.Enabled = (-not $busy) -and (-not $running)
    $auto.Enabled = (-not $testInput) -and (-not $busy) -and (-not $running)
    $fastCapture.Enabled = (-not $busy) -and (-not $running)
    $save.Enabled = (-not $busy) -and (-not $running)
    $start.Enabled = (-not $busy) -and $installed -and (-not $running) -and ($audio.SelectedIndex -ge 0) -and ($network.SelectedIndex -ge 0)
    $tone.Enabled = (-not $busy) -and $installed -and (-not $running) -and ($network.SelectedIndex -ge 0)
    $stop.Enabled = (-not $busy) -and $running
    $copy.Enabled = $url.Text.Length -gt 0
    $httpsSetup.Enabled = (-not $busy) -and (-not $running) -and (-not $script:renewJob)
    $firewallButton.Enabled = $httpsSetup.Enabled -and $installed
    $updatesButton.Enabled = $httpsSetup.Enabled
    $wizardButton.Enabled = $httpsSetup.Enabled
    $qr.Enabled = (-not $busy) -and ($url.Text.Length -gt 0)
    $open.Enabled = ($null -ne $script:playerProcess) -and ($null -eq $script:computerFeed) -and ($url.Text.Length -gt 0)
}
. (Join-Path $root 'WifiCard.ps1')
function ShowListeningQr {
    if (-not $url.Text) { throw 'Choose the Kingdom Hall network address first.' }
    if (-not ('MeetingAudio.QrCode' -as [type])) {
        Add-Type -Path (Join-Path $root 'QrEncoder.cs')
    }
    $listeningUrl = $url.Text
    $rows = [MeetingAudio.QrCode]::Encode($listeningUrl)
    # A four-module white quiet zone and exact black/white pixels allow reliable scanning.
    $scale = 16
    $size = ($rows.Count + 8) * $scale
    $bitmap = New-Object Drawing.Bitmap($size,$size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.Clear([Drawing.Color]::White)
        for ($y=0; $y -lt $rows.Count; $y++) {
            for ($x=0; $x -lt $rows[$y].Length; $x++) {
                if ($rows[$y][$x] -eq [char]'1') {
                    $graphics.FillRectangle([Drawing.Brushes]::Black,($x+4)*$scale,($y+4)*$scale,$scale,$scale)
                }
            }
        }
    } finally { $graphics.Dispose() }

    $dialog = New-Object Windows.Forms.Form
    $dialog.Icon = $form.Icon
    $dialog.Text = 'Congregation listening QR code'
    $dialog.StartPosition = 'CenterParent'
    $dialog.ClientSize = New-Object Drawing.Size(570,575)
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.Font = New-Object Drawing.Font('Segoe UI',10)
    $dialog.BackColor = [Drawing.Color]::White
    $title = New-Object Windows.Forms.Label
    $title.Text = 'Meeting Audio'
    $title.Font = New-Object Drawing.Font('Segoe UI Semibold',19)
    $title.TextAlign = 'MiddleCenter'
    $title.SetBounds(15,12,540,40)
    $dialog.Controls.Add($title)
    $instructions = New-Object Windows.Forms.Label
    $instructions.Text = 'Connect to the Kingdom Hall Wi-Fi, then scan this code with your phone camera.'
    $instructions.TextAlign = 'MiddleCenter'
    $instructions.SetBounds(25,52,520,40)
    $dialog.Controls.Add($instructions)
    $picture = New-Object Windows.Forms.PictureBox
    $picture.SizeMode = 'Zoom'
    $picture.SetBounds(105,88,360,360)
    $picture.Image = $bitmap
    $dialog.Controls.Add($picture)
    $address = New-Object Windows.Forms.TextBox
    $address.ReadOnly = $true
    $address.Text = $listeningUrl
    $address.SetBounds(25,455,520,28)
    $dialog.Controls.Add($address)
    $message = New-Object Windows.Forms.Label
    $message.Text = 'The page stays available while the panel is open. Replace the code if the link changes.'
    $message.SetBounds(25,488,520,40)
    $message.TextAlign = 'MiddleCenter'
    $dialog.Controls.Add($message)
    $saveQr = New-Object Windows.Forms.Button
    $saveQr.Text = 'Save PNG'
    $saveQr.SetBounds(20,534,117,33)
    $dialog.Controls.Add($saveQr)
    $copyQr = New-Object Windows.Forms.Button
    $copyQr.Text = 'Copy image'
    $copyQr.SetBounds(144,534,125,33)
    $dialog.Controls.Add($copyQr)
    $closeQr = New-Object Windows.Forms.Button
    $closeQr.Text = 'Close'
    $closeQr.SetBounds(461,534,89,33)
    $wifiQr = New-Object Windows.Forms.Button
    $wifiQr.Text = 'Add Wi-Fi card...'
    $wifiQr.SetBounds(276,534,178,33)
    $dialog.Controls.Add($wifiQr)
    $wifiQr.Add_Click({ Safe { Show-WifiCard $dialog $listeningUrl } })
    $dialog.Controls.Add($closeQr)
    $closeQr.DialogResult = [Windows.Forms.DialogResult]::OK
    $dialog.CancelButton = $closeQr
    # Modal callbacks run while ShowListeningQr's local scope is still active.
    $saveQr.Add_Click({
        $chooser = New-Object Windows.Forms.SaveFileDialog
        $chooser.Filter = 'PNG image (*.png)|*.png'
        $chooser.DefaultExt = 'png'
        $chooser.AddExtension = $true
        $chooser.OverwritePrompt = $true
        $chooser.FileName = 'Congregation-Listening-QR.png'
        try {
            if ($chooser.ShowDialog($dialog) -eq [Windows.Forms.DialogResult]::OK) {
                $bitmap.Save($chooser.FileName,[Drawing.Imaging.ImageFormat]::Png)
                $message.Text = 'QR code saved. You can now print or share the PNG.'
            }
        } catch {
            [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Save QR code') | Out-Null
        } finally { $chooser.Dispose() }
    }.GetNewClosure())
    $copyQr.Add_Click({
        try {
            [Windows.Forms.Clipboard]::SetImage($bitmap)
            $message.Text = 'QR code image copied. Paste it into a document or email.'
        } catch {
            [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Copy QR code') | Out-Null
        }
    }.GetNewClosure())
    try { [void]$dialog.ShowDialog($form) }
    finally {
        $picture.Image = $null
        $dialog.Dispose()
        $bitmap.Dispose()
    }
}
function DeviceKey($device) { return [string]$device.Id }
# Windows native command-line quoting, including trailing backslashes.
function QuoteArg([string]$s) {
    if ($s -ne '' -and $s -notmatch '[\s"]') { return $s }
    return '"' + (($s -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}
function Start-MaWorker([string]$exe,[string]$line,[string]$outFile,[string]$errFile) {
    if (!('MeetingAudio.Worker' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
namespace MeetingAudio {
    public static class Worker {
        static DataReceivedEventHandler Log(string path) {
            File.WriteAllText(path, "");
            return delegate(object sender, DataReceivedEventArgs e) {
                if(e.Data==null) return;
                try { File.AppendAllText(path, e.Data + Environment.NewLine); }
                catch(IOException) {} catch(UnauthorizedAccessException) {}
            };
        }
        public static Process Start(string exe,string args,string dir,string output,string error) {
            Process p = new Process();
            p.StartInfo = new ProcessStartInfo(exe,args) {
                WorkingDirectory=dir, UseShellExecute=false, CreateNoWindow=true,
                RedirectStandardOutput=true, RedirectStandardError=true
            };
            bool started=false;
            try {
                p.OutputDataReceived+=Log(output);
                p.ErrorDataReceived+=Log(error);
                started=p.Start();
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                return p;
            } catch {
                if(started) try { p.Kill(); } catch {}
                p.Dispose();
                throw;
            }
        }
    }
}
'@
    }
    return [MeetingAudio.Worker]::Start($exe,$line,$root,$outFile,$errFile)
}
function Launch([string]$exe,[string[]]$arguments,[string]$name) {
    $argLine = ($arguments | ForEach-Object { QuoteArg $_ }) -join ' '
    return Start-MaWorker $exe $argLine (Join-Path $logs "$name.out.log") (Join-Path $logs "$name.err.log")
}
function RefreshInputs {
    StopLevel
    if (-not (Test-Path $ffmpeg)) { return }
    $wasTest = Test-ComputerInput
    $previous = if ($wasTest) { '' } elseif ($audio.SelectedIndex -ge 0) { DeviceKey $devices[$audio.SelectedIndex] } elseif ($saved) { [string]$saved.AudioId } else { '' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $ffmpeg
    $psi.Arguments = '-hide_banner -list_devices true -f dshow -i dummy'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
    $p = [Diagnostics.Process]::Start($psi)
    $read = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit(12000)) { $p.Kill(); $p.Dispose(); throw 'Audio scan timed out.' }
    $raw = $read.Result + [Environment]::NewLine + $out.Result
    $p.Dispose()
    $script:devices = @()
    $last = $null
    foreach ($line in ($raw -split '\r?\n')) {
        if ($line -match '"(.*)"\s+\(audio\)\s*$') {
            $last = [pscustomobject]@{Name=$Matches[1];Id=$Matches[1]}
            $script:devices += $last
        } elseif ($line -match 'Alternative name\s+"(.*)"\s*$' -and $null -ne $last) {
            $last.Id = $Matches[1]; $last = $null
        } elseif ($line -match '\(video\)\s*$') { $last = $null }
    }
    $audio.Items.Clear()
    foreach ($d in $devices) { [void]$audio.Items.Add($d.Name) }
    for ($i=0;$i -lt $devices.Count;$i++) {
        if ((DeviceKey $devices[$i]) -eq $previous) { $audio.SelectedIndex = $i; break }
    }
    [void]$audio.Items.Add('Computer sounds (test)')
    if ($wasTest) { $audio.SelectedIndex=$devices.Count }
    Say ("Found {0} audio input(s). Choose the mixer feed with all speakers." -f $devices.Count)
    UpdateUI
}
function RefreshNetwork {
    $old = if ($network.SelectedIndex -ge 0) { $networks[$network.SelectedIndex] } else { $null }
    $wantIP = if ($old) { $old.IP } elseif ($saved) { $saved.IP } else { '' }
    $wantName = if ($old) { $old.Name } elseif ($saved) { $saved.Adapter } else { '' }
    $script:networks = @()
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -eq 'Loopback' -or $nic.NetworkInterfaceType -eq 'Tunnel') { continue }
        foreach ($u in $nic.GetIPProperties().UnicastAddresses) {
            if ($u.Address.AddressFamily -ne 'InterNetwork') { continue }
            $ip = $u.Address.ToString()
            if ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.)') { continue }
            $script:networks += [pscustomobject]@{Name=$nic.Name;IP=$ip;Wired=($nic.NetworkInterfaceType -eq 'Ethernet')}
        }
    }
    $network.Items.Clear()
    foreach ($n in $networks) { [void]$network.Items.Add(('{0}  |  {1}' -f $n.Name,$n.IP)) }
    for ($i=0;$i -lt $networks.Count;$i++) {
        if ($networks[$i].IP -eq $wantIP -and $networks[$i].Name -eq $wantName) { $network.SelectedIndex = $i; break }
    }
    if ($network.SelectedIndex -lt 0 -and $wantName -and -not $AutoStart) {
        $matchesByName = @($networks | Where-Object Name -eq $wantName)
        if ($matchesByName.Count -eq 1) { $network.SelectedIndex = [array]::IndexOf($networks,$matchesByName[0]) }
    }
    if ($network.SelectedIndex -lt 0 -and -not $AutoStart -and -not $wantName) {
        $wired = @($networks | Where-Object { $_.Wired -and $_.IP -notlike '169.254.*' })
        if ($wired.Count -eq 1) { $network.SelectedIndex = [array]::IndexOf($networks,$wired[0]) }
        elseif ($networks.Count -eq 1) { $network.SelectedIndex = 0 }
    }
    if ($network.SelectedIndex -lt 0) { $url.Clear() }
    Say ("Found {0} local IPv4 address(es)." -f $networks.Count)
    UpdateUI
}
function SetLink {
    if ($script:needsDomainSetup) {
        $url.Clear()
        $hint.Text = 'New domain. Open PWA / HTTPS to configure your domain.'
        UpdateUI
        return
    }
    $url.Text = if ($network.SelectedIndex -lt 0) { '' } elseif ($script:managed) {
        'https://'+$script:playerDomain+'/'
    } elseif ($script:playerDomain) {
        'https://{0}:8889/' -f $script:playerDomain
    } else { 'http://{0}:8889/' -f $networks[$network.SelectedIndex].IP }
    $hint.Text = 'Keep this window open during the meeting.'
    if ($managed -and $network.SelectedIndex -ge 0) {
        try {
            $info = Read-ManagedState
            if (-not $info -or $info.IP -ne $networks[$network.SelectedIndex].IP) {
                $hint.Text = 'IP changed. Run PWA / HTTPS setup again to update DNS.'
            } elseif ($info.Expires -le [DateTime]::UtcNow.AddDays(14)) {
                $hint.Text = 'Certificate expires '+$info.Expires.ToString('yyyy-MM-dd')+'. Check HTTPS renewal.'
            }
        } catch { $hint.Text = 'Check PWA / HTTPS setup.' }
    }
    UpdateUI
}
function Confirm-PlayerDomain([string]$value) {
    if (-not $value) { return }
    if ($value.Length -gt 68 -or $value -notmatch '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$') {
        throw 'Enter a DNS name up to 68 characters, without https://, a path, or a port.'
    }
    foreach ($file in @('tls\fullchain.pem','tls\privkey.pem')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf)) {
            throw "Missing $file. See PWA-SETUP.txt for certificate and local DNS setup."
        }
    }
}
function Show-ManualSettings {
    $dlg = New-Object Windows.Forms.Form
    $dlg.Icon = $form.Icon
    $dlg.Text = 'Meeting Audio | PWA settings'
    $dlg.ClientSize = New-Object Drawing.Size(570,298)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.Font = $form.Font
    $descLabel = New-Object Windows.Forms.Label
    $descLabel.SetBounds(20,18,530,106)
    $descLabel.Text = "Leave blank for browser testing over local HTTP. For installation, enter a domain you control that resolves to this PC on the Kingdom Hall Wi-Fi. Place the trusted certificate and key in %LOCALAPPDATA%\MeetingAudio\App\tls first. See PWA-SETUP.txt for details."
    $dlg.Controls.Add($descLabel)
    $domainLabel = New-Object Windows.Forms.Label
    $domainLabel.SetBounds(20,126,530,26)
    $domainLabel.Text = 'Listening hostname (for example, audio.example.org)'
    $dlg.Controls.Add($domainLabel)
    $field = New-Object Windows.Forms.TextBox
    $field.SetBounds(20,157,530,30)
    if (-not $managed) { $field.Text = $script:playerDomain }
    $dlg.Controls.Add($field)
    $help = New-Object Windows.Forms.Button
    $help.Text = 'Setup guide'
    $help.SetBounds(20,228,150,44)
    $help.Add_Click({ Start-Process -FilePath (Join-Path $script:root 'PWA-SETUP.txt') })
    $dlg.Controls.Add($help)
    $ok = New-Object Windows.Forms.Button
    $ok.Text = 'Apply'
    $ok.SetBounds(275,228,130,44)
    $ok.DialogResult = 'OK'
    $dlg.Controls.Add($ok)
    $cancel = New-Object Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.SetBounds(420,228,130,44)
    $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($cancel)
    $dlg.CancelButton = $cancel
    try {
        if ($dlg.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK) {
            $nameValue = $field.Text.Trim().ToLowerInvariant()
            Confirm-PlayerDomain $nameValue
            Save-TextAtomic $script:domainFile $nameValue
            $script:managed = $false
            $script:needsDomainSetup = $false
            $script:playerDomain = $nameValue
            SetLink
            Say 'Listening address updated. Regenerate any printed QR codes if the URL changed.'
        }
    } finally { $dlg.Dispose() }
}
function SaveSettings {
    $testInput = Test-ComputerInput
    if ($testInput) { $auto.Checked = Test-Path -LiteralPath $shortcut }
    if (-not $auto.Checked -and (Test-Path -LiteralPath $shortcut)) {
        Remove-Item -LiteralPath $shortcut
        Say 'Automatic startup disabled.'
    }
    if ($audio.SelectedIndex -lt 0 -or $network.SelectedIndex -lt 0) { throw 'Select both an audio input and a network address before saving.' }
    $d = if ($testInput) {
        [pscustomobject]@{Id=[string]$saved.AudioId;Name=[string]$saved.AudioName}
    } else { $devices[$audio.SelectedIndex] }
    $n = $networks[$network.SelectedIndex]
    $script:saved = [pscustomobject]@{ AudioId=$d.Id; AudioName=$d.Name; Adapter=$n.Name; IP=$n.IP; ZoomVolume=$gain.Value; FastCapture=$fastCapture.Checked }
    $saved | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding UTF8
    if ($testInput) { Say 'Settings saved. Computer sound is temporary. The saved mixer input is unchanged.'; return }
    if ($auto.Checked) {
        $shell = New-Object -ComObject WScript.Shell
        $link = $shell.CreateShortcut($shortcut)
        $link.TargetPath = Join-Path $root 'MeetingAudio.exe'
        $link.Arguments = '-AutoStart'
        $link.IconLocation = (Join-Path $root 'MeetingAudio.ico')+',0'
        $link.WorkingDirectory = $root
        $link.Description = 'Start Meeting Audio when this Windows account signs in'
        $link.Save()
        Say 'Automatic startup enabled for this Windows account.'
    } elseif (Test-Path -LiteralPath $shortcut) {
        Remove-Item -LiteralPath $shortcut
        Say 'Automatic startup disabled.'
    }
    Say 'Input and network settings saved.'
}
function Install-ToolFiles {
    param($report,$tools,$mtx,$baseConfig,$ffmpeg,$nodeExe)
    $ErrorActionPreference='Stop'
    $ProgressPreference='SilentlyContinue'
    function Start-Tool([int]$index) {
        $report.Action='Checking the available download'
        $report.Bytes=0L
        $report.Total=0L
        $report.Index=$index
        $report['Status'+$index]='In progress'
    }
    function DownloadZip([string]$uri,[string]$dir,[string]$exeName,[string]$hash) {
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('MeetingAudio-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        try {
            $file = Join-Path $temp 'download.zip'
            $report.Action='Connecting to the download server'
            $request=[Net.HttpWebRequest]::Create($uri)
            $request.UserAgent='MeetingAudioControl/1.0'
            $request.Timeout=60000
            $request.ReadWriteTimeout=60000
            $response=$request.GetResponse()
            try {
                if ($response.ResponseUri.Scheme -ne 'https') { throw 'The download requires HTTPS.' }
                $report.Total=[long]$response.ContentLength
                $report.Action='Downloading'
                $stream=$response.GetResponseStream()
                $output=[IO.File]::Create($file)
                try {
                    $chunk=New-Object byte[] 131072
                    $received=0L
                    $watch=[Diagnostics.Stopwatch]::StartNew()
                    while (($length=$stream.Read($chunk,0,$chunk.Length)) -gt 0) {
                        if ($watch.Elapsed.TotalSeconds -gt 900) { throw 'Download timed out. Please try again.' }
                        $output.Write($chunk,0,$length)
                        $received+=$length
                        $report.Bytes=$received
                    }
                    if ($received -eq 0 -or ($report.Total -gt 0 -and $received -ne $report.Total)) { throw 'Incomplete download. Check the network and retry.' }
                } finally { $output.Dispose(); $stream.Dispose() }
            } finally { $response.Close() }
            $report.Action='Checking the downloaded file'
            if ($hash -and ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $hash)) { throw 'Downloaded ZIP failed its SHA-256 checksum. No tools were installed.' }
            $report.Action='Extracting the files'
            $unpack = Join-Path $temp 'unpacked'
            Expand-Archive -LiteralPath $file -DestinationPath $unpack
            $exe = Get-ChildItem -LiteralPath $unpack -Recurse -File -Filter $exeName | Select-Object -First 1
            if (-not $exe) { throw "ZIP did not contain $exeName." }
            $report.Action='Installing the tool'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Copy-Item -LiteralPath $exe.FullName -Destination (Join-Path $dir $exeName) -Force
            if ($exeName -eq 'mediamtx.exe') {
                $cfg = Get-ChildItem -LiteralPath $unpack -Recurse -File -Filter 'mediamtx.yml' | Select-Object -First 1
                if (-not $cfg) { throw 'MediaMTX ZIP did not contain its configuration template.' }
                Copy-Item -LiteralPath $cfg.FullName -Destination (Join-Path $dir 'mediamtx.yml') -Force
            }
        } finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not ((Test-Path $mtx) -and (Test-Path $baseConfig))) {
            Start-Tool 0
            $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/bluenviron/mediamtx/releases/tags/v1.22.1' -UserAgent 'MeetingAudioControl/1.0' -TimeoutSec 60
            $asset = $release.assets | Where-Object name -eq 'mediamtx_v1.22.1_windows_amd64.zip' | Select-Object -First 1
            if (-not $asset) { throw 'The official MediaMTX Windows x64 asset was not found.' }
            $hash = if ($asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $Matches[1] } else { '' }
            if (-not $hash) { $report.Warning='No MediaMTX checksum supplied by GitHub. Used the official HTTPS URL.' }
            DownloadZip $asset.browser_download_url (Join-Path $tools 'mediamtx') 'mediamtx.exe' $hash
            $report.Status0='Installed'
        }
        if (-not (Test-Path $ffmpeg)) {
            Start-Tool 1
            $uri = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
            $checksum = (Invoke-WebRequest -UseBasicParsing -Uri ($uri + '.sha256') -TimeoutSec 60).Content
            if ($checksum -is [byte[]]) { $checksum = [Text.Encoding]::ASCII.GetString($checksum) }
            if ($checksum -notmatch '[0-9a-fA-F]{64}') { throw 'FFmpeg checksum was not available.' }
            $hash = $Matches[0]
            DownloadZip $uri (Join-Path $tools 'ffmpeg') 'ffmpeg.exe' $hash
            $report.Status1='Installed'
        }
        if (-not (Test-Path $nodeExe)) {
            Start-Tool 2
            $nodeBase = 'https://nodejs.org/dist/latest-v24.x/'
            $manifest = (Invoke-WebRequest -UseBasicParsing -Uri ($nodeBase + 'SHASUMS256.txt') -TimeoutSec 60).Content
            if ($manifest -is [byte[]]) { $manifest = [Text.Encoding]::ASCII.GetString($manifest) }
            if ($manifest -notmatch '(?m)^([a-fA-F0-9]{64})\s+\*?(node-(v24\.\d+\.\d+)-win-x64\.zip)\s*$') { throw 'Could not verify the Windows Node.js download.' }
            $nodeHash = $Matches[1]
            $nodeUri = 'https://nodejs.org/dist/' + $Matches[3] + '/' + $Matches[2]
            DownloadZip $nodeUri (Join-Path $tools 'node') 'node.exe' $nodeHash
            $report.Status2='Installed'
        }
        $report.Action='Complete'
    } catch { $report.Failure=$_.Exception.Message }
}
function InstallTools {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Meeting Audio requires 64-bit Windows.' }
    $script:busy=$true
    UpdateUI
    $worker=[System.Management.Automation.PowerShell]::Create()
    $dialog=New-Object Windows.Forms.Form
    $dialog.Icon = $form.Icon
    $surface=$dialog
    $report=[hashtable]::Synchronized(@{Index=-1;Bytes=0L;Total=0L;Action='Preparing downloads';Failure='';Warning=''})
    $names=@('MediaMTX','FFmpeg','Node.js')
    $roles=@('Streams live audio','Captures and encodes sound','Runs the phone listening page')
    $present=@(((Test-Path $mtx) -and (Test-Path $baseConfig)),(Test-Path $ffmpeg),(Test-Path $nodeExe))
    $states=@()
    $wasMonitoring=$monitor.Enabled
    $monitor.Stop()
    try {
        $dialog.Text='Meeting Audio | Required tools'
        $dialog.StartPosition='CenterParent'
        $dialog.Font=$form.Font
        $dialog.BackColor=[Drawing.Color]::White
        $dialog.FormBorderStyle='FixedDialog'
        $dialog.ControlBox=$false
        $dialog.ClientSize=New-Object Drawing.Size(624,383)
        $headingLabel=Label 'Installing audio tools' 24 19 575 40
        $headingLabel.Font=New-Object Drawing.Font('Segoe UI Semibold',16)
        for ($i=0;$i -lt 3;$i++) {
            $y=76+($i*43)
            $null=Label $names[$i] 24 $y 116 32
            $null=Label $roles[$i] 146 $y 298 32
            $report['Status'+$i]=if ($present[$i]) { 'Already installed' } else { 'Waiting' }
            $states += (Label ($report['Status'+$i]) 445 $y 165 32)
        }
        $activity=Label 'Preparing downloads' 24 216 575 30
        $progress=New-Object Windows.Forms.ProgressBar
        $progress.SetBounds(24,254,574,18)
        $dialog.Controls.Add($progress)
        $detail=Label 'Keep this window open while the tools are installed.' 24 291 575 68
        $dialog.Add_FormClosing({param($sender,$eventArgs) if ($sender.Tag -eq 'working') { $eventArgs.Cancel=$true }})
        $dialog.Tag='working'
        $form.Enabled=$false
        $dialog.Show($form)
        $dialog.Refresh()
        [void]$worker.AddScript(${function:Install-ToolFiles}.ToString()).AddArgument($report).AddArgument($tools).AddArgument($mtx).AddArgument($baseConfig).AddArgument($ffmpeg).AddArgument($nodeExe)
        $handle=$worker.BeginInvoke()
        $previous=''
        do {
            for ($i=0;$i -lt 3;$i++) { $states[$i].Text=$report['Status'+$i] }
            $idx=$report.Index
            $step=$report.Action
            $activity.Text=if ($idx -lt 0) { $step } else { $names[$idx]+'  -  '+$step }
            if ($previous -ne $activity.Text) { $previous=$activity.Text; Say $previous }
            $total=[long]$report.Total
            $bytes=[long]$report.Bytes
            if ($step -eq 'Downloading' -and $total -gt 0) {
                $pct=[int][Math]::Floor([Math]::Min(100.0,100.0*$bytes/$total))
                $progress.Style='Continuous'
                $progress.Value=$pct
                $detail.Text=('{0}%    {1:N1} of {2:N1} MB downloaded' -f $pct,($bytes/1MB),($total/1MB))
            } else {
                $progress.Style='Marquee'
                $detail.Text=if ($step -eq 'Downloading') { '{0:N1} MB downloaded. Total size unavailable.' -f ($bytes/1MB) } else { 'Keep this window open. Installed tools are reused.' }
            }
            [Windows.Forms.Application]::DoEvents()
        } while (-not $handle.AsyncWaitHandle.WaitOne(100))
        [void]$worker.EndInvoke($handle)
        if ($report.Warning) { Say $report.Warning }
        if ($report.Failure) { throw ($names[$report.Index]+' - '+$report.Action+' - '+$report.Failure) }
        if ($worker.HadErrors) { throw $worker.Streams.Error[0].Exception.Message }
        if (!(Test-Path $mtx) -or !(Test-Path $baseConfig) -or !(Test-Path $ffmpeg) -or !(Test-Path $nodeExe)) { throw 'Installation incomplete. Retry Install missing tools.' }
        for ($i=0;$i -lt 3;$i++) { $states[$i].Text=$report['Status'+$i] }
        $progress.Style='Continuous'
        $progress.Value=100
        $headingLabel.Text='Audio tools ready'
        $activity.Text='Checking available audio inputs...'
        $detail.Text='Windows and Zoom audio settings are unchanged.'
        $dialog.Refresh()
        Say 'Tools installed. No Windows audio or Zoom settings were changed.'
        RefreshInputs
    } finally {
        $dialog.Tag=$null
        $form.Enabled=$true
        $dialog.Dispose()
        $worker.Dispose()
        $script:busy=$false
        $status.Text='Stopped'
        if ($wasMonitoring) { $monitor.Start() }
        UpdateUI
    }
}
function WriteConfig([string]$ip) {
    # Bind listener ports only to the selected LAN interface, publishing only to loopback.
    # Disable other servers supported by this version.
    $base = Get-Content -LiteralPath $baseConfig -Raw
    $yaml = @"
logLevel: info
rtsp: true
rtspAddress: 127.0.0.1:8554
rtspTransports: [tcp]
rtmp: false
hls: false
srt: false
webrtc: true
webrtcAddress: "127.0.0.1:8891"
webrtcLocalUDPAddress: "${ip}:8189"
webrtcLocalTCPAddress: "${ip}:8189"
webrtcIPsFromInterfaces: false
webrtcAdditionalHosts: ["$ip"]
authMethod: internal
authInternalUsers:
  - user: any
    ips: ["127.0.0.1/32"]
    permissions:
      - action: publish
        path: congregation
  - user: any
    ips: ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "127.0.0.1/32"]
    permissions:
      - action: read
        path: congregation
paths:
  congregation:
    source: publisher
    record: false
"@
    foreach ($option in @('api','metrics','pprof','playback','moq')) {
        if ($base -match "(?m)^${option}:") { $yaml += "`n${option}: false" }
    }
    [IO.File]::WriteAllText($config,$yaml,(New-Object Text.UTF8Encoding($false)))
}
function Close-ListenerPage {
    if ($script:playerProcess) {
        $page = $script:playerProcess
        try {
            if (-not $page.HasExited) { $page.Kill(); [void]$page.WaitForExit(3000) }
        } catch { Say 'Could not close the listening page. Check the player process.' }
        $page.Dispose()
        $script:playerProcess = $null
    }
    $script:playerKey = ''
    $script:retryPage = [DateTime]::MinValue
}
function Ensure-ListenerPage {
    if ($script:editingPage -or $script:needsDomainSetup -or $network.SelectedIndex -lt 0 -or -not (Test-Path -LiteralPath $nodeExe)) {
        Close-ListenerPage
        return
    }
    $ip = $networks[$network.SelectedIndex].IP
    $key = $ip + '|' + $script:playerDomain + '|' + $script:managed
    if ($script:playerProcess -and $script:playerKey -eq $key -and -not $script:playerProcess.HasExited) { return }
    Close-ListenerPage
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    if (Test-Path -LiteralPath $script:airFile) { Remove-Item -LiteralPath $script:airFile -Force }
    $pageArgs = @($script:playerScript,$ip)
    if ($script:playerDomain) { $pageArgs += $script:playerDomain }
    if ($managed) { $pageArgs += '--managed' }
    $pageArgs += ('--panel='+$PID)
    $script:playerProcess = Launch $nodeExe $pageArgs 'player'
    $script:playerKey = $key
    if ($script:playerProcess.WaitForExit(800)) {
        $why = TailLog 'player.err.log'
        Close-ListenerPage
        throw ('Listening page unavailable. '+$why)
    }
    Say ('Listening page open at '+$url.Text)
    UpdateUI
}
function StopBroadcast {
    Remove-Item -LiteralPath $script:airFile -Force -ErrorAction SilentlyContinue
    if ($script:zoomFeed) {
        try { $script:zoomFeed.End() } catch { Say $_.Exception.Message }
        $script:zoomFeed = $null
        $zoom.Checked = $false
    }
    if ($script:computerFeed) {
        try { $script:computerFeed.End() } catch { Say $_.Exception.Message }
        $script:computerFeed = $null
    }
    foreach ($p in @($script:encoder,$script:server)) {
        if ($p) {
            try { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(3000) } } catch { Say "Could not stop PID $($p.Id): $_" }
            $p.Dispose()
        }
    }
    $script:encoder=$null; $script:server=$null; $script:mode=''
    $status.Text='Stopped'; $status.ForeColor=[Drawing.Color]::Black
    UpdateUI
}
function TailLog([string]$name) {
    $path = Join-Path $logs $name
    if (Test-Path $path) { return (Get-Content -LiteralPath $path -Tail 6 -ErrorAction SilentlyContinue) -join "`r`n" }
    return ''
}
function FindZoom {
    $build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber
    if ($build -lt 20348) { throw 'Zoom-only capture requires Windows build 20348 or later. Turn off Include Zoom audio in Settings to use the mixer alone.' }
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $apps = @(Get-CimInstance Win32_Process -Filter "Name='Zoom.exe' AND SessionId=$session")
    $ids = @($apps | ForEach-Object { $_.ProcessId })
    $roots = @($apps | Where-Object { $_.ParentProcessId -notin $ids })
    if ($roots.Count -ne 1) { throw 'Open one Zoom desktop app and join the meeting first, or clear Include Zoom audio in Settings. Browser meetings are unsupported.' }
    return [int]$roots[0].ProcessId
}
function StartBroadcast([ValidateSet('Live','Tone','File','PC')][string]$SourceKind='Live',[string]$MediaFile='') {
    if ($script:server) { return }
    StopLevel
    $tabs.SelectedTab = $homeTab
    if ($script:needsDomainSetup) { throw 'Open Settings > PWA / HTTPS to configure your domain or choose Manual setup first.' }
    if ($network.SelectedIndex -lt 0) { throw 'Select the network interface connected to the Kingdom Hall Wi-Fi.' }
    if ($SourceKind -eq 'Live' -and ($audio.SelectedIndex -lt 0 -or (Test-ComputerInput))) { throw 'Choose the mixer microphone / line-in input.' }
    if (-not (Test-Path $ffmpeg) -or -not (Test-Path $mtx) -or -not (Test-Path $nodeExe)) { throw 'Install the tools first.' }
    $useZoom = ($SourceKind -eq 'Live' -and $zoom.Checked)
    if ($useZoom) {
        $zoomId = FindZoom
        if (-not ('MeetingAudio.ZoomFeed' -as [type])) { Add-Type -Path (Join-Path $root 'ComputerSound.cs') }
    }
    $n = $networks[$network.SelectedIndex]
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $script:busy = $true; UpdateUI
    try {
        if ($managed) {
            $info = Read-ManagedState
            if (-not $info) { throw 'Run PWA / HTTPS setup to install the certificate on this PC.' }
            if ($info.IP -ne $n.IP) { Say ('Selected IP differs from the setup address '+$info.IP+'. Run PWA / HTTPS setup after stopping to update DNS.') }
        } else { Confirm-PlayerDomain $script:playerDomain }
        Ensure-ListenerPage
        WriteConfig $n.IP
        $status.Text = 'Starting server...'; $form.Refresh()
        $script:server = Launch $mtx @($config) 'mediamtx'
        Start-Sleep -Milliseconds 1200
        if ($server.HasExited) { throw ("MediaMTX exited. " + (TailLog 'mediamtx.err.log') + (TailLog 'mediamtx.out.log')) }
        $fastMode = [bool]$fastCapture.Checked
        if ($fastMode) {
            $bufferMs = '10'
            $frameMs = '10'
            $opusMode = 'lowdelay'
            Say 'Fast capture enabled. If audio skips or capture fails, stop and clear Fast capture.'
        } else {
            $bufferMs = '40'
            $frameMs = '20'
            $opusMode = 'audio'
            Say 'Standard capture enabled.'
        }
        $a = @('-hide_banner','-nostdin','-loglevel','info')
        if ($SourceKind -eq 'PC') {
            if (-not ('MeetingAudio.ComputerSound' -as [type])) {
                Add-Type -Path (Join-Path $root 'ComputerSound.cs')
            }
            $script:computerFeed = [MeetingAudio.ComputerSound]::Begin($ffmpeg,(Join-Path $logs 'ffmpeg.err.log'),$fastMode)
            $script:encoder = $script:computerFeed.Encoder
            $script:mode = 'Sharing PC sound'
        } elseif ($SourceKind -eq 'File') {
            if (-not (Test-Path -LiteralPath $MediaFile -PathType Leaf)) { throw 'Choose a local audio file.' }
            $a += @('-re','-stream_loop','-1','-protocol_whitelist','file','-i',$MediaFile,'-map','0:a:0')
            $script:mode = 'Audio file on repeat'
        } elseif ($SourceKind -eq 'Tone') {
            $a += @('-re','-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-af','volume=0.25')
            $script:mode = 'Test tone'
        } else {
            $d = $devices[$audio.SelectedIndex]
            $a += @('-f','dshow','-audio_buffer_size',$bufferMs,'-i',('audio=' + $d.Id))
            $script:mode = 'Live audio'
            if ($useZoom) {
                $a += @('-f','s16le','-ar','48000','-ac','1','-probesize','32','-analyzeduration','1','-blocksize','960','-i','pipe:0',
                    '-filter_complex','[0:a]aresample=48000,aformat=channel_layouts=mono,asetpts=N/SR/TB[m];[m][1:a]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.95:attack=3:release=60:level=0[out]','-map','[out]')
                $script:mode = 'Live audio with Zoom'
            }
        }
        $a += @('-vn','-ac','1','-ar','48000','-c:a','libopus','-b:a','64k','-application',$opusMode,'-frame_duration',$frameMs)
        if ($fastMode) { $a += @('-flush_packets','1','-muxdelay','0') }
        $a += @('-f','rtsp','-rtsp_transport','tcp','rtsp://127.0.0.1:8554/congregation')
        if ($useZoom) {
            $argLine = ($a | ForEach-Object { QuoteArg $_ }) -join ' '
            $script:zoomFeed = [MeetingAudio.ZoomFeed]::Begin($zoomId,$gain.Value,$ffmpeg,$argLine,(Join-Path $logs 'ffmpeg.err.log'))
            $script:encoder = $script:zoomFeed.Encoder
            Say 'Zoom capture enabled. Confirm comments on a phone. Adjust Zoom volume in Settings.'
        } elseif ($SourceKind -ne 'PC') { $script:encoder = Launch $ffmpeg $a 'ffmpeg' }
        Start-Sleep -Milliseconds 1800
        if ($encoder.HasExited) { throw ("FFmpeg exited. " + (TailLog 'ffmpeg.err.log')) }
        if (-not $script:playerProcess -or $script:playerProcess.HasExited) { throw 'Listening page unavailable.' }
        $profileText = if ($fastMode) { 'fast' } else { 'standard' }
        Save-TextAtomic $script:airFile $profileText
        $status.Text = "$mode running - verify playback"
        $status.ForeColor = [Drawing.Color]::FromArgb(25,116,67)
        Say "$mode started. Open the listening link on a phone using the same network."
        if ($SourceKind -eq 'Live' -and -not $AutoStart) { SaveSettings }
        if ($SourceKind -eq 'PC') {
            $status.ForeColor = [Drawing.Color]::DarkRed
            $status.Text = 'Sharing all PC sound - click Stop to end'
            Say 'System audio is live. Test on a separate phone to avoid audio feedback.'
        }
    } catch {
        $message = $_.Exception.Message
        StopBroadcast
        throw $message
    } finally { $script:busy = $false; UpdateUI }
}
function Safe([scriptblock]$task) {
    try { & $task } catch {
        Say $_.Exception.Message
        [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Meeting Audio', 'OK', 'Warning') | Out-Null
    }
}

$script:probe = $null
$levelTimer = New-Object Windows.Forms.Timer
$levelTimer.Interval = 80
function StopLevel {
    $levelTimer.Stop()
    if ($script:probe) {
        try { if (-not $probe.HasExited) { $probe.Kill(); [void]$probe.WaitForExit(1500) } }
        catch { Say 'Input check ended.' }
        $probe.Dispose()
        $script:probe = $null
    }
    $script:readLevel = $null
    $checkLevel.Text = 'Check level'
    $meter.Value = 0
    $levelText.Text = 'Check the input before going live.'
}
function StartLevel {
    if (Test-ComputerInput) { return }
    if ($server -or $busy -or $audio.SelectedIndex -lt 0) { return }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $ffmpeg
    $source = QuoteArg ('audio=' + $devices[$audio.SelectedIndex].Id)
    $info.Arguments = '-hide_banner -nostdin -nostats -loglevel info -f dshow -audio_buffer_size 50 -i ' + $source + ' -vn -af asetnsamples=n=4096:p=0,astats=metadata=1:reset=1,ametadata=mode=print:key=lavfi.astats.Overall.Peak_level -f null -'
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardError = $true
    $script:probe = [Diagnostics.Process]::Start($info)
    $script:lastPeak = [datetime]::UtcNow
    $script:readLevel = $probe.StandardError.ReadLineAsync()
    $checkLevel.Text = 'End check'
    $levelText.Text = 'Opening input...'
    $levelTimer.Start()
}
$levelTimer.Add_Tick({
    if (-not $script:probe) { return }
    try {
        if ($probe.HasExited) { throw 'Input unavailable. Check device access or choose another input.' }
        for ($j=0; $j -lt 50 -and $readLevel.IsCompleted; $j++) {
            $line = $readLevel.Result
            if ($null -eq $line) { throw 'Input closed. Try a different input.' }
            $script:readLevel = $probe.StandardError.ReadLineAsync()
            if ($line -match 'Overall[.]Peak_level=(-inf|-?[0-9.]+)') {
                $script:lastPeak = [datetime]::UtcNow
                $db = if ($Matches[1] -eq '-inf') { -100 } else { [int][math]::Round([double]$Matches[1]) }
                $meter.Value = [math]::Max(0,[math]::Min(60,60+$db))
                $levelText.Text = if ($db -le -60) { 'Very quiet or silent' } elseif ($db -ge -2) { "$db dBFS   High level - check mixer gain" } else { "$db dBFS   Local input only" }
            }
        }
        if (([datetime]::UtcNow - $lastPeak).TotalSeconds -gt 4) { throw 'No level data. Check the input and try again.' }
    } catch {
        $reason = $_.Exception.Message
        StopLevel
        $levelText.Text = $reason
        Say $reason
    }
})
$checkLevel.Add_Click({ Safe { if ($script:probe) { StopLevel } else { StartLevel } } })
$tabs.Add_SelectedIndexChanged({ if ($script:probe) { StopLevel } })
$zoom.Add_CheckedChanged({ UpdateUI })
$gain.Add_ValueChanged({
    $zoomValue.Text = 'Zoom '+$gain.Value+'%'
    if ($script:zoomFeed) { $script:zoomFeed.Volume = $gain.Value }
})
function Show-MaFirewall([bool]$automatic) {
    if ($network.SelectedIndex -lt 0) { throw 'Select a network first.' }
    $selectedIP=$networks[$network.SelectedIndex].IP
    $port=if ($script:managed) { 443 } else { 8889 }
    $oldText=$firewallButton.Text
    $firewallButton.Text='Checking...'
    $form.UseWaitCursor=$true
    $form.Refresh()
    try {
        $canRepair=$false
        try {
            $result=Get-MaFirewall $selectedIP $port
            if ($result.Restricted) { $summary='A custom or managed firewall block needs administrator review. No rules changed.' }
            elseif ($result.Issues.Count) {
                $summary=($result.Issues -join '. ')+'.'
                $canRepair=$true
            } else { $summary='Matching Private firewall rules found. Test the link from a phone on the same network.' }
        } catch {
            $summary=$_.Exception.Message
            if ($_.Exception -is [UnauthorizedAccessException] -or $summary -match 'denied|administrator privileges|elevation') {
                $summary='Administrator access is needed to check these rules. Repair checks them again before making changes.'
                $canRepair=$true
            }
        }
    } finally { $form.UseWaitCursor=$false; $firewallButton.Text=$oldText }
    Say ('Firewall: '+$summary)
    if ($script:stepNumber -eq 5) { $stepNote.Text='Firewall: '+$summary }
    if (!$canRepair) {
        if (!$automatic) { [void][Windows.Forms.MessageBox]::Show($form,$summary,'Meeting Audio | Firewall','OK','Information') }
        return
    }
    $question=$summary+"`r`n`r`nRepair Windows Firewall for Meeting Audio at "+$selectedIP+"?`r`n`r`nAllow local subnet connections on Private networks for the listening page (TCP "+$port+") and low-delay audio (TCP and UDP 8189). Matching app blocks on Private and Public will be narrowed to Public only.`r`n`r`nWindows will request administrator approval. Choose No to leave the firewall unchanged."
    if ([Windows.Forms.MessageBox]::Show($form,$question,'Meeting Audio | Repair firewall?','YesNo','Question','Button2') -ne 'Yes') { return }
    $form.Enabled=$false
    $firewallButton.Text='Repairing...'
    $form.Refresh()
    try {
        [IO.File]::WriteAllText((Join-Path $root 'firewall.pending'),'Check app rules at uninstall')
        $done=Invoke-MaFirewallAdmin Repair $selectedIP $port
    } catch { $done=$false; Say $_.Exception.Message }
    finally { $form.Enabled=$true; $firewallButton.Text=$oldText; $form.Activate() }
    if (!$done) { $summary='Firewall repair did not finish. Check the rules again in Settings.' }
    else { $summary='Firewall rules verified. Open the listening link on a phone connected to the same local network.' }
    Say $summary
    if ($script:stepNumber -eq 5) { $stepNote.Text=$summary }
    [void][Windows.Forms.MessageBox]::Show($form,$summary,'Meeting Audio | Firewall','OK','Information')
}
$firewallButton.Add_Click({ Safe { Show-MaFirewall $false } })
$install.Add_Click({ Safe { InstallTools } })
$refresh.Add_Click({ Safe { RefreshInputs } })
$netRefresh.Add_Click({ Safe { RefreshNetwork } })
$audio.Add_SelectedIndexChanged({
    StopLevel
    if (Test-ComputerInput) { $auto.Checked = Test-Path -LiteralPath $shortcut }
    UpdateUI
})
$network.Add_SelectedIndexChanged({
    if (-not $script:server) { Close-ListenerPage }
    SetLink
})
$save.Add_Click({ Safe { SaveSettings } })
$start.Add_Click({ Safe { if (Test-ComputerInput) { Confirm-ComputerTest } else { StartBroadcast } } })
$testMenu = New-Object Windows.Forms.ContextMenuStrip
$fileChoice = $testMenu.Items.Add('Play an audio file on repeat...')
$pcChoice = $testMenu.Items.Add('Share this computer''s sound...')
$toneChoice = $testMenu.Items.Add('Play a quiet test tone')
$fileChoice.Add_Click({
    Safe {
        $filePicker = New-Object Windows.Forms.OpenFileDialog
        $filePicker.Title = 'Select a local test recording to broadcast until stopped'
        $filePicker.Filter = 'Audio files (*.mp3, *.wav, *.m4a, *.flac, *.ogg, *.aac)|*.mp3;*.wav;*.m4a;*.flac;*.ogg;*.aac'
        $filePicker.Multiselect = $false
        try {
            if ($filePicker.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK) {
                StartBroadcast -SourceKind File -MediaFile $filePicker.FileName
            }
        } finally { $filePicker.Dispose() }
    }
})
function Confirm-ComputerTest {
        $warning = 'Everyone with access to the listening link can hear the default Windows audio output, including Zoom, notifications and other apps. Close private audio and play the listening link only on a separate phone to avoid feedback. Share PC sound until you click Stop?'
        if ([Windows.Forms.MessageBox]::Show($form,$warning,'Share computer sound','YesNo','Warning','Button2') -eq [Windows.Forms.DialogResult]::Yes) {
            StartBroadcast -SourceKind PC
        }
}
$pcChoice.Add_Click({ Safe { Confirm-ComputerTest } })
$toneChoice.Add_Click({ Safe { StartBroadcast -SourceKind Tone } })
$tone.Add_Click({ $testMenu.Show($tone,0,$tone.Height) })
$stop.Add_Click({ StopBroadcast; Say 'Broadcast stopped.' })
$copy.Add_Click({ if ($url.Text) { [Windows.Forms.Clipboard]::SetText($url.Text); Say 'Listening link copied.' } })
$open.Add_Click({ if ($url.Text) { Start-Process $url.Text } })
$qr.Add_Click({ Safe { ShowListeningQr } })
$httpsSetup.Add_Click({
    $script:editingPage = $true
    try { Close-ListenerPage; UpdateUI; Safe { Show-PlayerSettings } }
    finally { $script:editingPage = $false; UpdateUI; Sync-LinkChoice }
})
# Use the same controls in the wizard and on the Meeting and Settings tabs.
$wizardFlag = Join-Path $root 'first-run.pending'
$wizard = New-Object Windows.Forms.Panel
$wizard.SetBounds(16,70,738,564)
$wizard.Visible = $false
$form.Controls.Add($wizard)
$surface = $wizard
$stepLabel = Label '' 24 25 680 30
$stepLabel.ForeColor = [Drawing.Color]::FromArgb(18,101,93)
$stepHeading = Label '' 24 63 680 50
$stepHeading.Font = New-Object Drawing.Font('Segoe UI Semibold',18)
$stepHelp = Label '' 24 125 680 104
$stepHelp.Font = New-Object Drawing.Font('Segoe UI',11)
$stepNote = Label '' 24 365 680 95
$ccSetup=New-Object Windows.Forms.CheckBox
$ccSetup.Text='Download closed captions (CC) during setup'
$ccSetup.SetBounds(24,264,675,34)
$ccSetup.TabIndex=2
$ccSetup.Checked=$false
$wizard.Controls.Add($ccSetup)
$ccSetupInfo=Label 'Optional. Choose models before downloading. Small English is 486 MB plus supporting software. Translation and GPU support need more space.' 47 301 653 62
$stepExit = Button 'Set up later' 24 478 166 45
$stepBack = Button 'Back' 355 478 140 45
$stepNext = Button 'Next' 508 478 196 45
$stepNext.BackColor = [Drawing.Color]::FromArgb(192,235,218)
$basicLink = New-Object Windows.Forms.RadioButton
$advancedLink = New-Object Windows.Forms.RadioButton
$basicLink.Text = 'Basic setup (Free)'
$advancedLink.Text = 'Advanced setup (HTTPS)'
$basicLink.SetBounds(24,163,680,30)
$advancedLink.SetBounds(24,234,680,30)
foreach ($choiceControl in @($basicLink,$advancedLink)) {
    $choiceControl.Font = New-Object Drawing.Font('Segoe UI Semibold',11)
    $wizard.Controls.Add($choiceControl)
}
$basicInfo = Label 'Uses the local IP address. No domain or Cloudflare account needed.' 48 196 650 35
$advancedInfo = Label 'Use your own domain for a secure listening page and an installable phone app.' 48 268 650 47
$tokenHelpButton = Button 'How to create a Cloudflare API token' 260 316 370 40
$tokenHelpButton.Add_Click({ Safe { Show-TokenGuide $form } })
$linkControls = @($basicLink,$advancedLink,$basicInfo,$advancedInfo,$tokenHelpButton)
$basicLink.TabIndex = 1
$advancedLink.TabIndex = 2
$tokenHelpButton.TabIndex = 6
function Sync-LinkChoice {
    if ($script:stepNumber -ne 4) { return }
    $secure = [bool]$script:playerDomain -or $script:needsDomainSetup
    $basicLink.Enabled = -not $secure
    if ($secure) { $advancedLink.Checked = $true }
    $httpsSetup.Visible = $advancedLink.Checked
    $tokenHelpButton.Visible = $advancedLink.Checked
    $stepNext.Enabled = $true
    if ($basicLink.Checked) {
        $stepNote.Text = 'HTTP is unencrypted. Use a trusted local network. You can add HTTPS later in Settings.'
    } elseif ($secure -and $url.Text) {
        $stepNote.Text = 'Your HTTPS link is saved. Choose Next to keep it. To switch to HTTP, use Manual setup in PWA / HTTPS and clear the hostname.'
    } else {
        $stepNote.Text = 'Select PWA / HTTPS to configure your link. For Cloudflare, the token guide walks you through the permissions.'
        $stepNext.Enabled = $false
    }
    $url.Visible = [bool]($basicLink.Checked -or $secure)
}
$advancedLink.Add_CheckedChanged({ Sync-LinkChoice })
$basicLink.Add_CheckedChanged({ if ($basicLink.Checked) { Sync-LinkChoice } })
$surface = $form
$script:borrowed = @()
function Move-ToStep($widget,$x,$y) {
    $script:borrowed += [pscustomobject]@{Control=$widget;Parent=$widget.Parent;Bounds=$widget.Bounds;Order=$widget.TabIndex}
    $widget.Parent = $wizard
    $widget.Location = New-Object Drawing.Point($x,$y)
    $widget.TabIndex = 3 + $script:borrowed.Count
}
function Restore-Step {
    $script:stepNumber = 0
    $ccSetup.Visible=$false
    $ccSetupInfo.Visible=$false
    $stepNext.Enabled = $true
    $stepHelp.Height = 104
    $stepNote.Height = 95
    foreach ($part in $linkControls) { $part.Visible = $false }
    $httpsSetup.Visible = $true
    $url.Visible = $true
    if ($script:probe) { StopLevel }
    foreach ($item in $script:borrowed) {
        $item.Control.Parent = $item.Parent
        $item.Control.Bounds = $item.Bounds
        $item.Control.TabIndex = $item.Order
    }
    $script:borrowed = @()
}
function Show-Step([int]$number) {
    Restore-Step
    $script:stepNumber = $number
    $wizard.Visible = $true
    $wizard.BringToFront()
    $tabs.Visible = $false
    $stepBack.Enabled = $number -gt 1
    $stepLabel.Text = "MEETING AUDIO     /     SETUP     $number OF 5"
    $stepNext.Text = 'Next'
    $stepExit.Text = 'Exit setup'
    $stepNote.Text = ''
    UpdateUI
    switch ($number) {
        1 {
            $stepHeading.Text = 'Welcome to Meeting Audio'
            $stepHelp.Text = 'This guide connects your mixer, chooses the network and creates a link for the congregation. Nothing goes live during setup.'
            Move-ToStep $toolsLabel 24 230
            $toolsLabel.Height=31
            $ccSetup.Visible=$true
            $ccSetupInfo.Visible=$true
            if ($install.Enabled) {
                $stepNext.Text = 'Install and continue'
                $stepNote.Text = 'MediaMTX streams audio, FFmpeg captures sound and Node.js serves the listening page. Downloads require internet and can take several minutes.'
            } else { $stepNote.Text = 'Your tools are already installed. Continue to check the audio input.' }
        }
        2 {
            $stepHeading.Text = 'Choose the audio input'
            $stepHelp.Text = 'Select the input connected to your mixer. Click Check level and ask someone to speak. The green line should move with their voice.'
            Move-ToStep $audio 24 238
            Move-ToStep $refresh 550 235
            Move-ToStep $checkLevel 24 299
            Move-ToStep $meter 185 305
            Move-ToStep $levelText 183 319
            $stepNote.Text = 'No mixer connected? Choose Computer sounds (test) to try playback on a phone after setup.'
        }
        3 {
            $stepHeading.Text = 'Choose the Kingdom Hall network'
            $stepHelp.Text = 'Use the Ethernet connection that phones on the Kingdom Hall Wi-Fi can reach. The app remembers this choice. Leave automatic start off until you have tested the setup.'
            Move-ToStep $network 24 238
            Move-ToStep $netRefresh 550 235
            Move-ToStep $auto 24 299
            $stepNext.Text = 'Save and continue'
            $stepNote.Text = 'This saves the input, network and startup choice. Without an input, select one later and save it in Settings.'
            if (Test-ComputerInput) { $stepNote.Text = 'Computer sounds are for manual testing only. The saved mixer and automatic start settings stay unchanged.' }
        }
        4 {
            $stepHeading.Text = 'Choose a listening link'
            $stepHelp.Height = 35
            $stepHelp.Text = 'Both options work on the Kingdom Hall network and include a QR code.'
            $stepNote.Height = 65
            Move-ToStep $httpsSetup 24 316
            Move-ToStep $url 24 437
            foreach ($part in $linkControls) { $part.Visible = $true }
            if ($script:playerDomain -or $script:needsDomainSetup) { $advancedLink.Checked = $true }
            else { $basicLink.Checked = $true }
            Sync-LinkChoice
        }
        5 {
            $stepHeading.Text = 'Try the link on a phone'
            $stepHelp.Text = 'Connect a phone to the same network. Scan the QR code and check that Meeting Audio opens. After finishing, select Start live audio on the Meeting tab to test sound.'
            $pageError = ''
            try { Ensure-ListenerPage } catch { $pageError = $_.Exception.Message; Say $pageError }
            Move-ToStep $url 24 235
            Move-ToStep $qr 24 292
            $stepNote.Text = $hint.Text
            if ($audio.SelectedIndex -lt 0) { $stepNote.Text = 'Before broadcasting, select the mixer input and save your settings.' }
            if (Test-ComputerInput) { $stepHelp.Text='Scan the QR code on a phone connected to this network. Click Finish, then Start computer sound test. Play audio on the computer and listen on the phone.' }
            if ($pageError) { $stepNote.Text = $pageError; $qr.Enabled = $false }
            $stepNext.Text = 'Finish'
            Move-ToStep $firewallButton 247 294
            if (!$pageError -and $firewallButton.Enabled) { Safe { Show-MaFirewall $true } }
        }
    }
    $stepNext.TabIndex=20
    $stepBack.TabIndex=21
    $stepExit.TabIndex=22
    $stepNext.Focus() | Out-Null
}
function End-Wizard {
    Restore-Step
    $wizard.Visible = $false
    $tabs.Visible = $true
    $tabs.SelectedTab = $homeTab
    [IO.File]::Delete($wizardFlag)
    UpdateUI
}
$wizardButton.Add_Click({ Safe { Show-Step 1 } })
$stepExit.Add_Click({ Safe { $ccSetup.Checked=$false; End-Wizard } })
$stepBack.Add_Click({ Safe { Show-Step ($script:stepNumber - 1) } })
$stepNext.Add_Click({
    Safe {
        if ($script:stepNumber -eq 1 -and $install.Enabled) {
            $stepNote.Text = 'Installing tools. Please keep this window open.'
            $wizard.Refresh()
            try { InstallTools } catch { $stepNote.Text = 'Check your connection and try again. Installed tools will be reused.'; throw }
            if ($install.Enabled) { return }
        }
        if ($script:stepNumber -eq 1 -and $ccSetup.Checked) {
            if (!(Test-Path -LiteralPath $nodeExe)) { throw 'Finish installing the audio tools first.' }
            Show-Captions -DuringSetup
            $ccSetup.Checked=$false
        }
        if ($script:stepNumber -eq 3) {
            if ($network.SelectedIndex -lt 0) { throw 'Choose the network that phones can reach.' }
            if ($audio.SelectedIndex -ge 0) { SaveSettings }
            elseif ($auto.Checked) { throw 'Select an input first or turn off automatic start.' }
            elseif (-not $script:saved -or -not $script:saved.AudioId) {
                $chosen = $networks[$network.SelectedIndex]
                $script:saved = [pscustomobject]@{AudioId='';AudioName='';Adapter=$chosen.Name;IP=$chosen.IP;FastCapture=$fastCapture.Checked;ZoomVolume=$gain.Value}
                Save-TextAtomic $settingsPath ($script:saved | ConvertTo-Json -Compress)
            } else { throw 'The saved input is unavailable. Choose an input or exit setup to keep your current settings.' }
        }
        if ($script:stepNumber -eq 4 -and $advancedLink.Checked -and -not $script:playerDomain) { throw 'Complete HTTPS setup or choose Basic setup.' }
        if ($script:stepNumber -eq 4 -and -not $url.Text) { throw 'Complete the listening link setup before continuing.' }
        if ($script:stepNumber -eq 5) { End-Wizard }
        else { Show-Step ($script:stepNumber + 1) }
    }
})

$script:updatesPath = Join-Path $root 'updates.json'
$script:updateOptions = [pscustomobject]@{Beta=$false;Automatic=$false}
if (Test-Path -LiteralPath $updatesPath) {
    try {
        $prefs = Get-Content -Raw -LiteralPath $updatesPath | ConvertFrom-Json
        $script:updateOptions.Beta = $prefs.Beta -eq $true
        $script:updateOptions.Automatic = $prefs.Automatic -eq $true
    } catch { Say 'Using default update preferences.' }
}
function Begin-ReleaseCheck([string]$channel,$target) {
    if (-not (Test-Path -LiteralPath $nodeExe)) { throw 'Install missing tools first. The update checker uses the player runtime.' }
    $spec = New-Object Diagnostics.ProcessStartInfo
    $spec.FileName = $nodeExe
    $spec.Arguments = (QuoteArg (Join-Path $root 'updates.cjs'))+' '+$channel
    if ($target) {
        if ($target.version -notmatch '^\d+\.\d+\.\d+$' -or $target.sha -notmatch '^[a-f0-9]{64}$') { throw 'Invalid update details.' }
        $spec.Arguments += ' '+$target.version+' '+$target.sha
    }
    $spec.UseShellExecute = $false
    $spec.CreateNoWindow = $true
    $spec.RedirectStandardOutput = $true
    $spec.StandardOutputEncoding = [Text.Encoding]::UTF8
    $spec.EnvironmentVariables.Remove('NODE_OPTIONS')
    $spec.EnvironmentVariables.Remove('NODE_TLS_REJECT_UNAUTHORIZED')
    $process = [Diagnostics.Process]::Start($spec)
    return [pscustomobject]@{Proc=$process;Output=$process.StandardOutput.ReadToEndAsync()}
}
function Finish-ReleaseCheck($task) {
    try {
        $data = $task.Output.Result | ConvertFrom-Json
        if (-not $data) { throw 'GitHub check failed. Please try again.' }
        if (-not $data.ok) { throw $data.message }
        return $data
    } finally { $task.Proc.Dispose() }
}
function Show-Updates {
    if ($server -or $busy -or $renewJob) { throw 'Stop live audio and wait for setup to finish first.' }
    $window = New-Object Windows.Forms.Form
    $window.Icon = $form.Icon
    $surface = $window
    try {
        $window.Text = 'Meeting Audio | Updates'
        $window.StartPosition = 'CenterParent'
        $window.ClientSize = New-Object Drawing.Size(610,475)
        $window.BackColor = [Drawing.Color]::White
        $window.FormBorderStyle = 'FixedDialog'
        $window.MaximizeBox = $false
        $window.Font = $form.Font
        $null = Label 'Installed version 0.3.20' 22 16 565 30
        $sourceLink = Button 'GitHub releases' 407 49 180 35
        $sourceLink.Add_Click({ Safe { Start-Process 'https://github.com/coreyjo92/meeting-audio/releases' } })
        $channelBox = Combo 22 53 362
        [void]$channelBox.Items.Add('Stable releases only')
        [void]$channelBox.Items.Add('Stable and beta releases')
        $channelBox.SelectedIndex = [int]$updateOptions.Beta
        $startupCheck = New-Object Windows.Forms.CheckBox
        $startupCheck.SetBounds(22,98,565,30)
        $startupCheck.Text = 'Check GitHub at startup when audio is off'
        $startupCheck.Checked = $updateOptions.Automatic
        $window.Controls.Add($startupCheck)
        $updateStatus = Label 'Updates are installed only when you choose Install update.' 22 144 570 50
        $notesBox = TextBox 22 196 565 186
        $notesBox.Multiline = $true
        $notesBox.Height = 186
        $notesBox.ScrollBars = 'Vertical'
        $notesBox.Text = 'Source: github.com/coreyjo92/meeting-audio'
        $findUpdate = Button 'Check for updates' 22 405 185 44
        $applyUpdate = Button 'Install update' 217 405 185 44
        $applyUpdate.Enabled = $false
        $exitUpdates = Button 'Close' 414 405 173 44
        $exitUpdates.DialogResult = 'Cancel'
        $window.CancelButton = $exitUpdates
        $window.Add_FormClosing({param($sender,$eventArgs) if ($sender.Tag -eq 'working') { $eventArgs.Cancel=$true }})
        $changed = {
            $applyUpdate.Enabled=$false
            $applyUpdate.Tag=$null
            $notesBox.Clear()
            $updateStatus.Text='Select Check for updates to refresh.'
            $updateOptions.Beta=($channelBox.SelectedIndex -eq 1)
            $updateOptions.Automatic=$startupCheck.Checked
            Safe { Save-TextAtomic $updatesPath ($updateOptions | ConvertTo-Json -Compress) }
        }
        $channelBox.Add_SelectedIndexChanged($changed)
        $startupCheck.Add_CheckedChanged($changed)
        $runUpdate = {
            param($sender,$eventArgs)
            $installing = $sender -eq $applyUpdate
            $target = $null
            if ($installing) {
                $target=$applyUpdate.Tag
                if (-not $target -or $server -or $renewJob -or $busy) { return }
                $question='Download version '+$target.version+' from coreyjo92/meeting-audio, verify the GitHub checksum and close this panel to open Setup? Save any changes first.'
                if ([Windows.Forms.MessageBox]::Show($window,$question,'Install update','YesNo','Question','Button2') -ne 'Yes') { return }
            }
            $window.Tag='working'
            foreach ($control in @($findUpdate,$applyUpdate,$exitUpdates,$channelBox,$startupCheck)) { $control.Enabled=$false }
            $updateStatus.Text=if ($installing) { 'Downloading and verifying the installer...' } else { 'Checking GitHub...' }
            $notesBox.Clear()
            $window.Refresh()
            try {
                $channel = if ($updateOptions.Beta) { 'beta' } else { 'stable' }
                $job = Begin-ReleaseCheck $channel $target
                while (-not $job.Proc.WaitForExit(80)) { [Windows.Forms.Application]::DoEvents() }
                $result = Finish-ReleaseCheck $job
                if ($installing) {
                    if ($server -or $busy -or $renewJob -or $result.item.sha -ne $target.sha -or (Get-FileHash -LiteralPath $result.file -Algorithm SHA256).Hash -ne $target.sha) { throw 'Update verification stopped. Check again.' }
                    $global:MaPendingUpdate = $result
                    $window.Tag=$null
                    $window.DialogResult='OK'
                } elseif ($result.item) {
                    $suffix=if ($result.item.beta) { ' (beta)' } else { '' }
                    $updateStatus.Text='Available version '+$result.item.version+$suffix
                    $notesBox.Text=([string]$result.item.notes -replace '\r?\n', [Environment]::NewLine)
                    $applyUpdate.Tag=$result.item
                    $applyUpdate.Enabled=$true
                } else { $updateStatus.Text='No newer installer was found on this channel.' }
            } catch { $updateStatus.Text='Update could not complete.'; $notesBox.Text=$_.Exception.Message }
            finally {
                $window.Tag=$null
                foreach ($control in @($findUpdate,$exitUpdates,$channelBox,$startupCheck)) { $control.Enabled=$true }
            }
        }
        $findUpdate.Add_Click($runUpdate)
        $applyUpdate.Add_Click($runUpdate)
        [void]$window.ShowDialog($form)
    } finally { $window.Dispose() }
    if ($global:MaPendingUpdate) { $form.Close() }
}
$updatesButton.Add_Click({
    StopLevel
    $monitor.Stop()
    try { Safe { Show-Updates } } finally { if (-not $global:MaPendingUpdate) { $monitor.Start() } }
})

$monitor = New-Object Windows.Forms.Timer
$monitor.Interval = 1250
$monitor.Add_Tick({
    if ($script:startupJob -and $script:startupJob.Proc.HasExited) {
        try {
            $available = Finish-ReleaseCheck $script:startupJob
            if ($available.item) {
                $updatesButton.Text = 'Update to '+$available.item.version
                Say ('Update available in Settings: '+$available.item.version)
            }
        } catch { Say ('Update check: '+$_.Exception.Message) }
        finally { $script:startupJob=$null }
    }
    try { Check-Renewal } catch {
        $script:nextCheck = [DateTime]::UtcNow.AddHours(12)
        $hint.Text = 'Certificate renewal failed. Check PWA / HTTPS setup.'
        Say ('HTTPS renewal failed. '+$_.Exception.Message)
    }
    if (-not $busy -and -not $script:server -and -not $script:editingPage -and [DateTime]::UtcNow -ge $script:retryPage) {
        try {
            Ensure-ListenerPage
            if ($script:playerProcess) {
                $status.ForeColor = [Drawing.Color]::FromArgb(42,83,95)
                $status.Text = 'Listening page ready - audio off'
            } else { $status.Text = 'Stopped' }
        } catch {
            $script:retryPage = [DateTime]::UtcNow.AddSeconds(30)
            $status.Text = 'Listening page unavailable'
            Say $_.Exception.Message
            UpdateUI
        }
    }
    if (-not $busy -and $script:server) {
        if ($script:zoomFeed -and $script:zoomFeed.Problem -and $status.Text -notlike 'Zoom stopped*') {
            $status.Text = 'Zoom stopped - mixer only'
            $status.ForeColor = [Drawing.Color]::DarkRed
            $gain.Enabled = $false
            Say ('Zoom audio ended. Stop and reselect Zoom to reconnect. '+$script:zoomFeed.Problem)
        }
        if ($server.HasExited -or ($encoder -and $encoder.HasExited) -or ($script:playerProcess -and $script:playerProcess.HasExited)) {
            Say ('Broadcast ended unexpectedly. ' + (TailLog 'player.err.log') + ' ' + (TailLog 'ffmpeg.err.log') + ' ' + (TailLog 'mediamtx.out.log'))
            StopBroadcast
        }
    }
})
$form.Add_FormClosing({
    param($sender,$eventArgs)
    if ($script:renewJob -and -not $script:renewJob.Proc.HasExited) {
        Say 'The certificate check will finish in the background.'
    }
    StopLevel
    $monitor.Stop()
    StopBroadcast
    Close-ListenerPage
})
$form.Add_Shown({
    Safe { RefreshNetwork; RefreshInputs; SetLink }
    if ($script:needsDomainSetup) {
        Say 'Automatic start paused. Run PWA / HTTPS with a token for your domain. Your previous DNS and certificate are unchanged.'
    } elseif ($AutoStart) {
        # Give audio and networking a little time to settle after logon, then match saved input only.
        $status.Text = 'Automatic start: waiting for audio / network...'
        $form.Refresh()
        for ($i=0; $i -lt 3 -and ($audio.SelectedIndex -lt 0 -or $network.SelectedIndex -lt 0); $i++) {
            Start-Sleep -Seconds 4
            try { RefreshNetwork; RefreshInputs; SetLink } catch { Say $_.Exception.Message }
        }
        if ($saved -and -not (Test-ComputerInput) -and $audio.SelectedIndex -ge 0 -and $network.SelectedIndex -ge 0 -and (Test-Path $shortcut) -and (Test-Path $ffmpeg) -and (Test-Path $mtx) -and (Test-Path $nodeExe)) {
            Safe { StartBroadcast }
        } else {
            $status.Text = 'Automatic start skipped - check saved input and network.'
            Say 'No audio was broadcast. Select the correct input and network, then save settings.'
        }
    }
    if (-not $AutoStart -and (Test-Path -LiteralPath $wizardFlag)) { Safe { Show-Step 1 } }
    if ($updateOptions.Automatic -and -not $AutoStart -and -not $server -and (Test-Path $nodeExe)) {
        $channel = if ($updateOptions.Beta) { 'beta' } else { 'stable' }
        try { $script:startupJob = Begin-ReleaseCheck $channel $null } catch { Say $_.Exception.Message }
    }
    $monitor.Start()
    UpdateUI
})
try { UpdateUI; [void]$form.ShowDialog() }
catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Meeting Audio','OK','Error') }
finally { StopLevel; $levelTimer.Dispose(); $monitor.Dispose(); StopBroadcast; Close-ListenerPage; $form.Dispose() }
