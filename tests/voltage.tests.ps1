# Tests for setting and restoring the Curve Optimizer / voltage offset values
# Only the processor and the programs that set the values are simulated
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main @(
    'Convert-SettingToNumber', 'Convert-RuntimePerCoreSetting', 'Import-Settings'
    'Get-CurveOptimizerValues', 'Set-CurveOptimizerValues', 'Test-CurveOptimizerValuesApplied'
    'Get-IntelVoltageOffset', 'Set-IntelVoltageOffset'
    'Initialize-AutomaticTestMode', 'Set-NewVoltageValues', 'Restore-SafeVoltageValues'
))

function Start-Sleep {}
function Test-IsDotNetInstalled { return $true }
function Test-IsPawnIoInstalled { return $true }
function Test-CreateNewSystemRestorePoint {}
function Remove-AutoModeScheduledTask {}
function Remove-AutoModeFile {}

# The simulated processor
$cpuValues        = @()    # The Curve Optimizer values, for Intel these are the voltage offsets of the CPU core and the CPU cache
$cpuMinimum       = -50    # The lowest value that the processor accepts
$canReadValues    = $true
$numFailuresToSet = 0      # How many attempts to set the values will fail

function New-Object($typeName) {
    if ($typeName -ne 'System.Diagnostics.Process') {
        return Microsoft.PowerShell.Utility\New-Object $typeName
    }

    # Behaves like ryzen-smu-cli.exe, resp. like IntelVoltageControl.exe for "show" and "set"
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
        elseif ($this.StartInfo.Arguments -eq 'show') {
            $stdOut = 'Plane 0: ' + $cpuValues[0] + ".0 mV`r`nPlane 1: 0.0 mV`r`nPlane 2: " + $cpuValues[1] + ".0 mV`r`nPlane 3: 0.0 mV`r`nPlane 4: 0.0 mV`r`n"
        }
        elseif ($this.StartInfo.Arguments -Match '^set --allow-overvolt --commit 0 (-?\d+) 2 (-?\d+)$') {
            $Script:cpuValues = @($Matches[1], $Matches[2])
            $stdOut = "Success`r`n"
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


$areWeAdmin           = $true
$isIntelProcessor     = $false
$useCurveOptimizer    = $true
$numPhysCores         = 4
$voltageCurrentValues = @(-10, -20, -30, -40)


<#
.DESCRIPTION
    Start the Automatic Test Mode
.PARAMETER startValues
    [Array] The setting from the config.ini
.OUTPUTS
    [Void]
#>
function Start-AutomaticTestMode {
    param(
        [Parameter(Mandatory=$true)] [Array] $startValues
    )

    $settings = Import-Settings 'DEFAULT'
    $settings.AutomaticTestMode.enableAutomaticAdjustment       = 1
    $settings.AutomaticTestMode.startValues                     = $startValues
    $settings.AutomaticTestMode.createSystemRestorePoint        = 0
    $settings.AutomaticTestMode.enableResumeAfterUnexpectedExit = 0

    Initialize-AutomaticTestMode
}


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

Test-Case 'the values from before the test are being restored' {
    $Script:cpuValues = @(0, -5, 5, 0)
    Start-AutomaticTestMode @(-30)
    Assert-Equal @(-30, -30, -30, -30) $cpuValues

    Restore-SafeVoltageValues
    Assert-Equal @(0, -5, 5, 0) $cpuValues
    Assert-Output 'The Curve Optimizer values have been set back to: 0, -5, 5, 0'
}

Test-Case 'a value that has caused an error is not being restored' {
    $Script:cpuValues = @(-20, -20, -20, -20)
    Start-AutomaticTestMode @('CurrentValues')

    # Core 1 was unstable with -20
    $Script:voltageCurrentValues[1] = -17
    Set-NewVoltageValues

    Restore-SafeVoltageValues
    Assert-Equal @(-20, -17, -20, -20) $cpuValues
}

Test-Case 'a higher value is also kept if there was no error' {
    # Nobody knows if the old value is stable
    $Script:cpuValues = @(-30, -30, -30, -30)
    Start-AutomaticTestMode @(-20)

    Restore-SafeVoltageValues
    Assert-Equal @(-20, -20, -20, -20) $cpuValues
}

Test-Case 'the values of all cores are being restored if only the tested core was set' {
    $Script:cpuValues = @(-5, -5, -5, -5)
    Start-AutomaticTestMode @(-30)
    $Script:setVoltageOnlyForTestedCore = $true
    $Script:currentlyTestedCore         = 2
    Set-NewVoltageValues
    Assert-Equal @(0, 0, -30, 0) $cpuValues

    Restore-SafeVoltageValues
    $Script:setVoltageOnlyForTestedCore = $false
    Assert-Equal @(-5, -5, -5, -5) $cpuValues
}

Test-Case 'the values are only being restored once, and only if they have been changed' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Start-AutomaticTestMode @(-30)
    Restore-SafeVoltageValues

    # Changed by the user afterwards
    $Script:cpuValues = @(-1, -2, -3, -4)
    Restore-SafeVoltageValues
    Assert-Equal @(-1, -2, -3, -4) $cpuValues
}

Test-Case 'restoring the values is repeated by the finally block if the script has exited in between' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Start-AutomaticTestMode @(-30)

    # This leaves the function like an exit does, e.g. because the log file cannot be written
    :LeaveScript while ($true) {
        function Write-VerboseText { break LeaveScript }
        Restore-SafeVoltageValues
    }

    function Write-VerboseText {}
    Assert-Equal @(-30, -30, -30, -30) $cpuValues

    Restore-SafeVoltageValues
    Assert-Equal @(0, 0, 0, 0) $cpuValues
}

Test-Case 'the user is asked to restart the computer if the values cannot be restored' {
    $Script:cpuValues = @(0, 0, 0, 0)
    Start-AutomaticTestMode @(-30)

    $Script:numFailuresToSet = 5
    Restore-SafeVoltageValues
    Assert-Output 'please restart your computer'
    Assert-Output 'Did not find the expected amount of cores'
}

Test-Case 'the values are being restored before a fatal error waits for the user' {
    . (Get-ScriptFunctions $Main 'Exit-WithFatalError')
    function Read-Host { throw('Waiting for the user') }
    $logFileFullPath = Join-Path $WorkDir 'test.log'

    $Script:cpuValues = @(0, 0, 0, 0)
    Start-AutomaticTestMode @(-30)

    Assert-Equal 'Waiting for the user' (Get-ErrorMessage { Exit-WithFatalError 6>$null })
    Assert-Equal @(0, 0, 0, 0) $cpuValues
}

Test-Case 'the voltage offsets of the core and the cache are being restored for Intel' {
    $isIntelProcessor = $true

    # They can be different, although the test always sets both to the same value
    $Script:cpuValues = @(-80, -30)
    Start-AutomaticTestMode @(-100)
    Assert-Equal @(-100, -100) $cpuValues

    Restore-SafeVoltageValues
    Assert-Equal @(-80, -30) $cpuValues
}

Test-Case 'a voltage offset that has caused an error is not being restored for Intel' {
    $isIntelProcessor = $true
    $Script:cpuValues = @(-80, -30)
    Start-AutomaticTestMode @('CurrentValues')
    Assert-Equal @(-80, -80) $cpuValues

    # It was unstable with -80
    $Script:voltageCurrentValues = @(-75) * $numPhysCores
    Set-NewVoltageValues

    Restore-SafeVoltageValues
    Assert-Equal @(-75, -30) $cpuValues
}


Complete-Tests
