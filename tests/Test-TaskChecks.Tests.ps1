#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force
    . (Join-Path $PSScriptRoot 'SchtaskDoctor.TestHelpers.ps1')
}

Describe 'Test-TaskFailing (CHECK 1: FAILING)' {
    It 'flags a task whose LastTaskResult is a known failure HRESULT' {
        $record = New-TestTaskRecord -LastTaskResult 2147942402 # 0x80070002
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskFailing -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'FAILING'
        $findings.Severity | Should -Be 'Critical'
        $findings.Message | Should -Match '0x80070002'
    }

    It 'does not flag a task with LastTaskResult 0 (success)' {
        $record = New-TestTaskRecord -LastTaskResult 0
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskFailing -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag a task with a benign non-zero code (still running)' {
        $record = New-TestTaskRecord -LastTaskResult 267009 # SCHED_S_TASK_RUNNING
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskFailing -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag when LastTaskResult is $null (info unavailable)' {
        $record = New-TestTaskRecord -LastTaskResult $null
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskFailing -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-TaskUnresolvableAction (CHECK 2: UNRESOLVABLE-ACTION)' {
    It 'flags a bare command name that does not resolve in the given search paths' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'sync.py')
        $findings = & (Get-Module SchtaskDoctor) {
            param($r) Test-TaskUnresolvableAction -TaskRecord $r -SearchPaths @('C:\Fake') -PathExists { param($p) $false }
        } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'UNRESOLVABLE-ACTION'
        $findings.Severity | Should -Be 'Critical'
        $findings.Message | Should -Match 'python'
    }

    It 'does not flag when the bare name resolves via search path' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'sync.py')
        $findings = & (Get-Module SchtaskDoctor) {
            param($r) Test-TaskUnresolvableAction -TaskRecord $r -SearchPaths @('C:\Real') -PathExists { param($p) $p -eq 'C:\Real\python.exe' }
        } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'flags a qualified path pointing to a nonexistent file' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'C:\DoesNotExist\app.exe')
        $findings = & (Get-Module SchtaskDoctor) {
            param($r) Test-TaskUnresolvableAction -TaskRecord $r -PathExists { param($p) $false }
        } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Message | Should -Match 'qualified path'
    }

    It 'does not flag a qualified path that exists' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'C:\Real\app.exe')
        $findings = & (Get-Module SchtaskDoctor) {
            param($r) Test-TaskUnresolvableAction -TaskRecord $r -PathExists { param($p) $true }
        } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'skips actions with an empty Execute value' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute '')
        $findings = & (Get-Module SchtaskDoctor) {
            param($r) Test-TaskUnresolvableAction -TaskRecord $r -PathExists { param($p) $false }
        } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-TaskSilent (CHECK 3: SILENT)' {
    It 'flags an action with no output redirection when history is disabled' {
        $record = New-TestTaskRecord -HistoryEnabled $false -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'sync.py')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskSilent -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'SILENT'
        $findings.Severity | Should -Be 'Warning'
    }

    It 'does not flag when history is enabled' {
        $record = New-TestTaskRecord -HistoryEnabled $true -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'sync.py')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskSilent -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag when arguments redirect output even with history disabled' {
        $record = New-TestTaskRecord -HistoryEnabled $false -Actions @(New-TestTaskAction -Execute 'cmd.exe' -Arguments '/c sync.py >> C:\logs\out.log 2>&1')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskSilent -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag when HistoryEnabled is unknown ($null)' {
        $record = New-TestTaskRecord -HistoryEnabled $null -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'sync.py')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskSilent -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-ActionCapturesOutput (helper for CHECK 3)' {
    It 'recognizes ">>" redirection' {
        $action = New-TestTaskAction -Arguments 'script.ps1 >> log.txt'
        (& (Get-Module SchtaskDoctor) { param($a) Test-ActionCapturesOutput -Action $a } $action) | Should -BeTrue
    }
    It 'recognizes "2>&1"' {
        $action = New-TestTaskAction -Arguments 'script.ps1 2>&1'
        (& (Get-Module SchtaskDoctor) { param($a) Test-ActionCapturesOutput -Action $a } $action) | Should -BeTrue
    }
    It 'recognizes -LogFile style flags' {
        $action = New-TestTaskAction -Arguments '-LogFile C:\logs\out.log'
        (& (Get-Module SchtaskDoctor) { param($a) Test-ActionCapturesOutput -Action $a } $action) | Should -BeTrue
    }
    It 'returns false for plain arguments with no redirection' {
        $action = New-TestTaskAction -Arguments 'sync.py --once'
        (& (Get-Module SchtaskDoctor) { param($a) Test-ActionCapturesOutput -Action $a } $action) | Should -BeFalse
    }
}

