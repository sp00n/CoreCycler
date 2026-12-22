# Tests for writing the log file
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main 'Write-LogEntry')

$canUseLogFile = $true


<#
.DESCRIPTION
    Run the finally block of the main script if the log file cannot be written
    It exits the script, so it needs its own process
.PARAMETER code
    [String] The code that runs before the finally block
.OUTPUTS
    [String[]] What has been cleaned up
#>
function Get-CleanedUpItems {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyString()] [String] $code
    )

    $testScript   = Join-Path $WorkDir 'finally.ps1'
    $cleanupFile  = Join-Path $WorkDir 'cleanup.txt'
    $finallyBlock = ((Get-ScriptAst $Main).EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.TryStatementAst] } | Select-Object -Last 1).Finally.Extent.Text

    $testCode = @(
        (Get-ScriptVariables $Main).ToString()
        (Get-ScriptFunctions $Main 'Write-LogEntry', 'Write-Text', 'Write-ColorText', 'Write-VerboseText', 'Write-DebugText').ToString()

        # Everything that needs Windows
        'Add-Type "
            public static class ConsoleWindowMenu { public static int MF_STRING, SC_CLOSE; public static bool AppendMenu(object a, object b, object c, object d) { return true; } }
            public static class ChangeConsoleMode { public static bool SetMode(object a) { return true; } }
            namespace Windows { public static class PowerUtil { public static void StayAwake(bool a) {} } }
        "'
        'function Get-FileLock {}'

        # What needs to be cleaned up
        'function Remove-AutoModeScheduledTask { Add-Content -LiteralPath $cleanupFile "scheduled task" }'
        'function Remove-AutoModeFile { Add-Content -LiteralPath $cleanupFile "automode file" }'
        'function Restore-SafeVoltageValues { Add-Content -LiteralPath $cleanupFile "voltage values" }'

        # The path of the log file is a directory, so nothing can be written
        '$cleanupFile                = $args[1]'
        '$logFileFullPath            = $args[0]'
        '$logLevel                   = 2'
        '$canUseLogFile              = $true'
        '$canUseWindowsEventLog      = $false'
        '$parentMainWindowHandle     = [System.IntPtr]::Zero'
        '$parentMainWindowMenuHandle = [System.IntPtr]::Zero'
        '$consoleMode                = 0'
        '$fatalError                 = $true'
        'try { ' + $code + ' } finally ' + $finallyBlock
    )

    # Windows PowerShell needs a BOM
    [System.IO.File]::WriteAllText($testScript, ($testCode -Join [Environment]::NewLine), [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($cleanupFile, '')

    $output = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $testScript $WorkDir $cleanupFile

    # Make sure that writing the log file has really failed
    if (($output -Join '') -notmatch 'Could not write the log file') {
        throw('Unexpected output: ' + ($output -Join [Environment]::NewLine))
    }

    return [System.IO.File]::ReadAllLines($cleanupFile)
}


Test-Case 'adding a log entry keeps the information about the last error' {
    $logFileFullPath = Join-Path $WorkDir 'test.log'

    try {
        throw('The original error')
    }
    catch {
        Write-LogEntry 'Something went wrong'
    }

    Assert-Equal 'The original error' $Error[0].Exception.Message
    Assert-Equal 'Something went wrong' ([System.IO.File]::ReadAllText($logFileFullPath).Trim())
}

Test-Case 'everything is cleaned up if the log file cannot be written during the test' {
    Assert-Equal @('scheduled task', 'automode file', 'voltage values') (Get-CleanedUpItems 'Write-Text "Testing..."')
}

Test-Case 'everything is cleaned up if the log file cannot be written during the cleanup' {
    Assert-Equal @('scheduled task', 'automode file', 'voltage values') (Get-CleanedUpItems '')
}


Complete-Tests
