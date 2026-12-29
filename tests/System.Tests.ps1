#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    . "$PSScriptRoot\Common.ps1"
    Mock Write-Host {}
    $script:Preview = $false
}

Describe 'Registry backup and undo' {
    BeforeEach {
        $script:StateDir = Join-Path $TestDrive ([guid]::NewGuid()); $script:BackupPath = Join-Path $script:StateDir 'backup.json'
        Initialize-Backup
        $script:Preview = $false
        $script:Key = "HKCU:\Software\Windows11OptimizerTest\$([guid]::NewGuid())"
        New-Item $script:Key -Force | Out-Null
        $script:AllowedRegistry = @($script:Key)
        Mock Get-ActiveScheme { 'x' }; Mock Set-ActiveScheme {}
    }
    AfterAll { Remove-Item 'HKCU:\Software\Windows11OptimizerTest' -Recurse -Force -ErrorAction SilentlyContinue }
    It 'restores numbers, text and binary, and removes values it created' {
        New-ItemProperty $script:Key -Name Num -Value 7 -PropertyType DWord | Out-Null
        New-ItemProperty $script:Key -Name Text -Value 'A=1;' -PropertyType String | Out-Null
        New-ItemProperty $script:Key -Name Bin -Value ([byte[]](2, 0, 9)) -PropertyType Binary | Out-Null
        Set-RegistryValue $script:Key 'Num' 1 'DWord' 'n'
        Set-RegistryValue $script:Key 'Text' 'B' 'String' 't'
        Set-RegistryValue $script:Key 'Bin' ([byte[]](3, 1, 1)) 'Binary' 'b'
        Set-RegistryValue $script:Key 'New' 5 'DWord' 'x'
        (Get-Item $script:Key).GetValue('Num') | Should -Be 1
        Invoke-Undo
        $k = Get-Item $script:Key
        $k.GetValue('Num') | Should -Be 7
        $k.GetValue('Text') | Should -Be 'A=1;'
        $k.GetValue('Bin') -join ',' | Should -Be '2,0,9'
        $k.GetValueKind('Bin') | Should -Be 'Binary'
        $k.Property | Should -Not -Contain 'New'
    }
    It 'refuses to restore a registry path it never writes to' {
        { Restore-Entry ([pscustomobject]@{ Id = 'x'; Kind = 'Registry'; Path = 'HKLM:\SOFTWARE\Other'; Name = 'a'; Existed = $true; Value = 1; Type = 'DWord' }) } | Should -Throw '*unexpected registry path*'
    }
}

Describe 'Gaming and cleanup' {
    It 'keeps other DirectX settings when merging' {
        Merge-DirectXSetting 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=0;' 'SwapEffectUpgradeEnable' '1' | Should -Be 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=1;'
        Merge-DirectXSetting '' 'GpuPreference' '2' | Should -Be 'GpuPreference=2;'
    }
    It 'never changes Windows services' {
        Test-ServiceAllowed 'C:\WINDOWS\system32\svchost.exe -k x' | Should -BeFalse
        Test-ServiceAllowed '"C:\ProgramData\Microsoft\Windows Defender\Platform\MsMpEng.exe"' | Should -BeFalse
        Test-ServiceAllowed '' | Should -BeFalse
        Test-ServiceAllowed '"C:\Program Files\App\service.exe"' | Should -BeTrue
    }
    It 'refuses to remove apps that are not on the list' {
        Mock Get-AppxPackage {}
        Remove-StoreApps @('Microsoft.WindowsStore')
        Should -Invoke Get-AppxPackage -Times 0
    }
    It 'picks only old, non-personal temp files and does not follow links' {
        $t = Join-Path $TestDrive 'temp'; $outside = Join-Path $TestDrive 'outside'
        New-Item -ItemType Directory "$t\claude", "$t\sub", $outside -Force | Out-Null
        foreach ($f in "$t\old.tmp", "$t\new.tmp", "$t\sub\old.pdf", "$t\claude\old.tmp", "$outside\old.tmp") { Set-Content $f 'x' }
        foreach ($f in "$t\old.tmp", "$t\sub\old.pdf", "$t\claude\old.tmp", "$outside\old.tmp") { $i = Get-Item $f; $i.CreationTime = $i.LastWriteTime = (Get-Date).AddDays(-30) }
        New-Item -ItemType Junction -Path "$t\link" -Target $outside | Out-Null
        $r = Get-OldTempFiles -Root $t -Days 7
        @($r.Delete.Name) | Should -Be @('old.tmp')
        @($r.Personal.Name) | Should -Be @('old.pdf')
        (Get-Item "$t\link").Delete()
    }
}
