# Tests for the main loop, which runs the stress test on one core after the other
# The time, the log file of the stress test program and the Windows Event Log are simulated, the rest is the real code
param($Main, $Helper, $WorkDir)

. (Join-Path $PSScriptRoot 'common.ps1')
. (Get-ScriptVariables $Main)
. (Get-ScriptFunctions $Main @(
    'Convert-SettingToNumber', 'Convert-RuntimePerCoreSetting', 'Import-Settings'
    'Get-FormattedRuntimePerCoreString', 'Get-EstimatedYCruncherRuntimePerCore'
    'Get-NewLogfileEntries', 'Test-StressTestProgrammIsRunning', 'Add-ToErrorCollection'
    'Resolve-StressTestProgrammIsRunningError', 'Test-AutomaticTestModeIncrease', 'Show-FinalSummary'
    'Get-LastWheaError', 'Compare-WheaErrorEntries', 'Convert-WheaMessageToApicId', 'Convert-WheaMessageToCoreId'
))

# The main loop isn't a function, but it has a name
$isCoreRunner = { $args[0] -is [System.Management.Automation.Language.LabeledStatementAst] -and $args[0].Label -eq 'LoopCoreRunner' }
$coreRunner   = [ScriptBlock]::Create((Get-ScriptAst $Main).Find($isCoreRunner, $true).Extent.Text)


# The simulation
$now                   = [DateTime] '2026-01-01'
$pendingLogLines       = [System.Collections.Queue]::new()
$wheaEvents            = @()
$coreResults           = [System.Collections.ArrayList]::new()
$programIsRunning      = $true
$eventLogSummary       = ''
$stressTestLogFilePath = Join-Path $WorkDir 'stresstest.log'

function Get-Date($format) {
    return $(if ($format) { $now.ToString($format) } else { $now })
}

function Start-Sleep($seconds = 0, $milliseconds = 0) {
    $Script:now = $now.AddSeconds($seconds).AddMilliseconds($milliseconds)

    while ($pendingLogLines.Count -gt 0 -and $pendingLogLines.Peek().Time -le $now) {
        [System.IO.File]::AppendAllText($stressTestLogFilePath, $pendingLogLines.Dequeue().Line + "`r`n")
    }
}

function Get-WinEvent {
    [CmdletBinding()]
    param($filterHashtable, $maxEvents)

    return $wheaEvents | Where-Object { $_.TimeCreated -le $now } | Sort-Object RecordId -Descending | Select-Object -First $maxEvents
}

# This is called for everything that happens to a core, so it is a good way to get the results
function Write-AppEventLog($type, $infoString1) {
    $null = $infoString1 -Match '\d+'
    [Void] $coreResults.Add(($type -Replace 'core_', '') + ' ' + $Matches[0])
}

# The stress test program
function Get-Process { if ($programIsRunning) { return [PSCustomObject] @{ 'Id' = 1 } } }
function Get-StressTestProgramAffinities { return $cpuNumbersArray }

function Set-StressTestProgramAffinities($cpuArray) {
    if (!$programIsRunning) {
        throw('The stress test program is not running')
    }

    return $cpuArray
}

function Close-StressTestProgram {
    $Script:programIsRunning = $false
    [Void] $coreResults.Add('program closed')
}

function Start-StressTestProgram {
    $Script:programIsRunning = $true
    [Void] $coreResults.Add('program started')
}

# This is called for unexpected errors
function Write-ErrorText($errorArray) { throw($errorArray[0].Exception.Message) }


<#
.DESCRIPTION
    Run the main loop with a simulated stress test
.PARAMETER program
    [String] prime95 or ycruncher
.PARAMETER cores
    [Int[]] The cores to test
.PARAMETER log
    [Hashtable] The lines that the stress test program adds to its log file. The key is the time in seconds after the start
.PARAMETER whea
    [Hashtable] The WHEA errors. The key is the time in seconds after the start, the value is the core that reports it
    A core of -1 is an error that doesn't come from a core, but e.g. from a PCI Express device
.PARAMETER runtime
    [Int] The runtime per core in seconds. For the automatic runtime, this is the maximum
.PARAMETER fixedRuntime
    [Switch] Don't use the automatic runtime
.PARAMETER threads
    [Int] The number of threads
.PARAMETER sizes
    [Int[]] The FFT sizes to test with Prime95
.PARAMETER tests
    [String[]] The tests to run with y-cruncher
.OUTPUTS
    [String[]] What happened to the cores and the program: "started 0", "whea 0", "error 0", "finished 0", "program closed", ...
