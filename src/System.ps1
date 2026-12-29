# Hardware detection, Windows power API access, and output helpers.

$script:SchemeBalanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:ModeBestPerformance = 'ded574b5-45a0-4f42-8737-46345c09c238'
$script:ModeBestEfficiency = '961cc777-2547-4f9d-8174-7d86181b8a7a'
$script:MinimumBuild = 26100
$script:TestedBuild = 26300

if (-not ('W11Opt.Power' -as [type])) {
    Add-Type -Namespace W11Opt -Name Power -MemberDefinition @'
[DllImport("powrprof.dll")] public static extern uint PowerReadACValueIndex(IntPtr r, ref Guid s, ref Guid g, ref Guid p, out uint v);
[DllImport("powrprof.dll")] public static extern uint PowerReadDCValueIndex(IntPtr r, ref Guid s, ref Guid g, ref Guid p, out uint v);
[DllImport("powrprof.dll")] public static extern uint PowerWriteACValueIndex(IntPtr r, ref Guid s, ref Guid g, ref Guid p, uint v);
[DllImport("powrprof.dll")] public static extern uint PowerWriteDCValueIndex(IntPtr r, ref Guid s, ref Guid g, ref Guid p, uint v);
[DllImport("powrprof.dll")] public static extern uint PowerSetActiveScheme(IntPtr r, ref Guid s);
[DllImport("powrprof.dll")] public static extern uint PowerGetActiveScheme(IntPtr r, out IntPtr s);
[DllImport("powrprof.dll")] public static extern uint PowerGetUserConfiguredACPowerMode(out Guid g);
[DllImport("powrprof.dll")] public static extern uint PowerGetUserConfiguredDCPowerMode(out Guid g);
[DllImport("powrprof.dll")] public static extern uint PowerSetUserConfiguredACPowerMode(ref Guid g);
[DllImport("powrprof.dll")] public static extern uint PowerSetUserConfiguredDCPowerMode(ref Guid g);
[DllImport("powrprof.dll")] public static extern byte GetPwrCapabilities([Out] byte[] c);
[DllImport("kernel32.dll")] public static extern IntPtr LocalFree(IntPtr p);
'@
}

function Write-Result {
    param([ValidateSet('Change', 'Same', 'Skip', 'Warn', 'Info')][string]$Kind, [string]$Text)
    $color = @{ Change = 'Green'; Same = 'DarkGray'; Skip = 'Yellow'; Warn = 'Red'; Info = 'Cyan' }[$Kind]
    $label = @{ Change = $(if ($script:Preview) { 'WOULD CHANGE' } else { 'CHANGED' }); Same = 'OK ALREADY'; Skip = 'SKIPPED'; Warn = 'WARNING'; Info = 'INFO' }[$Kind]
    Write-Host ('{0,-13} {1}' -f $label, $Text) -ForegroundColor $color
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-OnBattery {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline'
}

function Test-SupportedWindows {
    # Returns 'Supported', 'Untested' or 'Unsupported'. ProductType 1 is a client edition; anything else is Server.
    param([int]$Build, [int]$ProductType)
    if ($ProductType -ne 1 -or $Build -lt $script:MinimumBuild) { return 'Unsupported' }
    if ($Build -eq $script:TestedBuild) { return 'Supported' }
    'Untested'
}

function Get-Hardware {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = @(Get-CimInstance Win32_Processor)[0]
    $battery = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
    $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -like 'PCI\*' })
    $caps = New-Object byte[] 76
    [void][W11Opt.Power]::GetPwrCapabilities($caps)
    [pscustomobject]@{
        Build        = [int]$os.BuildNumber
        ProductType  = [int]$os.ProductType
        # 2 = mobile, 8 = tablet. A desktop on a UPS also reports a battery, so both checks are needed.
        IsLaptop     = ($battery.Count -gt 0) -and ($cs.PCSystemType -eq 2 -or $cs.PCSystemTypeEx -eq 8)
        IsArm        = $cpu.Architecture -in 5, 12
        CpuName      = "$($cpu.Name)".Trim()
        GpuNames     = @($gpus | ForEach-Object { $_.Name })
        CanHibernate = $caps[6] -ne 0 -and $caps[8] -ne 0
    }
}

