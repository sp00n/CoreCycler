# Tests for the config files in the /configs directory
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main 'Convert-SettingToNumber', 'Convert-RuntimePerCoreSetting', 'Import-Settings', 'Export-DefaultSettings')

$isIntelProcessor = $false
$configsPath      = Join-Path (Split-Path -Parent $Main) 'configs'


Test-Case 'default.config.ini contains the current default settings' {
    $configDefaultPath = Join-Path $WorkDir 'default.config.ini'
    Export-DefaultSettings

    $expected = [System.IO.File]::ReadAllText($configDefaultPath) -Split '\r?\n'
    $actual   = [System.IO.File]::ReadAllText((Join-Path $configsPath 'default.config.ini')) -Split '\r?\n'
    $firstDifference = Compare-Object $expected $actual | Select-Object -First 1

    if ($firstDifference) {
        throw('The file is not up to date, the first difference: ' + $firstDifference.InputObject)
    }
}


foreach ($configFile in (Get-ChildItem -Path $configsPath -Filter '*.ini')) {
    Test-Case ($configFile.Name + ' only contains known settings') {
        $defaultSettings = Import-Settings 'DEFAULT'
        $settings        = Import-Settings $configFile.FullName

        foreach ($section in $settings.Keys) {
            foreach ($name in $settings[$section].Keys) {
                if (!$defaultSettings.ContainsKey($section) -or !$defaultSettings[$section].ContainsKey($name)) {
                    throw('Unknown setting: [' + $section + '] ' + $name)
                }
            }
        }

        # No warnings
        Assert-Equal '' ($terminalOutput -Join '')
    }
}


Complete-Tests
