# DevGuard Core Engine (PowerShell 5.1 compatible)

function Resolve-DevPath {
    param([Parameter(Mandatory)][string]$TemplatePath)
    return [Environment]::ExpandEnvironmentVariables($TemplatePath)
}

function ConvertTo-PortablePath {
    param([Parameter(Mandatory)][string]$FullPath)
    $pairs = @(
        @{ Key = '%LOCALAPPDATA%'; Val = $env:LOCALAPPDATA },
        @{ Key = '%APPDATA%';      Val = $env:APPDATA },
        @{ Key = '%USERPROFILE%';  Val = $env:USERPROFILE }
    )
    foreach ($p in $pairs) {
        if ($p.Val -and $FullPath.StartsWith($p.Val, [StringComparison]::OrdinalIgnoreCase)) {
            return $p.Key + $FullPath.Substring($p.Val.Length)
        }
    }
    return $FullPath
}

function Format-ByteSize {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Get-DriveStats {
    param([string]$DriveLetter = 'C')
    $letter = ($DriveLetter -replace '[:\\]', '').ToUpper()
    if (-not $letter) { return $null }
    try {
        $di = New-Object System.IO.DriveInfo($letter)
        if (-not $di.IsReady) { return $null }
        $total = [double]$di.TotalSize
        $free  = [double]$di.AvailableFreeSpace
        $used  = [double]($total - $free)
        $usedPct = if ($total -gt 0) { [math]::Round(($used / $total) * 100, 1) } else { 0 }
        return [PSCustomObject]@{
            Drive       = $letter
            UsedGB      = [math]::Round($used / 1GB, 2)
            FreeGB      = [math]::Round($free / 1GB, 2)
            TotalGB     = [math]::Round($total / 1GB, 2)
            UsedPercent = $usedPct
        }
    } catch {
        return $null
    }
}

function Get-AvailableTargetDrives {
    $sysDrive = if ($env:SystemDrive) { ($env:SystemDrive -replace '[:\\]', '').ToUpper() } else { 'C' }
    $drives = @()
    foreach ($di in [System.IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $di.IsReady) { continue }
            $letter = ($di.Name.Substring(0, 1)).ToUpper()
            if ($letter -eq $sysDrive) { continue }
            if ($di.DriveType -notin @([System.IO.DriveType]::Fixed, [System.IO.DriveType]::Removable)) { continue }
            if ($di.TotalSize -lt 1GB) { continue }
            $freeGB = [math]::Round($di.AvailableFreeSpace / 1GB, 1)
            $drives += [PSCustomObject]@{
                DriveLetter = $letter
                FreeBytes   = [double]$di.AvailableFreeSpace
                FreeGB      = $freeGB
                TotalGB     = [math]::Round($di.TotalSize / 1GB, 1)
                Display     = "${letter}: ($freeGB GB free)"
                DefaultRoot = "${letter}:\DevHub"
            }
        } catch {}
    }
    return @($drives | Sort-Object FreeBytes -Descending)
}

function Get-DefaultTargetRoot {
    param([Parameter(Mandatory)][string]$AppRoot)
    $settingsFile = Join-Path $AppRoot 'config\settings.json'
    if (Test-Path -LiteralPath $settingsFile) {
        try {
            $s = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($s.targetRoot) {
                $drv = ($s.targetRoot.Substring(0, 1)).ToUpper()
                if (Get-DriveStats -DriveLetter $drv) {
                    return $s.targetRoot
                }
            }
        } catch {}
    }

    $appDrive = ($AppRoot.Substring(0, 1)).ToUpper()
    $sysDrive = if ($env:SystemDrive) { ($env:SystemDrive -replace '[:\\]', '').ToUpper() } else { 'C' }
    if ($appDrive -ne $sysDrive) {
        $parent = Split-Path -Path $AppRoot -Parent
        if ($parent -and (Split-Path -Path $parent -Leaf) -ieq 'DevHub') {
            return $parent
        }
        return "${appDrive}:\DevHub"
    }

    $avail = Get-AvailableTargetDrives
    if ($avail.Count -gt 0) {
        return $avail[0].DefaultRoot
    }
    return ''
}

