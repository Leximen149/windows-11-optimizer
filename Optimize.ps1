<#
.SYNOPSIS
Tunes Windows 11 for performance on the charger and long battery life when unplugged.
.EXAMPLE
.\Optimize.ps1
Opens the menu.
.EXAMPLE
.\Optimize.ps1 -Config .\config\default.json -Preview
Shows what would change, without changing anything. Does not need administrator rights.
.EXAMPLE
.\Optimize.ps1 -Undo
Restores the original values.
#>
[CmdletBinding()]
param(
    [string]$Config,
    [switch]$Preview,
    [switch]$Undo,
    [switch]$Status,
    [switch]$SkipRestorePoint
)
$ErrorActionPreference = 'Stop'
foreach ($file in 'System', 'Backup', 'Power', 'Gaming', 'Display', 'Cleanup', 'Config') { . (Join-Path $PSScriptRoot "src\$file.ps1") }
$script:Preview = [bool]$Preview
$script:RestartNeeded = $false
$script:UseRestorePoint = -not $SkipRestorePoint

function Assert-CanChange {
    if (-not (Test-IsAdmin)) { throw 'Administrator rights are needed. Double-click Start.cmd, or use -Preview to only look.' }
    # On battery, Energy Saver dims the screen, and Windows would save that dimmed level as the normal one.
    if (Test-OnBattery) { throw 'Plug in the charger first. Changing brightness settings on battery gives wrong results.' }
    # Approving with a different admin account would tune that account instead of yours.
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $session = (Get-Process -Id $PID).SessionId
    $shell = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Select-Object -First 1
    if ($shell) {
        $owner = (Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid).Sid
        if ($owner -and $owner -ne $me) { throw 'This is running as a different user than the one signed in. Sign in with an administrator account and try again.' }
    }
}

function Assert-Windows {
    param($Hardware)
    switch (Test-SupportedWindows -Build $Hardware.Build -ProductType $Hardware.ProductType) {
        'Unsupported' { throw "This tool needs Windows 11 build $script:MinimumBuild or later. This PC reports build $($Hardware.Build)." }
        'Untested' { Write-Result Warn "Tested on build $script:TestedBuild; this PC has $($Hardware.Build). Use -Preview first." }
    }
}

function Invoke-Optimize {
    param($Hardware, $Settings, [bool]$AskAboutPlan)
    $script:ChangeCount = 0
    if (-not $script:Preview) {
        Assert-CanChange
        Initialize-Backup
        if ($script:UseRestorePoint) {
            Write-Result Info 'Creating a Windows restore point...'
            if (-not (New-RestorePointSafe)) { throw 'No restore point could be made, so nothing was changed. Turn on System Protection, or add -SkipRestorePoint to rely on this tool''s own backup.' }
        }
    }
    $switch = [bool]$Settings.power.switchToBalancedPlan
    if ($Settings.power.enabled -and -not $switch -and $AskAboutPlan -and (Get-ActiveScheme) -ne $script:SchemeBalanced) {
        $switch = Read-YesNo 'The active power plan is not Balanced. Switch to it? Automatic power modes need it.' $true
    }
    # One failing section should not stop the others; each reports its own problem.
    $sections = [ordered]@{
        Power   = { Invoke-PowerTuning -Hardware $Hardware -Config $Settings -AllowPlanSwitch $switch }
        Display = { Install-RefreshTask -Hardware $Hardware -Config $Settings }
        Gaming  = { Invoke-GamingTuning -Hardware $Hardware -Config $Settings }
        Cleanup = { Invoke-Cleanup -Config $Settings }
    }
    $script:Failures = 0
    foreach ($name in $sections.Keys) {
        Write-Host "`n$name" -ForegroundColor White
        try { & $sections[$name] } catch { $script:Failures++; Write-Result Warn "$name stopped: $($_.Exception.Message)" }
    }
    Write-Host ''
    Write-Result Info $(if ($script:Preview) { "$script:ChangeCount change(s) would be made. Nothing was changed." } else { "$script:ChangeCount change(s) made. Backup: $script:BackupPath" })
    if ($script:RestartNeeded -and -not $script:Preview) { Write-Result Info 'Restart Windows to finish turning Memory Integrity off.' }
}

function Show-Status {
    param($Hardware)
    Write-Host "CPU: $($Hardware.CpuName)`nGPU: $($Hardware.GpuNames -join ', ')`nType: $(if ($Hardware.IsLaptop) { 'laptop' } else { 'desktop' })   Build: $($Hardware.Build)"
    $scheme = Get-ActiveScheme
    Write-Host "Balanced plan active: $($scheme -eq $script:SchemeBalanced)"
    $rows = foreach ($item in $script:PowerCatalog) {
        $read = { param($side)
            $mode = Get-PowerMode $side
            $from = if ($mode -and (Test-ModeOverride -Mode $mode -Subgroup $item.Sub -Setting $item.Ids[0] -Side $side)) { $mode } else { $scheme }
            Get-PowerValue -Scheme $from -Subgroup $item.Sub -Setting $item.Ids[0] -Side $side }
        [pscustomobject]@{ Setting = $item.Label; Charger = (& $read 'AC'); Battery = $(if ($Hardware.IsLaptop) { & $read 'DC' }) }
    }
    $rows | Format-Table -AutoSize | Out-String | Write-Host
    $screen = & (Join-Path $PSScriptRoot 'src\Set-RefreshRate.ps1') -Query
    if ($screen) { Write-Host "Built-in screen: $($screen.Current) Hz (offers $($screen.Rates -join ', '))" }
    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    Write-Host "Automatic refresh rate: $(if ($task) { 'installed' } else { 'not installed' })"
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
    if ($dg) { Write-Host "Memory Integrity running: $($dg.SecurityServicesRunning -contains 2)" }
}

$hardware = Get-Hardware
Assert-Windows $hardware

$logging = $false
if (-not $script:Preview -and -not $Status) {
    New-Item -ItemType Directory -Force -Path $script:StateDir | Out-Null
    try { Start-Transcript -Path (Join-Path $script:StateDir 'last-run.log') -Force | Out-Null; $logging = $true } catch { Write-Verbose 'No transcript' }
}
$script:Failures = 0
try {
    if ($Status) { Show-Status $hardware }
    elseif ($Undo) { if (-not $script:Preview) { Assert-CanChange }; Invoke-Undo }
    elseif ($Config) { Invoke-Optimize -Hardware $hardware -Settings (Read-Config $Config) -AskAboutPlan $false }
    else { Show-Menu -Hardware $hardware -DefaultPath (Join-Path $PSScriptRoot 'config\default.json') }
}
catch { Write-Result Warn $_.Exception.Message; $script:Failures++ }
finally { if ($logging) { Stop-Transcript | Out-Null } }
if ($script:Failures) { exit 1 }
