# DevGuard Main WPF Application
param([int]$AutoCloseMs = 0)
$ErrorActionPreference = 'Stop'

# Ensure STA apartment state for WPF
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    exit
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

$ScriptDir = Split-Path -Parent $PSCommandPath
$AppRoot   = Split-Path -Parent $ScriptDir
$CorePath  = Join-Path $ScriptDir 'DevGuard.Core.ps1'
$XamlPath  = Join-Path $AppRoot 'ui\MainWindow.xaml'

try {
. $CorePath

[xml]$xaml = Get-Content -LiteralPath $XamlPath -Raw -Encoding UTF8
$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Bind UI Controls (keep $ns outside $() so XmlNamespaceManager is not unrolled as IEnumerable)
$controls = @{}
$ns = New-Object System.Xml.XmlNamespaceManager($xaml.NameTable)
$ns.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
$xaml.SelectNodes("//*[@x:Name]", $ns) | ForEach-Object {
    $name = $_.Attributes['Name', 'http://schemas.microsoft.com/winfx/2006/xaml'].Value
    $controls[$name] = $window.FindName($name)
}

$script:LastScanResults = @()
$script:IsBusy = $false
$script:SuppressDriveComboEvent = $false

function Get-ResolvedTargetRoot {
    $val = $controls['txtTargetRoot'].Text.Trim()
    if ($val) { return $val }
    return (Get-DefaultTargetRoot -AppRoot $AppRoot)
}

function Initialize-TargetDriveControls {
    $drives = @(Get-AvailableTargetDrives)
    $defaultRoot = Get-DefaultTargetRoot -AppRoot $AppRoot

    $script:SuppressDriveComboEvent = $true
    $controls['cmbTargetDrive'].ItemsSource = $drives
    if ($defaultRoot) {
        $controls['txtTargetRoot'].Text = $defaultRoot
        $drvLetter = ($defaultRoot.Substring(0, 1)).ToUpper()
        $idx = -1
        for ($i = 0; $i -lt $drives.Count; $i++) {
            if ($drives[$i].DriveLetter -eq $drvLetter) { $idx = $i; break }
        }
        if ($idx -ge 0) { $controls['cmbTargetDrive'].SelectedIndex = $idx }
    } elseif ($drives.Count -eq 0) {
        $controls['txtTargetRoot'].Text = ''
        $controls['btnApplyEnv'].IsEnabled = $false
        $controls['btnMoveSelected'].IsEnabled = $false
    }
    $script:SuppressDriveComboEvent = $false
}

function Update-MonitorGridFilter {
    $showMissing = [bool]$controls['chkShowMissing'].IsChecked
    if ($showMissing) {
        $controls['dgMonitor'].ItemsSource = @($script:LastScanResults)
    } else {
        $controls['dgMonitor'].ItemsSource = @($script:LastScanResults | Where-Object { $_.Exists })
    }
}

function Set-BusyState {
    param([bool]$Busy, [string]$Message = 'Ready.')
    $script:IsBusy = $Busy
    $controls['txtStatus'].Text = $Message
    $controls['pbStatus'].IsIndeterminate = $Busy
    foreach ($btnName in @('btnRefresh','btnRunClean','btnApplyEnv','btnMoveSelected','btnExportProfile','btnExportWinget','btnRestoreProfile','btnScheduleClean','btnAddCustom','btnBrowseTarget','btnBrowseCustom')) {
        if ($controls[$btnName]) { $controls[$btnName].IsEnabled = (-not $Busy) }
    }
    if (-not $Busy -and -not (Get-ResolvedTargetRoot)) {
        $controls['btnApplyEnv'].IsEnabled = $false
        $controls['btnMoveSelected'].IsEnabled = $false
    }
}

function Start-BackgroundAction {
    param(
        [string]$StatusText,
        [scriptblock]$Work,
        [hashtable]$Arguments = @{},
        [scriptblock]$OnComplete
    )
    if ($script:IsBusy) { return }
    Set-BusyState -Busy $true -Message $StatusText

    $ps = [powershell]::Create()
    $wrapper = {
        param($coreFile, $userScript, $argMap)
        . $coreFile
        $sb = [scriptblock]::Create($userScript)
        & $sb @argMap
    }
    [void]$ps.AddScript($wrapper).AddArgument($CorePath).AddArgument($Work.ToString()).AddArgument($Arguments)
    $handle = $ps.BeginInvoke()

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Tag = @{ PS = $ps; Handle = $handle; OnComplete = $OnComplete; Timer = $timer }
    $timer.Add_Tick({
        param($sender, $e)
        $ctx = $sender.Tag
        if ($ctx.Handle.IsCompleted) {
            $sender.Stop()
            $result = $null
            $errText = $null
            try {
                $result = $ctx.PS.EndInvoke($ctx.Handle)
                if ($ctx.PS.Streams.Error.Count -gt 0) {
                    $errText = ($ctx.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join "`n"
                }
            } catch {
                $errText = $_.Exception.Message
            } finally {
                $ctx.PS.Dispose()
            }
            Set-BusyState -Busy $false -Message 'Ready.'
            if ($ctx.OnComplete) {
                & $ctx.OnComplete $result $errText
            }
        }
    })
    $timer.Start()
}

function Update-DriveHeader {
    $sysLetter = if ($env:SystemDrive) { ($env:SystemDrive -replace '[:\\]', '').ToUpper() } else { 'C' }
    $c = Get-DriveStats -DriveLetter $sysLetter
    if ($c) {
        $controls['txtCDriveInfo'].Text = "$($c.FreeGB) GB Free / $($c.TotalGB) GB"
        $controls['pbCDrive'].Value = $c.UsedPercent
        $bc = New-Object System.Windows.Media.BrushConverter
        if ($c.FreeGB -lt 20) {
            $controls['pbCDrive'].Foreground = $bc.ConvertFromString('#EF4444')
        } elseif ($c.FreeGB -lt 35) {
            $controls['pbCDrive'].Foreground = $bc.ConvertFromString('#F59E0B')
        } else {
            $controls['pbCDrive'].Foreground = $bc.ConvertFromString('#38BDF8')
        }
    }

    $targetRoot = Get-ResolvedTargetRoot
    if ($targetRoot -and $targetRoot.Length -ge 2) {
        $tLetter = ($targetRoot.Substring(0, 1)).ToUpper()
        $tStats = Get-DriveStats -DriveLetter $tLetter
        $controls['txtTargetDriveLabel'].Text = "${tLetter}: Target Drive"
        if ($tStats) {
            $controls['txtTargetDriveInfo'].Text = "$($tStats.FreeGB) GB Free / $($tStats.TotalGB) GB"
        } else {
            $controls['txtTargetDriveInfo'].Text = "Drive not ready"
        }
    } else {
        $controls['txtTargetDriveLabel'].Text = "Target Drive"
        $controls['txtTargetDriveInfo'].Text = "No 2nd drive found"
    }
}

function Refresh-AllData {
    $targetRoot = Get-ResolvedTargetRoot

    Update-DriveHeader
    $envRows = Get-EnvRedirectStatusList -AppRoot $AppRoot -TargetRoot $targetRoot
    $controls['dgEnvVars'].ItemsSource = @($envRows)

    Start-BackgroundAction -StatusText 'Scanning IDE, Agent, and Cache folders...' -Work {
        param($AppRoot, $TargetRoot)
        Scan-AllTargets -AppRoot $AppRoot -TargetRoot $TargetRoot
    } -Arguments @{ AppRoot = $AppRoot; TargetRoot = $targetRoot } -OnComplete {
        param($res, $err)
        if ($err) {
            [System.Windows.MessageBox]::Show("Scan error:`n$err", 'DevGuard', 'OK', 'Warning') | Out-Null
            return
        }
        $rows = @($res)
        $script:LastScanResults = $rows
        Update-MonitorGridFilter
        $controls['dgMovable'].ItemsSource = @($rows | Where-Object { $_.CanMove -and $_.Exists })

        # Calculate estimated safe cleanable size
        $estBytes = [double]0
        foreach ($r in $rows) {
            if ($r.CleanMode -in @('all_unlocked', 'cli_npm', 'cli_uv', 'cli_pip')) {
                $estBytes += $r.SizeBytes
            }
        }
        $controls['txtCleanEstimate'].Text = "Estimated safe cache size: $(Format-ByteSize -Bytes $estBytes)"
        Update-DriveHeader
        $activeCount = @($rows | Where-Object { $_.Exists }).Count
        $controls['txtStatus'].Text = "Scan completed ($activeCount active / $($rows.Count) total presets)."
    }
}

# --- Button Handlers ---

$controls['btnRefresh'].Add_Click({ Refresh-AllData })
$controls['chkShowMissing'].Add_Checked({ Update-MonitorGridFilter })
$controls['chkShowMissing'].Add_Unchecked({ Update-MonitorGridFilter })

$controls['btnBrowseCustom'].Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select a folder to monitor and optionally move'
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $controls['txtCustomPath'].Text = $dlg.SelectedPath
        if (-not $controls['txtCustomName'].Text.Trim()) {
            $controls['txtCustomName'].Text = Split-Path -Path $dlg.SelectedPath -Leaf
        }
    }
})

