# Count enabled physical cores per socket. Never inventory serial numbers or send CPU data.
function Get-CaptionCpu {
    $logical=[Math]::Max(1,[Environment]::ProcessorCount)
    $physical=0
    $name='Processor'
    try {
        $chips=@(Get-CimInstance -ClassName Win32_Processor -Property Name,NumberOfCores,NumberOfLogicalProcessors -OperationTimeoutSec 4 -ErrorAction Stop)
        if ($chips.Count -gt 0) {
            $name=([string]$chips[0].Name).Trim()
            $physical=[int](($chips | Measure-Object -Property NumberOfCores -Sum).Sum)
            $reported=[int](($chips | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum)
            if ($reported -gt 0) { $logical=$reported }
        }
    } catch {
        try { $name=(Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString -ErrorAction Stop).ProcessorNameString.Trim() } catch {}
    }
    $count=if($physical -gt 0){[Math]::Min($physical,$logical)}else{$logical}
    $count=[Math]::Max(1,[Math]::Min([int]$count,[Environment]::ProcessorCount))
    $cores=if($physical -gt 0){"$physical physical cores"}else{'Physical core count unavailable'}
    $recommended=[Math]::Max(1,[Math]::Min(8,[int][Math]::Floor($count/2)))
    return [pscustomobject]@{Name=$name;Details="$cores / $logical logical processors";Limit=$count;Auto=$recommended}
}
$script:captionCpu=Get-CaptionCpu
$env:MA_CORE_COUNT=[string]$captionCpu.Limit
$script:captionConfig = Join-Path $root 'captions.json'
$script:speechDir = Join-Path $env:LOCALAPPDATA 'MeetingAudio\Speech'
$script:captionJob = $null
$script:gpuNotice=''
$script:gpuSetupPending=$false
$script:captionOut = Join-Path $logs 'speech-setup.log'
$script:captionErr = Join-Path $logs 'speech-setup.err.log'
function Show-Captions {
    param([switch]$DuringSetup)
    $win = New-Object Windows.Forms.Form
    $win.Icon = $form.Icon
    $win.Text = 'Meeting Audio | Live captions and translation'
    $win.StartPosition = 'CenterParent'
    $win.AutoScroll=$true
    $win.ClientSize = [Drawing.Size]::new(618,[Math]::Min(652,([Windows.Forms.Screen]::FromControl($form).WorkingArea.Height - 85)))
    $win.Font = $form.Font
    $win.FormBorderStyle = 'FixedDialog'
    $win.MaximizeBox = $false
    $win.MinimizeBox = $false
    function CaptionField($kind,$text,$x,$y,$w,$h) {
        $c=New-Object ('System.Windows.Forms.'+$kind)
        $c.Text=$text
        $c.SetBounds($x,$y,$w,$h)
        $win.Controls.Add($c)
        return $c
    }
    $enabledBox=CaptionField CheckBox 'Provide English captions whenever broadcasting' 22 15 550 32
    $spanishBox=CaptionField CheckBox 'Also offer Spanish translation on each phone' 22 53 550 32
    $spanishBox.Checked=!$DuringSetup
    $processor=CaptionField Label $captionCpu.Name 22 91 555 25
    $processor.AutoEllipsis=$true
    $null=CaptionField Label $captionCpu.Details 22 117 555 26
    $null=CaptionField Label 'Whisper correction model' 22 153 335 26
    $null=CaptionField Label 'CPU threads' 389 153 175 26
    $modelBox=CaptionField ComboBox '' 22 181 348 34
    $cpuBox=CaptionField ComboBox '' 389 181 181 34
    $modelBox.DropDownStyle='DropDownList'
    $cpuBox.DropDownStyle='DropDownList'
    $catalogPath=Join-Path $root 'speech-models.json'
    $catalog=Get-Content -Raw -LiteralPath $catalogPath | ConvertFrom-Json
    $modelBox.DropDownWidth=430
    $modelBox.MaxDropDownItems=10
    foreach ($entry in $catalog) {
        $installedText=if (Test-Path -LiteralPath (Join-Path $speechDir ($entry.id+'-en.ready'))) { ' (installed)' } else { '' }
        [void]$modelBox.Items.Add(($entry.label+' - '+$entry.size+$installedText))
    }
    [void]$cpuBox.Items.Add(('Auto ('+$captionCpu.Auto+')'))
    for ($i=1;$i -le $captionCpu.Limit;$i++) { [void]$cpuBox.Items.Add([string]$i) }
    $modelBox.SelectedIndex=0
    $cpuBox.SelectedIndex=0
    $cfg=$null
    if (Test-Path -LiteralPath $captionConfig) {
        $cfg=Get-Content -Raw -LiteralPath $captionConfig | ConvertFrom-Json
        $enabledBox.Checked=[bool]$cfg.enabled
        $spanishBox.Checked=[bool]$cfg.spanish
        for ($i=0;$i -lt $catalog.Count;$i++) {
            if ($cfg.model -eq $catalog[$i].id) { $modelBox.SelectedIndex=$i; break }
        }
        if ([int]$cfg.threads -gt 0) { $cpuBox.SelectedIndex=[Math]::Min([int]$cfg.threads,[int]$captionCpu.Limit) }
    }
    $null=CaptionField Label 'First pass' 22 229 146 28
    $engineBox=CaptionField ComboBox '' 170 224 400 34
    $engineBox.DropDownStyle='DropDownList'
    $engineBox.Items.AddRange([object[]]@('Whisper only','Vosk + Whisper corrections','Zipformer + Whisper corrections'))
    $engineBox.SelectedIndex=0
    if ($cfg.engine -eq 'vosk') { $engineBox.SelectedIndex=1 }
    if ($cfg.engine -eq 'zipformer') { $engineBox.SelectedIndex=2 }
    $null=CaptionField Label 'Caption timing' 22 272 146 28
    $timing=CaptionField ComboBox '' 170 267 400 34
    $timing.DropDownStyle='DropDownList'
    $timing.Items.AddRange([object[]]@('Word by word - live corrections','Quick phrases','Longer phrases'))
    $timing.SelectedIndex=0
    if ($cfg.timing -eq 'quick') { $timing.SelectedIndex=1 }
    if ($cfg.timing -eq 'long' -or (!$cfg.timing -and $cfg.quick -eq $false)) { $timing.SelectedIndex=2 }
    function Refresh-CaptionMode {
        $timing.Enabled=($engineBox.SelectedIndex -eq 0)
        if (!$timing.Enabled) { $timing.SelectedIndex=0 }
    }
    $engineBox.Add_SelectedIndexChanged({ Refresh-CaptionMode })
    Refresh-CaptionMode
    $gpuBox=CaptionField CheckBox 'Auto-detect NVIDIA GPU and install compatible libraries' 22 303 565 32
    $gpuBox.Checked=[bool]$cfg.gpu
    $gpuName='No NVIDIA adapter detected'
    try {
        $gpuList=@(Get-CimInstance -ClassName Win32_VideoController -Property Name -OperationTimeoutSec 4 -ErrorAction Stop | Where-Object { $_.Name -match 'NVIDIA' })
        if ($gpuList.Count -gt 0) {
            $gpuName=($gpuList.Name -join ', ')
            if (!$DuringSetup -and $null -eq $cfg.gpu) { $gpuBox.Checked=$true }
        }
    } catch { $gpuName='GPU detection unavailable' }
    $gpuInfo=CaptionField Label $gpuName 22 342 555 28
    $gpuInfo.AutoEllipsis=$true
    $setupButton=CaptionField Button 'Install / check models' 22 377 238 39
    $preview=CaptionField Button 'Preview live captions' 275 377 295 39
    $preview.Enabled=[bool]$url.Text
    $progressLabel=CaptionField Label '' 22 427 550 78
    $progressLabel.ForeColor=[Drawing.Color]::FromArgb(15,89,81)
    $null=CaptionField Label 'Anyone able to open the listening link can see recent captions. No transcript is saved. Automatic text may contain errors.' 22 511 550 60
    $accept=CaptionField Button 'Save' 305 592 125 38
    $closeButton=CaptionField Button 'Close' 445 592 125 38
    $downloadBar=CaptionField ProgressBar '' 22 573 548 10
    $downloadBar.Style='Marquee'
    $downloadBar.MarqueeAnimationSpeed=0
    $downloadBar.Visible=$false
    $downloadBar.AccessibleName='Caption download in progress'
    if ($DuringSetup) {
        $win.Text='Meeting Audio | Optional caption downloads'
        $preview.Visible=$false
        $setupButton.Width=548
        $accept.SetBounds(210,592,205,38)
        $accept.Text='Save and continue'
        $closeButton.Text='Skip for now'
    }
    $closeButton.DialogResult='Cancel'
    $win.CancelButton=$closeButton
    function CaptionChoices {
        $modelName=$catalog[$modelBox.SelectedIndex].id
        $langName=if($spanishBox.Checked){'es'}else{'en'}
        $engineName=@('whisper','vosk','zipformer')[$engineBox.SelectedIndex]
        $engineReady=($engineName -eq 'whisper') -or (Test-Path -LiteralPath (Join-Path $speechDir ($engineName+'.ready')))
        $flag=Join-Path $speechDir ($modelName+'-'+$langName+'.ready')
        $useGpu=$gpuBox.Checked
        $gpuFlag=Join-Path $speechDir ($modelName+'-'+$langName+'-'+$engineName+'.autocuda.ready')
        $gpuReady=(!$useGpu -or (Test-Path -LiteralPath $gpuFlag))
        $deviceName=if ($useGpu) { 'cuda' } else { 'cpu' }
        return [pscustomobject]@{Flag=$gpuFlag;Device=$deviceName;Engine=$engineName;Model=$modelName;Lang=$langName;Ready=($gpuReady -and $engineReady -and (Test-Path -LiteralPath $flag) -and (Test-Path -LiteralPath (Join-Path $speechDir 'env\Scripts\python.exe')))}
    }
    function CaptionProgress {
        $working=$script:captionJob -and !$script:captionJob.HasExited
        $setupButton.Enabled=!$working -and !$script:server -and (Test-Path -LiteralPath $nodeExe)
        $accept.Enabled=!$working
        if ($working -ne $downloadBar.Visible) {
            $downloadBar.Visible=$working
            $downloadBar.MarqueeAnimationSpeed=if ($working) { 30 } else { 0 }
        }
        $gpuBox.Enabled=!$working
        $engineBox.Enabled=!$working
        $modelBox.Enabled=!$working
        $spanishBox.Enabled=!$working
        $choices=CaptionChoices
        if ($DuringSetup) {
            $closeButton.Enabled=!$working
            $accept.Enabled=(!$working -and $choices.Ready)
            $setupButton.Enabled=($setupButton.Enabled -and !$choices.Ready)
            $setupButton.Text=if ($working) { 'Installing caption software and models...' } elseif ($choices.Ready) { 'Selected models already installed' } else { 'Download and install selected models' }
        }
        $gpuInfo.Text=$gpuName
        if ($script:server -and (Test-Path -LiteralPath ($script:airFile+'.device'))) {
            $actualDevice=Get-Content -LiteralPath ($script:airFile+'.device') -Raw -ErrorAction SilentlyContinue
            if ($actualDevice) { $gpuInfo.Text='Active captions on '+$actualDevice }
        }
        if (!$working -and $script:captionJob -and $script:gpuSetupPending) {
            $script:gpuSetupPending=$false
            $resultText=[string](Get-Content -LiteralPath $captionOut -Tail 1 -ErrorAction SilentlyContinue)
            if ($resultText -like 'CPU ready.*') {
                $gpuBox.Checked=$false
                $choices=CaptionChoices
                $script:gpuNotice=$resultText
            }
        }
        if ($working) {
            $line=Get-Content -LiteralPath $captionOut -Tail 1 -ErrorAction SilentlyContinue
            $progressLabel.Text=if ($line) { [string]$line } else { 'Preparing models...' }
        } elseif ($choices.Ready) {
            if ($DuringSetup) {
                $progressLabel.Text=if ($enabledBox.Checked) { 'Ready. Save and continue to enable captions for broadcasts.' } else { 'Ready. Save and continue to keep CC off. You can enable it later in Settings.' }
                if ($script:gpuNotice) { $progressLabel.Text=$script:gpuNotice+' '+$progressLabel.Text }
            } elseif ($gpuBox.Checked) {
                $checkedCard=Get-Content -LiteralPath $choices.Flag -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $progressLabel.Text="GPU test passed for $checkedCard. Save to apply."
            } elseif ($script:gpuNotice) {
                $progressLabel.Text=$script:gpuNotice+' Save for CPU captions.'
            } else { $progressLabel.Text='CPU ready. Click Save to apply.' }
        } elseif ($script:captionJob -and $script:captionJob.ExitCode -ne 0) {
            $progressLabel.Text=if($gpuBox.Checked){'GPU setup failed. Check your NVIDIA driver and free disk space, or uncheck GPU to use the CPU. See logs\speech-setup.err.log.'}else{'Setup failed. Check the internet connection and Visual C++ x64 runtime. See logs\speech-setup.err.log.'}
        } elseif (!(Test-Path -LiteralPath $nodeExe)) {
            $progressLabel.Text='Use Install missing tools in the main window first.'
        } elseif ($script:server) {
            $progressLabel.Text='Stop broadcasting before installing new models.'
        } elseif ($DuringSetup) {
            $progressLabel.Text='Choose your models, then select Download. Allow several minutes and extra disk space for supporting software. GPU libraries can require several GB.'
        } elseif ($gpuBox.Checked) {
            $progressLabel.Text='Select Install / check models to detect the GPU, install matching libraries and test this model. Allow several GB of free space.'
        } else { $progressLabel.Text='Select Install / check models before enabling these options.' }
    }
    if ($DuringSetup) {
        $modelBox.Add_SelectedIndexChanged({ CaptionProgress })
        $engineBox.Add_SelectedIndexChanged({ CaptionProgress })
        $gpuBox.Add_CheckedChanged({ CaptionProgress })
        $spanishBox.Add_CheckedChanged({ CaptionProgress })
        $enabledBox.Add_CheckedChanged({ CaptionProgress })
    }
    $clock=New-Object Windows.Forms.Timer
    $clock.Interval=800
    $clock.Add_Tick({ CaptionProgress })
    $setupButton.Add_Click({ Safe {
        $choices=CaptionChoices
        if ($DuringSetup -and $choices.Ready) { CaptionProgress; return }
        [void][IO.Directory]::CreateDirectory($logs)
        $argsLine=(QuoteArg (Join-Path $root 'speech-install.cjs'))+' '+$choices.Model+' '+$choices.Lang+' '+$choices.Engine+' '+$choices.Device
        $script:gpuNotice=''
        $script:gpuSetupPending=$gpuBox.Checked
        $script:captionJob=Start-Process -FilePath $nodeExe -ArgumentList $argsLine -WorkingDirectory $root -WindowStyle Hidden -PassThru -RedirectStandardOutput $captionOut -RedirectStandardError $captionErr
        CaptionProgress
    } })
    $preview.Add_Click({ Safe { Start-Process ($url.Text+'#captions') } })
    $accept.Add_Click({ Safe {
        $choices=CaptionChoices
        if (($DuringSetup -or $enabledBox.Checked) -and !$choices.Ready) { throw 'Install the selected models first.' }
        $whichTiming=@('words','quick','long')[$timing.SelectedIndex]
        $options=@{gpu=$gpuBox.Checked;engine=$choices.Engine;timing=$whichTiming;quick=($whichTiming -ne 'long');enabled=$enabledBox.Checked;spanish=$spanishBox.Checked;model=$choices.Model;threads=[int]$cpuBox.SelectedIndex}
        Save-TextAtomic $script:captionConfig ($options | ConvertTo-Json -Compress)
        if ($enabledBox.Checked) { Say 'Live captions enabled. Use CC on the listening page.' }
        else { Say 'Live captions disabled.' }
        $win.Close()
    } })
    if ($DuringSetup) {
        $win.Add_FormClosing({
            param($sender,$evt)
            if ($script:captionJob -and !$script:captionJob.HasExited) {
                $evt.Cancel=$true
                [void][Windows.Forms.MessageBox]::Show($win,'The download is still running. Wait for it to finish before continuing setup.','Caption download','OK','Information')
            }
        })
    }
    try { CaptionProgress; $clock.Start(); [void]$win.ShowDialog($form) }
    finally { $clock.Stop(); $clock.Dispose(); $win.Dispose() }
}
