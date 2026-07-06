#Requires -Version 5.1
Set-StrictMode -Version Latest

<#
    All seven health checks live in this file as pure functions: each takes a
    TaskRecord (see ConvertTo-TaskRecord.ps1) plus a few injectable
    dependencies (current time, path resolver) and returns zero or more
    finding objects. None of them call Get-ScheduledTask* directly, so Pester
    can drive every one of them with hand-built synthetic records.

    Finding shape (all checks return this):
        Id          - check id, e.g. 'FAILING'
        Severity    - 'Critical' | 'Warning' | 'Info'
        TaskName    - FullName of the affected task
        Message     - plain-English explanation of what's wrong
        Suggestion  - plain-English fix suggestion
#>

function New-TaskFinding {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][ValidateSet('Critical', 'Warning', 'Info')][string]$Severity,
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$Message,
        [Parameter(Mandatory)][string]$Suggestion
    )

    [pscustomobject]@{
        Id         = $Id
        Severity   = $Severity
        TaskName   = $TaskName
        Message    = $Message
        Suggestion = $Suggestion
    }
}

function Test-TaskFailing {
    <#
        .SYNOPSIS
        CHECK 1 — FAILING: LastTaskResult is a nonzero, non-benign code.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        $TaskRecord
    )

    if ($null -eq $TaskRecord.LastTaskResult) { return }

    $decoded = Resolve-TaskResultCode -Code $TaskRecord.LastTaskResult
    if ($decoded.IsSuccess) { return }

    New-TaskFinding -Id 'FAILING' -Severity 'Critical' -TaskName $TaskRecord.FullName `
        -Message "Last run failed with $($decoded.Hex): $($decoded.Message)" `
        -Suggestion 'Open the task''s History tab (enable it if off) or Event Viewer > Microsoft-Windows-TaskScheduler for the exact failing action, then fix per the decoded cause above.'
}

function Test-TaskUnresolvableAction {
    <#
        .SYNOPSIS
        CHECK 2 — UNRESOLVABLE-ACTION: bare command name that won't resolve,
        or a qualified path that doesn't exist.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord,

        [string[]]$SearchPaths = @(),

        [scriptblock]$PathExists = { param($p) Test-Path -LiteralPath $p -PathType Leaf }
    )

    foreach ($action in $TaskRecord.Actions) {
        if ([string]::IsNullOrWhiteSpace($action.Execute)) { continue }

        $resolution = Resolve-TaskActionPath -Execute $action.Execute -SearchPaths $SearchPaths -PathExists $PathExists
        if ($resolution.Resolved) { continue }

        $kind = if ($resolution.IsBareName) { 'a bare command name' } else { 'a qualified path' }
        New-TaskFinding -Id 'UNRESOLVABLE-ACTION' -Severity 'Critical' -TaskName $TaskRecord.FullName `
            -Message "Action '$($action.Execute)' is $kind that does not resolve in a default Task Scheduler environment. $($resolution.Reason)" `
            -Suggestion 'Replace with the fully-qualified path to the executable (e.g. resolve `(Get-Command python).Source` and use that), or set WorkingDirectory plus a full path so the action does not depend on PATH.'
    }
}

function Test-TaskSilent {
    <#
        .SYNOPSIS
        CHECK 3 — SILENT: action captures no output AND history is not
        enabled, so a failure would be invisible.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord
    )

    # History enabled or unknown => we can't prove it's silent; skip.
    if ($TaskRecord.HistoryEnabled -eq $true) { return }
    if ($null -eq $TaskRecord.HistoryEnabled) { return }

    foreach ($action in $TaskRecord.Actions) {
        if ([string]::IsNullOrWhiteSpace($action.Execute)) { continue }

        $capturesOutput = Test-ActionCapturesOutput -Action $action
        if ($capturesOutput) { continue }

        New-TaskFinding -Id 'SILENT' -Severity 'Warning' -TaskName $TaskRecord.FullName `
            -Message "Action '$($action.Execute)' has no output redirection and task history is disabled — if this action fails, nothing will record it." `
            -Suggestion 'Enable task history (schtasks /Change or the "Enable All Tasks History" action in Task Scheduler > right-click root), or wrap the action in a script that redirects stdout/stderr to a log file.'
    }
}

function Test-ActionCapturesOutput {
    <#
        .SYNOPSIS
        Pure helper: does this action's Arguments show evidence of output
        redirection or logging (>, >>, 2>&1, | Tee-Object, -Log, etc.)?
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        $Action
    )

    $haystack = "$($Action.Arguments) $($Action.Execute)"
    if ([string]::IsNullOrWhiteSpace($haystack)) { return $false }

    # Known logging wrappers are treated as "capturing" even without visible
    # redirection syntax, since they log internally.
    $loggingWrapperPattern = '(?i)(cmd\.exe.*>>?|>>?\s*\S|2>&1|Tee-Object|Start-Transcript|-Log(File)?\b|/log\b)'
    return [bool]($haystack -match $loggingWrapperPattern)
}