function Save-TargetRootSetting {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [Parameter(Mandatory)][string]$TargetRoot
    )
    $settingsFile = Join-Path $AppRoot 'config\settings.json'
    $obj = [PSCustomObject]@{ targetRoot = $TargetRoot.Trim() }
    $json = ConvertTo-Json -InputObject $obj -Depth 3
    [System.IO.File]::WriteAllText($settingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-JunctionInfo {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{ Exists = $false; IsJunction = $false; Target = $null }
    }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $isReparse = [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
        $target = $null
        if ($isReparse -and $item.Target) {
            if ($item.Target -is [array]) { $target = $item.Target[0] } else { $target = [string]$item.Target }
        }
        return [PSCustomObject]@{
            Exists     = $true
            IsJunction = $isReparse
            Target     = $target
        }
    } catch {
        return [PSCustomObject]@{ Exists = $true; IsJunction = $false; Target = $null }
    }
}

function Get-FolderSizeBytes {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [double]0 }
    # robocopy /L /E /XJ handles >260 char paths natively and avoids ReparsePoint loops
    $out = robocopy $Path "C:\__devguard_nonexistent__" /L /E /XJ /NFL /NDL /NJH /BYTES /R:0 /W:0 2>$null
    $m = $out | Select-String -Pattern "Bytes\s*:\s*(\d+)"
    if ($m) {
        return [double]$m.Matches[0].Groups[1].Value
    }
    return [double]0
}

function Load-DevGuardConfig {
    param([Parameter(Mandatory)][string]$AppRoot)
    $presetsFile = Join-Path $AppRoot 'config\presets.json'
    $customFile  = Join-Path $AppRoot 'config\custom-targets.json'

    $presets = Get-Content -LiteralPath $presetsFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $customList = @()
    if (Test-Path -LiteralPath $customFile) {
        $parsed = Get-Content -LiteralPath $customFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($parsed) { $customList = @($parsed) }
    }

    return [PSCustomObject]@{
        Presets     = $presets
        CustomItems = $customList
        CustomFile  = $customFile
    }
}

function Save-CustomTargetItem {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$RawPath,
        [bool]$CanMove = $true
    )
    $cfg = Load-DevGuardConfig -AppRoot $AppRoot
    $portable = ConvertTo-PortablePath -FullPath $RawPath.Trim()
    $leaf = Split-Path -Path $RawPath.Trim() -Leaf
    if (-not $leaf) { $leaf = 'CustomFolder' }

    $newItem = [PSCustomObject]@{
        id                = 'custom_' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        name              = $Name.Trim()
        category          = 'Custom'
        path              = $portable
        cleanMode         = 'none'
        canMove           = $CanMove
        moveFolderName    = ($leaf -replace '[^a-zA-Z0-9._-]', '_')
        blockingProcesses = @()
        notes             = 'User-added custom path'
    }

    $updated = @($cfg.CustomItems) + @($newItem)
    $json = ConvertTo-Json -InputObject $updated -Depth 5
    [System.IO.File]::WriteAllText($cfg.CustomFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $newItem
}

