#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    . "$PSScriptRoot\Common.ps1"
    Mock Write-Host {}
    $script:Preview = $false
}

Describe 'Windows version check' {
    It 'build <Build>, product type <Type> is <Expected>' -ForEach @(
        @{ Build = 26300; Type = 1; Expected = 'Supported' }
        @{ Build = 26100; Type = 1; Expected = 'Untested' }
        @{ Build = 26200; Type = 1; Expected = 'Untested' }
        @{ Build = 19045; Type = 1; Expected = 'Unsupported' }
        @{ Build = 22631; Type = 1; Expected = 'Unsupported' }
        @{ Build = 26300; Type = 3; Expected = 'Unsupported' }
    ) { Test-SupportedWindows -Build $Build -ProductType $Type | Should -Be $Expected }
}

Describe 'Power planning' {
    It 'gives a laptop both charger and battery settings' {
        $c = @(Get-PowerPlanChanges (New-TestHardware) (Get-TestConfig))
        ($c | Where-Object Side -EQ 'AC').Count | Should -BeGreaterThan 0
        ($c | Where-Object { $_.Side -eq 'DC' -and $_.Label -like 'CPU turbo*' }).Value | Should -Be 0
    }
    It 'gives a desktop charger settings only' {
        (@(Get-PowerPlanChanges (New-TestHardware @{ IsLaptop = $false }) (Get-TestConfig)) | Where-Object Side -EQ 'DC') | Should -BeNullOrEmpty
    }
    It 'skips CPU tuning on ARM but keeps the rest' {
        $c = @(Get-PowerPlanChanges (New-TestHardware @{ IsArm = $true }) (Get-TestConfig))
        ($c | Where-Object Label -Like '*CPU*') | Should -BeNullOrEmpty
        ($c | Where-Object Label -Like 'Sleep*') | Should -Not -BeNullOrEmpty
    }
    It 'covers every core type in hybrid CPUs' {
        @(Get-PowerPlanChanges (New-TestHardware) (Get-TestConfig) | Where-Object { $_.Label -like 'CPU energy*' -and $_.Side -eq 'AC' }).Count | Should -Be 3
    }
    It 'skips hibernation when the PC cannot hibernate' {
        (Get-PowerPlanChanges (New-TestHardware @{ CanHibernate = $false }) (Get-TestConfig) | Where-Object Label -Like 'Hibernate*') | Should -BeNullOrEmpty
    }
    It 'leaves settings that are null alone' {
        (Get-PowerPlanChanges (New-TestHardware) (Get-TestConfig) | Where-Object Label -EQ 'Minimum CPU state on charger') | Should -BeNullOrEmpty
    }
    It 'sets brightness after the Energy Saver scale, which can overwrite it' {
        $cfg = Get-TestConfig; $cfg.power.battery.brightness = 50
        $labels = @(Get-PowerPlanChanges (New-TestHardware) $cfg | Where-Object Side -EQ 'DC').Label
        [array]::IndexOf($labels, 'Screen brightness on battery') | Should -BeGreaterThan ([array]::IndexOf($labels, 'Energy Saver brightness scale on battery'))
    }
    It 'dims through Energy Saver by default and leaves the normal brightness alone' {
        $c = @(Get-PowerPlanChanges (New-TestHardware) (Get-TestConfig))
        ($c | Where-Object Label -Like 'Screen brightness*') | Should -BeNullOrEmpty
        ($c | Where-Object Label -EQ 'Energy Saver brightness scale on battery').Value | Should -Be 50
    }
    It 'accepts 100% minimum CPU state' {
        $cfg = Get-TestConfig; $cfg.power.charger.minCpuPercent = 100
        (Get-PowerPlanChanges (New-TestHardware) $cfg | Where-Object { $_.Label -eq 'Minimum CPU state on charger' -and $_.Primary }).Value | Should -Be 100
    }
}

Describe 'Settings file' {
    It 'accepts the defaults, which leave risky options off' {
        $c = Get-TestConfig
        $c.gaming.disableMemoryIntegrity | Should -BeFalse
        $c.cleanup.clearTempFiles | Should -BeFalse
        @($c.cleanup.removeApps).Count | Should -Be 0
    }
    It 'reports typos, bad types and out-of-range numbers' {
        $c = Get-TestConfig
        $c.gaming | Add-Member disableMemoryIntegerity $true
        $c.power.battery.brightness = 0
        $c.power.charger.turbo = 'fast'
        $c.display.switchRefreshRate = 'no'
        @(Test-Config $c).Count | Should -Be 4
    }
}

Describe 'Refresh rate choice' {
    It '<Rates> charger=<Ac> gives <Expected>' -ForEach @(
        @{ Rates = 60, 240; Ac = $true; Expected = 240 }
        @{ Rates = 60, 240; Ac = $false; Expected = 60 }
        @{ Rates = 59, 60, 165; Ac = $false; Expected = 60 }
        @{ Rates = 48, 120; Ac = $false; Expected = 48 }
    ) { Select-RefreshRate -Rates $Rates -OnCharger $Ac -BatteryHz 60 -Hz 0 | Should -Be $Expected }
    It 'builds a valid task that runs on battery without admin rights' {
        $x = [xml](New-RefreshTaskXml -UserSid 'S-1-5-21-1' -ScriptPath 'C:\Users\A & B\x.ps1' -BatteryHz 60)
        $x.Task.Settings.DisallowStartIfOnBatteries | Should -Be 'false'
        $x.Task.Principals.Principal.RunLevel | Should -Be 'LeastPrivilege'
        $x.Task.Actions.Exec.Arguments | Should -BeLike '*"C:\Users\A & B\x.ps1" -BatteryHz 60'
        ([xml]$x.Task.Triggers.EventTrigger.Subscription).QueryList | Should -Not -BeNullOrEmpty
    }
}
