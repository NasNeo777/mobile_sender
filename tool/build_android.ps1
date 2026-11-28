param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$flutter = 'C:\Users\bigbu\fvm\versions\stable\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutter)) {
    $flutter = (Get-Command flutter -ErrorAction Stop).Source
}

$driveLetter = @('R', 'Q', 'P', 'N', 'M') |
    Where-Object { -not (Test-Path "${_}:\") } |
    Select-Object -First 1
if (-not $driveLetter) { throw 'No temporary drive letter is available for the Android build.' }

$mappedRoot = "${driveLetter}:\"
& subst "${driveLetter}:" $projectRoot
if ($LASTEXITCODE -ne 0) { throw "Could not map temporary build drive ${driveLetter}:." }

try {
    Push-Location $mappedRoot
    try {
        & $flutter clean
        if ($LASTEXITCODE -ne 0) { throw 'flutter clean failed.' }
        & $flutter pub get
        if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed.' }
        & $flutter build apk "--$($Configuration.ToLowerInvariant())"
        if ($LASTEXITCODE -ne 0) { throw "Android $Configuration APK build failed." }
    }
    finally {
        Pop-Location
    }
}
finally {
    & subst "${driveLetter}:" /d | Out-Null
}

$apkName = if ($Configuration -eq 'Release') { 'app-release.apk' } else { 'app-debug.apk' }
$apk = Join-Path $projectRoot "build\app\outputs\flutter-apk\$apkName"
Write-Host "APK: $apk" -ForegroundColor Green
