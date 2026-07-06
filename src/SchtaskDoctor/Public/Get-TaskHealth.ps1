#Requires -Version 5.1
Set-StrictMode -Version Latest

function Get-TaskHealth {
    <#
        .SYNOPSIS
        Deep-dive health report for a single scheduled task.

        .DESCRIPTION
        Read-only. Shows the last run result (decoded), a best-effort history
        of recent runs from the TaskScheduler operational event log (if
        available and permitted), the next scheduled run, an action
        resolution trace (does each action's executable resolve?), and every
        SchtaskDoctor finding for that one task.

        .PARAMETER TaskName
        The task name to inspect. Combine with -TaskPath to disambiguate
        tasks with the same name in different folders.

        .PARAMETER TaskPath
        Optional folder path of the task, e.g. '\MyApp\'.

        .EXAMPLE
        Get-TaskHealth -TaskName 'Nightly Sync'

        .EXAMPLE
        Get-TaskHealth -TaskName 'Nightly Sync' -TaskPath '\MyApp\'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$TaskName,

        [string]$TaskPath
    )

    # Get-ScheduledTask requires exact TaskName match; filter TaskPath after.
    try {
        $candidates = @(Get-TaskScheduleTasks -IncludeMicrosoft |
            Where-Object { $_.TaskName -eq $TaskName })
    }
    catch {
        Write-Error "Failed to look up task '$TaskName': $($_.Exception.Message)"
        return
    }

    if ($TaskPath) {
        $candidates = @($candidates | Where-Object { $_.TaskPath -eq $TaskPath })
    }

    if ($candidates.Count -eq 0) {
        Write-Error "No scheduled task named '$TaskName' was found$(if ($TaskPath) { " under path '$TaskPath'" })."
        return
    }
    if ($candidates.Count -gt 1) {
        $paths = ($candidates | ForEach-Object { $_.TaskPath }) -join ', '
        Write-Error "Multiple tasks named '$TaskName' were found (paths: $paths). Disambiguate with -TaskPath."
        return
    }

    $task = $candidates[0]
    $info = $null
    try {
        $info = Get-TaskScheduleInfo -Task $task
    }
    catch {
        Write-Warning "Could not retrieve task info: $($_.Exception.Message)"
    }

    $record = ConvertTo-TaskRecord -Task $task -TaskInfo $info
    $searchPaths = Get-DefaultTaskEnvironmentSearchPaths
    $findings = Invoke-AllTaskChecks -TaskRecord $record -SearchPaths $searchPaths

    $decodedLastResult = if ($null -ne $record.LastTaskResult) {
        Resolve-TaskResultCode -Code $record.LastTaskResult
    } else { $null }

    $actionTrace = foreach ($action in $record.Actions) {
        $resolution = Resolve-TaskActionPath -Execute $action.Execute -SearchPaths $searchPaths
        [pscustomobject]@{
            Execute      = $action.Execute
            Arguments    = $action.Arguments
            WorkingDirectory = $action.WorkingDirectory
            Resolved     = $resolution.Resolved
            ResolvedPath = $resolution.ResolvedPath
            Reason       = $resolution.Reason
        }
    }

    $recentHistory = @()
    try {
        $logName = 'Microsoft-Windows-TaskScheduler/Operational'
        if (Get-WinEvent -ListLog $logName -ErrorAction SilentlyContinue) {
            $taskFullName = $record.FullName
            $events = Get-WinEvent -LogName $logName -MaxEvents 500 -ErrorAction SilentlyContinue |
                Where-Object { $_.Message -like "*$taskFullName*" } |
                Select-Object -First 5
            $recentHistory = foreach ($e in $events) {
                [pscustomobject]@{
                    TimeCreated = $e.TimeCreated
                    Id          = $e.Id
                    LevelDisplayName = $e.LevelDisplayName
                    Message     = $e.Message
                }
            }
        }
    }
    catch {
        Write-Verbose "Recent history unavailable: $($_.Exception.Message)"
    }

    [pscustomobject]@{
        TaskName        = $record.TaskName
        TaskPath        = $record.TaskPath
        FullName        = $record.FullName
        State           = $record.State
        LastRunTime     = $record.LastRunTime
        NextRunTime     = $record.NextRunTime
        LastTaskResult  = $decodedLastResult
        ActionTrace     = @($actionTrace)
        RecentHistory   = @($recentHistory)
        Findings        = @($findings)
    }
}
