# Windows PowerShell 5.1. Invoked only by the operator's control panel.
function Valid-HallName([string]$value) {
    return ($value.Length -le 68 -and $value -cmatch '^(?!(con|nul|aux|prn|com[0-9]|lpt[0-9])\.)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$')
}
function Select-HallProfile([string]$value) {
    if (-not (Valid-HallName $value)) { throw 'Invalid listening domain.' }
    $script:managedName = $value
    $script:managedDir = Join-Path $env:LOCALAPPDATA ('MeetingAudio\'+$value)
    $script:activeFile = Join-Path $script:managedDir 'active.json'
    $script:accountFile = Join-Path $script:managedDir 'renew.json'
    $script:managed = $true
    $script:playerDomain = $value
    $script:needsDomainSetup = $false
}
$script:managedName = ''
$script:managed = $false
$script:needsDomainSetup = $false
if ($script:playerDomain -match '^(managed|hall):(.+)$') {
    $kind = $Matches[1]
    $initialHost = $Matches[2].ToLowerInvariant()
    if (($kind -eq 'hall') -and (Valid-HallName $initialHost)) {
        Select-HallProfile $initialHost
    } else { $script:needsDomainSetup = $true; $script:playerDomain = '' }
} elseif ($script:playerDomain -match ':') { $script:needsDomainSetup = $true; $script:playerDomain = '' }
$script:renewJob = $null
$script:nextCheck = [DateTime]::UtcNow.AddSeconds(3)
$script:setupOpen = $false

function Read-ManagedState {
    if (Test-Path -LiteralPath $activeFile) {
        $bundle = Get-Content -Raw -LiteralPath $activeFile -Encoding UTF8 | ConvertFrom-Json
        if ($bundle.host -ne $managedName) { throw 'Unexpected managed certificate. Run PWA / HTTPS setup.' }
        return [pscustomobject]@{IP=$bundle.ip; Expires=([DateTimeOffset]::Parse($bundle.expires)).UtcDateTime}
    }
}
function Save-TextAtomic($file,[string]$value) {
    $tmp = $file + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp,$value)
        if ([IO.File]::Exists($file)) { $backup = $tmp+'.bak'
            [IO.File]::Replace($tmp,$file,$backup)
            [IO.File]::Delete($backup) }
        else { [IO.File]::Move($tmp,$file) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
function Begin-CertJob($account,[string]$jobMode,[string]$ip) {
    if (-not (Test-Path -LiteralPath $nodeExe)) { throw 'Click Install missing tools first.' }
    $requestedName = if ($jobMode -eq 'renew') { $script:managedName } else { $account.domain }
    if (-not (Valid-HallName $requestedName) -or ($account.domain -and $account.domain -ne $requestedName)) { throw 'Check the selected domain and its Cloudflare account.' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $nodeExe
    $psi.Arguments = '"'+(Join-Path $root 'https-setup.cjs')+'"'
    $psi.WorkingDirectory = $root
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables.Remove('NODE_OPTIONS')
    $psi.EnvironmentVariables.Remove('NODE_TLS_REJECT_UNAUTHORIZED')
    $secret = ConvertTo-SecureString -String $account.protected
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    $proc = $null
    try {
        $request = @{host=$requestedName;mode=$jobMode;ip=$ip;email=$account.email;accepted=($jobMode -eq 'setup');token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)}
        $proc = [Diagnostics.Process]::Start($psi)
        $output = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $proc.StandardInput.WriteLine(($request | ConvertTo-Json -Compress))
        $proc.StandardInput.Close()
        return [pscustomobject]@{Proc=$proc;Output=$output;Err=$stderr}
    } catch {
        if ($proc) { $proc.Dispose() }
        throw 'Could not start the HTTPS helper. Check the Node.js installation.'
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        $secret.Dispose()
        $request = $null
    }
}
function Complete-CertJob($job) {
    try {
        $result = $job.Output.Result | ConvertFrom-Json
        if (-not $result) { throw 'No response from the HTTPS helper. Check the installed files.' }
        if (-not $result.ok) { throw $result.message }
        return $result
    } finally { $job.Proc.Dispose() }
}
function Check-Renewal {
    if ($script:renewJob) {
        if (-not $script:renewJob.Proc.HasExited) { return }
        $job = $script:renewJob
        $script:renewJob = $null
        UpdateUI
        $answer = Complete-CertJob $job
        SetLink
        Say ('Certificate checked. Valid until '+$answer.expires.Substring(0,10)+' UTC.')
        return
    }
    if (-not $managed -or $setupOpen -or $busy -or [DateTime]::UtcNow -lt $nextCheck) { return }
    $script:nextCheck = [DateTime]::UtcNow.AddHours(12)
    $info = Read-ManagedState
    if (-not $info) { throw 'Managed certificate missing. Run PWA / HTTPS setup.' }
    if ($info.Expires -gt [DateTime]::UtcNow.AddDays(30)) { return }
    Say ('Certificate expires '+$info.Expires.ToString('yyyy-MM-dd')+' UTC. Checking renewal. The listening address stays unchanged.')
    $account = Get-Content -LiteralPath $accountFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:renewJob = Begin-CertJob $account 'renew' ''
    UpdateUI
}
function Show-TokenGuide($ownerWindow) {
    $helpWindow = New-Object Windows.Forms.Form
    $helpWindow.Icon = $form.Icon
    try {
        $helpWindow.Text = 'Meeting Audio | Create a Cloudflare API token'
        $helpWindow.Font = $form.Font
        $helpWindow.StartPosition = 'CenterParent'
        $helpWindow.ClientSize = New-Object Drawing.Size(638,552)
        $helpWindow.MinimumSize = New-Object Drawing.Size(590,380)
        $helpWindow.BackColor = [Drawing.Color]::White
        $instructions = New-Object Windows.Forms.TextBox
        $instructions.Multiline = $true
        $instructions.ReadOnly = $true
        $instructions.BackColor = [Drawing.Color]::White
        $instructions.ScrollBars = 'Vertical'
        $instructions.SetBounds(18,15,602,462)
        $instructions.Anchor = 'Top,Bottom,Left,Right'
        $instructions.Text = @'
1. Sign in to the Cloudflare account that manages your domain. Click Open API tokens below, or go to your profile > Settings > User settings > API credentials > API tokens.

2. Choose Create token. Name it something recognizable, such as Meeting Audio - Hall PC.

3. Under Policies, choose Start from scratch > Start with a Zone policy. Choose Include > Specific zone. For audio.example.org, select example.org. Use only your own zone.

4. Expand DNS & Zones. Select only these two permissions.

    DNS     Edit
    Zone    Read

DNS Edit allows changes to all DNS records in the selected zone. A dedicated domain limits the impact. Never select all zones or use the Global API Key.

5. Choose an expiration that allows certificate renewal. If the token expires, replace it in PWA / HTTPS before that date. Leave IP filtering blank unless you know the public IP this PC uses.

6. Click Continue to summary. Check the zone and both permissions, then click Create token. Cloudflare shows the secret once. Copy it now. Keep it private and out of screenshots.

7. Return to PWA / HTTPS. Enter the listening domain and certificate email, then paste the token in the masked field. Click Check setup. This checks access without changing DNS.

8. If the check succeeds, review the agreement. If you accept, check the box and click Set up HTTPS once. Leave the window open until setup finishes. Windows protects the saved token for your account.
'@
        $helpWindow.Controls.Add($instructions)
        $instructions.Select(0,0)
        $launchTokens = New-Object Windows.Forms.Button
        $launchTokens.Text = 'Open API tokens'
        $launchTokens.SetBounds(18,493,194,40)
        $launchTokens.Add_Click({ Safe { Start-Process 'https://dash.cloudflare.com/?to=/:account/settings/profile/api-tokens' } })
        $launchDocs = New-Object Windows.Forms.Button
        $launchDocs.Text = 'Cloudflare instructions'
        $launchDocs.SetBounds(224,493,203,40)
        $launchDocs.Add_Click({ Safe { Start-Process 'https://developers.cloudflare.com/fundamentals/api/get-started/create-token/' } })
        $dismissGuide = New-Object Windows.Forms.Button
        $dismissGuide.Text = 'Close'
        $dismissGuide.SetBounds(439,493,112,40)
        $dismissGuide.DialogResult = 'Cancel'
        foreach ($part in @($launchTokens,$launchDocs,$dismissGuide)) {
            $part.Anchor = 'Bottom,Left'
            $helpWindow.Controls.Add($part)
        }
        $helpWindow.CancelButton = $dismissGuide
        $helpWindow.ActiveControl = $launchTokens
        [void]$helpWindow.ShowDialog($ownerWindow)
    } finally { $helpWindow.Dispose() }
}
function Show-PlayerSettings {
    $script:setupOpen = $true
    $dlg = New-Object Windows.Forms.Form
    $dlg.Icon = $form.Icon
    try {
        $dlg.Text = 'Meeting Audio | PWA / HTTPS'
        $dlg.StartPosition = 'CenterParent'
        $dlg.Font = $form.Font
        $dlg.ClientSize = New-Object Drawing.Size(610,565)
        $dlg.MinimumSize = New-Object Drawing.Size(460,420)
        $dlg.AutoScroll = $true
        $dlg.MaximizeBox = $false
        $dlg.BackColor = [Drawing.Color]::White
        function Add-Field($kind,$caption,$x,$y,$w,$h) {
            $control = New-Object ('System.Windows.Forms.'+$kind)
            $control.Text = $caption
            $control.SetBounds($x,$y,$w,$h)
            $dlg.Controls.Add($control)
            return $control
        }
        $ip = if ($network.SelectedIndex -ge 0) { $networks[$network.SelectedIndex].IP } else { '' }
        $title = Add-Field Label 'Set up the listening link' 20 14 560 34
        $title.Font = New-Object Drawing.Font('Segoe UI Semibold',15)
        $null = Add-Field Label 'Listening domain' 21 54 146 29
        $hostField = Add-Field TextBox '' 171 51 413 30
        if ($managed) { $hostField.Text = $managedName }
        elseif ($script:playerDomain) { $hostField.Text = $script:playerDomain }
        $addressText = if ($ip) { 'Enter a name like audio.example.org without https://. Setup creates a DNS-only A record or replaces a private address with '+$ip+'.' } else { 'Select a network address in Settings first.' }
        $null = Add-Field Label $addressText 21 87 565 58
        $oldAccount = $null
        if ($managed -and (Test-Path -LiteralPath $accountFile)) {
            try { $oldAccount = Get-Content -Raw -LiteralPath $accountFile -Encoding UTF8 | ConvertFrom-Json } catch {}
        }
        $null = Add-Field Label 'Email for the certificate' 21 152 550 23
        $emailField = Add-Field TextBox '' 21 177 563 30
        if ($oldAccount) { $emailField.Text = $oldAccount.email }
        $tokenText = if ($oldAccount) { 'Cloudflare API token (leave blank to reuse the saved token)' } else { 'Token for this zone only (Zone Read and DNS Edit)' }
        $tokenLabel = Add-Field Label $tokenText 21 214 570 24
        $tokenField = Add-Field TextBox '' 21 239 563 30
        $tokenField.UseSystemPasswordChar = $true
        $hostField.Add_TextChanged({
            $tokenField.Clear()
            $tokenLabel.Text = if ($oldAccount -and $hostField.Text.Trim() -eq $script:managedName) { $tokenText } else { 'New token for this zone only (Zone Read and DNS Edit)' }
            $agree.Checked = $false
            $note.Text = 'Use Check setup before requesting a certificate for this name.'
        })
        $tokenGuide = Add-Field LinkLabel 'How to create a Cloudflare API token' 21 272 565 25
        $tokenGuide.Add_LinkClicked({ Safe { Show-TokenGuide $dlg } })
        $null = Add-Field Label 'Windows protects your token. Keep the panel open for renewal checks.' 21 301 566 28
        $terms = Add-Field LinkLabel "Read the Let's Encrypt subscriber agreement" 21 333 560 24
        $terms.Add_LinkClicked({ Start-Process 'https://letsencrypt.org/repository/' })
        $agree = Add-Field CheckBox "I accept the Let's Encrypt subscriber agreement for this setup." 21 362 564 30
        $note = Add-Field Label 'Check setup tests port 443, Cloudflare access and DNS. It does not change records or request a certificate.' 21 406 565 67
        if ($managed) {
            try {
                $current = Read-ManagedState
                if ($current) { $note.Text = 'Last setup used '+$current.IP+'. Certificate expires '+$current.Expires.ToString('yyyy-MM-dd')+' UTC.' }
            } catch { $note.Text = 'Could not read the certificate. Run setup to repair it.' }
        }
        $httpsBusy = Add-Field ProgressBar '' 21 457 405 16
        $httpsBusy.Style = 'Marquee'
        $httpsBusy.MarqueeAnimationSpeed = 0
        $httpsBusy.AccessibleName = 'HTTPS setup in progress'
        $httpsBusy.Visible = $false
        $httpsElapsed = Add-Field Label '' 430 451 156 28
        $httpsElapsed.TextAlign = 'MiddleRight'
        $httpsElapsed.Visible = $false
        $checkButton = Add-Field Button 'Check setup' 20 490 119 45
        $checkButton.Enabled = [bool]$ip
        $go = Add-Field Button 'Set up HTTPS' 144 490 125 45
        $go.BackColor = [Drawing.Color]::FromArgb(216,238,225)
        $go.Enabled = [bool]$ip
        $manual = Add-Field Button 'Manual setup' 274 490 120 45
        $guide = Add-Field Button 'Setup guide' 399 490 109 45
        $cancel = Add-Field Button 'Close' 513 490 77 45
        $cancel.DialogResult = 'Cancel'
        $dlg.CancelButton = $cancel
        $guide.Add_Click({ Start-Process -FilePath (Join-Path $script:root 'PWA-SETUP.txt') })
        $manual.Add_Click({ $dlg.DialogResult = 'Retry' })
        $dlg.Add_FormClosing({ param($sender,$eventArgs) if ($sender.Tag -eq 'working') { $eventArgs.Cancel=$true } })
        $onSetup = {
            param($sender,$eventArgs)
            $checking = $sender -eq $checkButton
            try {
                if (-not $checking -and -not $agree.Checked) { throw 'Review and accept the subscriber agreement to request a certificate.' }
                if (-not $ip) { throw 'Select the local network address first.' }
                $candidate = $hostField.Text.Trim().ToLowerInvariant()
                if (-not (Valid-HallName $candidate)) { throw 'Enter only a domain or subdomain, up to 68 characters. Example: audio.example.org' }
                $emailText = $emailField.Text.Trim()
                if (-not $checking -and $emailText -notmatch '^[\x21-\x7e]+@[\x21-\x7e]+\.[a-zA-Z]+$') { throw 'Enter a valid email address.' }
                if ($tokenField.Text.Trim()) {
                    $temporary = ConvertTo-SecureString -String $tokenField.Text.Trim() -AsPlainText -Force
                    try { $cipher = ConvertFrom-SecureString -SecureString $temporary } finally { $temporary.Dispose() }
                } elseif ($oldAccount -and $candidate -eq $script:managedName) { $cipher = $oldAccount.protected }
                else { throw 'Enter your Cloudflare API token.' }
                $credentials = [pscustomobject]@{domain=$candidate;protected=$cipher;email=$emailText}
                $dlg.Tag = 'working'
                foreach ($c in @($go,$checkButton,$manual,$cancel,$agree,$emailField,$tokenField,$hostField)) { $c.Enabled=$false }
                $jobMode = if ($checking) { 'check' } else { 'setup' }
                $note.Height = 44
                $note.Text = if ($checking) { 'Checking this PC, DNS and certificate service access. No changes will be made.' } else { 'Setting up HTTPS. DNS verification can take several minutes. Please keep this window open.' }
                try {
                    $httpsElapsed.Text = 'Elapsed 0:00'
                    $httpsElapsed.Visible = $true
                    $httpsBusy.Visible = $true
                    $httpsBusy.MarqueeAnimationSpeed = 30
                    $dlg.Refresh()
                    $httpsClock = [Diagnostics.Stopwatch]::StartNew()
                    $task = Begin-CertJob $credentials $jobMode $ip
                    while (-not $task.Proc.WaitForExit(80)) {
                        $duration = $httpsClock.Elapsed
                        $httpsElapsed.Text = 'Elapsed {0}:{1:00}' -f [math]::Floor($duration.TotalMinutes),$duration.Seconds
                        [Windows.Forms.Application]::DoEvents()
                    }
                    $answer = Complete-CertJob $task
                } finally {
                    $httpsBusy.MarqueeAnimationSpeed = 0
                    $httpsBusy.Visible = $false
                    $httpsElapsed.Visible = $false
                    $note.Height = 67
                    $dlg.Refresh()
                }
                if ($checking) {
                    $note.Text = $answer.message
                    [void][Windows.Forms.MessageBox]::Show($dlg,$answer.message,'Setup check','OK','Information')
                    return
                }
                $newAccount = Join-Path $env:LOCALAPPDATA ('MeetingAudio\'+$candidate+'\renew.json')
                Save-TextAtomic $newAccount ($credentials | ConvertTo-Json -Compress)
                $prefix = 'hall:'
                Save-TextAtomic $script:domainFile ($prefix+$candidate)
                Select-HallProfile $candidate
                $script:needsDomainSetup = $false
                $script:managed = $true
                $script:playerDomain = $script:managedName
                $script:nextCheck = [DateTime]::UtcNow.AddHours(12)
                SetLink
                $message = 'HTTPS test passed. Cloudflare confirmed '+$script:managedName+' at '+$ip+'. Certificate expires '+$answer.expires.Substring(0,10)+' UTC.'
                if (-not $answer.resolved) { $message += ' The PC does not see the new address yet. Allow for DNS caching and check local DNS filtering if it persists.' }
                $message += ' Start a test and scan the new QR code on Wi-Fi.'
                Say $message
                $tokenField.Clear()
                $dlg.Tag = $null
                [void][Windows.Forms.MessageBox]::Show($dlg,$message,'Listening link ready','OK','Information')
                $dlg.DialogResult = 'OK'
            } catch {
                [void][Windows.Forms.MessageBox]::Show($dlg,$_.Exception.Message,'HTTPS setup','OK','Warning')
                $note.Text = $_.Exception.Message
            } finally {
                $dlg.Tag = $null
                foreach ($c in @($go,$checkButton,$manual,$cancel,$agree,$emailField,$tokenField,$hostField)) { $c.Enabled=$true }
            }
        }
        $checkButton.Add_Click($onSetup)
        $go.Add_Click($onSetup)
        $choice = $dlg.ShowDialog($form)
    } finally {
        $script:setupOpen=$false
        $dlg.Dispose()
    }
    if ($choice -eq [Windows.Forms.DialogResult]::Retry) { Show-ManualSettings }
}
