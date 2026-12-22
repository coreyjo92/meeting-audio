param([ValidateSet('Library','Repair','Cleanup')]$Operation='Library',[string]$Address='',[ValidateSet('443','8889')][int]$WebPort=443)
# No settings, credentials or third-party executables are loaded by the elevated helper.
function Get-MaPorts([int]$Port) {
    $node=Join-Path $PSScriptRoot 'tools\node\node.exe'
    $media=Join-Path $PSScriptRoot 'tools\mediamtx\mediamtx.exe'
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $id=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($PSScriptRoot.ToLowerInvariant()))).Replace('-','').Substring(0,24) }
    finally { $sha.Dispose() }
    $prefix="MeetingAudio-$id"
    @(
        [pscustomobject]@{Name="$prefix-Web";Path=$node;Port=$Port;Proto='TCP';Label='Listening page'}
        [pscustomobject]@{Name="$prefix-AudioTCP";Path=$media;Port=8189;Proto='TCP';Label='Low delay TCP'}
        [pscustomobject]@{Name="$prefix-AudioUDP";Path=$media;Port=8189;Proto='UDP';Label='Low delay UDP'}
    )
}
function Get-MaOwned($Spec) {
    $rules=@(Get-NetFirewallRule -PolicyStore PersistentStore -Name $Spec.Name -ErrorAction SilentlyContinue)
    foreach ($rule in $rules) {
        $program=($rule | Get-NetFirewallApplicationFilter).Program
        if ($rule.Group -ne 'Meeting Audio local listeners' -or [Environment]::ExpandEnvironmentVariables($program) -ne $Spec.Path -or $rule.Action -ne 'Allow' -or $rule.Direction -ne 'Inbound') {
            throw 'A different firewall rule has the same identifier. Ask the PC administrator to review it.'
        }
        $rule
    }
}
function Get-MaFirewall([string]$IP,[int]$Port) {
    $specs=Get-MaPorts $Port
    $nic=@(Get-NetIPAddress -AddressFamily IPv4 -IPAddress $IP)
    if ($nic.Count -ne 1) { throw 'Refresh the network selection and choose one local address.' }
    $maNicProfile=Get-NetConnectionProfile -InterfaceIndex $nic[0].InterfaceIndex
    if ($maNicProfile.NetworkCategory -ne 'Private') { throw 'The selected connection is not Private. No changes made. Use a trusted Private network.' }
    $policy=Get-NetFirewallProfile -PolicyStore ActiveStore -Name Private
    if ($policy.Enabled -eq 'False' -or $policy.AllowInboundRules -eq 'False' -or $policy.AllowLocalFirewallRules -eq 'False') { throw 'Windows Firewall is off or local inbound rules are restricted. Ask the PC administrator to review the Private profile.' }
    foreach ($spec in $specs) {
        if (!(Test-Path -LiteralPath $spec.Path -PathType Leaf)) { throw 'Install missing tools in Settings first.' }
    }
    $filters=Get-NetFirewallApplicationFilter -PolicyStore ActiveStore | Where-Object {
        $_.Program -and [Environment]::ExpandEnvironmentVariables($_.Program) -in $specs.Path
    }
    $issues=@()
    $blocks=@()
    $missing=@()
    $restricted=$false
    foreach ($spec in $specs) {
        $allowed=$false
        foreach ($filter in $filters) {
            if ([Environment]::ExpandEnvironmentVariables($filter.Program) -ne $spec.Path) { continue }
            foreach ($rule in ($filter | Get-NetFirewallRule)) {
                if ($rule.Direction -ne 'Inbound' -or $rule.Enabled -ne 'True' -or [string]$rule.Profile -notmatch 'Private|Any') { continue }
                $p=$rule | Get-NetFirewallPortFilter
                if ($p.Protocol -notin @($spec.Proto,'Any')) { continue }
                $match=$false
                foreach ($n in $p.LocalPort) {
                    if ($n -eq 'Any' -or $n -eq [string]$spec.Port -or ($n -match '^(\d+)-(\d+)$' -and $spec.Port -ge [int]$Matches[1] -and $spec.Port -le [int]$Matches[2])) { $match=$true }
                }
                if (!$match) { continue }
                $a=$rule | Get-NetFirewallAddressFilter
                if ($rule.Action -eq 'Block') {
                    $issues+="$($spec.Label) blocked"
                    # Only narrow broad local application blocks like Windows' denied access prompt.
                    if ($rule.PolicyStoreSourceType -eq 'Local' -and $rule.Name -notmatch '[|*?\[\]]' -and
                        [string]$rule.Profile -match 'Public' -and [string]$rule.Profile -notmatch 'Domain' -and
                        $p.Protocol -eq $spec.Proto -and $p.LocalPort -contains 'Any' -and $p.RemotePort -contains 'Any' -and
                        $a.LocalAddress -contains 'Any' -and $a.RemoteAddress -contains 'Any') {
                        $blocks+=[pscustomobject]@{Id=$rule.Name;Spec=$spec}
                    } else { $restricted=$true }
                } elseif ($rule.Action -eq 'Allow' -and ($a.LocalAddress -contains 'Any' -or $a.LocalAddress -contains $IP) -and
                    ($a.RemoteAddress -contains 'LocalSubnet' -or $a.RemoteAddress -contains 'Any')) { $allowed=$true }
            }
        }
        if (!$allowed) { $missing+=$spec; $issues+="$($spec.Label) needs access" }
    }
    [pscustomobject]@{Blocks=$blocks;Missing=$missing;Restricted=$restricted;Issues=$issues}
}
function Invoke-MaFirewallAdmin([string]$Action,[string]$IP='',[int]$Port=443) {
    $arguments='-NoProfile -NoLogo -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $PSScriptRoot 'Firewall.ps1')+'" -Operation '+$Action
    if ($Action -eq 'Repair') {
        $arguments+=' -Address '+([ipaddress]::Parse($IP)).IPAddressToString+' -WebPort '+$Port
    }
    $child=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -Verb RunAs -PassThru -WorkingDirectory $PSHOME
    try { while (!$child.WaitForExit(100)) { [Windows.Forms.Application]::DoEvents() }; return ($child.ExitCode -eq 0) }
    finally { $child.Dispose() }
}
function Remove-MaRules {
    foreach ($spec in (Get-MaPorts 443)) {
        foreach ($rule in (Get-MaOwned $spec)) {
            # Restore only the exact app block changed during repair, if still Public only.
            foreach ($id in ($rule.Description -split '\|')) {
                if (!$id -or $id -eq '-' -or $id -match '[*?\[\]]') { continue }
                $b=Get-NetFirewallRule -PolicyStore PersistentStore -Name $id -ErrorAction SilentlyContinue
                if ($b -and $b.Action -eq 'Block' -and $b.Direction -eq 'Inbound' -and [string]$b.Profile -eq 'Public' -and
                    [Environment]::ExpandEnvironmentVariables(($b | Get-NetFirewallApplicationFilter).Program) -eq $spec.Path -and
                    ($b | Get-NetFirewallPortFilter).Protocol -eq $spec.Proto) {
                    Set-NetFirewallRule -PolicyStore PersistentStore -Name $id -Profile Private,Public
                }
            }
            Remove-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name
        }
    }
}
function Repair-MaRules([string]$IP,[int]$Port) {
    $report=Get-MaFirewall $IP $Port
    if (!$report.Issues.Count) { return }
    if ($report.Restricted) { throw 'A custom or managed block requires administrator review.' }
    foreach ($spec in (Get-MaPorts $Port)) {
        $prior=Get-MaOwned $spec
        $targets=@($report.Blocks | Where-Object { $_.Spec.Name -eq $spec.Name })
        $ids=@($prior.Description)+@($targets | ForEach-Object { $_.Id })
        $record=($ids | Where-Object { $_ } | Select-Object -Unique) -join '|'
        if (!$record) { $record='-' }
        if ($prior -and $prior.Description -eq '-') { $record=$record -replace '^-\|','' }
        if ($prior) {
            Set-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name -Enabled True -Profile Private -LocalAddress $IP -RemoteAddress LocalSubnet -Protocol $spec.Proto -LocalPort $spec.Port -Description $record
        } else {
            New-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name -DisplayName ('Meeting Audio - '+$spec.Label) -Group 'Meeting Audio local listeners' -Direction Inbound -Action Allow -Profile Private -LocalAddress $IP -RemoteAddress LocalSubnet -Program $spec.Path -Protocol $spec.Proto -LocalPort $spec.Port -Description $record | Out-Null
        }
        foreach ($target in $targets) {
            $localBlock=Get-NetFirewallRule -Name $target.Id -PolicyStore PersistentStore
            if ($localBlock.Action -ne 'Block' -or $localBlock.Direction -ne 'Inbound' -or
                [string]$localBlock.Profile -notmatch 'Private' -or [string]$localBlock.Profile -notmatch 'Public' -or
                [string]$localBlock.Profile -match 'Domain' -or
                [Environment]::ExpandEnvironmentVariables(($localBlock | Get-NetFirewallApplicationFilter).Program) -ne $spec.Path -or
                ($localBlock | Get-NetFirewallPortFilter).Protocol -ne $spec.Proto) { throw 'Firewall policy changed. Run the check again.' }
            Set-NetFirewallRule -PolicyStore PersistentStore -Name $target.Id -Profile Public
        }
    }
    $verify=Get-MaFirewall $IP $Port
    if ($verify.Issues.Count) { throw 'Rules were updated but another firewall policy may still prevent access.' }
}
if ($Operation -ne 'Library') {
    $ErrorActionPreference='Stop'
    try {
        if ($Operation -eq 'Repair') { Repair-MaRules $Address $WebPort } else { Remove-MaRules }
        exit 0
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Meeting Audio | Firewall','OK','Warning')
        exit 1
    }
}
