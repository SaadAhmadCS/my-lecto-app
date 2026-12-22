<#
  Run after .\tool\build.ps1 public, on the APK it just made.

  Writes the site's version.json (the file every installed Lecto reads to
  learn there is an update) with this build's number, size and SHA-256, and
  puts a copy of the APK on the Desktop named lecto.apk, which is the name the
  download function serves from Supabase Storage -> releases.

  Nothing is uploaded. You upload lecto.apk to Storage, then the site folder.
#>
param(
  [string]$Apk,
  [string]$Site,
  [string]$Out = [Environment]::GetFolderPath('Desktop'),
  [string]$Notes = "New semesters: last semester's subjects are filed away with every lecture, and you pick this semester's subjects in one tap. Plus: delete your class account from Settings, and many fixes."
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Apk) { $Apk = Join-Path $root 'build\app\outputs\flutter-apk\app-public-release.apk' }
if (-not $Site) { $Site = Join-Path (Split-Path $root -Parent) 'lecto-site' }

if (-not (Test-Path $Apk)) { throw "No APK at $Apk. Run .\tool\build.ps1 public first." }
$manifestPath = Join-Path $Site 'version.json'
if (-not (Test-Path $manifestPath)) { throw "No version.json in $Site." }

# The version comes from pubspec.yaml, which is what the APK was built from.
$m = Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern '^version:\s*([0-9.]+)\+(\d+)'
if (-not $m) { throw 'pubspec.yaml has no version line like 1.3.4+10.' }
$name = $m.Matches[0].Groups[1].Value
$code = [int]$m.Matches[0].Groups[2].Value

$old = Get-Content $manifestPath -Raw | ConvertFrom-Json
if ($code -le [int]$old.versionCode) {
  throw "version.json already says build $($old.versionCode); this APK is build $code. Bump the version in pubspec.yaml and build again."
}

$file = Get-Item $Apk
$manifest = [ordered]@{
  versionCode = $code
  versionName = $name
  url         = $old.url
  sizeBytes   = $file.Length
  sha256      = (Get-FileHash $Apk -Algorithm SHA256).Hash.ToLower()
  minSdk      = $old.minSdk
  arch        = $old.arch
  releasedOn  = (Get-Date -Format 'yyyy-MM-dd')
  notes       = $Notes
}
# UTF-8 without a byte order mark, which Windows PowerShell 5 cannot ask for.
[IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json) + "`n", [Text.UTF8Encoding]::new($false))

Copy-Item $Apk (Join-Path $Out 'lecto.apk') -Force

Write-Host ""
Write-Host "version.json now says $name (build $code), $([math]::Round($file.Length / 1MB, 1)) MB." -ForegroundColor Green
Write-Host "lecto.apk is in $Out."
Write-Host "Next: Supabase -> Storage -> releases -> upload lecto.apk (replace the old one),"
Write-Host "then upload the lecto-site folder to Cloudflare Pages."
