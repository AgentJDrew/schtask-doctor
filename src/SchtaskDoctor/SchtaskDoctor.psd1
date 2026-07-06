@{
    RootModule        = 'SchtaskDoctor.psm1'
    ModuleVersion     = '0.1.0'
    GUID              = '8d9c31b2-8fb6-4a67-ac3b-adc0bee0d311'
    Author            = 'Andrew Lazzeroni <andrewlazz8@gmail.com>'
    CompanyName       = 'Andrew Lazzeroni'
    Copyright         = '(c) 2026 Andrew Lazzeroni. MIT License.'
    Description       = 'Read-only Windows Task Scheduler health auditor. Finds silently-failing scheduled tasks (unresolvable actions, swallowed errors, stale schedules, over-privileged run levels) before they cost you.'
    PowerShellVersion = '5.1'

    FunctionsToExport = @('Invoke-TaskAudit', 'Get-TaskHealth')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()

    PrivateData = @{
        PSData = @{
            Tags         = @('TaskScheduler', 'Windows', 'SysAdmin', 'Monitoring', 'Audit', 'DevOps', 'Diagnostics')
            LicenseUri   = 'https://github.com/AgentJDrew/schtask-doctor/blob/main/LICENSE'
            ProjectUri   = 'https://github.com/AgentJDrew/schtask-doctor'
            ReleaseNotes = 'Initial release: Invoke-TaskAudit and Get-TaskHealth with seven read-only health checks (FAILING, UNRESOLVABLE-ACTION, SILENT, NEVER-RAN/STALE, OVER-PRIVILEGED, MISSING-WORKDIR, ORPHAN-SCHEDULE).'
        }
    }
}
