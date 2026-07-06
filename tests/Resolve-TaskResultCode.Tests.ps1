#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force
}

Describe 'Resolve-TaskResultCode' {

    Context 'Known HRESULT decoding' {
        It 'decodes 0x80070002 (file not found) as a known failure' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x80070002' }
            $result.IsSuccess | Should -BeFalse
            $result.Known | Should -BeTrue
            $result.Message | Should -Match 'ERROR_FILE_NOT_FOUND'
            $result.Hex | Should -Be '0x80070002'
        }

        It 'decodes 0x80070005 (access denied) as a known failure' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x80070005' }
            $result.IsSuccess | Should -BeFalse
            $result.Message | Should -Match 'ERROR_ACCESS_DENIED'
        }

        It 'decodes 0x8007010B (bad working directory) as a known failure' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x8007010B' }
            $result.IsSuccess | Should -BeFalse
            $result.Message | Should -Match 'ERROR_DIRECTORY'
        }

        It 'decodes 0x800704DD (not logged on) as a known failure' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x800704DD' }
            $result.IsSuccess | Should -BeFalse
            $result.Message | Should -Match 'ERROR_NOT_LOGGED_ON'
        }

        It 'decodes 0x41301 (still running) as benign/success' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x41301' }
            $result.IsSuccess | Should -BeTrue
            $result.Message | Should -Match 'SCHED_S_TASK_RUNNING'
        }

        It 'decodes 0x41303 (never ran) as benign/success' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x41303' }
            $result.IsSuccess | Should -BeTrue
            $result.Message | Should -Match 'SCHED_S_TASK_NOT_YET_RUN'
        }

        It 'decodes 0x8007052E (logon failure) as a known failure' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x8007052E' }
            $result.IsSuccess | Should -BeFalse
            $result.Message | Should -Match 'ERROR_LOGON_FAILURE'
        }

        It 'decodes 0 as success' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code 0 }
            $result.IsSuccess | Should -BeTrue
            $result.Known | Should -BeTrue
        }
    }

    Context 'Input format flexibility' {
        It 'accepts a plain decimal int equal to the hex value' {
            $fromHex = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0x80070002' }
            $fromDec = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code 2147942402 }
            $fromDec.Hex | Should -Be $fromHex.Hex
            $fromDec.Message | Should -Be $fromHex.Message
        }

        It 'accepts a negative Int32 HRESULT (as .NET commonly returns) and normalizes it' {
            # 0x80070002 as a signed Int32 is -2147024894
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code ([int]-2147024894) }
            $result.Hex | Should -Be '0x80070002'
            $result.IsSuccess | Should -BeFalse
        }

        It 'handles $null gracefully' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code $null }
            $result.Code | Should -Be 0
            $result.IsSuccess | Should -BeTrue
        }
    }

    Context 'Unknown codes' {
        It 'reports Known=$false for an unrecognized code but still returns a usable object' {
            $result = & (Get-Module SchtaskDoctor) { Resolve-TaskResultCode -Code '0xDEADBEEF' }
            $result.Known | Should -BeFalse
            $result.Message | Should -Match 'Unrecognized result code'
            $result.Hex | Should -Be '0xDEADBEEF'
        }
    }
}
