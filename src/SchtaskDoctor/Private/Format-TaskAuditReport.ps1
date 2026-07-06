#Requires -Version 5.1
Set-StrictMode -Version Latest

$script:SeverityOrder = @{ Critical = 0; Warning = 1; Info = 2 }
$script:SeverityConsoleColor = @{ Critical = 'Red'; Warning = 'Yellow'; Info = 'Cyan' }

function Remove-TerminalControlCharacter {
    <#
        .SYNOPSIS
        Strips ASCII control characters (notably ESC, 0x1B) from a string
        before it is written to the host.

        .DESCRIPTION
        Task names/paths come from live Task Scheduler data and are
        attacker-influenceable: any principal able to create or rename a task
        (in its own folder, or via a malware persistence artifact) controls
        this string, and Windows permits most characters in a task name
        (only \/:*?"<>| are blocked — ESC and other control chars are not).
        Writing an unfiltered ESC sequence via Write-Host lets a crafted task
        name manipulate the admin's terminal (cursor movement, screen
        clearing, and on some emulators OSC-based tricks like title/clipboard
        manipulation). Report generation for Markdown/HTML/JSON is unaffected
        (Markdown/HTML escaping and JSON string encoding already neutralize
        control characters); this helper is only needed for the raw
        Write-Host console path.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    # Strip every C0 control character (0x00-0x1F, which includes ESC/0x1B,
    # CR, LF, and tab) plus DEL (0x7F). A single-line console report has no
    # legitimate use for any of them, and stripping the whole range (rather
    # than allow-listing CR/LF/Tab) is simpler and closes the door on any
    # other control character being used for terminal trickery.
    return ($Text -replace '[\x00-\x1F\x7F]', '')
}

function Get-SortedTaskFindings {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Findings)

    $Findings | Sort-Object -Property `
        @{ Expression = { $script:SeverityOrder[$_.Severity] } }, `
        TaskName, Id
}

function Write-TaskAuditConsoleReport {
    <#
        .SYNOPSIS
        Writes a severity-grouped, color-coded console report. Side-effecting
        by design (Write-Host) — kept out of the pure-function set on purpose,
        excluded from unit-test scope, exercised only via manual smoke test.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Findings,
        [Parameter(Mandatory)][int]$TaskCount
    )

    Write-Host ''
    Write-Host "SchtaskDoctor audit — $TaskCount task(s) scanned, $($Findings.Count) finding(s)" -ForegroundColor White
    Write-Host ('=' * 70) -ForegroundColor DarkGray

    if ($Findings.Count -eq 0) {
        Write-Host 'No issues found. Clean bill of health.' -ForegroundColor Green
        return
    }

    $sorted = Get-SortedTaskFindings -Findings $Findings
    foreach ($group in ($sorted | Group-Object Severity | Sort-Object { $script:SeverityOrder[$_.Name] })) {
        Write-Host ''
        Write-Host "[$($group.Name.ToUpperInvariant())] — $($group.Count) finding(s)" -ForegroundColor $script:SeverityConsoleColor[$group.Name]
        foreach ($f in $group.Group) {
            # TaskName is attacker-influenceable (see Remove-TerminalControlCharacter);
            # Id/Message/Suggestion are auditor-authored constants from
            # Test-TaskChecks.ps1, not task-derived, so they don't need it.
            $safeTaskName = Remove-TerminalControlCharacter -Text $f.TaskName
            Write-Host ("  {0}  {1}" -f $f.Id.PadRight(20), $safeTaskName) -ForegroundColor $script:SeverityConsoleColor[$f.Severity]
            Write-Host ("    {0}" -f $f.Message) -ForegroundColor Gray
            Write-Host ("    Fix: {0}" -f $f.Suggestion) -ForegroundColor DarkGray
        }
    }
    Write-Host ''
}

function ConvertTo-TaskAuditMarkdown {
    <#
        .SYNOPSIS
        Pure function: builds a Markdown report string from findings. Testable
        without any console/host dependency.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Findings,
        [Parameter(Mandatory)][int]$TaskCount,
        [datetime]$GeneratedAt = (Get-Date)
    )

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('# SchtaskDoctor Audit Report')
    [void]$sb.AppendLine()
    [void]$sb.AppendLine("Generated: $($GeneratedAt.ToString('yyyy-MM-dd HH:mm:ss'))")
    [void]$sb.AppendLine()
    [void]$sb.AppendLine("Tasks scanned: **$TaskCount**  |  Findings: **$($Findings.Count)**")
    [void]$sb.AppendLine()

    if ($Findings.Count -eq 0) {
        [void]$sb.AppendLine('No issues found. Clean bill of health.')
        return $sb.ToString()
    }

    $sorted = Get-SortedTaskFindings -Findings $Findings
    foreach ($group in ($sorted | Group-Object Severity | Sort-Object { $script:SeverityOrder[$_.Name] })) {
        [void]$sb.AppendLine("## $($group.Name) ($($group.Count))")
        [void]$sb.AppendLine()
        [void]$sb.AppendLine('| Check | Task | Message | Suggested Fix |')
        [void]$sb.AppendLine('|---|---|---|---|')
        foreach ($f in $group.Group) {
            $msg = $f.Message -replace '\|', '\|'
            $fix = $f.Suggestion -replace '\|', '\|'
            # TaskName comes from a live scheduled task's name/path and is
            # therefore attacker-influenceable data (any principal that can
            # create/rename a task in its own folder controls this string),
            # unlike Message/Suggestion which are auditor-authored text. It is
            # rendered inside a Markdown table cell AND inside a `code span`,
            # so it needs three escapes to stay inert if the report is later
            # rendered to HTML (GitHub, a wiki, VS Code preview, etc.):
            #   1) backslash-escape pipes so a "|" can't terminate the cell
            #      early and inject sibling cells/columns
            #   2) collapse literal backticks so the string can't close the
            #      code span early and let raw Markdown/HTML past it (a task
            #      name containing a backtick is valid on Windows)
            #   3) strip CR/LF so a multi-line name can't inject extra rows
            #      or break out of the table structure entirely
            $taskName = $f.TaskName -replace '\|', '\|' -replace '`', "'" -replace '[\r\n]+', ' '
            [void]$sb.AppendLine("| $($f.Id) | ``$taskName`` | $msg | $fix |")
        }
        [void]$sb.AppendLine()
    }

    return $sb.ToString()
}

