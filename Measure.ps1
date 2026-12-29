<#
.SYNOPSIS
Measures CPU speed under load on the charger, or power drain on battery. Takes one to two minutes.
.DESCRIPTION
Run it before and after a change, with the same apps open. Battery
readings vary a lot: repeat them, or use a larger -Seconds, before trusting a small difference. It needs no administrator rights and changes nothing.
#>
[CmdletBinding()]
param([ValidateSet('Load', 'Battery')][string]$Test = 'Load', [string]$Label = 'run', [ValidateRange(30, 1800)][int]$Seconds = 90)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$onCharger = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Online'
$baseMHz = @(Get-CimInstance Win32_Processor)[0].MaxClockSpeed

function Get-ClockMHz {
    $p = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
    [math]::Round($baseMHz * $p.PercentProcessorPerformance / 100)
}
function Get-Average { param($Values) if (@($Values).Count) { [math]::Round((@($Values) | Measure-Object -Average).Average, 1) } }

if ($Test -eq 'Battery') {
    if ($onCharger) { throw 'Unplug the charger first.' }
    Write-Host "Letting the reading settle for 15 seconds, then measuring for $Seconds. Leave the PC alone..."
    Start-Sleep 15
    $watts = @(); $clock = @(); $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        $rate = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus | Measure-Object DischargeRate -Sum).Sum
        if ($rate -gt 0) { $watts += $rate / 1000 }
        $clock += Get-ClockMHz
        Start-Sleep 2
    }
    # Many batteries refresh this only every 10-20 seconds, so repeated values are one reading, not several.
    $readings = @($watts | Select-Object -Unique | Sort-Object)
    $median = if ($readings.Count) { [math]::Round(($readings[[math]::Floor(($readings.Count - 1) / 2)] + $readings[[math]::Floor($readings.Count / 2)]) / 2, 1) }
    $result = [ordered]@{ Label = $Label; Test = $Test; Time = (Get-Date).ToString('s'); MedianWatts = $median; LowestWatts = $readings[0]; HighestWatts = $readings[-1]; Readings = $readings.Count; AverageMHz = Get-Average $clock }
}
else {
    if (-not $onCharger) { throw 'Plug in the charger first.' }
    if (-not ('W11Opt.Load' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.Threading;
namespace W11Opt { public static class Load {
  static long total; static Thread[] threads;
  public static void Start(int seconds) { total = 0; threads = new Thread[Environment.ProcessorCount];
    for (int i = 0; i < threads.Length; i++) { threads[i] = new Thread(delegate() { Stopwatch w = Stopwatch.StartNew(); long n = 0; double x = 1.1;
        while (w.ElapsedMilliseconds < seconds * 1000L) { for (int k = 0; k < 100000; k++) { x = Math.Sqrt(x * 1.0000001 + k); } n++; }
        if (x < 0) n = 0; Interlocked.Add(ref total, n); });
      threads[i].IsBackground = true; threads[i].Priority = ThreadPriority.BelowNormal; threads[i].Start(); } }
  public static long Wait() { foreach (Thread t in threads) t.Join(); return total; } } }
'@
    }
    $light = @(); 1..5 | ForEach-Object { $light += Get-ClockMHz; Start-Sleep 1 }
    [W11Opt.Load]::Start(40)
    $clock = @(); $gpu = @(); $end = (Get-Date).AddSeconds(38)
    $nvidia = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    while ((Get-Date) -lt $end) {
        Start-Sleep 2; $clock += Get-ClockMHz
        if ($nvidia -and $clock.Count % 5 -eq 0) { $t = & $nvidia.Source --query-gpu=temperature.gpu "--format=csv,noheader" 2>$null; if ("$t" -match '^\d+') { $gpu += [int]$Matches[0] } }
    }
    $work = [W11Opt.Load]::Wait()
    $result = [ordered]@{
        Label = $Label; Test = $Test; Time = (Get-Date).ToString('s'); Score = $work; LightLoadMHz = Get-Average $light
        FirstTenSecondsMHz = Get-Average ($clock | Select-Object -First 5); LastTenSecondsMHz = Get-Average ($clock | Select-Object -Last 5); GpuTemperatureC = ($gpu | Select-Object -Last 1)
    }
}
$folder = Join-Path $PSScriptRoot 'measurements'
New-Item -ItemType Directory -Force -Path $folder | Out-Null
$result | ConvertTo-Json | Out-File (Join-Path $folder "$(Get-Date -Format yyyyMMdd-HHmmss)-$Test-$($Label -replace '[^\w-]', '_').json") -Encoding utf8
[pscustomobject]$result | Format-List
