[CmdletBinding()]
param(
    [switch]$Full,
    [string[]]$Tests = @(),
    [string[]]$FormatPaths = @()
)

$ErrorActionPreference = 'Stop'

if ($Full -and $Tests.Count -gt 0) {
    throw 'Choose either -Full or -Tests, not both.'
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location $root
$lock = $null
try {
    foreach ($path in @($Tests) + @($FormatPaths)) {
        if (-not (Test-Path -LiteralPath $path)) {
            throw "Validation path does not exist: $path"
        }
    }
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        throw 'Flutter was not found in PATH.'
    }
    if ($FormatPaths.Count -gt 0 -and -not (Get-Command dart -ErrorAction SilentlyContinue)) {
        throw 'Dart was not found in PATH.'
    }

    $toolDirectory = Join-Path $root '.dart_tool'
    if (-not (Test-Path -LiteralPath $toolDirectory -PathType Container)) {
        throw 'Dependencies are not available. Run flutter pub get first.'
    }
    $lockPath = Join-Path $toolDirectory 'agent-validation.lock'
    try {
        $lock = [System.IO.File]::Open(
            $lockPath,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
    } catch [System.IO.IOException] {
        throw 'Another validation script holds the workspace lock. Wait for it to finish.'
    }

    if ($FormatPaths.Count -gt 0) {
        Write-Host '[validate] Checking formatting'
        & dart format --output=none --set-exit-if-changed @FormatPaths
        if ($LASTEXITCODE -ne 0) { throw "Dart formatting check failed ($LASTEXITCODE)." }
    }

    Write-Host '[validate] Analyzing'
    & flutter analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw "Flutter analysis failed ($LASTEXITCODE)." }

    Write-Host '[validate] Testing architecture boundaries'
    & flutter test --no-pub 'test/architecture/architecture_rules_test.dart'
    if ($LASTEXITCODE -ne 0) { throw "Architecture tests failed ($LASTEXITCODE)." }

    if ($Full) {
        Write-Host '[validate] Running full test suite'
        & flutter test --no-pub
        if ($LASTEXITCODE -ne 0) { throw "Flutter test suite failed ($LASTEXITCODE)." }
    } elseif ($Tests.Count -gt 0) {
        Write-Host '[validate] Running selected tests'
        & flutter test --no-pub @Tests
        if ($LASTEXITCODE -ne 0) { throw "Selected Flutter tests failed ($LASTEXITCODE)." }
    }

    Write-Host '[validate] Checks passed.'
} finally {
    if ($null -ne $lock) { $lock.Dispose() }
    Pop-Location
}
