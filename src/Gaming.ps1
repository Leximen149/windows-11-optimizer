# Gaming options, including the optional Memory Integrity change.

function Merge-DirectXSetting {
    # The value is a "Name=1;Other=0;" list that Windows shares between features, so the other entries are kept.
    param([string]$Current, [string]$Name, [string]$Value)
    $parts = @("$Current".Split(';') | Where-Object { $_ -and $_ -notlike "$Name=*" })
    (($parts + "$Name=$Value") -join ';') + ';'
}

function Get-DirectXPreference {
    param([string]$Name)
    $key = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    if (Test-Path -LiteralPath $key) { [string](Get-Item -LiteralPath $key).GetValue($Name) } else { '' }
}

function Invoke-GamingTuning {
    param($Hardware, $Config)
    $dx = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    if ($Config.gaming.windowedOptimizations) {
        $name = 'DirectXUserGlobalSettings'
        Set-RegistryValue -Path $dx -Name $name -Type String -Label 'Optimizations for windowed games: on' -Value (Merge-DirectXSetting (Get-DirectXPreference $name) 'SwapEffectUpgradeEnable' '1')
    }
    if ($Config.gaming.disableBackgroundRecording) {
        $dvr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
        Set-RegistryValue -Path $dvr -Name 'AppCaptureEnabled' -Value 0 -Label 'Game Bar capture: off'
        Set-RegistryValue -Path $dvr -Name 'HistoricalCaptureEnabled' -Value 0 -Label 'Game Bar background recording: off'
        Set-RegistryValue -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0 -Label 'Game DVR: off'
    }
    foreach ($game in @($Config.gaming.fastGpuApps | Where-Object { $_ })) {
        $path = [Environment]::ExpandEnvironmentVariables($game)
        if ($Hardware.GpuNames.Count -lt 2) { Write-Result Skip 'Fast GPU choice - this PC has one GPU'; break }
        if (-not (Test-Path -LiteralPath $path)) { Write-Result Skip "Fast GPU for $path - file not found"; continue }
        Set-RegistryValue -Path $dx -Name $path -Type String -Label "Fast GPU for $(Split-Path $path -Leaf)" -Value (Merge-DirectXSetting (Get-DirectXPreference $path) 'GpuPreference' '2')
    }
    if ($Config.gaming.disableMemoryIntegrity) { Disable-MemoryIntegrity }
}

function Disable-MemoryIntegrity {
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeviceGuard') { Write-Result Skip 'Memory Integrity - managed by your organization'; return }
    $locked = if (Test-Path -LiteralPath $key) { (Get-Item -LiteralPath $key).GetValue('Locked') }
    if ($locked -eq 1) { Write-Result Skip 'Memory Integrity - locked by firmware'; return }
    $before = $script:ChangeCount
    Set-RegistryValue -Path $key -Name 'Enabled' -Value 0 -Label 'Memory Integrity: off after restart (weaker protection against malicious drivers)'
    if ($script:ChangeCount -gt $before) { $script:RestartNeeded = $true }
}