function Test-TaskNeverRanOrStale {
    <#
        .SYNOPSIS
        CHECK 4 — NEVER-RAN / STALE: enabled task that never ran, or whose
        LastRunTime is far older than its trigger cadence implies.

        .PARAMETER Now
        Injectable "current time" so tests are deterministic.

        .PARAMETER StaleFactor
        Multiplier applied to the inferred cadence before flagging staleness
        (default 3x — e.g. a daily task not seen in 3+ days is stale).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord,

        [datetime]$Now = (Get-Date),

        [double]$StaleFactor = 3.0
    )

    if (-not $TaskRecord.Enabled) { return }

    $hasEnabledTrigger = @($TaskRecord.Triggers | Where-Object { $_.Enabled }).Count -gt 0
    if (-not $hasEnabledTrigger) { return }

    $neverRan = ($null -eq $TaskRecord.LastRunTime) -or ($TaskRecord.LastRunTime -eq [datetime]0) -or ($TaskRecord.LastRunTime -eq '')

    if ($neverRan) {
        New-TaskFinding -Id 'NEVER-RAN' -Severity 'Warning' -TaskName $TaskRecord.FullName `
            -Message 'Task is enabled with active triggers but has never run.' `
            -Suggestion 'Confirm the trigger conditions are actually being met (correct schedule, logon type, idle/AC-power conditions), or run it manually once to verify the action itself works.'
        return
    }

    $cadence = Get-InferredTriggerCadence -TaskRecord $TaskRecord
    if ($null -eq $cadence) { return }

    [datetime]$lastRun = $TaskRecord.LastRunTime
    $staleThreshold = New-TimeSpan -Seconds ($cadence.TotalSeconds * $StaleFactor)

    if (($Now - $lastRun) -gt $staleThreshold) {
        $daysSince = [math]::Round(($Now - $lastRun).TotalDays, 1)
        New-TaskFinding -Id 'STALE' -Severity 'Warning' -TaskName $TaskRecord.FullName `
            -Message "Last ran $daysSince day(s) ago, but its trigger cadence implies it should run roughly every $([math]::Round($cadence.TotalDays,2)) day(s)." `
            -Suggestion 'Check whether the task is silently failing to trigger (missed by a maintenance window, machine asleep/off, condition not met) — cross-reference Event Viewer Task Scheduler operational log.'
    }
}

function Get-InferredTriggerCadence {
    <#
        .SYNOPSIS
        Pure helper: infers an approximate run cadence from trigger types.
        Returns $null when cadence can't be inferred (e.g. logon/event triggers).
    #>
    [CmdletBinding()]
    [OutputType([timespan])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord
    )

    $enabledTriggers = @($TaskRecord.Triggers | Where-Object { $_.Enabled })
    if ($enabledTriggers.Count -eq 0) { return $null }

    # Only trigger types with an implied cadence
    $cadences = foreach ($t in $enabledTriggers) {
        switch -Regex ($t.TriggerType) {
            'Daily'   { New-TimeSpan -Days 1; continue }
            'Weekly'  { New-TimeSpan -Days 7; continue }
            'Monthly' { New-TimeSpan -Days 30; continue }
            default   { continue }
        }
    }

    if (-not $cadences -or @($cadences).Count -eq 0) { return $null }

    # Shortest implied cadence wins (most conservative — most likely to flag staleness correctly)
    return ($cadences | Sort-Object TotalSeconds | Select-Object -First 1)
}

