# Settings file loading and checking, plus the interactive menu.

function Read-Config {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Settings file not found: $Path" }
    try { $c = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { throw "The settings file is not valid JSON: $($_.Exception.Message)" }
    $problems = @(Test-Config $c)
    if ($problems.Count) { throw "Problems in the settings file:`n - $($problems -join "`n - ")" }
    $c
}

function Test-Config {
    # Returns a list of problems. Unknown names are errors, so typos cannot silently do nothing.
    param($Config)
    $known = @{
        power   = 'enabled', 'switchToBalancedPlan', 'charger', 'battery'
        display = 'switchRefreshRate', 'batteryHz'
        gaming  = 'windowedOptimizations', 'disableBackgroundRecording', 'disableMemoryIntegrity', 'fastGpuApps'
        cleanup = 'disableStartupApps', 'manualServices', 'removeApps', 'clearTempFiles', 'tempFilesOlderThanDays'
    }
    $switches = 'enabled', 'switchToBalancedPlan', 'switchRefreshRate', 'windowedOptimizations', 'disableBackgroundRecording', 'disableMemoryIntegrity', 'clearTempFiles'
    foreach ($section in $Config.PSObject.Properties) {
        if (-not $known.ContainsKey($section.Name)) { "Unknown section '$($section.Name)'"; continue }
        foreach ($p in $section.Value.PSObject.Properties) {
            if ($known[$section.Name] -notcontains $p.Name) { "Unknown setting '$($section.Name).$($p.Name)'" }
            elseif ($switches -contains $p.Name -and $p.Value -isnot [bool]) { "'$($section.Name).$($p.Name)' must be true or false" }
        }
    }
    foreach ($side in 'charger', 'battery') {
        if (-not $Config.power.$side) { continue }
        foreach ($p in $Config.power.$side.PSObject.Properties) {
            $item = $script:PowerCatalog | Where-Object { $_.Key -eq $p.Name }
            if (-not $item) { "Unknown setting 'power.$side.$($p.Name)'"; continue }
            if ($null -eq $p.Value) { continue }
            if ($p.Value -isnot [int] -and $p.Value -isnot [long]) { "'power.$side.$($p.Name)' must be a whole number or null" }
            elseif ($p.Value -lt $item.Min -or $p.Value -gt $item.Max) { "'power.$side.$($p.Name)' must be between $($item.Min) and $($item.Max)" }
        }
    }
    if ($Config.display.switchRefreshRate -and -not ($Config.display.batteryHz -ge 30 -and $Config.display.batteryHz -le 1000)) { "'display.batteryHz' must be between 30 and 1000" }
    if ($Config.cleanup.clearTempFiles -and -not ($Config.cleanup.tempFilesOlderThanDays -ge 1)) { "'cleanup.tempFilesOlderThanDays' must be 1 or more" }
}

function Read-YesNo {
    param([string]$Question, [bool]$Default = $false)
    while ($true) {
        $a = (Read-Host "$Question [$(if ($Default) { 'Y/n' } else { 'y/N' })]").Trim()
        if (-not $a) { return $Default }
        if ($a -match '^(y|yes)$') { return $true }
        if ($a -match '^(n|no)$') { return $false }
    }
}

function Read-Selection {
    # Shows a numbered list and returns the chosen items. Pressing Enter chooses none.
    param([string]$Title, [object[]]$Items, [scriptblock]$Text)
    if (-not $Items.Count) { return }
    Write-Host "`n$Title"
    for ($i = 0; $i -lt $Items.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), (& $Text $Items[$i])) }
    $answer = Read-Host 'Numbers separated by commas, or Enter for none'
    foreach ($n in ($answer -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | Select-Object -Unique)) {
        if ([int]$n -ge 1 -and [int]$n -le $Items.Count) { $Items[[int]$n - 1] }
    }
}

function Read-Choices {
    param($Hardware, $Settings)
    if ($Hardware.IsLaptop) { $Settings.display.switchRefreshRate = Read-YesNo 'Lower the built-in screen to about 60 Hz on battery?' $true }
    if (-not $Hardware.IsArm -and (Read-YesNo 'Keep the CPU state at 100% on the charger? Expect more heat and fan noise.')) { $Settings.power.charger.minCpuPercent = 100 }
    $Settings.gaming.disableBackgroundRecording = Read-YesNo 'Turn off Xbox Game Bar recording?'
    Write-Host "`nMemory Integrity blocks malicious drivers. Turning it off can raise FPS a little in some games,`nbut makes the PC easier to attack. Some anti-cheat systems and workplaces require it."
    $Settings.gaming.disableMemoryIntegrity = Read-YesNo 'Turn Memory Integrity off?'
    if ($Hardware.GpuNames.Count -ge 2) {
        $games = @()
        while ($path = (Read-Host 'Full path of a game .exe that should use the fast GPU, or Enter to continue').Trim('" ')) { $games += $path }
        $Settings.gaming.fastGpuApps = $games
    }
    $Settings.cleanup.disableStartupApps = @(Read-Selection 'Which apps should stop opening at sign-in?' @(Get-StartupApps | Where-Object Enabled) { param($x) $x.Name } | ForEach-Object { $_.Name })
    $installed = @($script:RemovableApps.Keys | Where-Object { Get-AppxPackage -Name $_ })
    $Settings.cleanup.removeApps = @(Read-Selection 'Which apps should be removed? You can reinstall them from the Store.' $installed { param($x) $script:RemovableApps[$x] })
    $Settings.cleanup.clearTempFiles = Read-YesNo 'Delete temp files older than 7 days? The preview lists the largest. This cannot be undone.'
    $Settings
}

function Show-Menu {
    param($Hardware, [string]$DefaultPath)
    while ($true) {
        Write-Host "`nWindows 11 Optimizer" -ForegroundColor Cyan
        Write-Host "  1. Preview the safe defaults`n  2. Apply the safe defaults`n  3. Choose options, preview, then apply`n  4. Show current settings`n  5. Undo everything`n  6. Exit"
        try {
            switch ((Read-Host 'Choose 1-6').Trim()) {
                '1' { $script:Preview = $true; Invoke-Optimize -Hardware $Hardware -Settings (Read-Config $DefaultPath) -AskAboutPlan $true }
                '2' { $script:Preview = $false; Invoke-Optimize -Hardware $Hardware -Settings (Read-Config $DefaultPath) -AskAboutPlan $true }
                '3' {
                    $settings = Read-Choices -Hardware $Hardware -Settings (Read-Config $DefaultPath)
                    $script:Preview = $true; Invoke-Optimize -Hardware $Hardware -Settings $settings -AskAboutPlan $true
                    if (Read-YesNo 'Apply these changes now?') { $script:Preview = $false; Invoke-Optimize -Hardware $Hardware -Settings $settings -AskAboutPlan $true }
                }
                '4' { Show-Status $Hardware }
                '5' { $script:Preview = $false; if (Read-YesNo 'Restore the original values?') { Assert-CanChange; Invoke-Undo } }
                '6' { return }
            }
        }
        catch { Write-Result Warn $_.Exception.Message }
    }
}
