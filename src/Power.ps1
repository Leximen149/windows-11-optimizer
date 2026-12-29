# Charger and battery tuning on the Balanced plan and the power modes layered over it.

$script:Cpu = '54533251-82be-4824-96c1-47b60b740d00'

# Config name, label, subgroup, setting(s), and whether it is CPU tuning (skipped on ARM).
# Extra setting IDs cover the second and third core types in hybrid CPUs.
$script:PowerCatalog = @(
    @{ Key = 'turbo'; Label = 'CPU turbo mode'; Sub = $script:Cpu; Ids = @('be337238-0d82-4146-a960-4f3749d470c7'); Cpu = $true; Min = 0; Max = 6 }
    @{ Key = 'energyPreference'; Label = 'CPU energy preference'; Sub = $script:Cpu; Ids = @('36687f9e-e3a5-4dbf-b1dc-15eb381c6863', '36687f9e-e3a5-4dbf-b1dc-15eb381c6864', '36687f9e-e3a5-4dbf-b1dc-15eb381c6865'); Cpu = $true; Min = 0; Max = 100 }
    @{ Key = 'minCpuPercent'; Label = 'Minimum CPU state'; Sub = $script:Cpu; Ids = @('893dee8e-2bef-41e0-89c6-b55d0929964c', '893dee8e-2bef-41e0-89c6-b55d0929964d', '893dee8e-2bef-41e0-89c6-b55d0929964e'); Cpu = $true; Min = 0; Max = 100 }
    @{ Key = 'maxCpuPercent'; Label = 'Maximum CPU state'; Sub = $script:Cpu; Ids = @('bc5038f7-23e0-4960-96da-33abaf5935ec', 'bc5038f7-23e0-4960-96da-33abaf5935ed', 'bc5038f7-23e0-4960-96da-33abaf5935ee'); Cpu = $true; Min = 30; Max = 100 }
    @{ Key = 'pciePowerSaving'; Label = 'PCI Express power saving'; Sub = '501a4d13-42af-4429-9fd1-a8218c268e20'; Ids = @('ee12f906-d277-404b-b6da-e5fa1a576df5'); Min = 0; Max = 2 }
    @{ Key = 'intelGraphics'; Label = 'Intel graphics plan'; Sub = '44f3beca-a7c0-460e-9df2-bb8b99e0cba6'; Ids = @('3619c3f2-afb2-4afc-b0e9-e7fef372de36'); Min = 0; Max = 2 }
    @{ Key = 'wifiPowerSaving'; Label = 'Wi-Fi power saving'; Sub = '19cbb8fa-5279-450e-9fac-8a3d5fedd0c1'; Ids = @('12bbebe6-58d6-4636-95bb-3217ef867c1a'); Min = 0; Max = 3 }
    @{ Key = 'screenOffSeconds'; Label = 'Screen off after (seconds)'; Sub = '7516b95f-f776-4464-8c53-06167f40cc99'; Ids = @('3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'); Min = 0; Max = 86400 }
    @{ Key = 'sleepSeconds'; Label = 'Sleep after (seconds, 0 = never)'; Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Ids = @('29f6c1db-86da-48c5-9fdb-f2b67b1f44da'); Min = 0; Max = 86400 }
    @{ Key = 'hibernateSeconds'; Label = 'Hibernate after (seconds, 0 = never)'; Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Ids = @('9d7815a6-7ee4-497e-8888-515a05f02364'); Min = 0; Max = 604800 }
    @{ Key = 'energySaverBelowPercent'; Label = 'Energy Saver below battery %'; Sub = 'de830923-a562-41af-a086-e3a2c6bad2da'; Ids = @('e69653ca-cf7f-4f05-aa73-cb833fa90ad4'); Min = 0; Max = 100 }
    @{ Key = 'energySaverBrightness'; Label = 'Energy Saver brightness scale'; Sub = 'de830923-a562-41af-a086-e3a2c6bad2da'; Ids = @('13d09884-f74e-474a-a852-b6bde8ad03a8'); Min = 10; Max = 100 }
    # Unused by default: with Energy Saver on, Windows rewrites a fixed brightness when the power source changes.
    # The Energy Saver scale above dims reliably and leaves the normal brightness alone.
    @{ Key = 'brightness'; Label = 'Screen brightness'; Sub = '7516b95f-f776-4464-8c53-06167f40cc99'; Ids = @('aded5e82-b909-4619-9949-f5d71dac0bcb'); Min = 10; Max = 100 }
)

