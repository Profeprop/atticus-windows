# instala.ps1 (atticus-catala): Atticus per a Windows, en català, des del fork amb la branca «catala».
#   · Whisper amb l'idioma fixat en català i el model més precís que el teu processador transcriu en temps real
#   · Respostes en català, en veu alta amb una veu de phoonnx (per defecte «Mar», StyleTTS2 del BSC; GPU si n'hi ha),
#     amb els noms anglesos dits en anglès; Piper («Ona») de reserva
#   · Actualitzacions automàtiques des del fork (branca catala), que GitHub sincronitza cada dia amb l'Atticus original
#     (.github/workflows/sync-upstream.yml); sense fork, desactivades
# Es pot tornar a executar tantes vegades com calgui: només fa el que falta. Vegeu catala\README.md.
#
# Ús, des del clon:   powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\.atticus\catala\instala.ps1"
# En un PC nou:       & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Profeprop/atticus-windows/catala/catala/instala.ps1))) -Repo https://github.com/Profeprop/atticus-windows
#   -Repo <url>            el fork (per defecte, l'«origin» del clon si ja n'és un)
#   -Veu bsc/ca-mar        la veu de phoonnx (bsc/ca-ona, bsc/ca-pau, … : vegeu el README)
#   -Model small-q8_0      el model de Whisper, sense prova de velocitat
#   -TriaModel             torna a fer la prova de velocitat de Whisper
#   -MaxSeconds 1.2        temps màxim acceptable per frase a la prova (per defecte 1,2 s)
#   -ConservaModels        no esborra els models de Whisper que no s'han triat
param(
  [string]$Repo = '',
  [string]$Branch = 'catala',
  [string]$Veu = 'bsc/ca-mar',
  [string]$Model = '',
  [switch]$TriaModel,
  [string[]]$Models = @('small-q8_0', 'medium-q5_0', 'large-v3-turbo-q5_0'),   # de més ràpid a més precís
  [double]$MaxSeconds = 1.2,
  [switch]$ConservaModels,
  [string]$PiperVoice = 'ca_ES-upc_ona-medium'
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch {}

$Upstream = 'https://github.com/FindlayHi/atticus-windows.git'
$src    = Join-Path $env:USERPROFILE '.atticus'
$local  = Join-Path $env:LOCALAPPDATA 'Atticus'
$app    = Join-Path $env:LOCALAPPDATA 'Programs\Atticus'
$exe    = Join-Path $app 'Atticus.exe'
$cfgDir = Join-Path $env:APPDATA 'Atticus'
$prefs  = Join-Path $cfgDir 'settings.json'
$veuDir = Join-Path $local 'veu'
$sha1 = @{   # de https://huggingface.co/ggerganov/whisper.cpp
  'small' = '55356645c2b361a969dfd0ef2c5a50d530afd8d5'; 'small-q8_0' = 'bcad8a2083f4e53d648d586b7dbc0cd673d8afad'
  'medium-q5_0' = '7718d4c1ec62ca96998f058114db98236937490e'; 'large-v3-turbo-q5_0' = 'e050f7970618a659205450ad97eb95a18d69c9ee'
}

function Step($t) { Write-Host ''; Write-Host "== $t" -ForegroundColor Cyan }
function Note($t) { Write-Host "   $t" }
function Warn($t) { Write-Host "   $t" -ForegroundColor Yellow }
function Refresh-Path { $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }

# Ordres externes (git, pip…): l'error estàndard no ha d'aturar l'script; mirem el codi de sortida.
function Native([scriptblock]$Block) {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { & $Block 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
}

function Download($url, $dest) {
  New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
  $part = "$dest.part"
  Note "Baixant $(Split-Path $dest -Leaf)…"
  & curl.exe -L --fail --retry 3 -s -S -o $part $url
  if ($LASTEXITCODE) { Remove-Item $part -Force -ErrorAction SilentlyContinue; throw "No he pogut baixar $url" }
  Move-Item $part $dest -Force
}

function Read-Prefs {
  $all = [ordered]@{}
  if (Test-Path $prefs) { try { $j = [IO.File]::ReadAllText($prefs) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $all[$p.Name] = $p.Value } } catch {} }
  return $all
}
# Desa claus a settings.json (UTF-8 sense BOM: també el llegeix atticus.py), conservant la resta. $null treu la clau.
function Set-Prefs([hashtable]$values) {
  New-Item -ItemType Directory -Force $cfgDir | Out-Null
  $all = Read-Prefs
  foreach ($k in $values.Keys) { if ($null -eq $values[$k]) { $all.Remove($k) } else { $all[$k] = $values[$k] } }
  [IO.File]::WriteAllText($prefs, ($all | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding $false))
}

# ---------------------------------------------------------------------------------------------------------------
Step '1/7  Atticus i el codi (branca «catala»)'
Refresh-Path
if (-not $Repo -and (Test-Path "$src\.git")) {
  $origin = (Native { git -C $src remote get-url origin }) -join ''
  if ($origin -and $origin -notmatch 'FindlayHi/atticus-windows') { $Repo = $origin }
}
if (-not (Test-Path "$src\.git")) {
  if (-not $Repo) { throw 'Atticus no hi és: digues-me el fork amb -Repo https://github.com/<usuari>/atticus-windows' }
  Note 'Atticus no hi és: l''instal·lo amb l''instal·lador oficial (Git, Python i .NET si cal)…'
  $env:ATTICUS_NO_RESTART = '1'
  & powershell -NoProfile -ExecutionPolicy Bypass -Command 'irm https://raw.githubusercontent.com/FindlayHi/atticus-windows/main/install.ps1 | iex'
  Refresh-Path
  if (-not (Test-Path "$src\.git")) { throw 'L''instal·lació d''Atticus ha fallat (mira els missatges de dalt).' }
}
Get-Process Atticus -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 500
Push-Location $src
try {
  # dos remots: «upstream», l'Atticus original, i «origin», el fork amb la branca catala
  if ((Native { git remote }) -notcontains 'upstream') { Native { git remote add upstream $Upstream } | Out-Null }
  if ($Repo) {
    if ((Native { git remote }) -contains 'origin') { Native { git remote set-url origin $Repo } | Out-Null }
    else { Native { git remote add origin $Repo } | Out-Null }
  }
  $origin = if ((Native { git remote }) -contains 'origin') { (Native { git remote get-url origin }) -join '' } else { '' }
  $hasOrigin = $origin -and $origin -notmatch 'FindlayHi/atticus-windows'
  Note ("Remots: upstream = l'Atticus original" + $(if ($hasOrigin) { ", origin = $origin" } else { ' (encara sense fork: -Repo <url>)' }))
  Native { git fetch -q upstream } | Out-Null
  $remoteBranch = $false
  if ($hasOrigin) {
    Native { git fetch -q origin } | Out-Null
    Native { git rev-parse --verify -q "origin/$Branch" } | Out-Null
    $remoteBranch = -not $LASTEXITCODE
  }
  $current = (Native { git rev-parse --abbrev-ref HEAD }) -join ''
  if ((Native { git status --porcelain --untracked-files=no }) -join '') {
    throw "Hi ha canvis sense desar a $src. Desa'ls (git commit) o descarta'ls i torna a executar l'script."
  }
  if ($current -ne $Branch) {
    if (-not $remoteBranch) { throw "No trobo la branca $Branch al fork ($Repo)." }
    Native { git checkout -q -B $Branch "origin/$Branch" } | Out-Null
    Note "Branca $Branch del fork."
  } elseif ($remoteBranch) {
    $behind = [int]((Native { git rev-list --count "HEAD..origin/$Branch" }) -join '')
    $ahead = [int]((Native { git rev-list --count "origin/$Branch..HEAD" }) -join '')
    if ($behind -and -not $ahead) { Native { git merge -q --ff-only "origin/$Branch" } | Out-Null; Note "Actualitzat amb el fork ($behind canvis)." }
    elseif ($behind) { Warn "La branca local i la del fork han divergit ($ahead/$behind): no les toco. Mira catala\README.md." }
    elseif ($ahead) { Note "Tens $ahead canvis que no són al fork (git push origin $Branch per pujar-los)." }
    else { Note 'Al dia amb el fork.' }
  } else {
    Note "Branca $Branch local$(if ($hasOrigin) { ' (encara no és al fork)' } else { ' (sense fork configurat)' })."
  }
  if ($hasOrigin -and $remoteBranch) { Native { git branch -q --set-upstream-to "origin/$Branch" } | Out-Null }
  # L'actualitzador d'Atticus fa git pull --ff-only de la branca que segueix el clon: amb el fork, origin/catala
  $tracksFork = ((Native { git rev-parse --abbrev-ref '@{u}' }) -join '') -eq "origin/$Branch"
  if (-not (Test-Path "$src\catala\veu.py")) { throw "Aquesta branca no porta catala\veu.py: no és la branca catala del fork." }
} finally { Pop-Location }

# ---------------------------------------------------------------------------------------------------------------
Step '2/7  Python i compilació'
# build.ps1 agafa el primer Python >= 3.11 que troba. Sense el llançador «py», pot ser un Python de MSYS2 (p. ex. el que
# porta Inkscape), que fa venvs amb bin\ en lloc de Scripts\ i sense pip: llavors instal·lem el Python oficial.
if (-not (Get-Command py -ErrorAction SilentlyContinue)) {
  Warn 'No hi ha el llançador «py» de Python: instal·lo Python 3.12 oficial…'
  Native { winget install --id Python.Python.3.12 -e --scope user --silent --accept-package-agreements --accept-source-agreements } | Out-Null
  Refresh-Path
}
$venv = Join-Path $local 'venv'
if ((Test-Path $venv) -and -not (Test-Path "$venv\Scripts\python.exe")) {
  Warn 'El venv d''Atticus està fet amb un Python incompatible: el refaig.'
  Remove-Item $venv -Recurse -Force
}
$env:ATTICUS_NO_RESTART = '1'
& powershell -NoProfile -ExecutionPolicy Bypass -File "$src\build.ps1"
if ($LASTEXITCODE -or -not (Test-Path $exe)) { throw 'La compilació ha fallat. Copia els missatges de dalt.' }
if (-not (Test-Path "$app\veu.py")) { throw 'La compilació no ha copiat veu.py al costat d''Atticus.exe.' }

# ---------------------------------------------------------------------------------------------------------------
Step "3/7  Veu de phoonnx ($Veu)"
# Un entorn de Python propi (no el d'Atticus: phoonnx porta moltes dependències). Es refà si canvien els requisits.
$vpy = Join-Path $veuDir 'venv\Scripts\python.exe'
$req = Join-Path $src 'catala\requirements-veu.txt'
$stamp = Join-Path $veuDir 'venv\requirements.sha1'
$want = (Get-FileHash $req -Algorithm SHA1).Hash
$veuOk = $false
try {
  if ((Test-Path (Join-Path $veuDir 'venv')) -and -not (Test-Path $vpy)) { Remove-Item (Join-Path $veuDir 'venv') -Recurse -Force }
  if (-not (Test-Path $vpy)) {
    Note "Creant l'entorn de Python a $veuDir\venv…"
    New-Item -ItemType Directory -Force $veuDir | Out-Null
    Native { py -3.12 -m venv (Join-Path $veuDir 'venv') } | Out-Null
    if (-not (Test-Path $vpy)) { throw 'No he pogut crear l''entorn de Python de la veu.' }
  }
  if (-not (Test-Path $stamp) -or (Get-Content $stamp -Raw).Trim() -ne $want) {
    Note 'Instal·lant phoonnx i ONNX Runtime per a DirectML (uns minuts la primera vegada)…'
    Native { & $vpy -m pip install -q --disable-pip-version-check --upgrade pip } | Out-Null
    $out = Native { & $vpy -m pip install -q --disable-pip-version-check --pre -r $req }
    if ($LASTEXITCODE) { throw "pip ha fallat: $($out -join ' ')" }
    # phoonnx demana onnxruntime (CPU); el canviem per onnxruntime-directml (GPU per DirectML, i també CPU)
    Native { & $vpy -m pip uninstall -y -q onnxruntime } | Out-Null
    $out = Native { & $vpy -m pip install -q --disable-pip-version-check --force-reinstall --no-deps onnxruntime-directml==1.24.4 }
    if ($LASTEXITCODE) { throw "No he pogut instal·lar onnxruntime-directml: $($out -join ' ')" }
    Set-Content $stamp $want
  }
  # Baixa la veu (la primera vegada, uns 600 MB), en fa la còpia per a DirectML i en prova una frase
  Note 'Preparant la veu i provant-la (la primera vegada baixa el model)…'
  $wav = Join-Path $env:TEMP 'atticus-prova.wav'
  Remove-Item $wav -Force -ErrorAction SilentlyContinue
  $out = Native { & $vpy -I "$src\catala\veu.py" --prepara --veu $Veu --wav $wav --text 'Obre el navegador a la pantalla gran i digues-me quin temps farà demà a Barcelona.' }
  $res = $out | Where-Object { $_ -match '^\{.*"ok"' } | Select-Object -Last 1
  if (-not $res) { throw "La prova de la veu ha fallat: $(($out | Select-Object -Last 5) -join ' ')" }
  $r = $res | ConvertFrom-Json
  if (-not $r.ok) { throw 'La veu no ha tornat àudio.' }
  $gpu = if ($r.provider -eq 'DmlExecutionProvider') { 'GPU (DirectML)' } else { 'CPU' }
  Note ("{0} amb {1}: la primera frase arriba en {2:0.00} s (RTF {3:0.00})" -f $Veu, $gpu, $r.first, $r.rtf)
  # I ara dins d'Atticus, pel mateix camí que una resposta (Atticus.exe --diu)
  Set-Prefs @{ voiceEngine = 'phoonnx'; phoonnxVoice = $Veu; speechLanguage = 'ca' }
  Note 'Hauries de sentir la veu ara.'
  $o = Join-Path $env:TEMP 'atticus-diu.txt'
  $p = Start-Process -FilePath $exe -ArgumentList @('--diu', '"Hola! Ja parlo en català, i dic bé els noms com ⟨Google Chrome⟩."') -Wait -PassThru -NoNewWindow -RedirectStandardOutput $o
  $said = ([IO.File]::ReadAllText($o, [Text.Encoding]::UTF8)).Trim()
  Remove-Item $o -Force -ErrorAction SilentlyContinue
  if ($p.ExitCode -or $said -notmatch 'veu: phoonnx') { throw "Atticus no ha pogut fer servir la veu ($said). Mira $cfgDir\app.err" }
  $veuOk = $true
} catch { Warn "La veu de phoonnx no funciona en aquest PC: $($_.Exception.Message)"; Warn 'Atticus farà servir Piper (o la veu de Windows).' }

# ---------------------------------------------------------------------------------------------------------------
Step '4/7  Piper («Ona», de reserva)'
$piperDir = Join-Path $local 'piper'
$piper = Join-Path $piperDir 'piper.exe'
$piperOk = $false
try {
  if (-not (Test-Path $piper)) {
    $zip = Join-Path $env:TEMP 'piper_windows_amd64.zip'
    Download 'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_windows_amd64.zip' $zip
    $tmp = Join-Path $env:TEMP ('piper-' + [guid]::NewGuid())
    Expand-Archive $zip $tmp -Force
    New-Item -ItemType Directory -Force $piperDir | Out-Null
    Copy-Item "$tmp\piper\*" $piperDir -Recurse -Force
    Remove-Item $tmp, $zip -Recurse -Force
  }
  # Revisió v1.0.0: a «main» algunes veus (també l'Ona) s'han reentrenat amb Piper 1.5 («vowel_clusters»), i el
  # piper.exe de 2023 (l'últim per a Windows) hi peta: "aɪ" is not a single codepoint.
  $voiceDir = Join-Path $piperDir 'voices'
  $json = Join-Path $voiceDir "$PiperVoice.onnx.json"
  if ((Test-Path $json) -and ([IO.File]::ReadAllText($json) -match '"vowel_clusters"')) { Remove-Item "$voiceDir\$PiperVoice.onnx", $json -Force }
  $p = $PiperVoice.Split('-')
  $url = 'https://huggingface.co/rhasspy/piper-voices/resolve/v1.0.0/' + $p[0].Split('_')[0] + '/' + $p[0] + '/' + $p[1] + '/' + $p[2] + '/' + $PiperVoice
  foreach ($ext in '.onnx', '.onnx.json') { if (-not (Test-Path "$voiceDir\$PiperVoice$ext")) { Download "$url$ext" "$voiceDir\$PiperVoice$ext" } }
  $pw = Join-Path $env:TEMP 'atticus-prova-piper.wav'
  function Test-Piper {
    Remove-Item $pw -Force -ErrorAction SilentlyContinue
    Native { '{"text": "Hola, sóc la veu de reserva."}' | & $piper --model "$voiceDir\$PiperVoice.onnx" --json-input --output_file $pw --quiet } | Out-Null
    return ((Test-Path $pw) -and (Get-Item $pw).Length -gt 10000)
  }
  $piperOk = Test-Piper
  if (-not $piperOk) {
    Warn 'Piper no arrenca; potser hi falta el Visual C++ Redistributable. L''instal·lo…'
    Native { winget install --id Microsoft.VCRedist.2015+.x64 -e --silent --accept-package-agreements --accept-source-agreements } | Out-Null
    $piperOk = Test-Piper
  }
  Remove-Item $pw -Force -ErrorAction SilentlyContinue
  if ($piperOk) { Note 'Piper funciona.' } else { Warn 'Piper no funciona en aquest PC.' }
} catch { Warn "Piper: $($_.Exception.Message)" }

# ---------------------------------------------------------------------------------------------------------------
Step '5/7  Model de Whisper'
$modelsDir = Join-Path $local 'models'
$current = (Read-Prefs)['speechModel']
$chosen = $null
if ($Model) { $chosen = $Model; Note "Faig servir $Model (triat a mà)." }
elseif (-not $TriaModel -and $current -and $current -ne 'base.en' -and (Test-Path "$modelsDir\ggml-$current.bin") -and (Read-Prefs)['speechLanguage'] -eq 'ca') {
  $chosen = $current; Note "Ja triat: $current (-TriaModel per tornar a fer la prova de velocitat)."
}
$try = if ($chosen) { @($chosen) } else { $Models }
foreach ($m in $try) {
  $f = Join-Path $modelsDir "ggml-$m.bin"
  if (-not (Test-Path $f)) { Download "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$m.bin" $f }
  if ($sha1.ContainsKey($m) -and (Get-FileHash $f -Algorithm SHA1).Hash.ToLower() -ne $sha1[$m]) { Remove-Item $f -Force; throw "ggml-$m.bin ha arribat malmès. Torna a executar l'script." }
}
Set-Prefs @{ speechLanguage = 'ca'; speechModel = $try[0] }   # la prova també ha de ser en català

# ---------------------------------------------------------------------------------------------------------------
Step '6/7  Prova de velocitat de Whisper'
$wav = Join-Path $env:TEMP 'atticus-prova.wav'
if ($chosen) { Note 'No cal.' }
elseif (-not (Test-Path $wav)) { $chosen = $try[0]; Warn "Sense àudio de prova (la veu no ha funcionat): faig servir $chosen." }
else {
  $results = @()
  foreach ($m in $try) {
    $o = Join-Path $env:TEMP 'atticus-bench.txt'; $e = Join-Path $env:TEMP 'atticus-bench-err.txt'
    $p = Start-Process -FilePath $exe -ArgumentList @('--transcriu', "`"$wav`"", $m) -Wait -PassThru -NoNewWindow -RedirectStandardOutput $o -RedirectStandardError $e
    $txt = ([IO.File]::ReadAllText($o, [Text.Encoding]::UTF8)).Trim()
    $last = @($txt -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
    if ($p.ExitCode -eq 0 -and $last -match '^(.*)\[(\d+[.,]\d+) s\]\s*$') {
      $secs = [double]::Parse(($Matches[2] -replace ',', '.'), [Globalization.CultureInfo]::InvariantCulture)
      $results += [pscustomobject]@{ Model = $m; Secs = $secs }
      Note ("{0,-22} {1,5:0.00} s   «{2}»" -f $m, $secs, $Matches[1].Trim())
    } else { Warn "$m ha fallat: $txt $([IO.File]::ReadAllText($e))" }
    Remove-Item $o, $e -Force -ErrorAction SilentlyContinue
  }
  $fit = @($results | Where-Object { $_.Secs -le $MaxSeconds })
  if ($fit.Count) { $chosen = $fit[-1].Model; Note "Triat: $chosen (el més precís que transcriu en $MaxSeconds s o menys)." }
  elseif ($results.Count) { $chosen = $results[0].Model; Warn "Cap model no arriba a $MaxSeconds s: faig servir el més ràpid, $chosen (pots provar -MaxSeconds més alt)." }
  else { $chosen = $try[0]; Warn "La prova ha fallat amb tots els models: faig servir $chosen." }
}
Remove-Item $wav -Force -ErrorAction SilentlyContinue
if (-not $ConservaModels) {
  Get-ChildItem $modelsDir -Filter 'ggml-*.bin' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "ggml-$chosen.bin" } |
    ForEach-Object { Remove-Item $_.FullName -Force; Note "Esborrat $($_.Name) (no s'ha triat; -ConservaModels per conservar-los)." }
}

# ---------------------------------------------------------------------------------------------------------------
Step '7/7  Configuració'
$engine = if ($veuOk) { 'phoonnx' } elseif ($piperOk) { 'piper' } else { 'windows' }
Set-Prefs @{ speechModel = $chosen; speechLanguage = 'ca'; autoUpdate = [bool]$tracksFork; speak = $true; voiceEngine = $engine
             phoonnxVoice = $Veu; piperVoice = $(if ($piperOk) { $PiperVoice } else { '' }); piperVoiceEnglish = $null }
Note "Whisper: $chosen   ·   idioma: català   ·   veu: $(if ($veuOk) { "$Veu (phoonnx)" } else { $engine })$(if ($veuOk -and $piperOk) { ', Piper de reserva' })"
if ($tracksFork) { Note "Actualitzacions automàtiques: sí, des del fork (origin/$Branch)." }
else { Note 'Actualitzacions automàtiques: no, perquè no hi ha fork (fes servir catala\actualitza.ps1).' }
Note "Configuració: $prefs"

Start-Process $exe
Write-Host ''
Write-Host 'Atticus està en marxa. Mantén Ctrl+Alt+Espai premut i parla en català.' -ForegroundColor Green
