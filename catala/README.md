# Atticus en català

Aquest fork d'[Atticus per a Windows](https://github.com/FindlayHi/atticus-windows) porta, a la branca **`catala`**:

- **Whisper en català**: l'idioma fixat (`speechLanguage`) i el model més precís que el processador transcriu en temps real. També filtra les al·lucinacions de silenci típiques en català («Subtítols realitzats per la comunitat d'Amara.org», «Gràcies.»).
- **Respostes en català**: Claude respon i escriu les notes en l'idioma de la parla.
- **Veu catalana local**: per defecte **Mar** (StyleTTS2 del BSC, servida per [phoonnx](https://pypi.org/project/phoonnx/)), amb la GPU si n'hi ha. Els noms anglesos («Google Chrome», «Spotify») els diu en anglès amb la mateixa veu.
- **Veus de reserva**: Piper («Ona») i, si tampoc funciona, la de Windows.
- **Dreceres apreses en català**: les ordres que depenen del moment («tanca això») no es desen com a drecera, i les respostes que diuen «no he pogut…» es reconeixen com a fracassos.
- **Noms anglesos dictats**: com que Whisper escolta en català, els noms anglesos poden arribar escrits tal com sonen («suit home a la vana»); Claude els reconstrueix (Sweet Home Alabama) abans de buscar o posar música.
- **Finestra de resposta amb qualsevol mida de text**: Atticus feia la finestra amb l'escala de la pantalla (p. ex. 110 %), però el text es dibuixa també amb la mida de text de Windows (Accessibilitat → Mida del text, p. ex. 125 %): la finestra quedava petita i el text es tallava. Ara fa servir l'escala real de la pàgina (`Escala.cs`).

## Instal·lar

En aquest PC, o per tornar-ho a posar a punt (es pot executar tantes vegades com calgui):

```powershell
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\.atticus\catala\instala.ps1"
```

En un PC nou (instal·la també Git, Python, .NET i Atticus si no hi són):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/Profeprop/atticus-windows/catala/catala/instala.ps1))) -Repo https://github.com/Profeprop/atticus-windows
```

L'instal·lador:

1. Deixa el clon (`%USERPROFILE%\.atticus`) a la branca `catala` del fork, amb dos remots: `origin` (el fork) i `upstream` (l'Atticus original).
2. Compila Atticus.
3. Crea l'entorn de la veu i baixa el model (uns 600 MB). Fa la còpia del model per a DirectML i prova la veu dins d'Atticus.
4. Instal·la Piper amb la veu Ona, de reserva.
5. Tria el model de Whisper amb una prova de velocitat, i esborra els que no ha triat.
6. Configura Atticus.

Opcions: `-Veu bsc/ca-pau`, `-Model small-q8_0`, `-TriaModel`, `-MaxSeconds 1.5`, `-ConservaModels`, `-Repo <url>`.

## Actualitzar

Normalment no cal fer res:

1. **GitHub sincronitza el fork cada dia** (`.github/workflows/sync-upstream.yml`, a les 4:23 UTC, o a mà des d'*Actions*). Porta l'Atticus original, el fusiona amb `catala` (amb *merge*, mai *rebase*), compila i passa les mateixes proves que `checks.yml`. Només puja si tot ha anat bé.
2. **Atticus s'actualitza sol des del fork** (`autoUpdate`). Un minut després d'obrir-se, i cada 6 hores, fa `git pull --ff-only` d'`origin/catala`, compila la versió nova al costat de la que funciona i la posa quan no l'estàs fent servir.

Quan la sincronització no pot acabar, no puja res i obre una issue al fork que explica el motiu. Si la issue ja hi és, hi afegeix un comentari. Els motius possibles són:

- **Un conflicte en fusionar:** la issue diu els fitxers i les ordres per resoldre'l al PC.
- **Falla la compilació o una prova.**
- **L'Atticus original ha canviat fitxers de `.github/workflows`:** el `GITHUB_TOKEN` d'Actions no els pot pujar, i cal el secret `SYNC_TOKEN` (vegeu [GitHub](#github)).

Per actualitzar a mà (per exemple, després de resoldre un conflicte, o per tornar a posar al dia l'entorn de la veu):

```powershell
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\.atticus\catala\actualitza.ps1" -NomesMira   # què hi ha de nou
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\.atticus\catala\actualitza.ps1"              # fusiona, instal·la i puja al fork
```

`actualitza.ps1` fa quatre coses:

1. Agafa el que hi hagi de nou al fork.
2. Fusiona `upstream/main` (l'Atticus original) amb la branca `catala`.
3. Torna a executar l'instal·lador.
4. Si tot ha anat bé, fa `git push` (`-SensePujar` per no fer-lo). Cal pujar-ho: si la fusió es quedés només al PC, quan GitHub fes la mateixa fusió les dues branques divergirien, i Atticus ja no es podria actualitzar fent *fast-forward*.

**Compte amb la veu:** l'actualitzador automàtic d'Atticus recompila, però no reinstal·la l'entorn de Python de la veu. Si mai canvia `catala/requirements-veu.txt`, executa `catala\instala.ps1`.

**Per què la fusió sol anar sola:** el codi nou és en fitxers que l'Atticus original no té:

| Fitxer | Què hi ha |
|---|---|
| `catala/` | instal·lador, actualitzador, `veu.py`, requisits i aquest document |
| `.github/workflows/sync-upstream.yml` | la sincronització diària amb l'Atticus original |
| `win/Atticus/Veu.cs` | tot el codi de veu en C# |
| `win/Atticus/Escala.cs` | l'escala real de la finestra de resposta (vegeu la llista de dalt) |
| `win/Atticus/Capsa.cs` | què mostra la finestra de resposta (`showTranscript`) |
| `win/Atticus/Directory.Build.targets` | copia `veu.py` al costat d'`Atticus.exe` sense tocar `Atticus.csproj` |

Als fitxers d'Atticus només hi ha uns quants ganxos, tots amb el comentari `atticus-catala`:

| Fitxer | Ganxos |
|---|---|
| `Program.cs` | 6 línies: `Voice.Say`/`Shush`, `Veu.Warm`, `--transcriu`, `--diu`, autotest |
| `Overlay.cs` | 5 línies: `Veu.Unmark`, l'escala de la pàgina (`Escala`) i `Capsa` |
| `Prefs.cs` | 1 línia: paràmetres nous |
| `Speech.cs` | l'idioma de Whisper i el filtre d'al·lucinacions |
| `atticus.py` | `language_rule`, `unmark`, i els fracassos i deíctics en català |

**Si hi ha conflictes:** `actualitza.ps1` no toca res i diu quins fitxers són. Llavors cal fer `git merge upstream/main` a mà, resoldre-hi els conflictes mantenint les dues bandes (les línies `atticus-catala` són les nostres), fer `git commit` i tornar a executar l'script. També ho pot fer Claude Code.

## GitHub

El fork és https://github.com/Profeprop/atticus-windows, i la branca de treball és `catala`.

- **Branca per defecte:** ha de ser `catala`. GitHub només executa els workflows programats (`schedule`) de la branca per defecte, i el botó *Run workflow* també surt d'allà.
- **Actions activades al fork:** els forks les tenen desactivades fins que s'accepta l'avís de la pestanya *Actions*.
- **Issues activades al fork:** els forks les tenen desactivades (*Settings → General → Features → Issues*). Sense issues, el motiu d'un error només queda al resum de l'execució.
- **`SYNC_TOKEN` (només si cal):** si l'Atticus original canvia algun fitxer de `.github/workflows`, el `GITHUB_TOKEN` no pot pujar la fusió. Cal crear un token:
  1. *Settings → Developer settings → Personal access tokens → Fine-grained tokens*, només per a aquest repositori, amb **Contents: Read and write** i **Workflows: Read and write**.
  2. Desa'l com a secret d'Actions del fork amb el nom `SYNC_TOKEN`.

  El workflow el fa servir sol quan hi és.
- **Inactivitat:** GitHub atura els workflows programats d'un repositori públic després de 60 dies sense activitat. Si passa, es tornen a activar des d'*Actions*.

## Configuració

Totes les claus són a `%APPDATA%\Atticus\settings.json`. Després de canviar-les, cal tancar i tornar a obrir Atticus.

| Clau | Valor | Què fa |
|---|---|---|
| `voiceEngine` | `phoonnx` · `piper` · `windows` | quina veu llegeix les respostes |
| `phoonnxVoice` | `bsc/ca-mar` | la veu de phoonnx. Altres veus de StyleTTS2 del BSC: `bsc/ca-ona`, `ca-pau`, `ca-eli`, `ca-jan`, `ca-eva`, `ca-pol`, `ca-bet`, `ca-pep`, `ca-teo`, `ca-uri` |
| `phoonnxSpeed` | `1.08` | velocitat de la parla (0,5–2; 1,08 = un 8 % més ràpida) |
| `phoonnxDevice` | `auto` · `cpu` | `auto`: la GPU per DirectML si n'hi ha |
| `piperVoice` | `ca_ES-upc_ona-medium` | la veu de reserva |
| `speechLanguage` | `ca` | l'idioma de Whisper i de les respostes |
| `speechModel` | `small-q8_0` | el model de Whisper |
| `autoUpdate` | `true` | actualitzar-se sol des del fork (`origin/catala`); l'instal·lador l'activa si el clon segueix el fork |
| `showTranscript` | `false` | `true` mostra a la finestra el que ha entès Whisper; `false` només els passos i la resposta (Claude ja reinterpreta bé el que diu Whisper) |

## La veu: què s'ha après i com està resolt

Tot això és a `catala/veu.py`, un procés de Python que Atticus engega en obrir-se i que es queda carregat. Rep les respostes i envia l'àudio frase a frase.

- **GPU per DirectML.** DirectML no executa les `ConvTranspose` 1D del model, que són agrupades i tenen el pes calculat dins del graf: fallen amb «The parameter is incorrect», tant a la NVIDIA com a la Intel. `veu.py` fa una còpia equivalent del model, on cada una es reescriu com a zeros intercalats i una `Conv` amb el nucli girat. En CPU, la còpia dona el mateix àudio que l'original. Amb DirectML, l'espectre difereix ~1,5 dB, que no se sent. Es tria la GPU amb més memòria pròpia; si falla, es fa servir la CPU amb el model original.
- **Velocitat.** A la RTX 4060 Ti, la primera frase d'una resposta comença a sonar en ~0,75 s; a la CPU (i7-12700), en ~1 s. Una frase curta, en 0,1–0,3 s. La càrrega triga ~7 s amb la GPU i ~2 s amb la CPU, només en obrir Atticus.
- **Finals tallats.** phoonnx treia **tota** la puntuació d'aquesta veu (`keep_punctuation` és fals a la seva configuració), tot i que el model la té al vocabulari. Sense el «.» o el «?» final, el model talla l'últim so. Per això `veu.py` activa la puntuació.
- **Clic final.** Amb la puntuació, el model acaba en silenci però deixa un pols de ~5 ms a l'última mostra (el conegut de StyleTTS2). `declick()` el treu de cada frase.
- **Noms anglesos.** `atticus.py` demana a Claude que els marqui ⟨així⟩, i la pantalla no mostra les marques. `veu.py` fonetitza la frase sencera amb un comodí («Tumbalala») al lloc de cada nom. Després canvia el comodí pels fonemes de l'anglès britànic d'eSpeak, passats als sons que la veu coneix (`ɹ→ɾ`, `ɪ→i`, `ʊ→u`, `æ→ɛ`, `əʊ→ɔw`…). Així hi ha una sola veu i una sola crida per frase. Amb dues veus enganxades, els trossos catalans sense puntuació quedaven tallats; i amb els fonemes anglesos tal qual, la veu no els sap dir.
- **EcoQoS.** Sense finestra, Windows tracta el procés com a feina de fons i el porta als nuclis d'eficiència, i va fins a 9 vegades més lent. `full_speed()` ho evita.
- **Piper.** Les veus de Piper es baixen de la revisió `v1.0.0`. A `main`, algunes (també l'Ona) estan reentrenades amb Piper 1.5, i el `piper.exe` de 2023 (l'últim per a Windows) hi falla amb l'error `"aɪ" is not a single codepoint`.
- **Instal·lació de Python.** Si no hi ha el llançador `py`, `build.ps1` pot agafar un Python de MSYS2, com el que porta Inkscape, que fa entorns sense `Scripts\` ni pip. L'instal·lador instal·la llavors Python 3.12 oficial.

## Diagnòstic

```powershell
& "$env:LOCALAPPDATA\Programs\Atticus\Atticus.exe" --diu "Hola, he obert ⟨Google Chrome⟩."   # pel mateix camí que una resposta
& "$env:LOCALAPPDATA\Programs\Atticus\Atticus.exe" --transcriu prova.wav small-q8_0         # Whisper amb un WAV qualsevol
& "$env:LOCALAPPDATA\Atticus\veu\venv\Scripts\python.exe" "$env:USERPROFILE\.atticus\catala\veu.py" --diu "Text" sortida.wav
```

Els errors de la veu queden a `%APPDATA%\Atticus\app.err` (les línies que comencen per `veu:`).

## On és cada cosa

| Carpeta | Què hi ha |
|---|---|
| `%USERPROFILE%\.atticus` | el clon (branca `catala`) |
| `%LOCALAPPDATA%\Programs\Atticus` | Atticus compilat, amb `veu.py` |
| `%LOCALAPPDATA%\Atticus\veu` | l'entorn de Python de la veu (`venv`), els models (`hf`) i la còpia per a DirectML (`models-dml`) |
| `%LOCALAPPDATA%\Atticus\piper` | Piper i la veu Ona |
| `%LOCALAPPDATA%\Atticus\models` | el model de Whisper |
| `%APPDATA%\Atticus\settings.json` | la configuració |
