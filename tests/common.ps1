# Helper functions for the *.tests.ps1 files, which load this file with the dot operator
# The tests run the real functions from the scripts, only the things that need Windows or a running stress test are replaced

# Use the same mode as the main script
Set-StrictMode -Version 3.0

$testResults = @{ 'passed' = 0; 'failed' = 0 }

# Everything that would have been written to the terminal
$terminalOutput = [System.Collections.ArrayList]::new()


<#
.DESCRIPTION
    Get the parameters and global variables of the main script with their initial values, including the default settings
    Load them with the dot operator: . (Get-ScriptVariables $Main)
    The ones that need to run a command are skipped, e.g. to get the parent process
.PARAMETER path
    [String] The path to the script
.OUTPUTS
    [ScriptBlock] The assignments of the variables
#>
function Get-ScriptVariables {
    param(
        [Parameter(Mandatory=$true)] [String] $path
    )

    $ast = Get-ScriptAst $path

    $assignments  = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.Extent.Text + ' = ' + $_.DefaultValue.Extent.Text })
    $assignments += foreach ($statement in $ast.EndBlock.Statements) {
        # The variables are defined before the functions
        if ($statement -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            break
        }

        if (
            $statement -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $statement.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            !$statement.Find({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
        ) {
            # Some of them only work on Windows
            'try {' + [Environment]::NewLine + $statement.Extent.Text + [Environment]::NewLine + '} catch {}'
        }
    }

    return [ScriptBlock]::Create($assignments -Join [Environment]::NewLine)
}


<#
.DESCRIPTION
    Get functions from a script without running the script itself
    Load them with the dot operator: . (Get-ScriptFunctions $Main 'Import-Settings', 'Get-Settings')
.PARAMETER path
    [String] The path to the script
.PARAMETER names
    [String[]] The names of the functions
.OUTPUTS
    [ScriptBlock] The definitions of the functions
#>
function Get-ScriptFunctions {
    param(
        [Parameter(Mandatory=$true)] [String] $path,
        [Parameter(Mandatory=$true)] [String[]] $names
    )

    $ast = Get-ScriptAst $path

    $definitions = foreach ($name in $names) {
        $definition = $ast.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq $name }, $true)

        if (!$definition) {
            throw('Could not find the function "' + $name + '" in ' + $path)
        }

        $definition.Extent.Text
    }

    return [ScriptBlock]::Create($definitions -Join [Environment]::NewLine)
}


<#
.DESCRIPTION
    Parse a script
.PARAMETER path
    [String] The path to the script
.OUTPUTS
    [ScriptBlockAst] The syntax tree of the script
#>
function Get-ScriptAst {
    param(
        [Parameter(Mandatory=$true)] [String] $path
    )

    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [Ref] $null, [Ref] $parseErrors)

    if ($parseErrors.Count -gt 0) {
        throw($path + ' contains syntax errors: ' + $parseErrors[0].Message)
    }

    return $ast
}


<#
.DESCRIPTION
    Run a single test. It fails if the script block throws
.PARAMETER name
    [String] What the test checks
.PARAMETER test
    [ScriptBlock] The test
.OUTPUTS
    [Void]
#>
function Test-Case {
    param(
        [Parameter(Mandatory=$true)] [String] $name,
        [Parameter(Mandatory=$true)] [ScriptBlock] $test
    )

    $terminalOutput.Clear()

    try {
        $null = & $test
        $testResults['passed']++
        Write-Host('PASS  ' + $name)
    }
    catch {
        $testResults['failed']++
        Write-Host('FAIL  ' + $name) -ForegroundColor Red
        Write-Host('      ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
    }
}


<#
.DESCRIPTION
    Compare two values. Arrays are equal if they have the same entries in the same order
.PARAMETER expected
    [Mixed] The expected value
.PARAMETER actual
    [Mixed] The actual value
.OUTPUTS
    [Void] Throws if they are different
#>
function Assert-Equal {
    param(
        [Parameter(Mandatory=$true)][AllowNull()][AllowEmptyString()][AllowEmptyCollection()] $expected,
        [Parameter(Mandatory=$true)][AllowNull()][AllowEmptyString()][AllowEmptyCollection()] $actual
    )

    $expectedString = @($expected) -Join '|'
    $actualString   = @($actual) -Join '|'

    if ($expectedString -cne $actualString) {
        throw('Expected "' + $expectedString + '", but got "' + $actualString + '"')
    }
}


<#
.DESCRIPTION
    Check if a text appears in the terminal output
.PARAMETER text
    [String] The text to look for
.OUTPUTS
    [Void] Throws if the text does not appear
#>
function Assert-Output {
    param(
        [Parameter(Mandatory=$true)] [String] $text
    )

    if (!($terminalOutput -Join [Environment]::NewLine).Contains($text)) {
        throw('Expected "' + $text + '" in the output, but got "' + ($terminalOutput -Join ' / ') + '"')
    }
}


<#
.DESCRIPTION
    Show the result and end the test file. The exit code is the number of failed tests
.OUTPUTS
    [Void]
#>
function Complete-Tests {
    Write-Host('      ' + $testResults['passed'] + ' passed, ' + $testResults['failed'] + ' failed')
    exit $testResults['failed']
}


# Replacements for the output functions of the main script
function Write-Text($text) { [Void] $terminalOutput.Add([String] $text) }
function Write-ColorText($text, $foregroundColor, $backgroundColor) { [Void] $terminalOutput.Add([String] $text) }
function Write-VerboseText($text) {}
function Write-DebugText($text) {}
function Write-AppEventLog {}

# The real function ends the script
function Exit-WithFatalError($text, $lineNumber) { throw('FATAL ERROR: ' + $text) }