Describe 'Test-TaskNeverRanOrStale (CHECK 4: NEVER-RAN / STALE)' {
    It 'flags an enabled task with active triggers that has never run' {
        $record = New-TestTaskRecord -Enabled $true -LastRunTime $null -Triggers @(New-TestTaskTrigger)
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskNeverRanOrStale -TaskRecord $r -Now (Get-Date) } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'NEVER-RAN'
    }

    It 'does not flag a disabled task that never ran' {
        $record = New-TestTaskRecord -Enabled $false -LastRunTime $null -Triggers @(New-TestTaskTrigger)
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskNeverRanOrStale -TaskRecord $r -Now (Get-Date) } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'flags a daily task that has not run in far longer than its cadence implies' {
        $now = Get-Date '2026-07-06'
        $record = New-TestTaskRecord -Enabled $true -LastRunTime ($now.AddDays(-20)) -Triggers @(New-TestTaskTrigger -TriggerType 'DailyTrigger')
        $findings = & (Get-Module SchtaskDoctor) { param($r, $n) Test-TaskNeverRanOrStale -TaskRecord $r -Now $n } $record $now
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'STALE'
    }

    It 'does not flag a daily task that ran recently' {
        $now = Get-Date '2026-07-06'
        $record = New-TestTaskRecord -Enabled $true -LastRunTime ($now.AddHours(-5)) -Triggers @(New-TestTaskTrigger -TriggerType 'DailyTrigger')
        $findings = & (Get-Module SchtaskDoctor) { param($r, $n) Test-TaskNeverRanOrStale -TaskRecord $r -Now $n } $record $now
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag a task whose only triggers are logon-based (no inferable cadence)' {
        $now = Get-Date '2026-07-06'
        $record = New-TestTaskRecord -Enabled $true -LastRunTime ($now.AddDays(-90)) -Triggers @(New-TestTaskTrigger -TriggerType 'LogonTrigger')
        $findings = & (Get-Module SchtaskDoctor) { param($r, $n) Test-TaskNeverRanOrStale -TaskRecord $r -Now $n } $record $now
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag a task with no enabled triggers' {
        $record = New-TestTaskRecord -Enabled $true -LastRunTime $null -Triggers @(New-TestTaskTrigger -Enabled $false)
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskNeverRanOrStale -TaskRecord $r -Now (Get-Date) } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-TaskOverPrivileged (CHECK 5: OVER-PRIVILEGED)' {
    It 'flags RunLevel=Highest when the action does not look like it needs elevation' {
        $record = New-TestTaskRecord -RunLevel 'Highest' -Actions @(New-TestTaskAction -Execute 'C:\App\sync.exe' -Arguments '--once')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOverPrivileged -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'OVER-PRIVILEGED'
    }

    It 'does not flag RunLevel=Highest when the action clearly needs elevation (msiexec)' {
        $record = New-TestTaskRecord -RunLevel 'Highest' -Actions @(New-TestTaskAction -Execute 'msiexec.exe' -Arguments '/i app.msi')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOverPrivileged -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag RunLevel=LeastPrivilege' {
        $record = New-TestTaskRecord -RunLevel 'LeastPrivilege' -Actions @(New-TestTaskAction -Execute 'C:\App\sync.exe')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOverPrivileged -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'flags SYSTEM account touching a user-profile path' {
        $record = New-TestTaskRecord -UserId 'NT AUTHORITY\SYSTEM' -Actions @(New-TestTaskAction -Execute 'C:\Users\alice\scripts\run.ps1')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOverPrivileged -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'OVER-PRIVILEGED'
    }

    It 'does not flag SYSTEM account for a system-level path' {
        $record = New-TestTaskRecord -UserId 'NT AUTHORITY\SYSTEM' -Actions @(New-TestTaskAction -Execute 'C:\Windows\System32\cleanup.exe')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOverPrivileged -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-TaskMissingWorkingDirectory (CHECK 6: MISSING-WORKDIR)' {
    It 'flags a relative-looking argument path with no WorkingDirectory' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'scripts\sync.py' -WorkingDirectory '')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskMissingWorkingDirectory -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'MISSING-WORKDIR'
    }

    It 'does not flag when WorkingDirectory is set' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'scripts\sync.py' -WorkingDirectory 'C:\App')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskMissingWorkingDirectory -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag when arguments have no relative path shape' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments '--version' -WorkingDirectory '')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskMissingWorkingDirectory -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag when arguments already use absolute paths' {
        $record = New-TestTaskRecord -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'C:\App\scripts\sync.py' -WorkingDirectory '')
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskMissingWorkingDirectory -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Test-TaskOrphanSchedule (CHECK 7: ORPHAN-SCHEDULE)' {
    It 'flags a disabled task with a future-dated trigger' {
        $record = New-TestTaskRecord -Enabled $false -Triggers @(New-TestTaskTrigger -StartBoundary (Get-Date).AddDays(5).ToString('o'))
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOrphanSchedule -TaskRecord $r } $record
        $findings | Should -Not -BeNullOrEmpty
        $findings.Id | Should -Be 'ORPHAN-SCHEDULE'
        $findings.Severity | Should -Be 'Info'
    }

    It 'does not flag an enabled task with a future trigger (that is normal)' {
        $record = New-TestTaskRecord -Enabled $true -Triggers @(New-TestTaskTrigger -StartBoundary (Get-Date).AddDays(5).ToString('o'))
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOrphanSchedule -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }

    It 'does not flag a disabled task whose triggers are all in the past' {
        $record = New-TestTaskRecord -Enabled $false -Triggers @(New-TestTaskTrigger -StartBoundary (Get-Date).AddDays(-5).ToString('o'))
        $findings = & (Get-Module SchtaskDoctor) { param($r) Test-TaskOrphanSchedule -TaskRecord $r } $record
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-AllTaskChecks (integration of all seven checks)' {
    It 'reproduces the full silent-failure war story on one synthetic task' {
        $record = New-TestTaskRecord `
            -Enabled $true `
            -HistoryEnabled $false `
            -LastTaskResult 2147942402 `
            -LastRunTime (Get-Date '2026-06-16') `
            -Triggers @(New-TestTaskTrigger -TriggerType 'DailyTrigger') `
            -Actions @(New-TestTaskAction -Execute 'python' -Arguments 'scripts\sync.py' -WorkingDirectory '')

        $findings = & (Get-Module SchtaskDoctor) {
            param($r, $n) Invoke-AllTaskChecks -TaskRecord $r -SearchPaths @() -Now $n
        } $record (Get-Date '2026-07-06')

        $ids = $findings.Id | Sort-Object -Unique
        $ids | Should -Contain 'FAILING'
        $ids | Should -Contain 'UNRESOLVABLE-ACTION'
        $ids | Should -Contain 'SILENT'
        $ids | Should -Contain 'STALE'
        $ids | Should -Contain 'MISSING-WORKDIR'
    }

    It 'returns no findings for a healthy task' {
        $record = New-TestTaskRecord `
            -Enabled $true `
            -HistoryEnabled $true `
            -LastTaskResult 0 `
            -LastRunTime (Get-Date).AddHours(-2) `
            -RunLevel 'LeastPrivilege' `
            -Triggers @(New-TestTaskTrigger -TriggerType 'DailyTrigger') `
            -Actions @(New-TestTaskAction -Execute 'C:\App\sync.exe' -Arguments '--once >> C:\App\logs\out.log 2>&1' -WorkingDirectory 'C:\App')

        $findings = & (Get-Module SchtaskDoctor) {
            param($r, $sp) Invoke-AllTaskChecks -TaskRecord $r -SearchPaths $sp -PathExists { param($p) $true } -Now (Get-Date)
        } $record @('C:\Windows\System32')

        $findings | Should -BeNullOrEmpty
    }
}
