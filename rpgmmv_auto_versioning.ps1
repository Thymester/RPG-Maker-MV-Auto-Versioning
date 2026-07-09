# --- RPG Maker MV Full Private Cloud Auto-Sync ---
# --- Made by Tyler The Dev / u/Perfect_Dot_1528 ---

$ProjectRoot = Get-Location
$LogFile = Join-Path $ProjectRoot 'auto_versioning.log'
$ConfigFile = Join-Path $ProjectRoot 'auto_versioning.config.json'

# Global state variables so the background timer event can see them
$global:IsSyncRunning = $false
$global:LastSyncedPath = $null
$global:LastSyncedAt = Get-Date '2026-01-01'
$global:PendingSyncPath = $null
$global:PendingSyncTime = $null
$global:PendingSyncEditorState = $null

function Read-AutoVersionConfig {
    if (Test-Path $ConfigFile) {
        return Get-Content $ConfigFile -Raw | ConvertFrom-Json
    }
    return $null
}

function Write-AutoVersionConfig {
    param(
        [string]$EditorExecutablePath
    )
    $Config = [ordered]@{
        EditorExecutablePath = $EditorExecutablePath
    }
    $Config | ConvertTo-Json -Depth 3 | Set-Content -Path $ConfigFile -Encoding UTF8
}

$Config = Read-AutoVersionConfig
if (-not $Config -or [string]::IsNullOrWhiteSpace($Config.EditorExecutablePath) -or -not $Config.EditorExecutablePath.EndsWith('.exe')) {
    $EditorExecutablePath = Read-Host 'Enter the full path to RPGMV.exe for your RPG Maker MV editor'

    if ([string]::IsNullOrWhiteSpace($EditorExecutablePath) -or -not (Test-Path $EditorExecutablePath) -or -not $EditorExecutablePath.EndsWith('.exe')) {
        throw 'A valid RPG Maker MV editor executable path is required.'
    }

    $EditorExecutablePath = [System.IO.Path]::GetFullPath($EditorExecutablePath)
    Write-AutoVersionConfig -EditorExecutablePath $EditorExecutablePath
    $Config = Read-AutoVersionConfig
}

$EditorExecutablePath = [System.IO.Path]::GetFullPath($Config.EditorExecutablePath)
$EditorExecutableName = [System.IO.Path]::GetFileName($EditorExecutablePath)

Write-Host "🚀 Private Cloud Sync Active! Monitoring your entire project folder..." -ForegroundColor Green
Write-Host "Every editor save will automatically push a full backup to your private GitHub repo." -ForegroundColor Yellow
Write-Host "Using RPG Maker MV editor executable: $EditorExecutablePath" -ForegroundColor Yellow

function Write-AutoVersionLog {
    param(
        [string]$Level,
        [string]$Message,
        [string]$Path
    )

    $Timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $Entry = "[$Timestamp] [$Level] $Message"

    if ($Path) {
        $Entry = "$Entry | Path: $Path"
    }

    Add-Content -Path $LogFile -Value $Entry

    if ($Level -eq 'ERROR') {
        Write-Host $Entry -ForegroundColor Red
    } else {
        Write-Host $Entry -ForegroundColor Yellow
    }
}

function Get-EditorProcessState {
    $MatchingProcess = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -ieq $EditorExecutableName -and $_.ExecutablePath -and ([System.IO.Path]::GetFullPath($_.ExecutablePath) -ieq $EditorExecutablePath)
    } | Select-Object -First 1

    if ($MatchingProcess) {
        return [pscustomobject]@{
            Running = $true
            ProcessId = $MatchingProcess.ProcessId
        }
    }

    return [pscustomobject]@{
        Running = $false
        ProcessId = $null
    }
}

function Test-RpgMakerEditorRunning {
    return (Get-EditorProcessState).Running
}

function Stop-ProjectSync {
    param(
        [string]$Reason,
        [string]$Path,
        [bool]$UndoLocalCommit = $false
    )

    if ($UndoLocalCommit) {
        git reset --mixed HEAD~1 | Out-Null
    } else {
        git reset | Out-Null
    }

    Write-AutoVersionLog -Level 'ERROR' -Message $Reason -Path $Path
}

function Invoke-GitCommand {
    param(
        [string[]]$Arguments,
        [string]$FailureMessage,
        [string]$Path
    )

    & git @Arguments
    if ($LASTEXITCODE -ne 0) {
        Write-AutoVersionLog -Level 'ERROR' -Message $FailureMessage -Path $Path
        throw $FailureMessage
    }
}

