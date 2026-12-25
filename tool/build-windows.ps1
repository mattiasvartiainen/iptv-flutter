param(
    [string]$FlutterSdkPath = $env:IPTV_WINDOWS_FLUTTER_SDK,
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture
)

$ErrorActionPreference = 'Stop'

Set-Location (Join-Path $PSScriptRoot '..')

if ($FlutterSdkPath) {
    $flutterCommand = Join-Path $FlutterSdkPath 'bin\flutter.bat'
    if (-not (Test-Path -LiteralPath $flutterCommand -PathType Leaf)) {
        throw "Flutter SDK not found at '$FlutterSdkPath'. Pass -FlutterSdkPath pointing to an installed SDK."
    }
} else {
    $flutterCommand = (Get-Command flutter -ErrorAction SilentlyContinue).Source
    if (-not $flutterCommand) {
        throw 'Flutter was not found in PATH. Install Flutter and enable Windows desktop support.'
    }
}

Write-Host "Flutter executable: $flutterCommand"
$previousHostArch = $env:FLUTTER_HOST_ARCH
try {
    if ($Architecture) {
        $env:FLUTTER_HOST_ARCH = $Architecture
        Write-Host "Windows target architecture: $Architecture"
        $devicesJson = & $flutterCommand devices --machine
        if ($LASTEXITCODE -ne 0) {
            exit $LASTEXITCODE
        }
        # Cold Flutter caches can print progress before the JSON array.
        $deviceOutput = $devicesJson -join "`n"
        $jsonStart = [regex]::Match($deviceOutput, '(?m)^\s*\[(?=\s*(?:\{|\]))')
        if (-not $jsonStart.Success) {
            throw 'Flutter devices --machine did not return a JSON device array.'
        }
        $devices = $deviceOutput.Substring($jsonStart.Index) | ConvertFrom-Json
        $windowsDevice = $devices | Where-Object { $_.id -eq 'windows' }
        if (-not $windowsDevice -or $windowsDevice.targetPlatform -ne "windows-$Architecture") {
            throw "The selected Flutter SDK cannot target windows-$Architecture on this host. Use a Flutter SDK with Windows architecture selection support."
        }
    }

    if (-not (Test-Path 'windows')) {
        & $flutterCommand create --platforms=windows,web .
        if ($LASTEXITCODE -ne 0) {
            exit $LASTEXITCODE
        }
    }

    & $flutterCommand pub get
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }

    & $flutterCommand build windows --release @args
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }

    Write-Host 'Windows build completed. See Flutter output above for the executable path.'
} finally {
    if ($Architecture) {
        $env:FLUTTER_HOST_ARCH = $previousHostArch
    }
}
