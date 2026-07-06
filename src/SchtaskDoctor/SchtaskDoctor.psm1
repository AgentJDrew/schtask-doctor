#Requires -Version 5.1
Set-StrictMode -Version Latest

<#
    SchtaskDoctor root module.

    Loads Private (internal helpers, not exported) then Public (exported
    cmdlets) function files. Dot-sourcing keeps each function in its own file
    for readability while still shipping as a single module.
#>

$here = $PSScriptRoot

$privateFunctions = @(Get-ChildItem -Path (Join-Path $here 'Private') -Filter '*.ps1' -ErrorAction SilentlyContinue)
$publicFunctions  = @(Get-ChildItem -Path (Join-Path $here 'Public')  -Filter '*.ps1' -ErrorAction SilentlyContinue)

foreach ($file in ($privateFunctions + $publicFunctions)) {
    try {
        . $file.FullName
    }
    catch {
        throw "Failed to dot-source $($file.FullName): $($_.Exception.Message)"
    }
}

Export-ModuleMember -Function $publicFunctions.BaseName