#>
function Start-CoreRunner {
    param(
        [String] $program = 'ycruncher',
        [Int[]] $cores = @(0),
        [Hashtable] $log = @{},
        [Hashtable] $whea = @{},
        [Int] $runtime = 24 * 60 * 60,
        [Switch] $fixedRuntime,
        [Int] $threads = 1,
        [Int[]] $sizes = @(4, 8),
        [String[]] $tests = @('N63', 'VT3')
    )

    $settings = Import-Settings 'DEFAULT'
    $settings.General.suspendPeriodically = 0
    $settings.General.flashOnError        = 0
    $settings.General.beepOnError         = 0
    $settings.General.numberOfThreads     = $threads
    $settings.General.runtimePerCore      = $(if ($fixedRuntime) { $runtime } else { 'auto' })
    $settings.yCruncher.tests             = $tests

    # The simulation
    $recordId                = 100
    $startDate               = $now
    $Script:pendingLogLines  = [System.Collections.Queue]::new()
    $Script:wheaEvents       = @()

    foreach ($entry in ($log.GetEnumerator() | Sort-Object Name)) {
        foreach ($line in $entry.Value) {
            $pendingLogLines.Enqueue(@{ 'Time' = $startDate.AddSeconds($entry.Name); 'Line' = $line })
        }
    }

    foreach ($entry in ($whea.GetEnumerator() | Sort-Object Name)) {
        $Script:wheaEvents += [PSCustomObject] @{
            'RecordId'    = $recordId++
            'TimeCreated' = $startDate.AddSeconds($entry.Name)
            'Id'          = $(if ($entry.Value -lt 0) { 17 } else { 19 })
            'Message'     = 'A corrected hardware error has occurred.'
            'Properties'  = @([PSCustomObject] @{ 'Value' = 1 }, [PSCustomObject] @{ 'Value' = $entry.Value * 2 })
        }
    }

    $coreResults.Clear()
    $Script:programIsRunning = $true
    [System.IO.File]::WriteAllText($stressTestLogFilePath, '')

    # The values that the main script sets before it starts with the first core
    $isPrime95                         = ($program -eq 'prime95')
    $isYCruncher                       = ($program -eq 'ycruncher')
    $isYCruncherWithLogging            = $isYCruncher
    $selectedStressTestProgram         = $program
    $logFileName                       = 'corecycler.log'
    $stressTestLogFileName             = 'stresstest.log'
    $fftSubarray                       = @($sizes | ForEach-Object { $_ * 1024 })
    $scriptStartDate                   = $now
    $iteration                         = 1
    $isHyperthreadingEnabled           = $true
    $expectedUsagePerCore              = 100 / 32
    $lowerLimitForProcessUsage         = 0.5
    $disableCpuUtilizationCheck        = 1
    $canUseWindowsEventLog             = $true
    $stressTestProcess                 = [PSCustomObject] @{ 'PriorityClass' = 'Normal' }
    $useAutomaticRuntimePerCore        = !$fixedRuntime
    $runtimePerCore                    = $runtime
    $cpuCheckIterations                = [Math]::Max(1, [Math]::Floor($runtimePerCore / $tickInterval))
    $runtimeRemaining                  = [Math]::Max(0, $runtimePerCore - ($cpuCheckIterations * $tickInterval))
    $numAvailableCores                 = $cores.Count
    [System.Collections.ArrayList] $coreTestOrderArray = $cores

    $Script:coresInfo                  = @{ 'apicIdToCore' = @{}; 'coreToCpus' = @{} }
    $Script:coresWithWheaErrorsCounter = @{}
    $Script:coresWithErrorsCounter     = @{}
    $Script:coresWithError             = @()
    $Script:coresWithIncompleteTest    = @()
    $Script:previousFileSize           = 0
    $Script:lastFilePosition           = 0
    $Script:lineCounter                = 0
    $Script:allLogEntries.Clear()

    for ($core = 0; $core -lt 16; $core++) {
        $coresInfo['coreToCpus'][$core]             = @(($core * 2), ($core * 2 + 1))
        $coresInfo['apicIdToCore'][$core * 2]       = $core
        $coresInfo['apicIdToCore'][$core * 2 + 1]   = $core
        $Script:coresWithWheaErrorsCounter[$core]   = 0
        $Script:coresWithErrorsCounter[$core]       = 0
    }

    $Script:storedWheaError = Get-LastWheaError

    $null = . $coreRunner

    # The summary for the terminal and the one for the Windows Event Log
    Show-FinalSummary
    $Script:eventLogSummary = Show-FinalSummary -ReturnText

    return $coreResults.ToArray()
}


Test-Case 'the automatic runtime ends when all y-cruncher tests have passed' {
    $results = Start-CoreRunner -cores 0, 1 -log @{
         60 = 'Running N63: Passed'
        120 = 'Running VT3: Passed'
        180 = 'Running N63: Passed'
        240 = 'Running VT3: Passed'
    }

    Assert-Equal @('started 0', 'finished 0', 'started 1', 'finished 1') $results
    Assert-Output 'All tests have been run for this core, proceeding to the next one'
}

