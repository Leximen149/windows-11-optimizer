#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    . "$PSScriptRoot\Common.ps1"
    Mock Write-Host {}
    $script:Preview = $false
}

Describe 'Applying power settings' {
    BeforeEach {
        $script:StateDir = Join-Path $TestDrive ([guid]::NewGuid()); $script:BackupPath = Join-Path $script:StateDir 'backup.json'
        Initialize-Backup
        $script:Store = @{}; $script:Written = @(); $script:ChangeCount = 0; $script:Preview = $false
        Mock Get-ActiveScheme { $script:SchemeBalanced }
        Mock Set-ActiveScheme {}
        Mock Get-PowerMode { if ($Side -eq 'AC') { $script:ModeBestPerformance } else { $script:ModeBestEfficiency } }
        Mock Set-PowerMode {}
        Mock Test-PowerPolicy { $false }
        Mock Test-ModeOverride { $false }
        Mock Get-PowerValue { $k = "$Scheme|$Setting|$Side"; if ($script:Store.ContainsKey($k)) { $script:Store[$k] } else { [long]42 } }
        Mock Set-PowerValue { $script:Store["$Scheme|$Setting|$Side"] = $Value; $script:Written += "$Scheme|$Setting|$Side" }
    }
    It 'writes to the power mode as well when the mode overrides the plan' {
        Mock Test-ModeOverride { $true }
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        ($script:Written | Where-Object { $_ -like "$script:ModeBestEfficiency*" }) | Should -Not -BeNullOrEmpty
        ($script:Written | Where-Object { $_ -like "$script:ModeBestPerformance*|DC" }) | Should -BeNullOrEmpty
    }
    It 'changes nothing on a second run' {
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        $script:ChangeCount = 0; $script:Written = @()
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        $script:ChangeCount | Should -Be 0
        $script:Written.Count | Should -Be 0
    }
    It 'writes nothing in preview' {
        $script:Preview = $true
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        Should -Invoke Set-PowerValue -Times 0
        Should -Invoke Set-ActiveScheme -Times 0
        $script:Backup.Entries.Count | Should -Be 0
    }
    It 'skips settings the PC lacks' {
        Mock Get-PowerValue { $null }
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        Should -Invoke Set-PowerValue -Times 0
    }
    It 'skips settings managed by policy' {
        Mock Test-PowerPolicy { $true }
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        Should -Invoke Set-PowerValue -Times 0
    }
    It 'leaves another power plan alone without permission' {
        Mock Get-ActiveScheme { 'a1841308-3541-4fab-bc81-f71556f20b4a' }
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        Should -Invoke Set-ActiveScheme -Times 0
        Should -Invoke Set-PowerValue -Times 0
    }
    It 'undo restores the original values, even after two runs with different settings' {
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        $cfg = Get-TestConfig; $cfg.power.battery.brightness = 30
        Invoke-PowerTuning (New-TestHardware) $cfg $false
        Invoke-Undo
        @($script:Store.Values | Where-Object { $_ -ne 42 }).Count | Should -Be 0
        Test-Path $script:BackupPath | Should -BeFalse
    }
    It 'keeps entries that failed to restore' {
        Invoke-PowerTuning (New-TestHardware) (Get-TestConfig) $false
        Mock Set-PowerValue { throw 'refused' }
        Invoke-Undo
        (Read-Backup).Entries.Count | Should -BeGreaterThan 0
    }
}