function Scan-AllTargets {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [string]$TargetRoot = ''
    )
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot $AppRoot }
    $cfg = Load-DevGuardConfig -AppRoot $AppRoot
    $allDefs = @($cfg.Presets.monitoredTargets) + @($cfg.CustomItems)

    # Parallel scan using RunspacePool (4 threads) so scanning completes in a few seconds
    $pool = [runspacefactory]::CreateRunspacePool(1, 4)
    $pool.Open()
    $jobs = @()

    $workerScript = {
        param($def, $targetRoot)
        $resolved = [Environment]::ExpandEnvironmentVariables($def.path)
        $exists = Test-Path -LiteralPath $resolved
        $isJunction = $false
        $junctionTarget = $null
        $bytes = [double]0
        $status = 'Missing'

        if ($exists) {
            try {
                $item = Get-Item -LiteralPath $resolved -Force -ErrorAction Stop
                if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                    $isJunction = $true
                    if ($item.Target) {
                        $junctionTarget = if ($item.Target -is [array]) { $item.Target[0] } else { [string]$item.Target }
                    }
                    $status = "Linked -> $junctionTarget"
                } else {
                    $driveRoot = [System.IO.Path]::GetPathRoot($resolved)
                    $status = "On $driveRoot"
                }
            } catch {
                $status = 'Exists'
            }

            $measurePath = if ($isJunction -and $junctionTarget -and (Test-Path -LiteralPath $junctionTarget)) { $junctionTarget } else { $resolved }
            $out = robocopy $measurePath "C:\__devguard_nonexistent__" /L /E /XJ /NFL /NDL /NJH /BYTES /R:0 /W:0 2>$null
            $m = $out | Select-String -Pattern "Bytes\s*:\s*(\d+)"
            if ($m) { $bytes = [double]$m.Matches[0].Groups[1].Value }
        }

        $sizeDisplay = if ($bytes -ge 1GB) { ('{0:N2} GB' -f ($bytes / 1GB)) }
                       elseif ($bytes -ge 1MB) { ('{0:N1} MB' -f ($bytes / 1MB)) }
                       elseif ($bytes -ge 1KB) { ('{0:N0} KB' -f ($bytes / 1KB)) }
                       else { ('{0:N0} B' -f $bytes) }

        $moveTarget = ''
        if ($def.canMove -and $def.moveFolderName -and $targetRoot) {
            $moveTarget = Join-Path (Join-Path $targetRoot 'Data') $def.moveFolderName
        }

        [PSCustomObject]@{
            Id                = $def.id
            Name              = $def.name
            Category          = $def.category
            TemplatePath      = $def.path
            ResolvedPath      = $resolved
            Exists            = $exists
            IsJunction        = $isJunction
            JunctionTarget    = $junctionTarget
            SizeBytes         = $bytes
            SizeDisplay       = $sizeDisplay
            Status            = $status
            CleanMode         = $def.cleanMode
            CanMove           = [bool]$def.canMove
            MoveTarget        = $moveTarget
            MoveFolderName    = $def.moveFolderName
            EnvVar            = $def.envVar
            BlockingProcesses = @($def.blockingProcesses)
            Notes             = $def.notes
        }
    }

    foreach ($def in $allDefs) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($workerScript).AddArgument($def).AddArgument($TargetRoot)
        $jobs += [PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() }
    }

    $results = @()
    foreach ($j in $jobs) {
        try {
            $res = $j.Pipe.EndInvoke($j.Handle)
            if ($res) { $results += $res }
        } finally {
            $j.Pipe.Dispose()
        }
    }
    $pool.Close()
    $pool.Dispose()

    return ($results | Sort-Object SizeBytes -Descending)
}

