#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force

    # Build a fake CimInstance-shaped ScheduledTask object without touching
    # the real Task Scheduler. Only the properties ConvertTo-TaskRecord reads
    # are populated.
    function script:New-FakeScheduledTask {
        param(
            [string]$TaskName = 'Nightly Sync',
            [string]$TaskPath = '\App\',
            [string]$State = 'Ready',
            [string]$Execute = 'python',
            [string]$Arguments = 'sync.py',
            [string]$WorkingDirectory = '',
            [string]$RunLevel = 'LeastPrivilege',
            [string]$UserId = 'DOMAIN\svc',
            [string]$LogonType = 'S4U',
            [bool]$TriggerEnabled = $true,
            [string]$TriggerType = 'MSFT_TaskDailyTrigger',
            [string]$StartBoundary = (Get-Date).ToString('o')
        )

        $action = [pscustomobject]@{
            Execute          = $Execute
            Arguments        = $Arguments
            WorkingDirectory = $WorkingDirectory
        }
        $trigger = [pscustomobject]@{
            Enabled       = $TriggerEnabled
            StartBoundary = $StartBoundary
        }
        $principal = [pscustomobject]@{
            RunLevel  = $RunLevel
            UserId    = $UserId
            LogonType = $LogonType
        }

        [pscustomobject]@{
            TaskName  = $TaskName
            TaskPath  = $TaskPath
            State     = $State
            Actions   = @($action)
            Triggers  = @($trigger)
            Principal = $principal
        }
    }
}

Describe 'ConvertTo-TaskRecord' {
    It 'flattens task + task-info into the expected TaskRecord shape' {
        $task = New-FakeScheduledTask
        $info = [pscustomobject]@{
            LastTaskResult     = 2147942402
            LastRunTime        = (Get-Date '2026-06-01')
            NextRunTime        = (Get-Date '2026-07-10')
            NumberOfMissedRuns = 2
        }

        $record = & (Get-Module SchtaskDoctor) { param($t, $i) ConvertTo-TaskRecord -Task $t -TaskInfo $i } $task $info

        $record.TaskName | Should -Be 'Nightly Sync'
        $record.TaskPath | Should -Be '\App\'
        $record.FullName | Should -Be '\App\Nightly Sync'
        $record.Enabled | Should -BeTrue
        $record.Actions[0].Execute | Should -Be 'python'
        $record.Actions[0].Arguments | Should -Be 'sync.py'
        $record.RunLevel | Should -Be 'LeastPrivilege'
        $record.UserId | Should -Be 'DOMAIN\svc'
        $record.LastTaskResult | Should -Be 2147942402
        $record.NumberOfMissedRuns | Should -Be 2
    }

    It 'marks Enabled=$false when task State is Disabled' {
        $task = New-FakeScheduledTask -State 'Disabled'
        $record = & (Get-Module SchtaskDoctor) { param($t) ConvertTo-TaskRecord -Task $t -TaskInfo $null } $task
        $record.Enabled | Should -BeFalse
    }

    It 'handles a $null TaskInfo without throwing' {
        $task = New-FakeScheduledTask
        { & (Get-Module SchtaskDoctor) { param($t) ConvertTo-TaskRecord -Task $t -TaskInfo $null } $task } | Should -Not -Throw
        $record = & (Get-Module SchtaskDoctor) { param($t) ConvertTo-TaskRecord -Task $t -TaskInfo $null } $task
        $record.LastTaskResult | Should -BeNullOrEmpty
    }

    It 'flattens multiple actions' {
        $task = New-FakeScheduledTask
        $task.Actions = @(
            [pscustomobject]@{ Execute = 'a.exe'; Arguments = ''; WorkingDirectory = '' }
            [pscustomobject]@{ Execute = 'b.exe'; Arguments = ''; WorkingDirectory = '' }
        )
        $record = & (Get-Module SchtaskDoctor) { param($t) ConvertTo-TaskRecord -Task $t -TaskInfo $null } $task
        $record.Actions.Count | Should -Be 2
        $record.Actions[1].Execute | Should -Be 'b.exe'
    }
}