$controls['cmbTargetDrive'].Add_SelectionChanged({
    if ($script:SuppressDriveComboEvent) { return }
    $sel = $controls['cmbTargetDrive'].SelectedItem
    if ($sel -and $sel.DefaultRoot) {
        $controls['txtTargetRoot'].Text = $sel.DefaultRoot
        Save-TargetRootSetting -AppRoot $AppRoot -TargetRoot $sel.DefaultRoot
        Refresh-AllData
    }
})

$controls['btnBrowseTarget'].Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select target base folder (e.g. D:\DevHub or E:\DevHub)'
    $dlg.ShowNewFolderButton = $true
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $controls['txtTargetRoot'].Text = $dlg.SelectedPath
        Save-TargetRootSetting -AppRoot $AppRoot -TargetRoot $dlg.SelectedPath
        Refresh-AllData
    }
})

$controls['btnOpenSelectedFolder'].Add_Click({
    $sel = $controls['dgMonitor'].SelectedItem
    if (-not $sel) {
        [System.Windows.MessageBox]::Show('Please select a row in the Monitor table first.', 'DevGuard') | Out-Null
        return
    }
    if (Test-Path -LiteralPath $sel.ResolvedPath) {
        Start-Process explorer.exe -ArgumentList "`"$($sel.ResolvedPath)`""
    } else {
        [System.Windows.MessageBox]::Show("Folder does not exist on disk:`n$($sel.ResolvedPath)", 'DevGuard') | Out-Null
    }
})

