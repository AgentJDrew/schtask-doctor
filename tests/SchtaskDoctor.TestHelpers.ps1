#Requires -Version 5.1
Set-StrictMode -Version Latest

<#
    Shared synthetic-object builders for the Pester suite. Every test builds
    TaskRecord-shaped objects by hand here rather than touching real
    scheduled tasks — this file has zero dependency on Get-ScheduledTask*.
#>

function New-TestTaskRecord {
    [CmdletBinding()]
    param(
        [string]$TaskName = 'Test Task',
        [string]$TaskPath = '\Test\',
        [string]$State = 'Ready',
        [bool]$Enabled = $true,
        [array]$Actions = @(),
        [array]$Triggers = @(),
        [string]$RunLevel = 'LeastPrivilege',
        [string]$UserId = 'DOMAIN\testuser',
        [string]$LogonType = 'S4U',
        $LastTaskResult = 0,
        $LastRunTime = (Get-Date).AddHours(-1),
        $NextRunTime = (Get-Date).AddHours(23),
        [int]$NumberOfMissedRuns = 0,
        $HistoryEnabled = $true
    )

    [pscustomobject]@{
        TaskName           = $TaskName
        TaskPath           = $TaskPath
        FullName           = "$TaskPath$TaskName"
        State              = $State
        Enabled            = $Enabled
        Actions            = @($Actions)
        Triggers           = @($Triggers)
        RunLevel           = $RunLevel
        UserId             = $UserId
        LogonType          = $LogonType
        LastTaskResult     = $LastTaskResult
        LastRunTime        = $LastRunTime
        NextRunTime        = $NextRunTime
        NumberOfMissedRuns = $NumberOfMissedRuns
        HistoryEnabled     = $HistoryEnabled
    }
}

function New-TestTaskAction {
    [CmdletBinding()]
    param(
        [string]$ActionType = 'MSFT_TaskExecAction',
        [string]$Execute = 'C:\Windows\System32\cmd.exe',
        [string]$Arguments = '',
        [string]$WorkingDirectory = ''
    )

    [pscustomobject]@{
        ActionType       = $ActionType
        Execute          = $Execute
        Arguments        = $Arguments
        WorkingDirectory = $WorkingDirectory
    }
}

function New-TestTaskTrigger {
    [CmdletBinding()]
    param(
        [bool]$Enabled = $true,
        [string]$TriggerType = 'DailyTrigger',
        $StartBoundary = (Get-Date).AddDays(-30).ToString('o')
    )

    [pscustomobject]@{
        Enabled       = $Enabled
        TriggerType   = $TriggerType
        StartBoundary = $StartBoundary
    }
}
