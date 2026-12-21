# Tests for reading the config.ini
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main 'Convert-SettingToNumber', 'Convert-RuntimePerCoreSetting', 'Import-Settings', 'Import-UserSettings', 'Get-Settings')

function Test-WhichYCruncherBinary { return '00-x86' }
function Write-LogEntry {}

$scriptStartDateTime     = '2026-01-01_00-00-00'
$isIntelProcessor        = $false
$isHyperthreadingEnabled = $true
$CoreFromAutoMode        = -1
$configUserPath          = Join-Path $WorkDir 'config.ini'


<#
.DESCRIPTION
    Read a config.ini with the real functions
.PARAMETER content
    [String] The content of the config.ini
.OUTPUTS
    [Hashtable] The settings that the script would use
#>
function Get-SettingsFromConfig {
    param(
        [Parameter(Mandatory=$true)] [String] $content
    )

    [System.IO.File]::WriteAllText($configUserPath, $content)
    Get-Settings

    return $Script:settings
}


<#
.DESCRIPTION
    Check that a config.ini stops the script with a helpful message, and that the file stays the same
.PARAMETER content
    [String] The content of the config.ini
.PARAMETER message
    [String] A text that has to be part of the error message
.OUTPUTS
    [Void] Throws if this is not the case
#>
function Assert-ConfigIsRejected {
    param(
        [Parameter(Mandatory=$true)] [String] $content,
        [Parameter(Mandatory=$true)] [String] $message
    )

    $errorMessage = ''

    try {
        $null = Get-SettingsFromConfig $content
    }
    catch {
        $errorMessage = $_.Exception.Message
    }

    if (!$errorMessage.StartsWith('FATAL ERROR: ') -or !$errorMessage.Contains($message)) {
        throw('Expected a fatal error with "' + $message + '", but got "' + $errorMessage + '"')
    }

    Assert-Equal $content ([System.IO.File]::ReadAllText($configUserPath))
}


Test-Case 'the settings from the config.ini are being used' {
    $settings = Get-SettingsFromConfig "[General]`nstressTestProgram = YCRUNCHER`ncoresToIgnore = 3, 1`n[AutomaticTestMode]`nenableAutomaticAdjustment = 1`nstartValues = -30, -20"

    Assert-Equal 'ycruncher' $settings.General.stressTestProgram
    Assert-Equal @(1, 3) $settings.General.coresToIgnore
    Assert-Equal 1 $settings.AutomaticTestMode.enableAutomaticAdjustment
    Assert-Equal @(-30, -20) $settings.AutomaticTestMode.startValues
    Assert-Equal '' ($terminalOutput -Join '')
}

Test-Case 'the default values are being used for everything that is not in the config.ini' {
    $settings = Get-SettingsFromConfig "[Logging]`nlogLevel = 3"

    Assert-Equal 3 $settings.Logging.logLevel
    Assert-Equal 'prime95' $settings.General.stressTestProgram
    Assert-Equal 360 $settings.General.runtimePerCore
}

Test-Case 'comments can contain a "="' {
    $settings = Get-SettingsFromConfig "[General]`n  # numberOfThreads = 1`nnumberOfThreads = 2   # 1 = one thread, 2 = two threads"

    Assert-Equal 2 $settings.General.numberOfThreads
}

Test-Case 'the sections can be in any order' {
    $settings = Get-SettingsFromConfig "[yCruncher]`ntests = N63, VT3`n [General] `nstressTestProgram = YCRUNCHER"

    Assert-Equal 'ycruncher' $settings.General.stressTestProgram
    Assert-Equal @('N63', 'VT3') $settings.yCruncher.tests
}

Test-Case 'an invalid number stops the script and keeps the file' {
    Assert-ConfigIsRejected "[General]`ncoresToIgnore = 0-3" '"0-3" is not a valid number for the setting "coresToIgnore"'
    Assert-ConfigIsRejected "[AutomaticTestMode]`nenableAutomaticAdjustment = true" '"true" is not a valid number for the setting "enableAutomaticAdjustment"'
    Assert-ConfigIsRejected "[AutomaticTestMode]`nincrementBy = one" '"one" is not a valid number for the setting "incrementBy"'
    Assert-ConfigIsRejected "[Update]`nupdateCheckFrequency = daily" '"daily" is not a valid number for the setting "updateCheckFrequency"'
}

Test-Case 'the runtime per core can be set with hours, minutes and seconds' {
    $runtimes = [ordered] @{ '360' = 360; '6m' = 360; '90s' = 90; '1.5h' = 5400; '1h4m' = 3840; '1h 30m' = 5400; '1H 1M 1S' = 3661; 'Auto' = 'auto' }

    foreach ($runtime in $runtimes.GetEnumerator()) {
        $settings = Get-SettingsFromConfig ("[General]`nruntimePerCore = " + $runtime.Name)
        Assert-Equal ($runtime.Name + ' = ' + $runtime.Value) ($runtime.Name + ' = ' + $settings.General.runtimePerCore)
    }
}

Test-Case 'an invalid runtime per core stops the script and does not result in a test of 0 seconds' {
    foreach ($runtime in '10 minutes', '10 min', '6 m', '1 h', '1,5h', '90 seconds', '30m 1h', '6m 30', '0', '0m', '-5', 'ten') {
        Assert-ConfigIsRejected ("[General]`nruntimePerCore = " + $runtime) ('"' + $runtime + '" is not a valid runtime')
    }
}

Test-Case 'a corrupted file stops the script and is kept' {
    Assert-ConfigIsRejected ("`0" * 512) 'does not contain any settings'
}

Test-Case 'a setting without a section stops the script and keeps the file' {
    Assert-ConfigIsRejected "stressTestProgram = YCRUNCHER`n[General]`nnumberOfThreads = 2" 'The setting "stressTestProgram" does not belong to a [section]'
}

Test-Case 'a misspelled setting is reported and does not affect the other settings' {
    $settings = Get-SettingsFromConfig "[General]`nskipCoreOnErrors = 0`nnumberOfThreads = 2"

    Assert-Output 'Ignoring the unknown setting "skipCoreOnErrors" in the [General] section'
    Assert-Equal 1 $settings.General.skipCoreOnError
    Assert-Equal 2 $settings.General.numberOfThreads
}

Test-Case 'a line that is not a valid setting is reported' {
    $settings = Get-SettingsFromConfig "[General]`nruntimePerCore 1h`n`n   `nnumberOfThreads = 2"

    Assert-Output 'it is not a valid setting: runtimePerCore 1h'
    Assert-Equal 1 $terminalOutput.Count
    Assert-Equal 2 $settings.General.numberOfThreads
}

Test-Case 'y-cruncher tests that are not available for the selected version are reported and not used' {
    $general   = "[General]`nstressTestProgram = YCRUNCHER_OLD`n"
    $yCruncher = "[yCruncher]`nmode = 00-x86`ntests = BKT, BBP, SFTv4`n"

    # The order of the sections doesn't matter
    foreach ($config in ($general + $yCruncher), ($yCruncher + $general)) {
        $settings = Get-SettingsFromConfig $config

        Assert-Equal @('BKT', 'BBP') $settings.yCruncher.tests
        Assert-Output 'will not be run: SFTv4'
        $terminalOutput.Clear()
    }
}

Test-Case 'the default y-cruncher tests are also limited to the selected version' {
    $settings = Get-SettingsFromConfig "[General]`nstressTestProgram = YCRUNCHER_OLD`n[yCruncher]`nmode = 00-x86"

    Assert-Equal @('BKT', 'BBP') $settings.yCruncher.tests
}


Complete-Tests