Test-Case 'the automatic runtime ends when all FFT sizes have passed' {
    $results = Start-CoreRunner -program 'prime95' -cores 0, 1 -log @{
         60 = 'Self-test 4K passed!'
        120 = 'Self-test 8K passed!'
        180 = 'Self-test 4K passed!'
        240 = 'Self-test 8K passed!'
    }

    Assert-Equal @('started 0', 'finished 0', 'started 1', 'finished 1') $results
    Assert-Output 'All FFT sizes have been tested for this core, proceeding to the next one'
}

Test-Case 'the automatic runtime also ends when the two threads of Prime95 test the FFT sizes in a different order' {
    $sizes = @(1..20 | ForEach-Object { $_ * 4 })
    $log   = @{}

    # Both threads need 30 seconds per FFT size, so each of them has tested all sizes after 600 seconds
    for ($i = 0; $i -lt 40; $i++) {
        $log[30 * ($i + 1)] = @(
            'Self-test ' + $sizes[$i % 20] + 'K (thread 1 of 2) passed!'
            'Self-test ' + $sizes[19 - $i % 20] + 'K (thread 2 of 2) passed!'
        )
    }

    $startDate = $now
    $results   = Start-CoreRunner -program 'prime95' -threads 2 -cores 0, 1 -sizes $sizes -runtime 3600 -log $log

    Assert-Equal @('started 0', 'finished 0', 'started 1', 'finished 1') $results
    Assert-Equal 20 ([Math]::Floor(($now - $startDate).TotalMinutes))
}

Test-Case 'both threads of Prime95 have to pass on the same core' {
    $startDate = $now
    $results   = Start-CoreRunner -program 'prime95' -threads 2 -cores 0, 1 -log @{
         60 = 'Self-test 4K passed!', 'Self-test 4K passed!'
        120 = 'Self-test 8K passed!', 'Self-test 8K passed!', 'Self-test 4K passed!'    # One thread is already ahead
        180 = 'Self-test 4K passed!'
        240 = 'Self-test 8K passed!', 'Self-test 8K passed!'
        300 = 'Self-test 4K passed!'
    }

    Assert-Equal @('started 0', 'finished 0', 'started 1', 'finished 1') $results
    Assert-Equal 5 ([Math]::Floor(($now - $startDate).TotalMinutes))
}

Test-Case 'reaching the time limit of the automatic runtime does not complete the test' {
    $results = Start-CoreRunner -cores 1, 0 -runtime 90 -log @{ 60 = 'Running N63: Passed' }

    Assert-Equal @('started 1', 'started 0') $results
    Assert-Output 'WARNING: The test was not completed in 00h 01m'
    Assert-Output 'Not all tests have been run for this core'

    $results = Start-CoreRunner -program 'prime95' -cores 1, 0 -runtime 90 -log @{ 60 = 'Self-test 4K passed!' }

    Assert-Equal @('started 1', 'started 0') $results
    Assert-Output 'Not all FFT sizes have been tested for this core'

    # Nobody sees the warnings after a long run, so this needs to be in the summary
    Assert-Output ('WARNING: The test was not completed for:' + [Environment]::NewLine + ' - Core 0 (1x), Core 1 (1x)')
    Assert-Equal $true ($eventLogSummary -Match 'The test was not completed for:\s+- Core 0 \(1x\), Core 1 \(1x\)')
}

Test-Case 'a test does not count if the Curve Optimizer values have been changed by something else' {
    function Test-CurveOptimizerValuesApplied { return ($currentlyTestedCore -ne 0) }
    function Set-NewVoltageValues { [Void] $coreResults.Add('values set again') }

    $useCurveOptimizer = $true
    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 60

    Assert-Equal @('started 0', 'values set again', 'started 1', 'finished 1') $results
    Assert-Output 'WARNING: Something else has changed the Curve Optimizer values during this test!'
    Assert-Output ('WARNING: The test was not completed for:' + [Environment]::NewLine + ' - Core 0 (1x)')

    # The next core also needs the correct values if the time limit has been reached
    Assert-Equal @('started 0', 'values set again', 'started 1') (Start-CoreRunner -cores 0, 1 -runtime 60)
}

Test-Case 'an error is not missed while the Curve Optimizer values are being checked' {
    function Test-CurveOptimizerValuesApplied { Start-Sleep 2; return $true }

    $useCurveOptimizer = $true
    $log = @{
         60 = 'Running N63: Passed'
        120 = 'Running VT3: Passed'
        180 = 'Running N63: Passed'
        240 = 'Running VT3: Passed'
    }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') (Start-CoreRunner -cores 0, 1 -log $log -whea @{ 121 = 0 })

    $log[121] = 'Error(s) encountered on logical core 2'
    Assert-Equal @('started 0', 'error 0', 'started 1', 'finished 1') (Start-CoreRunner -cores 0, 1 -log $log)
}