function ConvertTo-TaskAuditHtml {
    <#
        .SYNOPSIS
        Pure function: builds a self-contained HTML report string from findings.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Findings,
        [Parameter(Mandatory)][int]$TaskCount,
        [datetime]$GeneratedAt = (Get-Date)
    )

    $severityColor = @{ Critical = '#c0392b'; Warning = '#b7791f'; Info = '#2c6fbb' }

    $rows = [System.Text.StringBuilder]::new()
    $sorted = Get-SortedTaskFindings -Findings $Findings
    foreach ($f in $sorted) {
        $color = $severityColor[$f.Severity]
        [void]$rows.AppendLine("<tr>")
        [void]$rows.AppendLine("<td><span class='badge' style='background:$color'>$([System.Net.WebUtility]::HtmlEncode($f.Severity))</span></td>")
        [void]$rows.AppendLine("<td><code>$([System.Net.WebUtility]::HtmlEncode($f.Id))</code></td>")
        [void]$rows.AppendLine("<td><code>$([System.Net.WebUtility]::HtmlEncode($f.TaskName))</code></td>")
        [void]$rows.AppendLine("<td>$([System.Net.WebUtility]::HtmlEncode($f.Message))</td>")
        [void]$rows.AppendLine("<td>$([System.Net.WebUtility]::HtmlEncode($f.Suggestion))</td>")
        [void]$rows.AppendLine("</tr>")
    }

    $emptyState = if ($Findings.Count -eq 0) { "<p class='clean'>No issues found. Clean bill of health.</p>" } else { '' }
    $tableDisplay = if ($Findings.Count -eq 0) { 'none' } else { 'table' }

    @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>SchtaskDoctor Audit Report</title>
<style>
  body { font-family: Segoe UI, Arial, sans-serif; margin: 2rem; background: #f7f7f9; color: #222; }
  h1 { margin-bottom: 0.2rem; }
  .meta { color: #555; margin-bottom: 1.5rem; }
  table { border-collapse: collapse; width: 100%; background: #fff; display: $tableDisplay; }
  th, td { border: 1px solid #ddd; padding: 0.5rem 0.75rem; text-align: left; vertical-align: top; }
  th { background: #2c2c34; color: #fff; }
  tr:nth-child(even) { background: #fafafa; }
  .badge { color: #fff; padding: 0.15rem 0.5rem; border-radius: 4px; font-size: 0.8rem; font-weight: 600; }
  .clean { color: #2e7d32; font-weight: 600; }
  code { background: #eee; padding: 0.1rem 0.3rem; border-radius: 3px; }
</style>
</head>
<body>
  <h1>SchtaskDoctor Audit Report</h1>
  <p class="meta">Generated: $($GeneratedAt.ToString('yyyy-MM-dd HH:mm:ss')) &nbsp;|&nbsp; Tasks scanned: $TaskCount &nbsp;|&nbsp; Findings: $($Findings.Count)</p>
  $emptyState
  <table>
    <thead><tr><th>Severity</th><th>Check</th><th>Task</th><th>Message</th><th>Suggested Fix</th></tr></thead>
    <tbody>
$($rows.ToString())
    </tbody>
  </table>
</body>
</html>
"@
}

function ConvertTo-TaskAuditJson {
    <#
        .SYNOPSIS
        Pure function: builds a JSON report string from findings.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Findings,
        [Parameter(Mandatory)][int]$TaskCount,
        [datetime]$GeneratedAt = (Get-Date)
    )

    $report = [ordered]@{
        generatedAt = $GeneratedAt.ToString('o')
        taskCount   = $TaskCount
        findingCount = $Findings.Count
        findings    = @(Get-SortedTaskFindings -Findings $Findings | ForEach-Object {
            [ordered]@{
                id         = $_.Id
                severity   = $_.Severity
                taskName   = $_.TaskName
                message    = $_.Message
                suggestion = $_.Suggestion
            }
        })
    }

    return $report | ConvertTo-Json -Depth 6
}
