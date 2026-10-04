# Proves the phone and the study site still agree about encryption.
#
# The app seals a bundle with pointycastle; the website opens it with the
# browser's WebCrypto. They are two separate implementations of the same four
# lines of specification, and if they ever drift apart the symptom is a
# student typing a correct code and being told it is wrong.
#
# So: seal something real with the app's own code, open it the way the page
# does, and check that a wrong code and a tampered bundle are both refused.
#
#   pwsh tool/check_handoff_interop.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([System.IO.Path]::GetTempPath()) 'lecto-handoff-check'
New-Item -ItemType Directory -Force $work | Out-Null

$plain = Join-Path $work 'plain.json'
$sealed = Join-Path $work 'sealed.json'
$runner = Join-Path $work 'open.mjs'

# Something with the awkward parts in it: accents, a script that is not
# Latin, an emoji, a quote and a newline.
@'
{"v":1,"note":"café · naïve · 日本語 · 🎓 · \"quoted\" · line\nbreak","lectures":[{"id":"r1","title":"Normal forms","notes":"## Summary\nKept."}]}
'@ | Set-Content -Path $plain -Encoding utf8 -NoNewline

@'
import { readFileSync } from 'node:fs'
import { webcrypto } from 'node:crypto'
const subtle = webcrypto.subtle
const b64 = s => Uint8Array.from(Buffer.from(s, 'base64'))

// Exactly what lecto-site/study.html does.
async function open(code, sealed) {
  const rounds = Number(String(sealed.kdf).split('-').pop())
  const material = await subtle.importKey('raw',
    new TextEncoder().encode(code.trim().toUpperCase()), 'PBKDF2', false, ['deriveKey'])
  const key = await subtle.deriveKey(
    { name: 'PBKDF2', salt: b64(sealed.salt), iterations: rounds, hash: 'SHA-256' },
    material, { name: 'AES-GCM', length: 256 }, false, ['decrypt'])
  const plain = await subtle.decrypt(
    { name: 'AES-GCM', iv: b64(sealed.nonce), tagLength: 128 }, key, b64(sealed.body))
  return new TextDecoder().decode(plain)
}
async function idFor(code) {
  const d = await subtle.digest('SHA-256',
    new TextEncoder().encode('lecto-handoff-v1:' + code.trim().toUpperCase()))
  return [...new Uint8Array(d)].map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 32)
}

const input = JSON.parse(readFileSync(process.argv[2], 'utf8'))
const expected = readFileSync(process.argv[3], 'utf8')
let fails = 0
const ok = (n, pass, extra = '') => {
  console.log(`${pass ? ' ok ' : 'FAIL'}  ${n}${extra ? '  - ' + extra : ''}`)
  if (!pass) fails++
}

ok('the format is the one the page knows',
   input.sealed.v === 1 && input.sealed.enc === 'A256GCM')
ok('both sides compute the same id', (await idFor(input.code)) === input.id)
const got = await open(input.code, input.sealed)
ok('WebCrypto opens what pointycastle sealed', got === expected,
   got === expected ? `${got.length} chars, unicode intact` : 'they differ')
try { await open('WRONGCOD', input.sealed); ok('a wrong code is refused', false) }
catch { ok('a wrong code is refused', true) }
try {
  const bad = { ...input.sealed }
  const body = b64(bad.body); body[10] ^= 1
  bad.body = Buffer.from(body).toString('base64')
  await open(input.code, bad)
  ok('a tampered bundle is refused', false)
} catch { ok('a tampered bundle is refused', true) }

console.log(fails ? `\n${fails} FAILED` : '\nall passed')
process.exit(fails ? 1 : 0)
'@ | Set-Content -Path $runner -Encoding utf8

Push-Location $root
try {
  Write-Host 'Sealing with the app''s own code...'
  & dart run tool/study_parser/dump_sealed.dart K4M9PTRQ $plain | Set-Content -Path $sealed -Encoding utf8 -NoNewline
  if ($LASTEXITCODE -ne 0) { throw 'the Dart side failed' }

  Write-Host 'Opening it the way the website does...'
  & node $runner $sealed $plain
  if ($LASTEXITCODE -ne 0) { throw 'the phone and the website no longer agree' }
}
finally { Pop-Location }
