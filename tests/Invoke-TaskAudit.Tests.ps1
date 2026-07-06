#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force
}

Describe 'Invoke-TaskAudit (mocked Task Scheduler access)' {

    BeforeEach {
        # This is the whole point of the Get-TaskScheduleTasks / Get-TaskScheduleInfo
        # seam: Pester mocks these two functions and nothing in the module ever
        # calls the real Get-ScheduledTask / Get-ScheduledTaskInfo cmdlets during
        # a unit test run.
        $fakeTask = [pscustomobject]@{
            TaskName  = 'Nightly Sync'
            TaskPath  = '\App\'
            State     = 'Ready'
            Actions   = @([pscustomobject]@{ Execute = 'python'; Arguments = 'sync.py'; WorkingDirectory = '' })
            Triggers  = @([pscustomobject]@{ Enabled = $true; StartBoundary = (Get-Date).AddDays(-30).ToString('o') })
            Principal = [pscustomobject]@{ RunLevel = 'LeastPrivilege'; UserId = 'DOMAIN\svc'; LogonType = 'S4U' }
        }
        $fakeInfo = [pscustomobject]@{
            LastTaskResult     = 2147942402
            LastRunTime        = (Get-Date).AddDays(-20)
            NextRunTime        = (Get-Date).AddDays(1)
            NumberOfMissedRuns = 0
        }

        Mock -ModuleName SchtaskDoctor Get-TaskScheduleTasks { return @($fakeTask) }
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleInfo { return $fakeInfo }
        Mock -ModuleName SchtaskDoctor Get-DefaultTaskEnvironmentSearchPaths { return @('C:\NoSuchDir') }
    }

    It 'calls Get-TaskScheduleTasks and Get-TaskScheduleInfo rather than real cmdlets' {
        Invoke-TaskAudit -Format Json -PassThru | Out-Null
        Should -Invoke -ModuleName SchtaskDoctor Get-TaskScheduleTasks -Times 1 -Exactly
        Should -Invoke -ModuleName SchtaskDoctor Get-TaskScheduleInfo -Times 1 -Exactly
    }

    It 'returns findings via -PassThru reflecting the mocked failing task' {
        $findings = Invoke-TaskAudit -Format Json -PassThru
        $findings | Should -Not -BeNullOrEmpty
        ($findings.Id) | Should -Contain 'FAILING'
    }

    It 'writes a Markdown report to -OutFile' {
        $outFile = Join-Path $TestDrive 'report.md'
        Invoke-TaskAudit -Format Markdown -OutFile $outFile
        Test-Path $outFile | Should -BeTrue
        (Get-Content $outFile -Raw) | Should -Match 'SchtaskDoctor Audit Report'
    }

    It 'writes an Html report to -OutFile' {
        $outFile = Join-Path $TestDrive 'report.html'
        Invoke-TaskAudit -Format Html -OutFile $outFile
        Test-Path $outFile | Should -BeTrue
        (Get-Content $outFile -Raw) | Should -Match '<!DOCTYPE html>'
    }

    It 'writes a Json report to -OutFile that parses cleanly' {
        $outFile = Join-Path $TestDrive 'report.json'
        Invoke-TaskAudit -Format Json -OutFile $outFile
        Test-Path $outFile | Should -BeTrue
        { Get-Content $outFile -Raw | ConvertFrom-Json } | Should -Not -Throw
    }

    It 'passes -TaskPath through to Get-TaskScheduleTasks' {
        Invoke-TaskAudit -TaskPath '\App\*' -Format Json -PassThru | Out-Null
        Should -Invoke -ModuleName SchtaskDoctor Get-TaskScheduleTasks -Times 1 -Exactly -ParameterFilter {
            $TaskPath -eq '\App\*'
        }
    }

    It 'never calls the real Get-ScheduledTask cmdlet' {
        Mock -ModuleName SchtaskDoctor Get-ScheduledTask { throw 'Real Get-ScheduledTask should never be invoked in unit tests' }
        { Invoke-TaskAudit -Format Json -PassThru | Out-Null } | Should -Not -Throw
    }
}

