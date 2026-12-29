# Loaded by every test file.
$root = Split-Path $PSScriptRoot
foreach ($f in 'System', 'Backup', 'Power', 'Gaming', 'Display', 'Cleanup', 'Config') { . "$root\src\$f.ps1" }
. "$root\src\Set-RefreshRate.ps1"
function New-TestHardware { param([hashtable]$With = @{})
    $h = @{ Build = 26300; ProductType = 1; IsLaptop = $true; IsArm = $false; CpuName = 'Test'; GpuNames = @('A', 'B'); CanHibernate = $true }
    foreach ($k in $With.Keys) { $h[$k] = $With[$k] }
    [pscustomobject]$h
}
function Get-TestConfig { Read-Config "$root\config\default.json" }