function Invoke-SafeDirectoryClean {
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$OlderThanDays = 0
    )
    $freed = [double]0
    $deletedFiles = 0
    $skipped = 0

    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{ Path = $Path; FreedBytes = 0; DeletedFiles = 0; Skipped = 0; Note = 'Not found' }
    }

    $cutoff = if ($OlderThanDays -gt 0) { (Get-Date).AddDays(-$OlderThanDays) } else { [datetime]::MaxValue }

    # Enumerate files safely bottom-up using .NET / PowerShell
    $files = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue
    foreach ($f in $files) {
        if ($OlderThanDays -gt 0 -and $f.LastWriteTime -gt $cutoff) {
            continue
        }
        try {
            $len = [double]$f.Length
            [System.IO.File]::Delete($f.FullName)
            $freed += $len
            $deletedFiles++
        } catch {
            $skipped++
        }
    }

    # Remove empty subdirectories bottom-up (do not touch Junctions)
    $dirs = Get-ChildItem -LiteralPath $Path -Recurse -Force -Directory -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending
    foreach ($d in $dirs) {
        if ($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
        try {
            if (@(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                [System.IO.Directory]::Delete($d.FullName, $false)
            }
        } catch {}
    }

    return [PSCustomObject]@{
        Path         = $Path
        FreedBytes   = $freed
        DeletedFiles = $deletedFiles
        Skipped      = $skipped
        Note         = 'OK'
    }
}

function Invoke-PackageManagerClean {
    param([ValidateSet('npm','uv','pip')][string]$Manager)
    $cmd = Get-Command $Manager -ErrorAction SilentlyContinue
    if (-not $cmd) {
        return "$Manager : not installed on PATH (skipped)."
    }
    try {
        $out = switch ($Manager) {
            'npm' { & npm cache clean --force 2>&1 | Out-String }
            'uv'  { & uv cache clean 2>&1 | Out-String }
            'pip' { & pip cache purge 2>&1 | Out-String }
        }
        return "$Manager : " + ($out.Trim() -replace "\r?\n", " | ")
    } catch {
        return "$Manager : error - $($_.Exception.Message)"
    }
}

function Get-EnvRedirectStatusList {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [string]$TargetRoot = ''
    )
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot $AppRoot }
    if (-not $TargetRoot) { return @() }
    $cfg = Load-DevGuardConfig -AppRoot $AppRoot
    $rows = @()
    foreach ($e in $cfg.Presets.envRedirects) {
        $desired = Join-Path $TargetRoot $e.subpath
        $current = [Environment]::GetEnvironmentVariable($e.name, 'User')
        $status = if ([string]::IsNullOrWhiteSpace($current)) { 'Not Set' }
                  elseif ($current.TrimEnd('\') -ieq $desired.TrimEnd('\')) { 'Redirected (OK)' }
                  else { 'Custom Value' }
        $rows += [PSCustomObject]@{
            Name        = $e.name
            TargetPath  = $desired
            CurrentValue = if ($current) { $current } else { '(default on C:)' }
            Status      = $status
            Description = $e.description
        }
    }
    return $rows
}

function Set-AllEnvRedirects {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [string]$TargetRoot = ''
    )
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot $AppRoot }
    if (-not $TargetRoot) { throw 'No target folder specified.' }
    $cfg = Load-DevGuardConfig -AppRoot $AppRoot
    $log = @()
    foreach ($e in $cfg.Presets.envRedirects) {
        $desired = Join-Path $TargetRoot $e.subpath
        if (-not (Test-Path -LiteralPath $desired)) {
            [void](New-Item -ItemType Directory -Path $desired -Force)
        }
        [Environment]::SetEnvironmentVariable($e.name, $desired, 'User')
        [Environment]::SetEnvironmentVariable($e.name, $desired, 'Process')
        $log += "Set $($e.name) = $desired"
    }
    return $log
}

