# Records original values before the first change, and restores them.

$script:StateDir = Join-Path $env:LOCALAPPDATA 'Windows11Optimizer'
$script:BackupPath = Join-Path $script:StateDir 'backup.json'
$script:Backup = $null
$script:ChangeCount = 0

# Undo runs as administrator, so it only accepts registry locations this tool writes to.
$script:AllowedRegistry = @(
    'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
    'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
    'HKCU:\System\GameConfigStore'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'
)

function Read-Backup {
    if (-not (Test-Path -LiteralPath $script:BackupPath)) { return $null }
    $b = Get-Content -LiteralPath $script:BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $b.Entries = @($b.Entries)
    $b
}

function Save-Backup {
    $tmp = "$script:BackupPath.tmp"
    $script:Backup | ConvertTo-Json -Depth 6 | Out-File -LiteralPath $tmp -Encoding utf8
    Move-Item -LiteralPath $tmp -Destination $script:BackupPath -Force
}

function Initialize-Backup {
    New-Item -ItemType Directory -Force -Path $script:StateDir | Out-Null
    $script:Backup = Read-Backup
    if (-not $script:Backup) {
        $script:Backup = [pscustomobject]@{ Version = 1; Created = (Get-Date).ToString('s'); Entries = @() }
        Save-Backup
    }
    if (-not (Read-Backup)) { throw 'The backup file could not be written, so nothing was changed.' }
}

function Add-BackupEntry {
    # Only the first value seen is kept, so running the tool twice never overwrites the originals.
    param([string]$Id, [string]$Kind, [hashtable]$Data)
    if (@($script:Backup.Entries | Where-Object { $_.Id -eq $Id }).Count) { return }
    $entry = [pscustomobject](@{ Id = $Id; Kind = $Kind } + $Data)
    $script:Backup.Entries = @($script:Backup.Entries) + $entry
    Save-Backup
}

function Set-RegistryValue {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord', [string]$Label)
    $old = $null; $oldType = $null
    if (Test-Path -LiteralPath $Path) {
        $key = Get-Item -LiteralPath $Path
        if ($key.Property -contains $Name) { $old = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames'); $oldType = "$($key.GetValueKind($Name))" }
    }
    if ($null -ne $old -and (@($old) -join ',') -eq (@($Value) -join ',')) { Write-Result Same $Label; return }
    if (-not $script:Preview) {
        Add-BackupEntry -Id "reg|$Path|$Name" -Kind 'Registry' -Data @{ Path = $Path; Name = $Name; Existed = ($null -ne $oldType); Value = $old; Type = $oldType }
        if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    }
    $script:ChangeCount++
    Write-Result Change $Label
}

function New-RestorePointSafe {
    # Windows makes at most one restore point per day by default, so a recent one counts.
    $recent = { @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object {
                [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime) -gt (Get-Date).AddHours(-24) }).Count -gt 0 }
    try { Checkpoint-Computer -Description 'Before Windows 11 Optimizer' -RestorePointType MODIFY_SETTINGS -WarningAction SilentlyContinue -ErrorAction Stop }
    catch { Write-Result Warn "Restore point: $($_.Exception.Message)" }
    [bool](& $recent)
}

function Restore-Entry {
    param($Entry)
    switch ($Entry.Kind) {
        'Power' { Set-PowerValue -Scheme $Entry.Scheme -Subgroup $Entry.Subgroup -Setting $Entry.Setting -Side $Entry.Side -Value $Entry.Value }
        'PowerMode' { Set-PowerMode -Side $Entry.Side -Mode $Entry.Value }
        'Scheme' { Set-ActiveScheme -Scheme $Entry.Value }
        'Registry' {
            if ($script:AllowedRegistry -notcontains $Entry.Path) { throw "Backup lists an unexpected registry path: $($Entry.Path)" }
            if ($Entry.Existed) {
                $value = if ($Entry.Type -eq 'Binary') { [byte[]]@($Entry.Value) } else { $Entry.Value }
                New-ItemProperty -LiteralPath $Entry.Path -Name $Entry.Name -Value $value -PropertyType $Entry.Type -Force | Out-Null
            }
            elseif (Test-Path -LiteralPath $Entry.Path) { Remove-ItemProperty -LiteralPath $Entry.Path -Name $Entry.Name -ErrorAction SilentlyContinue }
        }
        'Service' {
            if (Get-Service -Name $Entry.Name -ErrorAction SilentlyContinue) { Set-Service -Name $Entry.Name -StartupType $Entry.Value }
        }
        'RefreshTask' { Uninstall-RefreshTask -Hz $Entry.Value }
        'App' { Write-Result Info "Reinstall from the Microsoft Store if you want it back: $($Entry.Name)"; return }
        default { throw "Unknown backup entry: $($Entry.Kind)" }
    }
    Write-Result Change "Restored $($Entry.Id)"
}

function Invoke-Undo {
    $script:Backup = Read-Backup
    if (-not $script:Backup -or -not $script:Backup.Entries.Count) { Write-Result Info 'There is nothing to undo.'; return }
    $entries = @($script:Backup.Entries); [array]::Reverse($entries)
    if ($script:Preview) { foreach ($e in $entries) { Write-Result Change "Restore $($e.Id)" }; return }
    $failed = @()
    foreach ($e in $entries) {
        try { Restore-Entry $e } catch { $failed += $e; Write-Result Warn "$($e.Id): $($_.Exception.Message)" }
    }
    # Re-apply the active plan so restored values take effect immediately.
    Set-ActiveScheme (Get-ActiveScheme)
    if ($failed.Count) {
        [array]::Reverse($failed); $script:Backup.Entries = $failed; Save-Backup
        Write-Result Warn "$($failed.Count) item(s) could not be restored. They are still in the backup, so you can run undo again."
    }
    else {
        Move-Item -LiteralPath $script:BackupPath -Destination (Join-Path $script:StateDir "backup-undone-$(Get-Date -Format yyyyMMdd-HHmmss).json")
        Write-Result Info 'Everything was restored. Restart Windows if Memory Integrity was changed.'
    }
}