function Get-ActiveScheme {
    $ptr = [IntPtr]::Zero
    if ([W11Opt.Power]::PowerGetActiveScheme([IntPtr]::Zero, [ref]$ptr) -ne 0) { throw 'Could not read the active power plan.' }
    try { ([Runtime.InteropServices.Marshal]::PtrToStructure($ptr, [type][guid])).ToString() }
    finally { [void][W11Opt.Power]::LocalFree($ptr) }
}

function Set-ActiveScheme {
    param([string]$Scheme)
    $g = [guid]$Scheme
    $rc = [W11Opt.Power]::PowerSetActiveScheme([IntPtr]::Zero, [ref]$g)
    if ($rc -ne 0) { throw "Could not activate power plan $Scheme (error $rc)." }
}

function Get-PowerValue {
    # Returns $null when this PC does not have the setting.
    param([string]$Scheme, [string]$Subgroup, [string]$Setting, [ValidateSet('AC', 'DC')][string]$Side)
    $s = [guid]$Scheme; $g = [guid]$Subgroup; $p = [guid]$Setting; [uint32]$v = 0
    $rc = if ($Side -eq 'AC') { [W11Opt.Power]::PowerReadACValueIndex([IntPtr]::Zero, [ref]$s, [ref]$g, [ref]$p, [ref]$v) }
    else { [W11Opt.Power]::PowerReadDCValueIndex([IntPtr]::Zero, [ref]$s, [ref]$g, [ref]$p, [ref]$v) }
    if ($rc -eq 0) { [long]$v } else { $null }
}

function Set-PowerValue {
    param([string]$Scheme, [string]$Subgroup, [string]$Setting, [ValidateSet('AC', 'DC')][string]$Side, [long]$Value)
    $s = [guid]$Scheme; $g = [guid]$Subgroup; $p = [guid]$Setting
    $rc = if ($Side -eq 'AC') { [W11Opt.Power]::PowerWriteACValueIndex([IntPtr]::Zero, [ref]$s, [ref]$g, [ref]$p, [uint32]$Value) }
    else { [W11Opt.Power]::PowerWriteDCValueIndex([IntPtr]::Zero, [ref]$s, [ref]$g, [ref]$p, [uint32]$Value) }
    if ($rc -ne 0) { throw "Windows refused power setting $Setting ($Side), error $rc." }
}

function Get-PowerMode {
    param([ValidateSet('AC', 'DC')][string]$Side)
    $g = [guid]::Empty
    $rc = if ($Side -eq 'AC') { [W11Opt.Power]::PowerGetUserConfiguredACPowerMode([ref]$g) } else { [W11Opt.Power]::PowerGetUserConfiguredDCPowerMode([ref]$g) }
    if ($rc -eq 0) { $g.ToString() } else { $null }
}

function Set-PowerMode {
    param([ValidateSet('AC', 'DC')][string]$Side, [string]$Mode)
    $g = [guid]$Mode
    $rc = if ($Side -eq 'AC') { [W11Opt.Power]::PowerSetUserConfiguredACPowerMode([ref]$g) } else { [W11Opt.Power]::PowerSetUserConfiguredDCPowerMode([ref]$g) }
    if ($rc -ne 0) { throw "Windows refused the power mode change ($Side), error $rc." }
}

function Test-ModeOverride {
    # True when a power mode carries its own value for a setting, which then beats the plan's value.
    param([string]$Mode, [string]$Subgroup, [string]$Setting, [ValidateSet('AC', 'DC')][string]$Side)
    $key = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\$Subgroup\$Setting\DefaultPowerSchemeValues\$Mode"
    if (-not (Test-Path -LiteralPath $key)) { return $false }
    $names = (Get-Item -LiteralPath $key).Property
    [bool]($names -contains "Prov${Side}SettingIndex" -or $names -contains "${Side}SettingIndex")
}

function Test-PowerPolicy {
    param([string]$Setting)
    Test-Path -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\$Setting"
}
