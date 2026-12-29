# Installs the task that switches the built-in screen's refresh rate with the power source.

$script:TaskName = 'Windows11Optimizer-RefreshRate'

function New-RefreshTaskXml {
    param([string]$UserSid, [string]$ScriptPath, [int]$BatteryHz)
    $esc = { param($t) [Security.SecurityElement]::Escape($t) }
    $arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -BatteryHz $BatteryHz"
    $query = "<QueryList><Query Id=`"0`" Path=`"System`"><Select Path=`"System`">*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]</Select></Query></QueryList>"
    @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Highest refresh rate on the charger, about $BatteryHz Hz on battery. Built-in screen only.</Description></RegistrationInfo>
  <Triggers>
    <LogonTrigger><Enabled>true</Enabled><UserId>$UserSid</UserId></LogonTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>$(& $esc $query)</Subscription></EventTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>$UserSid</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>Queue</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>PT1M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author"><Exec><Command>conhost.exe</Command><Arguments>$(& $esc $arguments)</Arguments></Exec></Actions>
</Task>
"@
}

function Install-RefreshTask {
    param($Hardware, $Config)
    if (-not $Config.display.switchRefreshRate) { return }
    if (-not $Hardware.IsLaptop) { Write-Result Skip 'Automatic refresh rate - laptops only'; return }
    $source = Join-Path $PSScriptRoot 'Set-RefreshRate.ps1'
    $info = & $source -Query
    if (-not $info) { Write-Result Skip 'Automatic refresh rate - no active built-in screen was found'; return }
    if (@($info.Rates).Count -lt 2) { Write-Result Skip "Automatic refresh rate - the built-in screen only offers $($info.Current) Hz"; return }
    $hz = [int]$Config.display.batteryHz
    $target = Join-Path $script:StateDir 'Set-RefreshRate.ps1'
    $label = "Refresh rate: $(($info.Rates | Measure-Object -Maximum).Maximum) Hz on charger, about $hz Hz on battery"
    $existing = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($existing -and $existing.Actions[0].Arguments -like "*-BatteryHz $hz" -and (Test-Path -LiteralPath $target) -and
        (Get-FileHash -LiteralPath $target).Hash -eq (Get-FileHash -LiteralPath $source).Hash) { Write-Result Same $label; return }
    if (-not $script:Preview) {
        Add-BackupEntry -Id 'refresh-task' -Kind 'RefreshTask' -Data @{ Value = $info.Current }
        Copy-Item -LiteralPath $source -Destination $target -Force
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        Register-ScheduledTask -TaskName $script:TaskName -Xml (New-RefreshTaskXml -UserSid $sid -ScriptPath $target -BatteryHz $hz) -Force | Out-Null
        Start-ScheduledTask -TaskName $script:TaskName
    }
    $script:ChangeCount++
    Write-Result Change $label
}

function Uninstall-RefreshTask {
    param([int]$Hz)
    if (Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false }
    & (Join-Path $PSScriptRoot 'Set-RefreshRate.ps1') -Hz $Hz | Out-Null
}