Describe 'Invoke-TaskAudit (no findings)' {
    BeforeEach {
        # Invoke-TaskAudit's UNRESOLVABLE-ACTION check uses the real
        # filesystem (Test-Path) since Invoke-TaskAudit itself doesn't expose
        # a PathExists injection point (that seam exists one level down, in
        # Invoke-AllTaskChecks / Test-TaskUnresolvableAction, and is covered
        # directly in Test-TaskChecks.Tests.ps1). So this "healthy" fixture
        # must reference a path that genuinely exists on any Windows box.
        $healthyTask = [pscustomobject]@{
            TaskName  = 'Healthy Task'
            TaskPath  = '\App\'
            State     = 'Ready'
            Actions   = @([pscustomobject]@{ Execute = "$env:WINDIR\System32\cmd.exe"; Arguments = '/c exit 0 >> C:\App\logs\out.log 2>&1'; WorkingDirectory = "$env:WINDIR\System32" })
            Triggers  = @([pscustomobject]@{ Enabled = $true; StartBoundary = (Get-Date).AddDays(-1).ToString('o') })
            Principal = [pscustomobject]@{ RunLevel = 'LeastPrivilege'; UserId = 'DOMAIN\svc'; LogonType = 'S4U' }
        }
        $healthyInfo = [pscustomobject]@{
            LastTaskResult     = 0
            LastRunTime        = (Get-Date).AddHours(-1)
            NextRunTime        = (Get-Date).AddHours(23)
            NumberOfMissedRuns = 0
        }
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleTasks { return @($healthyTask) }
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleInfo { return $healthyInfo }
    }

    It 'reports zero findings for an all-healthy environment' {
        # An empty findings array unravels to $null across the PowerShell
        # pipeline (about_Return_Statement) -- this is universal behavior,
        # so "no findings" is asserted as null-or-empty, not array.Count.
        $findings = Invoke-TaskAudit -Format Json -PassThru
        $findings | Should -BeNullOrEmpty
    }
}

Describe 'Get-TaskHealth (mocked)' {
    BeforeEach {
        $fakeTask = [pscustomobject]@{
            TaskName  = 'Nightly Sync'
            TaskPath  = '\App\'
            State     = 'Ready'
            Actions   = @([pscustomobject]@{ Execute = 'python'; Arguments = 'sync.py'; WorkingDirectory = '' })
            Triggers  = @([pscustomobject]@{ Enabled = $true; StartBoundary = (Get-Date).AddDays(-30).ToString('o') })
            Principal = [pscustomobject]@{ RunLevel = 'LeastPrivilege'; UserId = 'DOMAIN\svc'; LogonType = 'S4U' }
        }
        $fakeInfo = [pscustomobject]@{
            LastTaskResult     = 2147942402
            LastRunTime        = (Get-Date).AddDays(-20)
            NextRunTime        = (Get-Date).AddDays(1)
            NumberOfMissedRuns = 0
        }
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleTasks { return @($fakeTask) }
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleInfo { return $fakeInfo }
    }

    It 'returns a deep-dive object for a task found by name' {
        $health = Get-TaskHealth -TaskName 'Nightly Sync'
        $health.TaskName | Should -Be 'Nightly Sync'
        $health.LastTaskResult.Hex | Should -Be '0x80070002'
        $health.Findings | Should -Not -BeNullOrEmpty
        $health.ActionTrace | Should -Not -BeNullOrEmpty
    }

    It 'writes an error when no task matches the given name' {
        Mock -ModuleName SchtaskDoctor Get-TaskScheduleTasks { return @() }
        $errorRecords = $null
        Get-TaskHealth -TaskName 'Nonexistent Task' -ErrorVariable errorRecords -ErrorAction SilentlyContinue | Out-Null
        $errorRecords | Should -Not -BeNullOrEmpty
    }
}
