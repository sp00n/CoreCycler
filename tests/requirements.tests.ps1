# Tests for the programs that need to be installed
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main @(
    'Convert-SettingToNumber', 'Convert-RuntimePerCoreSetting', 'Import-Settings'
    'Test-IsDotNetInstalled', 'Initialize-AutomaticTestMode'
))

# The installed .NET versions, $null if .NET isn't installed at all
$installedVersions = $null

function Get-Command { if ($null -ne $installedVersions) { return [PSCustomObject] @{ 'Path' = 'C:\Program Files\dotnet\dotnet.exe' } } }
function Get-ChildItem { return $installedVersions | ForEach-Object { [PSCustomObject] @{ 'Name' = $_ } } }

# Everything else that happens when the Automatic Test Mode is initialized
function Test-IsPawnIoInstalled { return $true }
function Test-CreateNewSystemRestorePoint {}
function Add-AutoModeScheduledTask {}
function Remove-AutoModeScheduledTask {}
function Remove-AutoModeFile {}
function Get-IntelVoltageOffset { return @(0, 0) }
function Set-NewVoltageValues {}

$areWeAdmin       = $true
$isIntelProcessor = $false
$numPhysCores     = 2
$settings         = Import-Settings 'DEFAULT'
$settings.AutomaticTestMode.enableAutomaticAdjustment       = 1
$settings.AutomaticTestMode.startValues                     = @(-10)
$settings.AutomaticTestMode.createSystemRestorePoint        = 0
$settings.AutomaticTestMode.enableResumeAfterUnexpectedExit = 0


Test-Case '.NET 8 and every newer version can be used' {
    foreach ($version in '8.0.22', '9.0.11', '10.0.1', '11.0.0') {
        $Script:installedVersions = @('6.0.36', $version)
        Assert-Equal ($version + ' True') ($version + ' ' + (Test-IsDotNetInstalled))
    }
}

Test-Case 'older .NET versions cannot be used' {
    $Script:installedVersions = @('3.1.32', '6.0.36', '7.0.20')
    Assert-Equal $false (Test-IsDotNetInstalled)

    $Script:installedVersions = $null
    Assert-Equal $false (Test-IsDotNetInstalled)
}

Test-Case 'ryzen-smu-cli can run with a newer .NET version' {
    $configFile = Join-Path (Split-Path -Parent $Main) 'tools/ryzen-smu-cli/ryzen-smu-cli.runtimeconfig.json'
    $config     = [System.IO.File]::ReadAllText($configFile) | ConvertFrom-Json

    Assert-Equal 'Major' $config.runtimeOptions.rollForward
}

Test-Case 'the Automatic Test Mode for Ryzen needs .NET' {
    $Script:installedVersions = $null
    $errorMessage = ''

    try { Initialize-AutomaticTestMode } catch { $errorMessage = $_.Exception.Message }

    Assert-Equal 'FATAL ERROR: ' $errorMessage
    Assert-Output '.NET 8 or newer could not be found'
}

Test-Case 'nothing else needs .NET' {
    $Script:installedVersions = $null

    # Intel uses a different tool
    $isIntelProcessor = $true
    Initialize-AutomaticTestMode

    # No Automatic Test Mode
    $isIntelProcessor = $false
    $settings.AutomaticTestMode.enableAutomaticAdjustment = 0
    Initialize-AutomaticTestMode
}


Complete-Tests
