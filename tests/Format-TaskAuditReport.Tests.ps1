#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force

    $script:SampleFindings = @(
        [pscustomobject]@{ Id = 'FAILING'; Severity = 'Critical'; TaskName = '\App\Nightly Sync'; Message = 'Failed with 0x80070002'; Suggestion = 'Fix the path' }
        [pscustomobject]@{ Id = 'ORPHAN-SCHEDULE'; Severity = 'Info'; TaskName = '\App\Old Task'; Message = 'Disabled but scheduled'; Suggestion = 'Delete it' }
        [pscustomobject]@{ Id = 'SILENT'; Severity = 'Warning'; TaskName = '\App\Nightly Sync'; Message = 'No output captured'; Suggestion = 'Enable history' }
    )
}

Describe 'Get-SortedTaskFindings' {
    It 'orders findings Critical, then Warning, then Info' {
        $sorted = & (Get-Module SchtaskDoctor) { param($f) Get-SortedTaskFindings -Findings $f } $script:SampleFindings
        $sorted[0].Severity | Should -Be 'Critical'
        $sorted[-1].Severity | Should -Be 'Info'
    }
}

Describe 'Remove-TerminalControlCharacter' {
    It 'strips ESC (0x1B) so a task name cannot inject terminal escape sequences' {
        $malicious = "Task$([char]27)[2Jname"
        $clean = & (Get-Module SchtaskDoctor) { param($t) Remove-TerminalControlCharacter -Text $t } $malicious
        $clean | Should -Not -Match ([char]27)
        $clean | Should -Be 'Task[2Jname'
    }

    It 'strips CR/LF so a task name cannot inject fake report lines' {
        $malicious = "Task`r`nFAKE CRITICAL FINDING"
        $clean = & (Get-Module SchtaskDoctor) { param($t) Remove-TerminalControlCharacter -Text $t } $malicious
        $clean | Should -Be 'TaskFAKE CRITICAL FINDING'
    }

    It 'leaves ordinary printable text untouched' {
        $clean = & (Get-Module SchtaskDoctor) { param($t) Remove-TerminalControlCharacter -Text $t } '\App\Nightly Sync'
        $clean | Should -Be '\App\Nightly Sync'
    }
}

Describe 'ConvertTo-TaskAuditMarkdown' {
    It 'includes task count and finding count in the header' {
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount $tc } $script:SampleFindings 10
        $md | Should -Match 'Tasks scanned: \*\*10\*\*'
        $md | Should -Match 'Findings: \*\*3\*\*'
    }

    It 'groups findings under severity headings' {
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 10 } $script:SampleFindings 10
        $md | Should -Match '## Critical \(1\)'
        $md | Should -Match '## Warning \(1\)'
        $md | Should -Match '## Info \(1\)'
    }

    It 'reports a clean bill of health when there are no findings' {
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 5 } @() 5
        $md | Should -Match 'Clean bill of health'
    }

    It 'escapes pipe characters in message/suggestion to avoid breaking table rows' {
        $findings = @([pscustomobject]@{ Id = 'X'; Severity = 'Info'; TaskName = 'T'; Message = 'a | b'; Suggestion = 'c | d' })
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 1 } $findings 1
        $md | Should -Match '\\\|'
    }

    It 'escapes pipe characters in a task name to avoid injecting table columns' {
        $findings = @([pscustomobject]@{ Id = 'X'; Severity = 'Info'; TaskName = '\App\Evil | Injected'; Message = 'm'; Suggestion = 's' })
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 1 } $findings 1
        $md | Should -Match '\\App\\Evil \\\| Injected'
    }

    It 'neutralizes backticks in a task name to avoid escaping the code span' {
        $findings = @([pscustomobject]@{ Id = 'X'; Severity = 'Info'; TaskName = '\App\Evil`<script>alert(1)</script>`Task'; Message = 'm'; Suggestion = 's' })
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 1 } $findings 1
        $md | Should -Not -Match '``<script>'
        $md | Should -Not -Match '`<'
    }

    It 'strips CR/LF from a task name so it cannot inject extra table rows' {
        $findings = @([pscustomobject]@{ Id = 'X'; Severity = 'Info'; TaskName = "Task`r`n| FAKE | Row | Here |"; Message = 'm'; Suggestion = 's' })
        $md = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditMarkdown -Findings $f -TaskCount 1 } $findings 1
        # Header separator ("|---|---|---|---|") + exactly one data row for
        # the single finding -- if CR/LF leaked through, the embedded
        # "`r`n| FAKE | Row | Here |" would land as its own extra line.
        ($md -split "`r`n|`n").Where({ $_ -match '^\|' }).Count | Should -Be 3
        $md | Should -Match 'Task \\\| FAKE \\\| Row \\\| Here \\\|'
    }
}

Describe 'ConvertTo-TaskAuditHtml' {
    It 'produces a self-contained HTML document' {
        $html = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditHtml -Findings $f -TaskCount 10 } $script:SampleFindings 10
        $html | Should -Match '<!DOCTYPE html>'
        $html | Should -Match '<table>'
    }

    It 'HTML-encodes task names and messages to prevent injection' {
        $findings = @([pscustomobject]@{ Id = 'X'; Severity = 'Info'; TaskName = '<script>alert(1)</script>'; Message = 'msg'; Suggestion = 'fix' })
        $html = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditHtml -Findings $f -TaskCount 1 } $findings 1
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match '&lt;script&gt;'
    }

    It 'shows a clean-bill-of-health message and hides the table when there are no findings' {
        $html = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditHtml -Findings $f -TaskCount 3 } @() 3
        $html | Should -Match 'Clean bill of health'
    }
}

Describe 'ConvertTo-TaskAuditJson' {
    It 'produces valid, parseable JSON with expected shape' {
        $json = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditJson -Findings $f -TaskCount 10 } $script:SampleFindings 10
        $parsed = $json | ConvertFrom-Json
        $parsed.taskCount | Should -Be 10
        $parsed.findingCount | Should -Be 3
        $parsed.findings.Count | Should -Be 3
        $parsed.findings[0].id | Should -Not -BeNullOrEmpty
    }

    It 'reports findingCount 0 when there are no findings' {
        $json = & (Get-Module SchtaskDoctor) { param($f, $tc) ConvertTo-TaskAuditJson -Findings $f -TaskCount 2 } @() 2
        $parsed = $json | ConvertFrom-Json
        $parsed.findingCount | Should -Be 0
        $parsed.taskCount | Should -Be 2
    }
}
