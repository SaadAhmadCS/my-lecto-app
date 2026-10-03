# Rebuilds lecto-site/lecto-parser.js from the app's own NotesParser.
#
# Run this whenever lib/core/services/notes_parser.dart changes, or the study
# site will keep reading notes the way the app used to.
#
# It will not overwrite the site's copy unless the compiled JavaScript agrees
# with the Dart, field for field, on a lecture that uses every section. That
# check is the whole point: the reason the site compiles the parser instead of
# reimplementing it is so the phone and the laptop cannot disagree, and a
# build that quietly broke that would be worse than no build at all.
#
#   pwsh tool/build_study_parser.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$site = Join-Path (Split-Path -Parent $root) 'lecto-site'
$work = Join-Path ([System.IO.Path]::GetTempPath()) 'lecto-parser-build'
New-Item -ItemType Directory -Force $work | Out-Null

$sample = Join-Path $work 'sample.md'
@'
## Summary
A lecture that uses every section the parser knows about.

## Key Concepts
- One concept
* Another, with a different bullet

## Tasks
- [ ] Something to do
- [x] Something already done

## Assignments
- Assignment 1: Do the thing — due 2026-10-14 — 15 marks

## Quizzes & Exams
- Quiz 1 — 2026-10-09 — covers everything

## Important
- Do not miss this

## Exam Hints
- He said this one always comes up

## Study Guide
### A topic
What was taught about it.

## Other Dates
- 2026-10-20 — something happens

## Transcript
This must never reach the site.
'@ | Set-Content -Path $sample -Encoding utf8

Push-Location $root
try {
  $js = Join-Path $work 'lecto-parser.js'

  Write-Host 'Compiling NotesParser to JavaScript...'
  dart compile js -O2 -o $js tool/study_parser/parser_entry.dart
  if ($LASTEXITCODE -ne 0) { throw 'dart compile js failed' }

  Write-Host 'Running the Dart parser...'
  $fromDart = & dart run tool/study_parser/dump_dart.dart $sample
  if ($LASTEXITCODE -ne 0) { throw 'the Dart parser failed' }

  Write-Host 'Running the compiled JavaScript...'
  $runner = Join-Path $work 'run.mjs'
  @"
globalThis.self = globalThis
await import('file://$($js -replace '\\','/')')
import { readFileSync } from 'node:fs'
process.stdout.write(globalThis.lectoParseNotes(
  readFileSync('$($sample -replace '\\','/')', 'utf8')))
"@ | Set-Content -Path $runner -Encoding utf8
  $fromJs = & node $runner
  if ($LASTEXITCODE -ne 0) { throw 'the compiled parser failed to run' }

  if ($fromDart -ne $fromJs) {
    Write-Host ''
    Write-Host 'The compiled parser does not agree with the Dart one.' -ForegroundColor Red
    Write-Host '  dart: ' $fromDart
    Write-Host '  js  : ' $fromJs
    throw 'refusing to ship a parser that disagrees with the app'
  }
  Write-Host 'Dart and JavaScript agree.' -ForegroundColor Green

  if ($fromJs -match 'must never reach the site') {
    throw 'the transcript came through; check _asJson in parser_entry.dart'
  }
  Write-Host 'The transcript is not in what the site gets.' -ForegroundColor Green

  Copy-Item $js (Join-Path $site 'lecto-parser.js') -Force
  $kb = [math]::Round((Get-Item (Join-Path $site 'lecto-parser.js')).Length / 1KB, 1)
  Write-Host "Wrote lecto-site/lecto-parser.js ($kb KB)" -ForegroundColor Green
}
finally { Pop-Location }
