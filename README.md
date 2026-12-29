# Windows 11 Optimizer

Full performance on the charger, longer battery life when unplugged, and automatic switching between the two. Every setting it changes is backed up first and can be undone.

**Works on:** Windows 11 version 26H2 (build 26300). Builds 26100 and later run with an "untested" warning. Windows 10 and Windows Server are refused.

## Use it

1. Download the ZIP from the green **Code** button and extract it.
2. Plug in the charger.
3. Double-click `Start.cmd` and approve the administrator prompt.
4. Choose **1** to preview. Nothing changes until you choose **2** or **3**.

To put everything back, open the menu again and choose **5**.

You should read scripts before running them as administrator, including this one. They are plain text in `Optimize.ps1` and `src`.

## What the safe defaults change

| Setting | Charger | Battery (laptops only) |
|---|---|---|
| Power mode | Best performance | Best power efficiency |
| CPU turbo | On | Off |
| CPU energy preference (0 = speed, 100 = saving) | 0 | 80 |
| PCI Express and Wi-Fi power saving | Off | Maximum |
| Intel graphics | Maximum performance | Maximum battery life |
| Screen off / sleep | 10 min / never | 3 min / 5 min |
| Hibernate | Never | After 1 hour |
| Brightness | Unchanged | Energy Saver dims to 50% of your normal level |
| Energy Saver | Off unless you turn it on (then it also dims to 50%) | Always on |
| Built-in screen | Highest refresh rate | 60 Hz, or the nearest it offers |

It also turns on Windows' "Optimizations for windowed games".

With turbo off, heavy work such as compiling is noticeably slower on battery. Set `battery.turbo` to `2` if you do not want that.

The tool looks at your hardware first. It skips settings your PC does not have, CPU tuning on ARM, battery settings on desktops, and anything managed by your organization.

## Options that are off unless you choose them

Menu item **3** asks about each one, shows a preview, then asks before applying.

| Option | Know before you choose |
|---|---|
| Keep the CPU state at 100% on the charger | More heat and fan noise. "Best performance" mode may already do this. |
| Turn off Memory Integrity | **Weakens protection against malicious drivers.** Some anti-cheat systems and workplaces require it. Needs a restart. |
| Turn off Xbox Game Bar recording | NVIDIA and AMD recording are not affected. |
| Use the fast GPU for chosen games | Only offered with two or more GPUs. |
| Stop apps opening at sign-in | The apps still open normally. |
| Remove bundled apps | Only News, Weather, Solitaire, Clipchamp, People, Maps and Feedback Hub. |
| Delete temp files older than 7 days | Skips documents, pictures, archives, code and disk images. |

**Undo cannot restore two things:** removed apps (reinstall them from the Microsoft Store) and deleted temp files.

## What it will not touch

Microsoft Defender, Windows Update, the page file, BIOS settings and Windows' own services. It also leaves out popular registry tweaks such as `Win32PrioritySeparation` and `SystemResponsiveness`, because I found only anecdotal support for them.

## Results to expect

Tested on one laptop: Core i7-9750H, RTX 2070 Max-Q, 240 Hz screen.

| Test | Before | After |
|---|---|---|
| 40-second CPU load on the charger (score, higher is better) | 650,163 | 650,176 |
| Battery drain at light use, about 70% brightness, short runs | 15.2 W | 16.0 W, then 14.4 W after a restart |

- **CPU speed on the charger did not change.** Windows' "Best performance" mode was already doing that job.
- **No battery saving has been shown yet at light use.** Readings swung by several watts from minute to minute, more than any difference between the settings.
- The 50% dimming and turbo-off under heavy load should save power, but neither has been measured here.
- Switching was confirmed by unplugging and replugging: 50% brightness and 60 Hz within 6 seconds, then back to 100% and 240 Hz.
- Game FPS has not been measured.

Settings cannot replace hardware. Two memory sticks instead of one, a healthy battery and clean fans may do more than any tweak.

Other hardware is covered only by simulated tests. If something looks wrong on your PC, please open an issue with the output of `-Status`.

## Command line

```powershell
.\Optimize.ps1 -Status                                   # current values, no admin needed
.\Optimize.ps1 -Config .\config\default.json -Preview    # show changes only, no admin needed
.\Optimize.ps1 -Config .\my-settings.local.json          # apply your own settings file
.\Optimize.ps1 -Undo                                     # restore original values
.\Measure.ps1 -Test Load -Label before                   # CPU test, about 1 minute
.\Measure.ps1 -Test Battery -Label before                # battery drain, about 2 minutes
```

If Windows blocks the script, start it with `powershell -ExecutionPolicy Bypass -File .\Optimize.ps1`.

To make your own settings, copy `config\default.json` to a name ending in `.local.json`, which git ignores. Use `null` to leave a power setting alone.

If restore points are turned off, the tool stops before changing anything. Turn on System Protection, or add `-SkipRestorePoint` to rely on the tool's own backup.

## Where it keeps things

- Backup and last log: `%LOCALAPPDATA%\Windows11Optimizer`
- One scheduled task, `Windows11Optimizer-RefreshRate`, which runs without administrator rights at sign-in and when the power source changes. Undo removes it.

The tool makes no network connections and collects nothing.

## Sources

- [Microsoft: processor boost mode](https://learn.microsoft.com/windows-hardware/customize/power-settings/options-for-perf-state-engine-perfboostmode)
- [Microsoft: energy performance preference](https://learn.microsoft.com/windows-hardware/customize/power-settings/options-for-perf-state-engine-perfenergypreference)
- [Microsoft: the power mode slider needs a Balanced-based plan](https://learn.microsoft.com/windows-hardware/customize/desktop/customize-power-slider)
- [Microsoft: Windows 11 release information](https://learn.microsoft.com/windows/release-health/windows11-release-information)
- [Tom's Hardware: gaming with Windows 11 security features on and off](https://www.tomshardware.com/news/windows-11-gaming-benchmarks-performance-vbs-hvci-security)
- [LaptopMedia: single and dual channel memory in games](https://laptopmedia.com/highlights/the-bottleneck-effect-gaming-performance-with-single-vs-dual-channel-memory/)

## License

[MIT](LICENSE). Provided without warranty.
