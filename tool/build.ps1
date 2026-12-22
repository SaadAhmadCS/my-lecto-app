# Build and run Lecto without having to remember the flags.
#
#   .\tool\build.ps1 dev            run the dev build on the phone
#   .\tool\build.ps1 public         build the APK you hand to people
#   .\tool\build.ps1 public -Bundle build the AAB for Play
#
# The dev build has no INTERNET permission and no keys compiled in, so it
# cannot send anything even if every consent toggle were on.

param(
    [Parameter(Position = 0)]
    [ValidateSet('dev', 'public')]
    [string]$Flavor = 'dev',

    [switch]$Bundle,
    [switch]$Release
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$envFile = "env/$Flavor.json"
if (-not (Test-Path $envFile)) {
    if ($Flavor -eq 'public') {
        Write-Error @"
env/public.json is missing.

Copy env/public.example.json to env/public.json and paste in the real keys.
It is gitignored on purpose, so it never reaches the repo.
"@
    }
    Write-Error "$envFile is missing."
}

# Play forbids an app that updates itself, so the Play bundle is built from
# env/play.json: public.json without UPDATE_MANIFEST_URL. With no address the
# app's own update check is switched off.
if ($Bundle) {
    $envFile = "env/play.json"
    if (-not (Test-Path $envFile)) {
        Write-Error "env/play.json is missing. Copy env/public.json to env/play.json and delete its UPDATE_MANIFEST_URL line."
    }
    if ((Get-Content $envFile -Raw) -match 'UPDATE_MANIFEST_URL') {
        Write-Error "env/play.json still has UPDATE_MANIFEST_URL. Google Play rejects apps that update themselves; delete that line."
    }
}

$common = @("--flavor", $Flavor, "--dart-define-from-file=$envFile")

if ($Flavor -eq 'dev' -and -not $Release -and -not $Bundle) {
    Write-Host "Running the dev build (no network permission)..." -ForegroundColor Cyan
    & flutter run @common
    exit $LASTEXITCODE
}

# A release build of this project has twice reused a stale AOT snapshot: the
# build reports success, the APK is the right size and launches fine, and the
# Dart code inside is whatever was there several edits ago. Nothing warns you.
# Cleaning first costs two minutes and removes the whole class of problem.
Write-Host "Cleaning first (this project has shipped stale Dart twice)..." -ForegroundColor DarkGray
& flutter clean | Out-Null
& flutter pub get | Out-Null

if ($Bundle) {
    Write-Host "Building the Play bundle..." -ForegroundColor Cyan
    & flutter build appbundle --release @common
} else {
    Write-Host "Building the $Flavor APK..." -ForegroundColor Cyan
    & flutter build apk --release @common
}

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host ""
Write-Host "Done. Check what the build may actually do:" -ForegroundColor Green
Write-Host "  aapt dump permissions build\app\outputs\flutter-apk\app-$Flavor-release.apk | Select-String INTERNET"
