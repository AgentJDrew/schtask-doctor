#Requires -Version 5.1
Set-StrictMode -Version Latest

<#
    Thin wrappers around the ScheduledTasks module cmdlets.

    Every call into Get-ScheduledTask / Get-ScheduledTaskInfo in the whole
    module goes through these two functions. That is the seam Pester mocks
    against — nothing else in SchtaskDoctor talks to Task Scheduler directly,
    which means the check logic (Private/Test-*.ps1) can be unit tested with
    plain synthetic objects and zero real task-scheduler dependency.
#>

function Get-TaskScheduleTasks {
    <#
        .SYNOPSIS
        Returns raw ScheduledTask objects, optionally filtered by path and
        Microsoft-namespace inclusion.

        .PARAMETER TaskPath
        Optional wildcard filter on the task path (e.g. '\MyApp\*').

        .PARAMETER IncludeMicrosoft
        When set, tasks under \Microsoft\... are included. Default excludes them
        since they are noisy, first-party, and rarely actionable for admins.
    #>
    [CmdletBinding()]
    param(
        [string]$TaskPath,
        [switch]$IncludeMicrosoft
    )

    $params = @{}
    if ($TaskPath) { $params['TaskPath'] = $TaskPath }

    $tasks = Get-ScheduledTask @params -ErrorAction Stop

    if (-not $IncludeMicrosoft) {
        $tasks = $tasks | Where-Object { $_.TaskPath -notlike '\Microsoft\*' }
    }

    return $tasks
}

function Get-TaskScheduleInfo {
    <#
        .SYNOPSIS
        Returns the Get-ScheduledTaskInfo result for a single task object.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Task
    )

    return Get-ScheduledTaskInfo -InputObject $Task -ErrorAction Stop
}