$controls['btnAddCustom'].Add_Click({
    $name = $controls['txtCustomName'].Text.Trim()
    $path = $controls['txtCustomPath'].Text.Trim()
    $canMove = [bool]$controls['chkCustomCanMove'].IsChecked
    if (-not $name -or -not $path) {
        [System.Windows.MessageBox]::Show('Please enter both a Name and a Folder Path.', 'DevGuard') | Out-Null
        return
    }
    Save-CustomTargetItem -AppRoot $AppRoot -Name $name -RawPath $path -CanMove $canMove | Out-Null
    $controls['txtCustomName'].Text = ''
    $controls['txtCustomPath'].Text = ''
    Refresh-AllData
})

$controls['btnRunClean'].Add_Click({
    $doTemp      = [bool]$controls['chkCleanTemp'].IsChecked
    $doNpm       = [bool]$controls['chkCleanNpm'].IsChecked
    $doUv        = [bool]$controls['chkCleanUv'].IsChecked
    $doPip       = [bool]$controls['chkCleanPip'].IsChecked
    $doVsCode    = [bool]$controls['chkCleanVsCode'].IsChecked
    $doAgentTmp  = [bool]$controls['chkCleanAgentTmp'].IsChecked
    $doRollout   = [bool]$controls['chkCleanZCodeRollout'].IsChecked
    $rolloutDays = [int]$controls['cmbRolloutDays'].SelectedItem.Tag

    if ($doRollout) {
        $confirm = [System.Windows.MessageBox]::Show(
            "You chose to delete ZCode session rollouts older than $rolloutDays days.`nProceed with cleanup?",
            'Confirm Cleanup', 'YesNo', 'Question'
        )
        if ($confirm -ne 'Yes') { return }
    }

    $controls['txtCleanLog'].Text = "Starting cleanup...`r`n"

    Start-BackgroundAction -StatusText 'Cleaning selected caches and temporary files...' -Work {
        param($doTemp, $doNpm, $doUv, $doPip, $doVsCode, $doAgentTmp, $doRollout, $rolloutDays)
        $lines = @()
        $totalFreed = [double]0

        if ($doTemp) {
            $r = Invoke-SafeDirectoryClean -Path "$env:LOCALAPPDATA\Temp"
            $totalFreed += $r.FreedBytes
            $lines += "[Temp] Freed $(Format-ByteSize $r.FreedBytes) ($($r.DeletedFiles) files, skipped $($r.Skipped) locked)"
        }
        if ($doNpm) {
            $lines += "[npm] " + (Invoke-PackageManagerClean -Manager 'npm')
        }
        if ($doUv) {
            $lines += "[uv] " + (Invoke-PackageManagerClean -Manager 'uv')
        }
        if ($doPip) {
            $lines += "[pip] " + (Invoke-PackageManagerClean -Manager 'pip')
        }
        if ($doVsCode) {
            foreach ($sub in @("$env:APPDATA\Code\CachedExtensionVSIXs", "$env:APPDATA\Code\CachedData", "$env:APPDATA\Code\Crashpad")) {
                $r = Invoke-SafeDirectoryClean -Path $sub
                $totalFreed += $r.FreedBytes
                $lines += "[VS Code $(Split-Path $sub -Leaf)] Freed $(Format-ByteSize $r.FreedBytes) ($($r.DeletedFiles) files, skipped $($r.Skipped) locked)"
            }
        }
        if ($doAgentTmp) {
            foreach ($sub in @("$env:USERPROFILE\.codex\.tmp", "$env:USERPROFILE\.codex\cache", "$env:USERPROFILE\.zcode\cli\log")) {
                $r = Invoke-SafeDirectoryClean -Path $sub
                $totalFreed += $r.FreedBytes
                $lines += "[$sub] Freed $(Format-ByteSize $r.FreedBytes) ($($r.DeletedFiles) files, skipped $($r.Skipped) locked)"
            }
        }
        if ($doRollout) {
            $r = Invoke-SafeDirectoryClean -Path "$env:USERPROFILE\.zcode\cli\rollout" -OlderThanDays $rolloutDays
            $totalFreed += $r.FreedBytes
            $lines += "[ZCode Rollouts > ${rolloutDays}d] Freed $(Format-ByteSize $r.FreedBytes) ($($r.DeletedFiles) files)"
        }

        $lines += "----------------------------------------"
        $lines += "Direct file cleanup freed: $(Format-ByteSize $totalFreed) (+ package manager caches cleaned)"
        return ($lines -join "`r`n")
    } -Arguments @{
        doTemp = $doTemp; doNpm = $doNpm; doUv = $doUv; doPip = $doPip
        doVsCode = $doVsCode; doAgentTmp = $doAgentTmp; doRollout = $doRollout; rolloutDays = $rolloutDays
    } -OnComplete {
        param($res, $err)
        if ($err) {
            $controls['txtCleanLog'].AppendText("`r`nERROR: $err`r`n")
        } else {
            $controls['txtCleanLog'].AppendText("$res`r`n")
        }
        Refresh-AllData
    }
})

