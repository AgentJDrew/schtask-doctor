#Requires -Version 5.1
Set-StrictMode -Version Latest

function Resolve-TaskActionPath {
    <#
        .SYNOPSIS
        Attempts to resolve an action's Execute value the way Task Scheduler's
        default (non-interactive, no-profile) environment would at run time.

        .DESCRIPTION
        Pure function: takes the Execute string plus an injectable list of
        "PATH-like" directories to search, and reports whether the path
        resolves. This mirrors the real failure mode this tool exists to
        catch: a bare command name (e.g. "python") that only resolves in an
        interactive shell because that shell's PATH included a user-profile
        directory (pyenv shims, a venv Scripts folder, nvm, etc.) that the
        Task Scheduler service context does not have.

        No filesystem or environment access happens inside this function
        except through the parameters given — callers (public functions)
        supply real $env:PATH-derived directories; tests supply synthetic
        ones. That split is what keeps this testable.

        .PARAMETER Execute
        The action's Execute string, e.g. 'python', 'C:\Scripts\run.ps1',
        '"C:\Program Files\App\app.exe"'.

        .PARAMETER SearchPaths
        Ordered list of directories to probe for a bare command name, standing
        in for PATH resolution. Caller decides what "default environment"
        means (typically the machine PATH env var, NOT the interactive user's
        PATH, since that's the whole point of the check).

        .PARAMETER PathExists
        Scriptblock predicate: given a full path, return $true if it exists.
        Defaults to Test-Path when not supplied, but tests inject a fake so
        no real disk I/O is required to exercise the logic.

        .OUTPUTS
        PSCustomObject: Execute, IsBareName, ResolvedPath (or $null),
        Resolved (bool), Reason (string)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Execute,

        [string[]]$SearchPaths = @(),

        [scriptblock]$PathExists = { param($p) Test-Path -LiteralPath $p -PathType Leaf }
    )

    $trimmed = $Execute.Trim().Trim('"')

    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return [pscustomobject]@{
            Execute      = $Execute
            IsBareName   = $false
            ResolvedPath = $null
            Resolved     = $false
            Reason       = 'Action has no executable configured.'
        }
    }

    # A "bare name" has no path separator and no drive/UNC qualifier —
    # exactly the shape that depends on PATH resolution at run time.
    $isBareName = ($trimmed -notmatch '[\\/]') -and ($trimmed -notmatch '^[A-Za-z]:')

    if (-not $isBareName) {
        # Qualified path (absolute or relative-with-separators). Resolve directly.
        $exists = & $PathExists $trimmed
        $resolvedPath = if ($exists) { $trimmed } else { $null }
        if (-not $exists -and ($trimmed -notmatch '\.[A-Za-z0-9]{1,4}$')) {
            # No extension given on a qualified path — try common executable extensions.
            foreach ($ext in '.exe', '.cmd', '.bat', '.ps1') {
                $candidate = $trimmed + $ext
                if (& $PathExists $candidate) {
                    $exists = $true
                    $resolvedPath = $candidate
                    break
                }
            }
        }
        return [pscustomobject]@{
            Execute      = $Execute
            IsBareName   = $false
            ResolvedPath = $resolvedPath
            Resolved     = [bool]$exists
            Reason       = if ($exists) { 'Qualified path resolved.' } else { "Qualified path does not exist: $trimmed" }
        }
    }

    # Bare name: probe candidate extensions across each search directory,
    # exactly like CreateProcess + PATHEXT would, but scoped to the
    # SearchPaths the caller supplied (the "default environment").
    $candidateExtensions = if ($trimmed -match '\.[A-Za-z0-9]{1,4}$') { @('') } else { '.exe', '.cmd', '.bat', '.com' }

    foreach ($dir in $SearchPaths) {
        if ([string]::IsNullOrWhiteSpace($dir)) { continue }
        foreach ($ext in $candidateExtensions) {
            $candidate = Join-Path -Path $dir -ChildPath ($trimmed + $ext)
            if (& $PathExists $candidate) {
                return [pscustomobject]@{
                    Execute      = $Execute
                    IsBareName   = $true
                    ResolvedPath = $candidate
                    Resolved     = $true
                    Reason       = "Resolved via search path: $dir"
                }
            }
        }
    }

    return [pscustomobject]@{
        Execute      = $Execute
        IsBareName   = $true
        ResolvedPath = $null
        Resolved     = $false
        Reason       = "Bare command name '$trimmed' did not resolve against any of $($SearchPaths.Count) search path(s). " +
                       'This is the classic silent failure: it may work in an interactive shell whose PATH differs from the Task Scheduler service context.'
    }
}

function Get-DefaultTaskEnvironmentSearchPaths {
    <#
        .SYNOPSIS
        Returns the directories Task Scheduler's default (non-interactive)
        environment would search for a bare command name — i.e. the machine
        PATH environment variable, NOT the interactive user's PATH.

        .DESCRIPTION
        Isolated into its own function so Pester can mock it and never touch
        the real environment.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()

    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (-not $machinePath) { return @() }
    return $machinePath -split ';' | Where-Object { $_ }
}
