#Requires -Version 5.1
Set-StrictMode -Version Latest

<#
    Decoder table for Task Scheduler LastTaskResult / exit codes.

    This is intentionally a pure, data-only function: given an integer or
    hex-looking result code, return a friendly explanation. No calls to
    Get-ScheduledTask* live here, which is what makes it trivial to unit test.
#>

# Module-scope lookup table. Keys are 8-digit uppercase hex strings (e.g.
# '80070002'), matched against the same format produced for the probe value
# in Resolve-TaskResultCode. String keys sidestep two numeric-literal traps
# that bit earlier drafts of this table:
#   1) PowerShell parses a hex literal like 0x80070002 as a *signed* Int32
#      (its top bit is set), so a later [uint32] cast on it throws a
#      range-checked overflow instead of reinterpreting the bit pattern.
#   2) Hand-transcribing each HRESULT to its decimal equivalent is exactly
#      the kind of arithmetic that is easy to get subtly wrong.
# Writing the same hex you'd see in Event Viewer / schtasks output as a
# string keeps the table self-verifying by inspection and immune to both.
# Sources: Task Scheduler error/success constants (winerror.h / taskschd.h) and
# common Win32 HRESULTs admins run into most often.
$script:TaskResultCodeMap = @{
    '00000000' = 'The operation completed successfully.'
    '00041301' = 'SCHED_S_TASK_RUNNING (0x41301) — the task is currently running.'
    '00041302' = 'SCHED_S_TASK_DISABLED (0x41302) — the task has been disabled.'
    '00041303' = 'SCHED_S_TASK_NOT_YET_RUN (0x41303) — the task has never been run.'
    '00041304' = 'SCHED_S_TASK_NO_MORE_RUNS (0x41304) — there are no more scheduled runs for this task.'
    '00041305' = 'SCHED_S_TASK_NOT_SCHEDULED (0x41305) — the task has no triggers, or the triggers are disabled.'
    '00041306' = 'SCHED_S_TASK_TERMINATED (0x41306) — the last run of the task was terminated by the user.'
    '00041307' = 'SCHED_S_TASK_NO_VALID_TRIGGERS (0x41307) — the task has no valid triggers, or all triggers are disabled.'
    '00041308' = 'SCHED_S_EVENT_TRIGGER (0x41308) — the event-triggered task has been triggered.'
    '80070002' = 'ERROR_FILE_NOT_FOUND (0x80070002) — the system cannot find the file specified. This is the classic silent failure: the action''s executable path (or a bare command name) did not resolve.'
    '80070003' = 'ERROR_PATH_NOT_FOUND (0x80070003) — the system cannot find the path specified. Check WorkingDirectory and the executable''s directory.'
    '80070005' = 'ERROR_ACCESS_DENIED (0x80070005) — access is denied. The account running the task lacks permission to the executable, working directory, or a resource it touches.'
    '800700A0' = 'ERROR_BAD_ARGUMENTS (0x800700A0) — one or more arguments are invalid.'
    '800700A1' = 'ERROR_BAD_PATHNAME (0x800700A1) — the specified path is invalid or malformed.'
    '8007010B' = 'ERROR_DIRECTORY (0x8007010B) — the working directory does not exist, or does not resolve to a directory. Set WorkingDirectory explicitly.'
    '800704DD' = 'ERROR_NOT_LOGGED_ON (0x800704DD) — the task is configured to run only when the user is logged on, but no interactive session was available.'
    '8007052E' = 'ERROR_LOGON_FAILURE (0x8007052E) — the stored credentials for the task''s run-as account are wrong or have expired.'
    'C000013A' = 'STATUS_CONTROL_C_EXIT (0xC000013A) — the process was terminated (e.g. by Ctrl+C, a forced stop, or exceeding its allotted run time).'
}

function ConvertTo-UInt32Code {
    <#
        .SYNOPSIS
        Normalizes an int/uint/hex-string task result code to an unsigned 32-bit integer.
    #>
    [CmdletBinding()]
    [OutputType([uint32])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        $Code
    )

    if ($null -eq $Code) {
        return [uint32]0
    }

    if ($Code -is [string]) {
        $trimmed = $Code.Trim()
        if ($trimmed -match '^0[xX][0-9a-fA-F]+$') {
            return [Convert]::ToUInt32($trimmed, 16)
        }
        # Decimal string (may be negative for signed HRESULTs represented as Int32)
        [int64]$parsed = 0
        if ([int64]::TryParse($trimmed, [ref]$parsed)) {
            return ConvertTo-UInt32Code -Code $parsed
        }
        return [uint32]0
    }

    # Numeric input. Int32 HRESULTs commonly come back negative from .NET
    # (e.g. 0x80070002 as Int32 is -2147024894), while the same value can
    # also arrive as a positive Int64/UInt32/double (2147942402). A checked
    # [uint32] or [int32] cast overflows on one side or the other, so take
    # the low 4 bytes of the Int64 representation directly — a bit
    # reinterpretation, not a range-checked numeric conversion.
    [int64]$asInt64 = [int64]$Code
    $bytes = [BitConverter]::GetBytes($asInt64)
    # Windows is always little-endian, so the low 32 bits of the Int64 are at
    # byte offset 0. This module only ever runs on Windows (Task Scheduler is
    # Windows-only), so that assumption is safe here.
    return [BitConverter]::ToUInt32($bytes, 0)
}

function Resolve-TaskResultCode {
    <#
        .SYNOPSIS
        Decodes a Task Scheduler LastTaskResult code into a friendly explanation.

        .DESCRIPTION
        Pure function — no system calls. Accepts an int, uint32, or hex string
        (e.g. '0x80070002') and returns an object with the normalized code,
        a hex string, whether it represents success, and a human explanation.

        .PARAMETER Code
        The result code as returned by Get-ScheduledTaskInfo's LastTaskResult,
        or an equivalent int/hex string.

        .OUTPUTS
        PSCustomObject with: Code (uint32), Hex (string), IsSuccess (bool), Message (string), Known (bool)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        $Code
    )

    $normalized = ConvertTo-UInt32Code -Code $Code
    $hexDigits = '{0:X8}' -f $normalized
    $hex = "0x$hexDigits"

    $known = $script:TaskResultCodeMap.ContainsKey($hexDigits)
    if ($known) {
        $message = $script:TaskResultCodeMap[$hexDigits]
    }
    else {
        $message = "Unrecognized result code $hex. Consult 'net helpmsg' or Microsoft error lookup for details."
    }

    $benignCodes = '00000000', '00041301', '00041302', '00041303', '00041304', '00041305', '00041307', '00041308'
    $isSuccess = $benignCodes -contains $hexDigits

    [pscustomobject]@{
        Code      = $normalized
        Hex       = $hex
        IsSuccess = $isSuccess
        Message   = $message
        Known     = $known
    }
}
