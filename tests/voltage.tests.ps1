# Tests for setting the Curve Optimizer values
# Only ryzen-smu-cli and the processor are simulated
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main 'Get-CurveOptimizerValues', 'Set-CurveOptimizerValues', 'Test-CurveOptimizerValuesApplied', 'Set-NewVoltageValues')

function Start-Sleep {}

# The simulated processor
$cpuValues        = @()    # The Curve Optimizer values
$cpuMinimum       = -50    # The lowest value that the processor accepts
$canReadValues    = $true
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

        if ($this.StartInfo.Arguments -eq '--get-offsets-terse' -and $canReadValues) {
            $stdOut = "Current PBO offsets:`r`n" + ($cpuValues -Join ',') + "`r`n"
        }
        elseif ($this.StartInfo.Arguments -eq '--get-offsets-terse') {
            $this.ExitCode = 8
        }
        elseif ($numFailuresToSet -gt 0) {
            $Script:numFailuresToSet--
            $this.ExitCode = 8
            $stdErr = "Did not find the expected amount of cores for mapping`r`n"
        }
        else {
            # The real program shows the same output if the processor rejects a value
            $newValues = @($this.StartInfo.Arguments.Replace('--offset ', '') -Split ',')
            $Script:cpuValues = for ($i = 0; $i -lt $newValues.Count; $i++) { $(if ([Int] $newValues[$i] -lt $cpuMinimum) { $cpuValues[$i] } else { $newValues[$i] }) }
            $stdOut = "Set logical core 0, physical core 0 offset to " + $newValues[0] + "!`r`n"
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

Test-Case 'the error message of ryzen-smu-cli is included if the values cannot be set' {
    $Script:numFailuresToSet = 5
    $errorMessage = Get-ErrorMessage { Set-NewVoltageValues }

    if ($errorMessage -notmatch 'Exit Code: 8' -or $errorMessage -notmatch 'Did not find the expected amount of cores') {
        throw('Unexpected error message: ' + $errorMessage)
    }
}

Test-Case 'a value that is rejected by the processor is an error' {
    $Script:cpuValues  = @(0, 0, 0, 0)
    $Script:cpuMinimum = -30
    $errorMessage = Get-ErrorMessage { Set-NewVoltageValues }
    $Script:cpuMinimum = -50

    if ($errorMessage -notmatch 'Values to set:  -10,-20,-30,-40' -or $errorMessage -notmatch 'Current values: -10,-20,-30,0') {
        throw('Unexpected error message: ' + $errorMessage)
    }
}

Test-Case 'it is detected if something else has changed the values' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Set-NewVoltageValues
    Assert-Equal $true (Test-CurveOptimizerValuesApplied)

    $Script:cpuValues = @(-10, -20, 0, -40)
    Assert-Equal $false (Test-CurveOptimizerValuesApplied)
}

Test-Case 'the values also do not count as applied if they cannot be read' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Set-NewVoltageValues

    $Script:canReadValues = $false
    $isApplied = Test-CurveOptimizerValuesApplied
    $Script:canReadValues = $true

    Assert-Equal $false $isApplied
}


Complete-Tests
