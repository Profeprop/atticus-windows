# actualitza.ps1 (atticus-catala): porta la versió nova de l'Atticus original a la branca «catala» i la instal·la.
#   1. Agafa el que hi hagi al fork (p. ex. canvis fets des d'un altre PC).
#   2. Fusiona upstream/main (l'Atticus original) amb la branca catala. Els canvis catalans són sobretot en fitxers
#      nous (catala\, win\Atticus\Veu.cs…); als d'Atticus només hi ha ganxos marcats «atticus-catala», i per això la
#      fusió sol anar sola. Si hi ha conflictes, no toca res i diu quins fitxers són.
#   3. Torna a executar instala.ps1 (compila, i posa al dia l'entorn de la veu si han canviat els requisits).
#   4. Si tot ha anat bé, ho puja al fork (git push). Cal: si la fusió es quedés només en aquest PC, quan GitHub fes la
#      mateixa fusió (sync-upstream.yml) les dues branques divergirien i Atticus ja no es podria actualitzar sol.
# Normalment no cal: GitHub fusiona cada dia l'Atticus original al fork i Atticus s'actualitza sol. Fes-lo servir quan
# GitHub obri una issue de conflicte (després de resoldre'l), o per tornar a instal·lar l'entorn de la veu.
# Ús:  powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\.atticus\catala\actualitza.ps1" [-NomesMira] [-SensePujar]
#   -NomesMira   només diu quants canvis nous hi ha a l'Atticus original, sense fusionar res
#   -SensePujar  no fa git push
param([switch]$NomesMira, [switch]$SensePujar, [string]$Branch = 'catala')
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch {}
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$src = Join-Path $env:USERPROFILE '.atticus'
function Note($t) { Write-Host "   $t" }
function Warn($t) { Write-Host "   $t" -ForegroundColor Yellow }
function Native([scriptblock]$Block) {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { & $Block 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
}
# Els commits de la fusió necessiten un autor: el de git si n'hi ha, i si no, un de genèric
function Git-Commit-Args { if ((Native { git config user.email }) -join '') { @() } else { @('-c', 'user.name=atticus-catala', '-c', 'user.email=atticus-catala@localhost') } }

Push-Location $src
try {
  if (((Native { git rev-parse --abbrev-ref HEAD }) -join '') -ne $Branch) { throw "El clon no és a la branca $Branch. Executa primer catala\instala.ps1." }
  if ((Native { git status --porcelain --untracked-files=no }) -join '') { throw "Hi ha canvis sense desar a $src. Desa'ls (git commit) o descarta'ls primer." }
  $hasOrigin = ((Native { git remote }) -contains 'origin') -and -not (((Native { git remote get-url origin }) -join '') -match 'FindlayHi/atticus-windows')

  Write-Host '== Novetats' -ForegroundColor Cyan
  Native { git fetch -q upstream } | Out-Null
  if ($LASTEXITCODE) { throw 'No puc arribar a GitHub (git fetch upstream).' }
  if ($hasOrigin) {
    Native { git fetch -q origin } | Out-Null
    Native { git rev-parse --verify -q "origin/$Branch" } | Out-Null
    if (-not $LASTEXITCODE) {
      $behind = [int]((Native { git rev-list --count "HEAD..origin/$Branch" }) -join '')
      if ($behind) {
        $c = Git-Commit-Args
        $out = Native { git @c merge --no-edit "origin/$Branch" }
        if ($LASTEXITCODE) { Native { git merge --abort } | Out-Null; throw "No puc fusionar origin/${Branch}: $($out -join ' ')" }
        Note "Agafats $behind canvis del fork."
      }
    }
  }
  $new = [int]((Native { git rev-list --count "HEAD..upstream/main" }) -join '')
  if (-not $new) { Note 'L''Atticus original no té res de nou.' }
  else {
    Note "L'Atticus original té $new canvis nous:"
    Native { git log --oneline --no-merges -n 15 "HEAD..upstream/main" } | ForEach-Object { Note "  $_" }
    if ($NomesMira) { return }
    $c = Git-Commit-Args
    $out = Native { git @c merge --no-edit -m "atticus-catala: fusió de l'Atticus original" upstream/main }
    if ($LASTEXITCODE) {
      $files = Native { git diff --name-only --diff-filter=U }
      Native { git merge --abort } | Out-Null
      Warn 'La fusió té conflictes en aquests fitxers, i no he tocat res:'
      $files | ForEach-Object { Warn "  $_" }
      Warn 'Els canvis catalans d''aquests fitxers porten el comentari «atticus-catala». Fes la fusió a mà'
      Warn '(git merge upstream/main), resol-los mantenint els dos costats, git commit, i torna a executar aquest script.'
      exit 1
    }
    Note 'Fusionat.'
  }
} finally { Pop-Location }

if ($NomesMira) { return }
Write-Host ''
Write-Host '== Instal·lació' -ForegroundColor Cyan
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'catala\instala.ps1')
if ($LASTEXITCODE) { exit $LASTEXITCODE }

if (-not $SensePujar) {
  if (-not $hasOrigin) { Warn 'No hi ha cap fork configurat (origin): no pujo res.'; exit 0 }
  Push-Location $src
  try {
    $out = Native { git push -u origin $Branch }
    if ($LASTEXITCODE) { Warn "git push ha fallat: $($out -join ' ')" } else { Note "Pujat al fork ($Branch)." }
  } finally { Pop-Location }
}
