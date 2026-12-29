<#
.SYNOPSIS
Sets the refresh rate of the laptop's built-in screen. External monitors are never touched.
.DESCRIPTION
With no -Hz, uses the highest rate on the charger and the rate nearest -BatteryHz on battery.
#>
[CmdletBinding()]
param([int]$BatteryHz = 60, [int]$Hz = 0, [switch]$Query)

if (-not ('W11Opt.Display' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace W11Opt {
  public static class Display {
    [StructLayout(LayoutKind.Sequential)] struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] struct Source { public LUID Adapter; public uint Id; public uint ModeIdx; public uint Status; }
    [StructLayout(LayoutKind.Sequential)] struct Target { public LUID Adapter; public uint Id; public uint ModeIdx; public uint Technology; public uint Rotation; public uint Scaling; public uint RateNum; public uint RateDen; public uint ScanLine; public int Available; public uint Status; }
    [StructLayout(LayoutKind.Sequential)] struct PathInfo { public Source Src; public Target Tgt; public uint Flags; }
    [StructLayout(LayoutKind.Sequential, Size = 64)] struct ModeInfo { public uint Type; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SourceName { public uint Type; public uint Size; public LUID Adapter; public uint Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct DEVMODE {
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
      public ushort SpecVersion, DriverVersion, Size, DriverExtra; public uint Fields;
      public int X, Y; public uint Orientation, FixedOutput;
      public short Color, Duplex, YResolution, TTOption, Collate;
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
      public ushort LogPixels; public uint BitsPerPel, Width, Height, Flags, Frequency;
      public uint ICMMethod, ICMIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight; }
    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint np, [Out] PathInfo[] p, ref uint nm, [Out] ModeInfo[] m, IntPtr topology);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SourceName s);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string dev, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr param);

    static DEVMODE New() { DEVMODE d = new DEVMODE(); d.Size = (ushort)Marshal.SizeOf(typeof(DEVMODE)); return d; }

    public static string FindBuiltIn() {
      uint np, nm;
      if (GetDisplayConfigBufferSizes(2, out np, out nm) != 0) return null;
      PathInfo[] p = new PathInfo[np]; ModeInfo[] m = new ModeInfo[nm];
      if (QueryDisplayConfig(2, ref np, p, ref nm, m, IntPtr.Zero) != 0) return null;
      for (int i = 0; i < np; i++) {
        uint t = p[i].Tgt.Technology; // LVDS, embedded DisplayPort, embedded UDI, internal
        if (t != 6 && t != 11 && t != 13 && t != 0x80000000) continue;
        SourceName s = new SourceName(); s.Type = 1; s.Size = (uint)Marshal.SizeOf(typeof(SourceName)); s.Adapter = p[i].Src.Adapter; s.Id = p[i].Src.Id;
        if (DisplayConfigGetDeviceInfo(ref s) == 0) return s.Name;
      }
      return null;
    }
    public static int Current(string dev) { DEVMODE d = New(); return EnumDisplaySettingsW(dev, -1, ref d) ? (int)d.Frequency : 0; }
    public static int[] Rates(string dev) {
      DEVMODE c = New(); SortedSet<int> r = new SortedSet<int>();
      if (!EnumDisplaySettingsW(dev, -1, ref c)) return new int[0];
      DEVMODE d = New();
      for (int i = 0; EnumDisplaySettingsW(dev, i, ref d); i++)
        if (d.Width == c.Width && d.Height == c.Height && d.BitsPerPel == c.BitsPerPel && (d.Flags & 2) == 0 && d.Frequency > 1) r.Add((int)d.Frequency);
      int[] a = new int[r.Count]; r.CopyTo(a); return a;
    }
    public static int Set(string dev, int hz) {
      DEVMODE d = New(); if (!EnumDisplaySettingsW(dev, -1, ref d)) return -1;
      d.Frequency = (uint)hz; d.Fields = 0x400000;
      int rc = ChangeDisplaySettingsExW(dev, ref d, IntPtr.Zero, 2, IntPtr.Zero); // test first
      return rc != 0 ? rc : ChangeDisplaySettingsExW(dev, ref d, IntPtr.Zero, 1, IntPtr.Zero);
    }
  }
}
'@
}

function Select-RefreshRate {
    param([int[]]$Rates, [bool]$OnCharger, [int]$BatteryHz, [int]$Hz)
    if (-not $Rates) { return 0 }
    if ($Hz -le 0 -and $OnCharger) { return ($Rates | Measure-Object -Maximum).Maximum }
    $want = if ($Hz -gt 0) { $Hz } else { $BatteryHz }
    ($Rates | Sort-Object { [math]::Abs($_ - $want) }, { $_ } | Select-Object -First 1)
}

# Dot-sourced by the tests, which only need the function above.
if ($MyInvocation.InvocationName -eq '.') { return }

$device = [W11Opt.Display]::FindBuiltIn()
if (-not $device) { return }
$rates = [W11Opt.Display]::Rates($device)
$current = [W11Opt.Display]::Current($device)
if ($Query) { return [pscustomobject]@{ Device = $device; Current = $current; Rates = $rates } }

Add-Type -AssemblyName System.Windows.Forms
$onCharger = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -ne 'Offline'
$want = Select-RefreshRate -Rates $rates -OnCharger $onCharger -BatteryHz $BatteryHz -Hz $Hz
if ($want -gt 0 -and $want -ne $current) {
    $rc = [W11Opt.Display]::Set($device, $want)
    if ($rc -ne 0) { Write-Error "Could not set $want Hz (code $rc)."; exit 1 }
}
Write-Output "Built-in screen: $want Hz"