function Move-FolderWithJunction {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestPath,
        [string[]]$BlockingProcesses = @()
    )
    if (-not (Test-Path -LiteralPath $SourcePath)) {
        return [PSCustomObject]@{ Success = $false; Message = "Source folder does not exist: $SourcePath" }
    }

    $jInfo = Get-JunctionInfo -Path $SourcePath
    if ($jInfo.IsJunction) {
        return [PSCustomObject]@{ Success = $false; Message = "Already a Junction pointing to: $($jInfo.Target)" }
    }

    # Check blocking processes
    if ($BlockingProcesses -and $BlockingProcesses.Count -gt 0) {
        $running = Get-Process -Name $BlockingProcesses -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique
        if ($running) {
            $names = ($running -join ', ')
            return [PSCustomObject]@{ Success = $false; Message = "Blocked: Please close running app(s) first: $names" }
        }
    }

    if (-not (Test-Path -LiteralPath $DestPath)) {
        [void](New-Item -ItemType Directory -Path $DestPath -Force)
    }

    # Step 1: Copy safely with robocopy
    $null = robocopy $SourcePath $DestPath /E /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS
    if ($LASTEXITCODE -ge 8) {
        return [PSCustomObject]@{ Success = $false; Message = "Robocopy failed with exit code $LASTEXITCODE. Original folder untouched." }
    }

    # Step 2: Rename original to backup
    $backupPath = "$SourcePath.__devguard_bak"
    if (Test-Path -LiteralPath $backupPath) {
        $backupPath = "$SourcePath.__devguard_bak_" + (Get-Date -Format 'yyyyMMddHHmmss')
    }
    try {
        Rename-Item -LiteralPath $SourcePath -NewName (Split-Path $backupPath -Leaf) -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Could not rename source (a file may be locked by another program): $($_.Exception.Message)" }
    }

    # Step 3: Create Junction
    $mkOut = cmd /c "mklink /J `"$SourcePath`" `"$DestPath`"" 2>&1 | Out-String
    $verify = Get-JunctionInfo -Path $SourcePath
    if (-not $verify.IsJunction) {
        # Rollback rename
        try { Rename-Item -LiteralPath $backupPath -NewName (Split-Path $SourcePath -Leaf) -ErrorAction Stop } catch {}
        return [PSCustomObject]@{ Success = $false; Message = "Failed to create Junction ($($mkOut.Trim())). If this path is outside your User folder (e.g. C:\flutter), try running DevGuard as Administrator. Original folder restored." }
    }

    # Step 4: Remove backup folder
    try {
        Remove-Item -LiteralPath $backupPath -Recurse -Force -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{ Success = $true; Message = "Moved & Linked successfully! Note: cleanup of leftover backup folder $backupPath had locked files; you can delete it later." }
    }

    return [PSCustomObject]@{ Success = $true; Message = "Successfully moved to $DestPath and linked via Junction!" }
}

function Export-DevGuardProfile {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [string]$TargetRoot = ''
    )
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot $AppRoot }
    $backupDir = Join-Path $TargetRoot 'Backup'
    if (-not (Test-Path -LiteralPath $backupDir)) {
        [void](New-Item -ItemType Directory -Path $backupDir -Force)
    }

    $cfg = Load-DevGuardConfig -AppRoot $AppRoot
    $allDefs = @($cfg.Presets.monitoredTargets) + @($cfg.CustomItems)

    $junctions = @()
    foreach ($d in $allDefs) {
        $resolved = Resolve-DevPath -TemplatePath $d.path
        $jInfo = Get-JunctionInfo -Path $resolved
        if ($jInfo.IsJunction -and $jInfo.Target) {
            $junctions += [PSCustomObject]@{
                id           = $d.id
                name         = $d.name
                templatePath = $d.path
                targetPath   = $jInfo.Target
            }
        }
    }

    $envVars = @()
    foreach ($e in $cfg.Presets.envRedirects) {
        $val = [Environment]::GetEnvironmentVariable($e.name, 'User')
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $envVars += [PSCustomObject]@{ name = $e.name; value = $val }
        }
    }

    $profile = [PSCustomObject]@{
        exportedAt    = (Get-Date).ToString('o')
        targetRoot    = $TargetRoot
        envVars       = $envVars
        junctions     = $junctions
        customTargets = @($cfg.CustomItems)
    }

    $profilePath = Join-Path $backupDir 'devguard-profile.json'
    $json = ConvertTo-Json -InputObject $profile -Depth 6
    [System.IO.File]::WriteAllText($profilePath, $json, (New-Object System.Text.UTF8Encoding($false)))
    return [PSCustomObject]@{
        ProfilePath    = $profilePath
        EnvCount       = $envVars.Count
        JunctionCount  = $junctions.Count
    }
}