function Get-PowerPlanChanges {
    # Pure planning step: decides what to set from the hardware and config, touching nothing.
    param($Hardware, $Config)
    $sides = @(@{ Side = 'AC'; Name = 'charger'; Settings = $Config.power.charger })
    if ($Hardware.IsLaptop) { $sides += @{ Side = 'DC'; Name = 'battery'; Settings = $Config.power.battery } }
    foreach ($s in $sides) {
        foreach ($item in $script:PowerCatalog) {
            $value = $s.Settings.($item.Key)
            if ($null -eq $value) { continue }
            if ($Hardware.IsArm -and $item.Cpu) { continue }
            if ($item.Key -eq 'hibernateSeconds' -and -not $Hardware.CanHibernate) { continue }
            for ($i = 0; $i -lt $item.Ids.Count; $i++) {
                [pscustomobject]@{ Label = "$($item.Label) on $($s.Name)"; Side = $s.Side; Subgroup = $item.Sub; Setting = $item.Ids[$i]; Value = [long]$value; Primary = ($i -eq 0) }
            }
        }
    }
}

function Set-PowerValueTracked {
    param([string]$Scheme, $Change, [string]$Suffix = '')
    $label = "$($Change.Label)$Suffix"
    $old = Get-PowerValue -Scheme $Scheme -Subgroup $Change.Subgroup -Setting $Change.Setting -Side $Change.Side
    if ($null -eq $old) { if ($Change.Primary) { Write-Result Skip "$label - this PC does not have the setting" }; return }
    if ($old -eq $Change.Value) { if ($Change.Primary) { Write-Result Same "${label}: $old" }; return }
    if (-not $script:Preview) {
        Add-BackupEntry -Id "power|$Scheme|$($Change.Setting)|$($Change.Side)" -Kind 'Power' -Data @{ Scheme = $Scheme; Subgroup = $Change.Subgroup; Setting = $Change.Setting; Side = $Change.Side; Value = $old }
        Set-PowerValue -Scheme $Scheme -Subgroup $Change.Subgroup -Setting $Change.Setting -Side $Change.Side -Value $Change.Value
        $now = Get-PowerValue -Scheme $Scheme -Subgroup $Change.Subgroup -Setting $Change.Setting -Side $Change.Side
        if ($now -ne $Change.Value) { Write-Result Warn "$label did not stick: wanted $($Change.Value), Windows reports $now"; return }
    }
    $script:ChangeCount++
    if ($Change.Primary) { Write-Result Change "${label}: $old -> $($Change.Value)" }
}

function Invoke-PowerTuning {
    param($Hardware, $Config, [bool]$AllowPlanSwitch)
    if (-not $Config.power.enabled) { return }
    if ($Hardware.IsArm) { Write-Result Skip 'CPU tuning - not used on ARM processors' }
    $active = Get-ActiveScheme
    if ($active -ne $script:SchemeBalanced) {
        if (-not $AllowPlanSwitch) { Write-Result Skip 'Power tuning - the active plan is not Balanced. Allow the switch to use it.'; return }
        if (-not $script:Preview) {
            Add-BackupEntry -Id 'scheme' -Kind 'Scheme' -Data @{ Value = $active }
            Set-ActiveScheme $script:SchemeBalanced
        }
        $script:ChangeCount++; Write-Result Change 'Power plan: switched to Balanced'
    }

    $modes = @{ AC = $script:ModeBestPerformance }
    if ($Hardware.IsLaptop) { $modes.DC = $script:ModeBestEfficiency }
    foreach ($side in 'AC', 'DC') {
        if (-not $modes[$side]) { continue }
        $name = @{ AC = 'Best performance on charger'; DC = 'Best power efficiency on battery' }[$side]
        $old = Get-PowerMode $side
        if (-not $old) { Write-Result Skip "Power mode: $name - not available"; continue }
        if ($old -eq $modes[$side]) { Write-Result Same "Power mode: $name"; continue }
        if (-not $script:Preview) {
            Add-BackupEntry -Id "mode|$side" -Kind 'PowerMode' -Data @{ Side = $side; Value = $old }
            Set-PowerMode -Side $side -Mode $modes[$side]
        }
        $script:ChangeCount++; Write-Result Change "Power mode: $name"
    }

    foreach ($change in @(Get-PowerPlanChanges -Hardware $Hardware -Config $Config)) {
        if (Test-PowerPolicy $change.Setting) { if ($change.Primary) { Write-Result Skip "$($change.Label) - managed by your organization" }; continue }
        Set-PowerValueTracked -Scheme $script:SchemeBalanced -Change $change
        # A power mode with its own value wins over the plan, so it needs the same value.
        if (Test-ModeOverride -Mode $modes[$change.Side] -Subgroup $change.Subgroup -Setting $change.Setting -Side $change.Side) {
            Set-PowerValueTracked -Scheme $modes[$change.Side] -Change $change -Suffix ' (power mode)'
        }
    }
    if (-not $script:Preview) { Set-ActiveScheme $script:SchemeBalanced }
}
