$ErrorActionPreference = 'Stop'
$build = Join-Path $PSScriptRoot 'build-windows.ps1'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "iptv-windows-build-$([guid]::NewGuid())"
$previousArch = $env:FLUTTER_HOST_ARCH
$previousMockArch = $env:IPTV_TEST_TARGET_ARCH
$previousMockLog = $env:IPTV_TEST_LOG

try {
    $bin = Join-Path $temp 'bin'
    New-Item -ItemType Directory -Path $bin | Out-Null
    @'
@echo off
echo %FLUTTER_HOST_ARCH%:%*>>"%IPTV_TEST_LOG%"
if "%1"=="devices" (
    echo [1/4] Flutter SDK
    echo [
    echo {"id":"windows","targetPlatform":"windows-%IPTV_TEST_TARGET_ARCH%"},
    echo {"id":"chrome","targetPlatform":"web-javascript"}
    echo ]
)
exit /b 0
'@ | Set-Content -LiteralPath (Join-Path $bin 'flutter.bat') -Encoding Ascii
    $env:IPTV_TEST_LOG = Join-Path $temp 'calls.txt'
    $env:FLUTTER_HOST_ARCH = 'original'

    foreach ($architecture in @('x64', 'arm64')) {
        $env:IPTV_TEST_TARGET_ARCH = $architecture
        & $build -FlutterSdkPath $temp -Architecture $architecture --dart-define=TEST=true
        if ($env:FLUTTER_HOST_ARCH -ne 'original') {
            throw 'The wrapper did not restore FLUTTER_HOST_ARCH.'
        }
    }

    $calls = Get-Content -LiteralPath $env:IPTV_TEST_LOG
    $expected = @(
        'x64:devices --machine',
        'x64:pub get',
        'x64:build windows --release --dart-define=TEST=true',
        'arm64:devices --machine',
        'arm64:pub get',
        'arm64:build windows --release --dart-define=TEST=true'
    )
    if (($calls -join '|') -ne ($expected -join '|')) {
        throw "Unexpected Flutter calls: $($calls -join '; ')"
    }

    $env:IPTV_TEST_TARGET_ARCH = 'x64'
    try {
        & $build -FlutterSdkPath $temp -Architecture arm64
        throw 'Expected an unsupported architecture to fail.'
    } catch {
        if ($_.Exception.Message -notlike '*cannot target windows-arm64*') {
            throw
        }
    }
    if ($env:FLUTTER_HOST_ARCH -ne 'original') {
        throw 'The wrapper did not restore FLUTTER_HOST_ARCH after failure.'
    }
    $calls = Get-Content -LiteralPath $env:IPTV_TEST_LOG
    if ($calls.Count -ne 7 -or $calls[-1] -ne 'arm64:devices --machine') {
        throw 'The unsupported architecture must not start a build.'
    }

    Write-Host 'Windows build wrapper tests passed.'
} finally {
    $env:FLUTTER_HOST_ARCH = $previousArch
    $env:IPTV_TEST_TARGET_ARCH = $previousMockArch
    $env:IPTV_TEST_LOG = $previousMockLog
    if (Test-Path -LiteralPath $temp) {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