function Import-DevGuardProfile {
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [string]$TargetRoot = ''
    )
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot $AppRoot }
    $profilePath = Join-Path (Join-Path $TargetRoot 'Backup') 'devguard-profile.json'
    if (-not (Test-Path -LiteralPath $profilePath)) {
        return @("ERROR: Profile file not found at $profilePath. Save a profile first.")
    }

    $profile = Get-Content -LiteralPath $profilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $logs = @()

    # 1. Restore Custom Targets
    if ($profile.customTargets -and @($profile.customTargets).Count -gt 0) {
        $customFile = Join-Path $AppRoot 'config\custom-targets.json'
        $json = ConvertTo-Json -InputObject @($profile.customTargets) -Depth 5
        [System.IO.File]::WriteAllText($customFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        $logs += "Restored $(@($profile.customTargets).Count) custom folder definitions."
    }

    # 2. Restore Env Vars
    foreach ($ev in @($profile.envVars)) {
        if (-not (Test-Path -LiteralPath $ev.value)) {
            [void](New-Item -ItemType Directory -Path $ev.value -Force)
        }
        [Environment]::SetEnvironmentVariable($ev.name, $ev.value, 'User')
        [Environment]::SetEnvironmentVariable($ev.name, $ev.value, 'Process')
        $logs += "Restored Env: $($ev.name) = $($ev.value)"
    }

    # 3. Recreate Junctions
    foreach ($j in @($profile.junctions)) {
        $src = Resolve-DevPath -TemplatePath $j.templatePath
        $dst = $j.targetPath
        if (-not (Test-Path -LiteralPath $dst)) {
            $logs += "SKIP Junction $($j.name): Target folder not found ($dst)"
            continue
        }
        $parentDir = Split-Path -Path $src -Parent
        if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
            [void](New-Item -ItemType Directory -Path $parentDir -Force)
        }
        if (Test-Path -LiteralPath $src) {
            $info = Get-JunctionInfo -Path $src
            if ($info.IsJunction) {
                $logs += "OK Junction already exists: $src -> $($info.Target)"
                continue
            }
            $childCount = @(Get-ChildItem -LiteralPath $src -Force -ErrorAction SilentlyContinue).Count
            if ($childCount -eq 0) {
                Remove-Item -LiteralPath $src -Force
            } else {
                $logs += "SKIP Junction $($j.name): $src already exists and is not empty. Move/remove it manually first."
                continue
            }
        }
        $null = cmd /c "mklink /J `"$src`" `"$dst`"" 2>&1
        $verify = Get-JunctionInfo -Path $src
        if ($verify.IsJunction) {
            $logs += "Restored Junction: $src -> $dst"
        } else {
            $logs += "FAILED Junction: $src -> $dst"
        }
    }

    return $logs
}

function Export-WingetAppsList {
    param([string]$TargetRoot = '')
    if (-not $TargetRoot) { $TargetRoot = Get-DefaultTargetRoot -AppRoot (Split-Path -Parent $PSScriptRoot) }
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $winget) {
        return "ERROR: winget command not found on this Windows installation."
    }
    $backupDir = Join-Path $TargetRoot 'Backup'
    if (-not (Test-Path -LiteralPath $backupDir)) {
        [void](New-Item -ItemType Directory -Path $backupDir -Force)
    }
    $outFile = Join-Path $backupDir 'apps.json'
    $out = & winget export -o $outFile --accept-source-agreements 2>&1 | Out-String
    if (Test-Path -LiteralPath $outFile) {
        return "Saved installed apps list to: $outFile`nTo restore after Windows reinstall run:`nwinget import -i `"$outFile`""
    }
    return "winget export output: $out"
}

function Register-WeeklyTempCleanTask {
    $taskName = 'DevGuardWeeklyTempClean'
    $scriptCmd = 'Get-ChildItem -LiteralPath $env:LOCALAPPDATA\Temp -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-7) } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -Command `"$scriptCmd`""
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '12:00PM'
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    try {
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Force -ErrorAction Stop | Out-Null
        return "Registered Scheduled Task '$taskName' (runs every Sunday at 12:00 PM to delete Temp files older than 7 days)."
    } catch {
        return "Could not register Scheduled Task: $($_.Exception.Message)"
    }
}