Test-Case 'y-cruncher keeps on running after an error' {
    # The first error is found during the test, the second one by the last check at the end of the test
    $results = Start-CoreRunner -cores 0, 1, 2 -fixedRuntime -runtime 65 -log @{
        21 = 'Error(s) encountered on logical core 2'
        93 = 'Error(s) encountered on logical core 2'
    }

    Assert-Equal @('started 0', 'error 0', 'started 1', 'error 1', 'started 2', 'finished 2') $results
}

Test-Case 'Prime95 is restarted after an error' {
    $errorMessage = 'FATAL ERROR: Rounding was 0.5, expected less than 0.4', 'Hardware failure detected running 8K FFT size, consult stress.txt file.'
    $results      = Start-CoreRunner -program 'prime95' -cores 0, 1, 2 -fixedRuntime -runtime 65 -log @{ 21 = $errorMessage; 93 = $errorMessage }

    Assert-Equal @(
        'started 0', 'error 0', 'program closed', 'program started'
        'started 1', 'error 1', 'program closed', 'program started'
        'started 2', 'finished 2'
    ) $results
}

Test-Case 'a WHEA error shortly before the end of the automatic runtime is an error' {
    $results = Start-CoreRunner -cores 0, 1 -whea @{ 119 = 0 } -log @{
         60 = 'Running N63: Passed'
        120 = 'Running VT3: Passed'
        180 = 'Running N63: Passed'
        240 = 'Running VT3: Passed'
    }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') $results
}

Test-Case 'an error directly after the last passed test is still an error of this core' {
    $log = @{
         60 = 'Running N63: Passed'
        120 = 'Running VT3: Passed'
        180 = 'Running N63: Passed'
        240 = 'Running VT3: Passed'
    }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') (Start-CoreRunner -cores 0, 1 -log $log -whea @{ 120.3 = 0 })

    $log[120.3] = 'Error(s) encountered on logical core 2'
    Assert-Equal @('started 0', 'error 0', 'started 1', 'finished 1') (Start-CoreRunner -cores 0, 1 -log $log)
}

Test-Case 'a WHEA error shortly before the end of a fixed runtime is an error' {
    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 65 -whea @{ 64 = 0 }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') $results
}

Test-Case 'a WHEA error of the tested core is found if another core reports one right after it' {
    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 60 -whea @{ 21 = 0; 22 = 0; 23 = 5 }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') $results
    Assert-Equal 3 $coresWithWheaErrorsCounter[0]
    Assert-Output 'There are 3 new WHEA errors'
}

Test-Case 'a WHEA error of the tested core is found if another core reports hundreds of them after it' {
    $whea = @{ 21 = 0 }

    for ($i = 0; $i -lt 250; $i++) {
        $whea[22 + $i / 100] = 5
    }

    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 60 -whea $whea

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') $results
    Assert-Output 'There are 251 new WHEA errors'
}

Test-Case 'a WHEA error is not lost if the Event Log cannot be read a second time' {
    function Get-WinEvent($filterHashtable, $maxEvents, $errorAction) {
        if ($maxEvents -eq 1) {
            return $wheaEvents | Where-Object { $_.TimeCreated -le $now } | Select-Object -Last 1
        }
    }

    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 60 -whea @{ 21 = 0 }

    Assert-Equal @('started 0', 'whea 0', 'error 0', 'started 1', 'finished 1') $results
}

Test-Case 'a WHEA error of another core is only a warning' {
    $results = Start-CoreRunner -cores 0 -fixedRuntime -runtime 60 -whea @{ 21 = 5 }

    Assert-Equal @('started 0', 'whea 0', 'finished 0') $results
    Assert-Output 'the APIC ID from the WHEA message does not match the tested core!'
}

Test-Case 'a WHEA error that does not come from a core is only a warning' {
    $results = Start-CoreRunner -cores 0 -fixedRuntime -runtime 60 -whea @{ 21 = -1 }

    Assert-Equal @('started 0', 'whea 0', 'finished 0') $results
    Assert-Output 'WHEA EVENT ID:  17'
}

Test-Case 'a WHEA error is only reported once, and not for the next core' {
    $results = Start-CoreRunner -cores 0, 1 -fixedRuntime -runtime 60 -whea @{ -5 = 0; 21 = 5; 41 = 5 }

    Assert-Equal @('started 0', 'whea 0', 'whea 0', 'finished 0', 'started 1', 'finished 1') $results
    Assert-Equal 2 $coresWithWheaErrorsCounter[0]
    Assert-Equal 0 $coresWithWheaErrorsCounter[1]
}


Complete-Tests