function Invoke-QueuedSync {
    param(
        [string]$Path,
        [datetime]$Time,
        [object]$EditorStateAtStart
    )

    if ($global:IsSyncRunning) { return }
    $global:IsSyncRunning = $true

    # NEW: Grab the values we need and clear the queue immediately 
    # This locks the gate so the 1-second timer can't spawn duplicate threads while we sleep
    $SyncPath = $global:PendingSyncPath
    $SyncTime = $global:PendingSyncTime
    $SyncEditorState = $global:PendingSyncEditorState
    
    $global:PendingSyncPath = $null
    $global:PendingSyncTime = $null
    $global:PendingSyncEditorState = $null

    try {
        Write-Host "=> Save detected in project: $SyncPath" -ForegroundColor Cyan
        Write-Host "Waiting 5 seconds for asset/data save to finish writing..." -ForegroundColor Yellow
        Start-Sleep -Seconds 5

        $EditorStateAfterWait = Get-EditorProcessState
        if ($SyncEditorState.Running -and -not $EditorStateAfterWait.Running) {
            Stop-ProjectSync -Reason 'RPG Maker MV editor crashed during the save window; aborting sync and clearing any pending Git state.' -Path $SyncPath
            return
        }

        Invoke-GitCommand -Arguments @('add', '-A') -FailureMessage 'Git add failed; sync was not pushed.' -Path $SyncPath
        Invoke-GitCommand -Arguments @('commit', '-m', "Auto-Cloud Sync: Working state backup ($SyncTime)") -FailureMessage 'Git commit failed; sync was not pushed.' -Path $SyncPath

        $EditorStateAfterCommit = Get-EditorProcessState
        if ($SyncEditorState.Running -and -not $EditorStateAfterCommit.Running) {
            Stop-ProjectSync -Reason 'RPG Maker MV editor crashed after the commit was created; rolling back the local commit and canceling the push.' -Path $SyncPath -UndoLocalCommit $true
            return
        }

        # Automatically pull any minor history mismatches from GitHub and merge them safely
        Invoke-GitCommand -Arguments @('pull', 'origin', 'main', '--rebase') -FailureMessage 'Pre-push sync failed.' -Path $SyncPath

        Invoke-GitCommand -Arguments @('push', 'origin', 'main') -FailureMessage 'Git push failed; nothing was uploaded to GitHub.' -Path $SyncPath

        $global:LastSyncedPath = $SyncPath
        $global:LastSyncedAt = Get-Date

        Write-Host "✅ Entire project securely pushed to your private repo!`n" -ForegroundColor Green
    } finally {
        $global:IsSyncRunning = $false
    }
}

$Watcher = New-Object System.IO.FileSystemWatcher
$Watcher.Path = $ProjectRoot
$Watcher.IncludeSubdirectories = $true
$Watcher.EnableRaisingEvents = $true

Write-Host "Waiting for project changes..." -ForegroundColor Yellow

$SyncTimer = New-Object System.Timers.Timer
$SyncTimer.Interval = 1000
$SyncTimer.AutoReset = $true
$SyncTimer.Enabled = $true

Register-ObjectEvent -InputObject $SyncTimer -EventName Elapsed -SourceIdentifier 'AutoVersionSyncFlush' -Action {
    # Check global variables instead of script scopes
    if (-not $global:PendingSyncPath -or $global:IsSyncRunning) {
        return
    }

    $QuietSeconds = ((Get-Date) - $global:PendingSyncTime).TotalSeconds
    if ($QuietSeconds -lt 3) {
        return
    }

    Invoke-QueuedSync -Path $global:PendingSyncPath -Time $global:PendingSyncTime -EditorStateAtStart $global:PendingSyncEditorState
} | Out-Null

$Action = {
    $Path = $Event.SourceEventArgs.FullPath
    $Time = $Event.TimeGenerated
    $EditorStateAtStart = Get-EditorProcessState

    # FIXED: Comprehensive check to completely ignore anything inside or related to the .git directory
    if ($Path -split '\\' -contains '.git' -or
        $Path -ieq $LogFile -or
        $Path -ieq $ConfigFile -or
        $Path -like "*\save\*") { return }

    if ($global:LastSyncedPath -and $global:LastSyncedPath -ieq $Path -and ((Get-Date) - $global:LastSyncedAt).TotalSeconds -lt 10) {
        return
    }

    $global:PendingSyncPath = $Path
    $global:PendingSyncTime = $Time
    if (-not $global:PendingSyncEditorState) {
        $global:PendingSyncEditorState = $EditorStateAtStart
    }

    Write-Host "Queued change for batch sync: $Path" -ForegroundColor Cyan
}

Register-ObjectEvent $Watcher "Changed" -Action $Action | Out-Null

while ($true) { Start-Sleep -Seconds 1 }