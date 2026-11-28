$ErrorActionPreference = 'Stop'
$validate = Join-Path $PSScriptRoot 'validate.ps1'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$global:validationCalls = [System.Collections.Generic.List[string]]::new()
$global:validationFailure = ''

function flutter {
    $call = $args -join ' '
    $global:validationCalls.Add("flutter $call")
    $global:LASTEXITCODE = if ($call -eq $global:validationFailure) { 7 } else { 0 }
}

function dart {
    $call = $args -join ' '
    $global:validationCalls.Add("dart $call")
    $global:LASTEXITCODE = if ($call -eq $global:validationFailure) { 7 } else { 0 }
}

function Assert-Calls([string[]]$Expected) {
    if (($global:validationCalls -join '|') -ne ($Expected -join '|')) {
        throw "Unexpected calls: $($global:validationCalls -join '; ')"
    }
    $global:validationCalls.Clear()
}

function Assert-Fails([scriptblock]$Action, [string]$Message) {
    try {
        & $Action
    } catch {
        if ($_.Exception.Message -like "*$Message*") { return }
        throw
    }
    throw "Expected failure containing: $Message"
}

$architecture = 'flutter test --no-pub test/architecture/architecture_rules_test.dart'
& $validate
Assert-Calls @('flutter analyze --no-pub', $architecture)

& $validate -Full -FormatPaths 'lib/models/content_item.dart'
Assert-Calls @(
    'dart format --output=none --set-exit-if-changed lib/models/content_item.dart',
    'flutter analyze --no-pub',
    $architecture,
    'flutter test --no-pub'
)

& $validate -Tests @('test/playback_adapter_test.dart', 'test/playback_error_test.dart')
Assert-Calls @(
    'flutter analyze --no-pub',
    $architecture,
    'flutter test --no-pub test/playback_adapter_test.dart test/playback_error_test.dart'
)

Assert-Fails { & $validate -Full -Tests 'test/playback_adapter_test.dart' } 'Choose either'
Assert-Fails { & $validate -Tests 'test/no-such-test.dart' } 'does not exist'
Assert-Calls @()

$global:validationFailure = 'analyze --no-pub'
Assert-Fails { & $validate } 'Flutter analysis failed'
Assert-Calls @('flutter analyze --no-pub')

$global:validationFailure = 'test --no-pub test/architecture/architecture_rules_test.dart'
Assert-Fails { & $validate -Full } 'Architecture tests failed'
Assert-Calls @('flutter analyze --no-pub', $architecture)

$global:validationFailure = 'test --no-pub test/playback_adapter_test.dart'
Assert-Fails { & $validate -Tests 'test/playback_adapter_test.dart' } 'Selected Flutter tests failed'
Assert-Calls @('flutter analyze --no-pub', $architecture, 'flutter test --no-pub test/playback_adapter_test.dart')

$global:validationFailure = 'format --output=none --set-exit-if-changed lib/models/content_item.dart'
Assert-Fails { & $validate -FormatPaths 'lib/models/content_item.dart' } 'Dart formatting check failed'
Assert-Calls @('dart format --output=none --set-exit-if-changed lib/models/content_item.dart')
$global:validationFailure = ''

$lock = [System.IO.File]::Open(
    (Join-Path $root '.dart_tool/agent-validation.lock'),
    [System.IO.FileMode]::OpenOrCreate,
    [System.IO.FileAccess]::ReadWrite,
    [System.IO.FileShare]::None
)
try {
    Assert-Fails { & $validate } 'workspace lock'
    Assert-Calls @()
} finally {
    $lock.Dispose()
}

Write-Host 'Validation script tests passed.'