function Test-TaskOverPrivileged {
    <#
        .SYNOPSIS
        CHECK 5 — OVER-PRIVILEGED: RunLevel Highest without obvious need, or
        runs as SYSTEM for what looks like a user-level job.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord
    )

    $privilegedAccounts = 'SYSTEM', 'LOCAL SERVICE', 'NETWORK SERVICE'
    $userIdShort = ($TaskRecord.UserId -split '\\')[-1]
    $runsAsPrivilegedAccount = $privilegedAccounts -contains $userIdShort.ToUpperInvariant()

    if ($TaskRecord.RunLevel -eq 'Highest') {
        $needsElevationHint = $false
        foreach ($action in $TaskRecord.Actions) {
            $haystack = "$($action.Execute) $($action.Arguments)"
            if ($haystack -match '(?i)(install|msiexec|regsvr32|net\.exe|sc\.exe|bcdedit|diskpart|Registry|reg\.exe|service)') {
                $needsElevationHint = $true
                break
            }
        }
        if (-not $needsElevationHint) {
            New-TaskFinding -Id 'OVER-PRIVILEGED' -Severity 'Warning' -TaskName $TaskRecord.FullName `
                -Message 'Task runs with RunLevel=Highest (admin elevation) but its action does not obviously require elevation.' `
                -Suggestion 'Change RunLevel to LeastPrivilege (the Task Scheduler UI checkbox "Run with highest privileges", unchecked) unless the action genuinely needs admin rights.'
        }
    }

    if ($runsAsPrivilegedAccount -and $userIdShort.ToUpperInvariant() -eq 'SYSTEM') {
        $looksUserLevel = $false
        foreach ($action in $TaskRecord.Actions) {
            $haystack = "$($action.Execute) $($action.WorkingDirectory)"
            if ($haystack -match '(?i)(\\Users\\|%USERPROFILE%|%APPDATA%|OneDrive)') {
                $looksUserLevel = $true
                break
            }
        }
        if ($looksUserLevel) {
            New-TaskFinding -Id 'OVER-PRIVILEGED' -Severity 'Warning' -TaskName $TaskRecord.FullName `
                -Message 'Task runs as SYSTEM but its action touches a user-profile path — SYSTEM often cannot see per-user environment/profile data, and this is broader privilege than a user-level job needs.' `
                -Suggestion 'Run as the specific service/user account that owns the resource instead of SYSTEM, following least privilege.'
        }
    }
}

function Test-TaskMissingWorkingDirectory {
    <#
        .SYNOPSIS
        CHECK 6 — MISSING-WORKDIR: no WorkingDirectory set while the action
        uses relative paths.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord
    )

    foreach ($action in $TaskRecord.Actions) {
        if (-not [string]::IsNullOrWhiteSpace($action.WorkingDirectory)) { continue }
        if ([string]::IsNullOrWhiteSpace($action.Arguments)) { continue }

        # Look for relative-path-shaped tokens in Arguments: a quoted or bare
        # token containing a path separator but no drive letter / UNC root.
        $relativePathPattern = '(?<![A-Za-z]:)(?<!\\\\)[.\w-]*[\\/][\w.\\/-]+'
        if ($action.Arguments -match $relativePathPattern -and $action.Arguments -notmatch '^[A-Za-z]:|^\\\\') {
            New-TaskFinding -Id 'MISSING-WORKDIR' -Severity 'Info' -TaskName $TaskRecord.FullName `
                -Message "Action arguments reference relative-looking path(s) ('$($action.Arguments)') but no WorkingDirectory is set." `
                -Suggestion 'Set WorkingDirectory on the action to the script/executable''s home folder so relative paths resolve regardless of the Task Scheduler service''s default working directory (usually C:\Windows\System32).'
            break
        }
    }
}

function Test-TaskOrphanSchedule {
    <#
        .SYNOPSIS
        CHECK 7 — ORPHAN-SCHEDULE: disabled task with future triggers people
        may believe is still running. Informational only.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord
    )

    if ($TaskRecord.Enabled) { return }

    $hasFutureTrigger = @($TaskRecord.Triggers | Where-Object {
        $_.Enabled -and $_.StartBoundary -and ([datetime]$_.StartBoundary) -gt (Get-Date)
    }).Count -gt 0

    if ($hasFutureTrigger) {
        New-TaskFinding -Id 'ORPHAN-SCHEDULE' -Severity 'Info' -TaskName $TaskRecord.FullName `
            -Message 'Task is disabled but still has trigger(s) scheduled in the future — anyone reading the schedule alone might assume this task is active.' `
            -Suggestion 'If the task is permanently retired, delete it or remove its triggers rather than leaving it disabled with a live-looking schedule.'
    }
}

function Invoke-AllTaskChecks {
    <#
        .SYNOPSIS
        Runs all seven checks against a single TaskRecord and returns the
        combined finding list. This is the one function Public/Invoke-TaskAudit
        calls per task — keeps the "which checks exist" list in one place.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $TaskRecord,

        [string[]]$SearchPaths = @(),

        [scriptblock]$PathExists = { param($p) Test-Path -LiteralPath $p -PathType Leaf },

        [datetime]$Now = (Get-Date)
    )

    $findings = @()
    $findings += Test-TaskFailing -TaskRecord $TaskRecord
    $findings += Test-TaskUnresolvableAction -TaskRecord $TaskRecord -SearchPaths $SearchPaths -PathExists $PathExists
    $findings += Test-TaskSilent -TaskRecord $TaskRecord
    $findings += Test-TaskNeverRanOrStale -TaskRecord $TaskRecord -Now $Now
    $findings += Test-TaskOverPrivileged -TaskRecord $TaskRecord
    $findings += Test-TaskMissingWorkingDirectory -TaskRecord $TaskRecord
    $findings += Test-TaskOrphanSchedule -TaskRecord $TaskRecord

    return $findings | Where-Object { $_ }
}
