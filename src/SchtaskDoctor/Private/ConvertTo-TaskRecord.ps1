#Requires -Version 5.1
Set-StrictMode -Version Latest

function Get-SafeProperty {
    <#
        .SYNOPSIS
        Reads a property that may not exist on the given object without
        tripping Set-StrictMode -Version Latest.

        .DESCRIPTION
        Real Task Scheduler CimInstance actions/triggers are polymorphic:
        an MSFT_TaskExecAction has Execute/Arguments/WorkingDirectory, but a
        COM handler, email, or message action does not. Under StrictMode,
        touching a missing property throws PropertyNotFoundException, so
        every read of an action/trigger-specific property goes through here.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        $InputObject,

        [Parameter(Mandatory)]
        [string]$Name,

        $Default = $null
    )

    if ($null -eq $InputObject) { return $Default }
    if ($InputObject.PSObject.Properties.Match($Name).Count -eq 0) { return $Default }
    return $InputObject.$Name
}

function ConvertTo-TaskRecord {
    <#
        .SYNOPSIS
        Normalizes a CimInstance ScheduledTask + its ScheduledTaskInfo into a
        flat, plain-data "task record" that every check function operates on.

        .DESCRIPTION
        This is the boundary between "real Windows objects" and "pure data".
        Everything downstream (Test-*.ps1 check functions) consumes only the
        shape produced here, so unit tests can build TaskRecords by hand
        (@{...} + this function, or literally hashtables shaped like the
        output) without ever touching Get-ScheduledTask.

        .PARAMETER Task
        A ScheduledTask object (from Get-ScheduledTask / Get-TaskScheduleTasks).

        .PARAMETER TaskInfo
        The corresponding ScheduledTaskInfo object (from Get-ScheduledTaskInfo).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Task,

        [Parameter(Mandatory)]
        [AllowNull()]
        $TaskInfo
    )

    $actions = @()
    foreach ($action in $Task.Actions) {
        # CimInstance actions expose Execute/Arguments/WorkingDirectory only
        # for MSFT_TaskExecAction (the common case). COM handler, email, and
        # message action types don't have those properties at all, so every
        # read goes through Get-SafeProperty to avoid StrictMode failures.
        $actionType = Get-SafeProperty -InputObject (Get-SafeProperty -InputObject $action -Name 'CimClass') -Name 'CimClassName' -Default $action.GetType().Name
        $actions += [pscustomobject]@{
            ActionType       = $actionType
            Execute          = [string](Get-SafeProperty -InputObject $action -Name 'Execute' -Default '')
            Arguments        = [string](Get-SafeProperty -InputObject $action -Name 'Arguments' -Default '')
            WorkingDirectory = [string](Get-SafeProperty -InputObject $action -Name 'WorkingDirectory' -Default '')
        }
    }

    $principal = $Task.Principal
    $triggers  = @()
    if ($Task.Triggers) {
        foreach ($t in $Task.Triggers) {
            $triggerType = Get-SafeProperty -InputObject (Get-SafeProperty -InputObject $t -Name 'CimClass') -Name 'CimClassName' -Default $t.GetType().Name
            $triggers += [pscustomobject]@{
                Enabled       = [bool](Get-SafeProperty -InputObject $t -Name 'Enabled' -Default $true)
                TriggerType   = $triggerType
                StartBoundary = [string](Get-SafeProperty -InputObject $t -Name 'StartBoundary' -Default '')
            }
        }
    }

    [pscustomobject]@{
        TaskName           = $Task.TaskName
        TaskPath           = $Task.TaskPath
        FullName           = ('{0}{1}' -f $Task.TaskPath, $Task.TaskName)
        State              = [string]$Task.State
        Enabled            = ($Task.State -ne 'Disabled')
        Actions            = $actions
        Triggers           = $triggers
        RunLevel           = [string](Get-SafeProperty -InputObject $principal -Name 'RunLevel' -Default '')
        UserId             = [string](Get-SafeProperty -InputObject $principal -Name 'UserId' -Default '')
        LogonType          = [string](Get-SafeProperty -InputObject $principal -Name 'LogonType' -Default '')
        LastTaskResult     = if ($TaskInfo) { $TaskInfo.LastTaskResult } else { $null }
        LastRunTime        = if ($TaskInfo) { $TaskInfo.LastRunTime } else { $null }
        NextRunTime        = if ($TaskInfo) { $TaskInfo.NextRunTime } else { $null }
        NumberOfMissedRuns = if ($TaskInfo) { $TaskInfo.NumberOfMissedRuns } else { $null }
        # Historian: whether the task's event-log history is enabled. Not
        # directly exposed by ScheduledTasks module; approximated by callers
        # via Get-ScheduledTaskInfo success/failure — real module wiring sets
        # this from schtasks /query /xml or the TaskEventsEnabled CIM prop
        # where available. Defaults to $null (unknown) when not supplied.
        HistoryEnabled     = Get-SafeProperty -InputObject $Task -Name 'HistoryEnabled' -Default $null
    }
}
