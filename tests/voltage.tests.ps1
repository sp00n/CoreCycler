# Tests for setting the Curve Optimizer values
# Only ryzen-smu-cli and the processor are simulated
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main 'Get-CurveOptimizerValues', 'Set-CurveOptimizerValues', 'Set-NewVoltageValues')

function Start-Sleep {}

# The simulated processor
$cpuValues        = @()    # The Curve Optimizer values
$numFailuresToSet = 0      # How many attempts to set the values will fail

function New-Object($typeName) {
    if ($typeName -ne 'System.Diagnostics.Process') {
        return Microsoft.PowerShell.Utility\New-Object $typeName
    }

    # Behaves like ryzen-smu-cli.exe
    $process = [PSCustomObject] @{ 'StartInfo' = $null; 'ExitCode' = 0; 'StandardOutput' = ''; 'StandardError' = '' }

    $process | Add-Member ScriptMethod Start {
        $stdOut = ''
        $stdErr = ''

        if ($this.StartInfo.Arguments -eq '--get-offsets-terse') {
            $stdOut = "Current PBO offsets:`r`n" + ($cpuValues -Join ',') + "`r`n"
        }
        elseif ($numFailuresToSet -gt 0) {
            $Script:numFailuresToSet--
            $this.ExitCode = 8
            $stdErr = "Did not find the expected amount of cores for mapping`r`n"
        }
        else {
            $Script:cpuValues = @($this.StartInfo.Arguments.Replace('--offset ', '') -Split ',')
            $stdOut = "Set logical core 0, physical core 0 offset to " + $cpuValues[0] + "!`r`n"
        }

        $this.StandardOutput = [System.IO.StringReader]::new($stdOut)
        $this.StandardError  = [System.IO.StringReader]::new($stdErr)
        return $true
    }

    $process | Add-Member ScriptMethod WaitForExit { return $true }
    $process | Add-Member ScriptMethod Close {}
    $process | Add-Member ScriptMethod Dispose {}

    return $process
}


$useCurveOptimizer    = $true
$numPhysCores         = 4
$voltageCurrentValues = @(-10, -20, -30, -40)


<#
.DESCRIPTION
    Get the error message of a script block
.PARAMETER code
    [ScriptBlock] The code to run
.OUTPUTS
    [String] The error message, or an empty string if there was no error
#>
function Get-ErrorMessage {
    param(
        [Parameter(Mandatory=$true)] [ScriptBlock] $code
    )

    try {
        $null = & $code
        return ''
    }
    catch {
        return $_.Exception.Message
    }
}


Test-Case 'the Curve Optimizer values are being set' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Set-NewVoltageValues

    Assert-Equal @(-10, -20, -30, -40) $cpuValues
}

Test-Case 'only the tested core gets its value if this has been selected' {
    $Script:cpuValues = @(0, 0, 0, 0)
    $setVoltageOnlyForTestedCore = $true
    $Script:currentlyTestedCore  = 2
    Set-NewVoltageValues

    Assert-Equal @(0, 0, -30, 0) $cpuValues
}

Test-Case 'setting the values is repeated if it has failed' {
    $Script:cpuValues        = @(0, 0, 0, 0)
    $Script:numFailuresToSet = 4
    Set-NewVoltageValues

    Assert-Equal @(-10, -20, -30, -40) $cpuValues
}

Test-Case 'the reason is included if the values cannot be set' {
    $Script:numFailuresToSet = 5
    $errorMessage = Get-ErrorMessage { Set-NewVoltageValues }

    if ($errorMessage -notmatch 'Exit Code: 8' -or $errorMessage -notmatch 'Did not find the expected amount of cores') {
        throw('Unexpected error message: ' + $errorMessage)
    }
}


Complete-Tests
