#Requires -Version 5.1
Set-StrictMode -Version Latest

function Invoke-TaskAudit {
    <#
        .SYNOPSIS
        Audits Windows Scheduled Tasks for common silent-failure patterns and
        emits a findings report.

        .DESCRIPTION
        SchtaskDoctor is READ-ONLY: it never modifies, enables, disables, or
        deletes any scheduled task. It only inspects and reports.

        Runs seven checks against every matched task: FAILING,
        UNRESOLVABLE-ACTION, SILENT, NEVER-RAN/STALE, OVER-PRIVILEGED,
        MISSING-WORKDIR, and ORPHAN-SCHEDULE. See the README for full
        descriptions of each.

        .PARAMETER TaskPath
        Optional wildcard filter on task path, e.g. '\MyApp\*'. Default is all
        paths.

        .PARAMETER IncludeMicrosoft
        Include tasks under \Microsoft\... (excluded by default — first-party
        tasks are numerous and rarely actionable).

        .PARAMETER Format
        Output format: Console (default, color-coded to the host), Markdown,
        Html, or Json.

        .PARAMETER OutFile
        Path to write the report to. Required for Markdown/Html/Json unless
        -PassThru is also used. Console format ignores this parameter.

        .PARAMETER PassThru
        Also return the raw finding objects to the pipeline, regardless of
        -Format/-OutFile.

        .EXAMPLE
        Invoke-TaskAudit

        Console report of all non-Microsoft tasks.

        .EXAMPLE
        Invoke-TaskAudit -Format Markdown -OutFile .\audit.md

        Writes a Markdown report to audit.md.

        .EXAMPLE
        Invoke-TaskAudit -TaskPath '\MyCompany\*' -Format Json -OutFile .\audit.json

        Audits only tasks under \MyCompany\ and writes JSON output.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject], [void])]
    param(
        [string]$TaskPath,

        [switch]$IncludeMicrosoft,

        [ValidateSet('Console', 'Markdown', 'Html', 'Json')]
        [string]$Format = 'Console',

        [string]$OutFile,

        [switch]$PassThru
    )

    if ($Format -ne 'Console' -and -not $OutFile -and -not $PassThru) {
        Write-Warning "Format '$Format' was requested without -OutFile or -PassThru; the report will only be returned to the pipeline."
    }

    $getTasksParams = @{}
    if ($TaskPath) { $getTasksParams['TaskPath'] = $TaskPath }
    if ($IncludeMicrosoft) { $getTasksParams['IncludeMicrosoft'] = $true }

    try {
        $tasks = Get-TaskScheduleTasks @getTasksParams
    }
    catch {
        Write-Error "Failed to enumerate scheduled tasks: $($_.Exception.Message)"
        return
    }

    $tasks = @($tasks)
    $searchPaths = Get-DefaultTaskEnvironmentSearchPaths

    $allFindings = New-Object System.Collections.Generic.List[object]
    foreach ($task in $tasks) {
        $info = $null
        try {
            $info = Get-TaskScheduleInfo -Task $task
        }
        catch {
            Write-Warning "Could not retrieve task info for '$($task.TaskPath)$($task.TaskName)': $($_.Exception.Message)"
        }

        $record = ConvertTo-TaskRecord -Task $task -TaskInfo $info
        $findings = Invoke-AllTaskChecks -TaskRecord $record -SearchPaths $searchPaths
        foreach ($f in $findings) { $allFindings.Add($f) }
    }

    # .ToArray() rather than @($allFindings): under Windows PowerShell 5.1,
    # wrapping a List[object] directly in @() can throw "Argument types do
    # not match" from the dynamic binder (PSEnumerableBinder) in some
    # StrictMode contexts. ToArray() is the reliable, documented conversion.
    $findingsArray = $allFindings.ToArray()

    switch ($Format) {
        'Console' {
            Write-TaskAuditConsoleReport -Findings $findingsArray -TaskCount $tasks.Count
        }
        'Markdown' {
            $report = ConvertTo-TaskAuditMarkdown -Findings $findingsArray -TaskCount $tasks.Count
            if ($OutFile) { Set-Content -LiteralPath $OutFile -Value $report -Encoding UTF8 }
            elseif (-not $PassThru) { Write-Output $report }
        }
        'Html' {
            $report = ConvertTo-TaskAuditHtml -Findings $findingsArray -TaskCount $tasks.Count
            if ($OutFile) { Set-Content -LiteralPath $OutFile -Value $report -Encoding UTF8 }
            elseif (-not $PassThru) { Write-Output $report }
        }
        'Json' {
            $report = ConvertTo-TaskAuditJson -Findings $findingsArray -TaskCount $tasks.Count
            if ($OutFile) { Set-Content -LiteralPath $OutFile -Value $report -Encoding UTF8 }
            elseif (-not $PassThru) { Write-Output $report }
        }
    }

    if ($PassThru) {
        # Standard PowerShell pipeline semantics: an empty array return
        # unravels to $null for the caller (this is universal PS behavior,
        # not specific to this function — see about_Return_Statement). A
        # clean-bill-of-health run (zero findings) is therefore reported to
        # callers as $null / an empty collection when enumerated; test for
        # -not $findings or ($findings | Measure-Object).Count, not a
        # hardcoded array type.
        return $findingsArray
    }
}