$controls['btnApplyEnv'].Add_Click({
    $targetRoot = Get-ResolvedTargetRoot
    if (-not $targetRoot) {
        [System.Windows.MessageBox]::Show('Please select a target drive/folder first.', 'DevGuard') | Out-Null
        return
    }
    Save-TargetRootSetting -AppRoot $AppRoot -TargetRoot $targetRoot
    $logs = Set-AllEnvRedirects -AppRoot $AppRoot -TargetRoot $targetRoot
    $controls['dgEnvVars'].ItemsSource = @(Get-EnvRedirectStatusList -AppRoot $AppRoot -TargetRoot $targetRoot)
    [System.Windows.MessageBox]::Show("Environment variables redirected to $targetRoot\Cache:`n`n" + ($logs -join "`n") + "`n`nNote: Restart open terminals/IDEs for them to pick up the new variables.", 'DevGuard') | Out-Null
})

$controls['btnMoveSelected'].Add_Click({
    $sel = $controls['dgMovable'].SelectedItem
    if (-not $sel) {
        [System.Windows.MessageBox]::Show('Please select a folder from the bottom table first.', 'DevGuard') | Out-Null
        return
    }
    if ($sel.IsJunction) {
        [System.Windows.MessageBox]::Show("'$($sel.Name)' is already linked to $($sel.JunctionTarget).", 'DevGuard') | Out-Null
        return
    }
    $confirm = [System.Windows.MessageBox]::Show(
        "Move '$($sel.Name)' ($($sel.SizeDisplay))`nFrom: $($sel.ResolvedPath)`nTo: $($sel.MoveTarget)`n`nand create a Junction link on C:?`n(Make sure any related IDE/Agent is closed first.)",
        'Confirm Move & Junction', 'YesNo', 'Question'
    )
    if ($confirm -ne 'Yes') { return }

    Start-BackgroundAction -StatusText "Moving $($sel.Name) to $($sel.MoveTarget)..." -Work {
        param($src, $dst, $procs)
        Move-FolderWithJunction -SourcePath $src -DestPath $dst -BlockingProcesses $procs
    } -Arguments @{
        src   = $sel.ResolvedPath
        dst   = $sel.MoveTarget
        procs = @($sel.BlockingProcesses)
    } -OnComplete {
        param($res, $err)
        if ($err) {
            [System.Windows.MessageBox]::Show("Move failed:`n$err", 'DevGuard', 'OK', 'Error') | Out-Null
        } elseif ($res) {
            $icon = if ($res.Success) { 'Information' } else { 'Warning' }
            [System.Windows.MessageBox]::Show($res.Message, 'DevGuard', 'OK', $icon) | Out-Null
        }
        Refresh-AllData
    }
})

