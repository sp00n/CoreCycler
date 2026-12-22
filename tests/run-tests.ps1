<#
.DESCRIPTION
    Runs the tests in this directory (*.tests.ps1)
    They neither start a stress test nor change any setting of the computer, and they do not need administrator rights

    powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1
.PARAMETER Filter
    [String] (optional) Only run the matching test files, e.g. "settings"
#>
param(
    [Parameter(Mandatory=$false)] [String] $Filter = '*'
)

$repositoryPath = Split-Path -Parent $PSScriptRoot
$powershellPath = (Get-Process -Id $PID).Path
$testFiles      = @(Get-ChildItem -Path $PSScriptRoot -Filter ($Filter + '.tests.ps1') | Sort-Object -Property Name)
$failedFiles    = @()

if ($testFiles.Count -lt 1) {
    Write-Host('No test files found for "' + $Filter + '"') -ForegroundColor Red
    exit 1
}

foreach ($testFile in $testFiles) {
    Write-Host('')
    Write-Host($testFile.Name) -ForegroundColor Cyan

    # A directory for temporary files
    $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ('corecycler-tests-' + [Guid]::NewGuid().ToString())
    $null    = New-Item -ItemType Directory -Path $workDir

    # Each file gets its own process, so that they cannot influence each other
    $testArguments = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', $testFile.FullName
        '-Main', (Join-Path $repositoryPath 'script-corecycler.ps1')
        '-Helper', (Join-Path (Join-Path $repositoryPath 'helpers') 'automode-startup-script.ps1')
        '-WorkDir', $workDir
    )

    & $powershellPath @testArguments

    if ($LASTEXITCODE -ne 0) {
        $failedFiles += $testFile.Name
    }

    Remove-Item -LiteralPath $workDir -Recurse -Force
}

Write-Host('')

if ($failedFiles.Count -gt 0) {
    Write-Host('There are failed tests in: ' + ($failedFiles -Join ', ')) -ForegroundColor Red
    exit 1
}

Write-Host('All tests have passed') -ForegroundColor Green
exit 0
