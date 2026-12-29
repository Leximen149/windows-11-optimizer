# Optional cleanup: startup apps, Store apps and old temp files.

# Only these apps can be removed, whatever a config file asks for.
$script:RemovableApps = [ordered]@{
    'Microsoft.BingNews'                     = 'Microsoft News'
    'Microsoft.BingWeather'                  = 'Weather'
    'Microsoft.MicrosoftSolitaireCollection' = 'Solitaire'
    'Clipchamp.Clipchamp'                    = 'Clipchamp'
    'Microsoft.People'                       = 'People'
    'Microsoft.WindowsMaps'                  = 'Maps'
    'Microsoft.WindowsFeedbackHub'           = 'Feedback Hub'
}

# Files people may have saved or opened from the temp folder. Reported, never deleted.
$script:PersonalExtensions = '.doc', '.docx', '.xls', '.xlsx', '.csv', '.ppt', '.pptx', '.pdf', '.txt', '.rtf', '.md', '.odt', '.html', '.htm',
'.jpg', '.jpeg', '.png', '.gif', '.heic', '.webp', '.psd', '.svg', '.mp3', '.wav', '.m4a', '.flac', '.mp4', '.mov', '.mkv', '.avi',
'.zip', '.rar', '.7z', '.iso', '.vhd', '.vhdx', '.vmdk', '.py', '.js', '.ts', '.java', '.cs', '.cpp', '.c', '.ps1', '.sql', '.ipynb', '.json', '.xml', '.eml', '.msg', '.pst', '.kdbx', '.key', '.pem'

function Get-StartupApps {
    $pairs = @(
        @{ Run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ Run = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ Run = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
    )
    foreach ($p in $pairs) {
        if (-not (Test-Path -LiteralPath $p.Run)) { continue }
        foreach ($name in (Get-Item -LiteralPath $p.Run).Property) {
            if ($name -in 'SecurityHealth', '(default)') { continue }
            $state = if (Test-Path -LiteralPath $p.Approved) { (Get-Item -LiteralPath $p.Approved).GetValue($name) }
            [pscustomobject]@{ Name = $name; Approved = $p.Approved; Enabled = -not ($state -and ($state[0] -band 1)) }
        }
    }
}

function Disable-StartupApps {
    param([string[]]$Names)
    $all = @(Get-StartupApps)
    foreach ($n in $Names) {
        $found = @($all | Where-Object { $_.Name -eq $n })
        if (-not $found.Count) { Write-Result Skip "Startup app $n - not found"; continue }
        foreach ($app in $found) {
            if (-not $app.Enabled) { Write-Result Same "Startup app $n is off"; continue }
            # Same 12-byte format Task Manager writes: 3 = disabled, then the time it was disabled.
            $value = [byte[]](@(3, 0, 0, 0) + [BitConverter]::GetBytes((Get-Date).ToFileTime()))
            Set-RegistryValue -Path $app.Approved -Name $app.Name -Value $value -Type Binary -Label "Startup app ${n}: off (the app still opens normally)"
        }
    }
}

function Test-ServiceAllowed {
    # Windows' own services and drivers are off limits; only third-party programs may be set to manual.
    param([string]$PathName)
    $PathName -and $PathName -notmatch '(?i)\\windows\\' -and $PathName -notmatch '(?i)windows defender|%systemroot%|svchost'
}

function Set-ServicesManual {
    param([string[]]$Names)
    foreach ($n in $Names) {
        $svc = Get-CimInstance Win32_Service | Where-Object { $_.Name -eq $n }
        if (-not $svc) { Write-Result Skip "Service $n - not found"; continue }
        if (-not (Test-ServiceAllowed $svc.PathName)) { Write-Result Skip "Service $n - part of Windows, so it is left alone"; continue }
        if ($svc.StartMode -ne 'Auto') { Write-Result Same "Service $n does not start with Windows"; continue }
        if (-not $script:Preview) {
            Add-BackupEntry -Id "service|$n" -Kind 'Service' -Data @{ Name = $n; Value = 'Automatic' }
            Set-Service -Name $n -StartupType Manual
        }
        $script:ChangeCount++; Write-Result Change "Service ${n}: starts only when needed"
    }
}

function Remove-StoreApps {
    param([string[]]$Names)
    foreach ($n in $Names) {
        if (-not $script:RemovableApps.Contains($n)) { Write-Result Skip "$n - not on this tool's removable list"; continue }
        $pkg = Get-AppxPackage -Name $n
        if (-not $pkg) { Write-Result Same "$($script:RemovableApps[$n]) is not installed"; continue }
        if (-not $script:Preview) {
            Add-BackupEntry -Id "app|$n" -Kind 'App' -Data @{ Name = $script:RemovableApps[$n] }
            try { $pkg | Remove-AppxPackage -ErrorAction Stop } catch { Write-Result Warn "$($script:RemovableApps[$n]): $($_.Exception.Message)"; continue }
        }
        $script:ChangeCount++; Write-Result Change "Removed $($script:RemovableApps[$n]) for this user"
    }
}

function Get-OldTempFiles {
    # Sorts old files into safe-to-delete and possibly personal. Links are not followed.
    param([string]$Root, [int]$Days)
    $cutoff = (Get-Date).AddDays(-$Days)
    $result = [pscustomobject]@{ Delete = New-Object Collections.Generic.List[object]; Personal = New-Object Collections.Generic.List[object] }
    $folders = New-Object Collections.Generic.Stack[string]; $folders.Push($Root)
    while ($folders.Count) {
        foreach ($i in @(Get-ChildItem -LiteralPath $folders.Pop() -Force -ErrorAction SilentlyContinue)) {
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($i.PSIsContainer) { if ($i.Name -notlike 'claude*') { $folders.Push($i.FullName) }; continue }
            if ($i.LastWriteTime -gt $cutoff -or $i.CreationTime -gt $cutoff) { continue }
            if ($script:PersonalExtensions -contains $i.Extension) { $result.Personal.Add($i) } else { $result.Delete.Add($i) }
        }
    }
    $result
}

function Clear-OldTempFiles {
    param([int]$Days)
    $root = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Temp'))
    $files = Get-OldTempFiles -Root $root -Days $Days
    $mb = [math]::Round(($files.Delete | Measure-Object Length -Sum).Sum / 1MB, 1)
    if ($files.Personal.Count) { Write-Result Skip "$($files.Personal.Count) old temp file(s) could be personal, so they stay in $root" }
    if (-not $files.Delete.Count) { Write-Result Same "No temp files older than $Days days to clear"; return }
    if ($script:Preview) {
        Write-Result Change "Delete $($files.Delete.Count) temp files older than $Days days ($mb MB). Largest:"
        $files.Delete | Sort-Object Length -Descending | Select-Object -First 10 | ForEach-Object { Write-Host ('                {0,8:N1} MB  {1}' -f ($_.Length / 1MB), $_.FullName.Substring($root.Length + 1)) }
        return
    }
    $kept = 0
    foreach ($f in $files.Delete) { try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch { $kept++ } }
    Write-Result Change "Deleted $($files.Delete.Count - $kept) old temp files (up to $mb MB); $kept in use were kept"
}

function Invoke-Cleanup {
    param($Config)
    $c = $Config.cleanup
    Disable-StartupApps @($c.disableStartupApps | Where-Object { $_ })
    Set-ServicesManual @($c.manualServices | Where-Object { $_ })
    Remove-StoreApps @($c.removeApps | Where-Object { $_ })
    if ($c.clearTempFiles) { Clear-OldTempFiles -Days ([math]::Max(1, [int]$c.tempFilesOlderThanDays)) }
}