$controls['btnExportProfile'].Add_Click({
    $targetRoot = Get-ResolvedTargetRoot
    if (-not $targetRoot) {
        [System.Windows.MessageBox]::Show('Please select a target folder in Move & Env first.', 'DevGuard') | Out-Null
        return
    }
    Save-TargetRootSetting -AppRoot $AppRoot -TargetRoot $targetRoot
    $info = Export-DevGuardProfile -AppRoot $AppRoot -TargetRoot $targetRoot
    $controls['txtRestoreLog'].AppendText("Profile saved: $($info.ProfilePath) (EnvVars: $($info.EnvCount), Junctions: $($info.JunctionCount))`r`n")
})

$controls['btnExportWinget'].Add_Click({
    $targetRoot = Get-ResolvedTargetRoot
    if (-not $targetRoot) {
        [System.Windows.MessageBox]::Show('Please select a target folder in Move & Env first.', 'DevGuard') | Out-Null
        return
    }
    $controls['txtRestoreLog'].AppendText("Running winget export...`r`n")
    Start-BackgroundAction -StatusText 'Exporting installed apps via winget...' -Work {
        param($targetRoot)
        Export-WingetAppsList -TargetRoot $targetRoot
    } -Arguments @{ targetRoot = $targetRoot } -OnComplete {
        param($res, $err)
        if ($err) {
            $controls['txtRestoreLog'].AppendText("winget export error: $err`r`n")
        } else {
            $controls['txtRestoreLog'].AppendText("$res`r`n")
        }
    }
})

$controls['btnRestoreProfile'].Add_Click({
    $targetRoot = Get-ResolvedTargetRoot
    if (-not $targetRoot) {
        [System.Windows.MessageBox]::Show('Please select a target folder in Move & Env first.', 'DevGuard') | Out-Null
        return
    }
    $confirm = [System.Windows.MessageBox]::Show(
        "Restore saved Environment Variables and Junction links from $targetRoot\Backup\devguard-profile.json?",
        'Confirm Restore', 'YesNo', 'Question'
    )
    if ($confirm -ne 'Yes') { return }

    $logs = Import-DevGuardProfile -AppRoot $AppRoot -TargetRoot $targetRoot
    $controls['txtRestoreLog'].AppendText("=== Restore Results ===`r`n" + ($logs -join "`r`n") + "`r`n")
    Refresh-AllData
})

$controls['btnScheduleClean'].Add_Click({
    $msg = Register-WeeklyTempCleanTask
    $controls['txtRestoreLog'].AppendText("$msg`r`n")
})

# Initial load on window shown
Initialize-TargetDriveControls
$window.Add_ContentRendered({ Refresh-AllData })

if ($AutoCloseMs -gt 0) {
    $autoTimer = New-Object System.Windows.Threading.DispatcherTimer
    $autoTimer.Interval = [TimeSpan]::FromMilliseconds($AutoCloseMs)
    $autoTimer.Add_Tick({
        param($s, $e)
        $s.Stop()
        $window.Close()
    })
    $autoTimer.Start()
}

[void]$window.ShowDialog()
} catch {
    $errMsg = $_.Exception.ToString()
    $logFile = Join-Path $AppRoot 'devguard-error.log'
    try { Set-Content -LiteralPath $logFile -Value $errMsg -Encoding UTF8 } catch {}
    [System.Windows.MessageBox]::Show("DevGuard failed to start:`n`n$($_.Exception.Message)`n`nDetails saved to: $logFile", 'DevGuard Error', 'OK', 'Error') | Out-Null
}
