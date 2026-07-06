#Requires -Version 5.1
Set-StrictMode -Version Latest

$script:SeverityOrder = @{ Critical = 0; Warning = 1; Info = 2 }
$script:SeverityConsoleColor = @{ Critical = 'Red'; Warning = 'Yellow'; Info = 'Cyan' }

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
            Write-Host ("  {0}  {1}" -f $f.Id.PadRight(20), $f.TaskName) -ForegroundColor $script:SeverityConsoleColor[$f.Severity]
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
            [void]$sb.AppendLine("| $($f.Id) | ``$($f.TaskName)`` | $msg | $fix |")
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
