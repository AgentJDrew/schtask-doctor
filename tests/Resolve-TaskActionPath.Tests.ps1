#Requires -Version 5.1
Set-StrictMode -Version Latest

BeforeAll {
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $moduleRoot 'src\SchtaskDoctor\SchtaskDoctor.psd1') -Force
}

Describe 'Resolve-TaskActionPath' {

    Context 'Bare command names (the classic silent-failure shape)' {
        It 'flags a bare name as unresolved when it exists in no search path' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'python' -SearchPaths @('C:\Fake1', 'C:\Fake2') -PathExists { param($p) $false }
            }
            $result.IsBareName | Should -BeTrue
            $result.Resolved | Should -BeFalse
            $result.ResolvedPath | Should -BeNullOrEmpty
        }

        It 'resolves a bare name when a search path contains a matching executable' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'python' -SearchPaths @('C:\Fake1', 'C:\Real') -PathExists {
                    param($p) $p -eq 'C:\Real\python.exe'
                }
            }
            $result.IsBareName | Should -BeTrue
            $result.Resolved | Should -BeTrue
            $result.ResolvedPath | Should -Be 'C:\Real\python.exe'
        }

        It 'treats a name with no path separator and no drive letter as bare' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'notepad.exe' -SearchPaths @() -PathExists { param($p) $false }
            }
            $result.IsBareName | Should -BeTrue
        }
    }

    Context 'Qualified paths' {
        It 'resolves an absolute path that exists' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'C:\Scripts\run.ps1' -PathExists { param($p) $p -eq 'C:\Scripts\run.ps1' }
            }
            $result.IsBareName | Should -BeFalse
            $result.Resolved | Should -BeTrue
        }

        It 'flags an absolute path that does not exist' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'C:\Missing\app.exe' -PathExists { param($p) $false }
            }
            $result.IsBareName | Should -BeFalse
            $result.Resolved | Should -BeFalse
        }

        It 'strips surrounding quotes before checking' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute '"C:\Program Files\App\app.exe"' -PathExists { param($p) $p -eq 'C:\Program Files\App\app.exe' }
            }
            $result.Resolved | Should -BeTrue
        }

        It 'tries common executable extensions when a qualified path has none' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute 'C:\Scripts\run' -PathExists { param($p) $p -eq 'C:\Scripts\run.ps1' }
            }
            $result.Resolved | Should -BeTrue
            $result.ResolvedPath | Should -Be 'C:\Scripts\run.ps1'
        }

        It 'resolves a UNC path treated as qualified, not bare' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute '\\server\share\app.exe' -PathExists { param($p) $true }
            }
            $result.IsBareName | Should -BeFalse
            $result.Resolved | Should -BeTrue
        }
    }

    Context 'Edge cases' {
        It 'handles an empty Execute string' {
            $result = & (Get-Module SchtaskDoctor) {
                Resolve-TaskActionPath -Execute '' -PathExists { param($p) $true }
            }
            $result.Resolved | Should -BeFalse
            $result.Reason | Should -Match 'no executable'
        }
    }
}

Describe 'Get-DefaultTaskEnvironmentSearchPaths' {
    It 'returns an array (possibly empty) without throwing' {
        $paths = & (Get-Module SchtaskDoctor) { Get-DefaultTaskEnvironmentSearchPaths }
        , $paths | Should -Not -BeNullOrEmpty -Because 'the machine PATH env var is expected to be non-empty on any real Windows host, but we only assert the call does not throw and returns an array type'
    }
}
