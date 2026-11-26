#!/usr/bin/env python3
"""veu.py: la veu catalana d'Atticus (atticus-catala), una veu de phoonnx que es queda carregada.

Atticus (win/Atticus/Veu.cs) l'arrenca amb «--serveix» i li envia les respostes; aquest procés les diu frase a frase.
Per defecte la veu és bsc/ca-mar (StyleTTS2 del BSC). El que hem après provant-la, i que fa aquest fitxer:

  · GPU per DirectML: DirectML no executa les ConvTranspose 1D del model (agrupades, amb el pes calculat dins del graf:
    «The parameter is incorrect»). Se'n fa una còpia equivalent (convertir_dml): zeros intercalats + Conv amb el nucli
    girat. Si no hi ha GPU o falla, CPU amb el model original. Amb la NVIDIA, la primera frase arriba en ~0,75 s.
  · Puntuació: phoonnx la treu en aquesta veu (keep_punctuation és fals a la seva configuració), i sense el «.» o el
    «?» final el model talla l'últim so. S'activa.
  · Amb la puntuació, el model acaba en silenci però deixa un clic de ~5 ms a l'última mostra (el pols final conegut
    de StyleTTS2): declick() el treu de cada frase.
  · Noms anglesos marcats ⟨així⟩ (atticus.py ho demana a Claude): la frase es fonetitza sencera amb un comodí al lloc
    de cada nom, i el comodí es canvia pels fonemes anglesos (britànics, d'eSpeak) passats als sons que la veu coneix
    (ɹ->ɾ, ɪ->i, ʊ->u, æ->ɛ, əʊ->ɔw…). Una sola veu i una sola crida per frase: ni canvis de veu ni frases tallades.
  · Sense finestra, Windows tracta el procés com a feina de fons (EcoQoS) i el porta als nuclis E: fins a 9 vegades
    més lent. full_speed() ho evita.

Protocol (--serveix): a l'entrada, una línia JSON per petició, {"id": n, "text": "..."} o {"stop": n}.
A la sortida, missatges binaris: 1 byte de tipus, id (uint32 LE), mida (uint32 LE) i el contingut:
  R  a punt: JSON {"rate", "provider", "voice"}      A  àudio: PCM de 16 bits, mono
  E  final de la petició                              X  error (text)
Tot el que s'imprimeix va a stderr.

Altres usos:
  veu.py --prepara [--wav prova.wav]   baixa la veu, fa la còpia per a DirectML i una prova (JSON a la sortida)
  veu.py --diu "text" sortida.wav      el que diria Atticus, a un fitxer
"""
import argparse
import json
import os
import re
import struct
import sys
import threading
import time
from pathlib import Path

BASE = Path(os.environ.get("ATTICUS_VEU_DIR") or Path(os.environ.get("LOCALAPPDATA") or Path.home()) / "Atticus" / "veu")
# phoonnx i les llibreries OVOS desen a les carpetes XDG de Linux, que a Windows no existeixen (i combo_lock no les
# crea): tot dins de BASE. Abans d'importar phoonnx.
os.environ.setdefault("HF_HOME", str(BASE / "hf"))
os.environ.setdefault("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")
for _k in ("cache", "config", "data", "state"):
    os.environ.setdefault(f"XDG_{_k.upper()}_HOME", str(BASE / "xdg" / _k))
    (BASE / "xdg" / _k / "phoonnx").mkdir(parents=True, exist_ok=True)

ENGLISH = "en-gb"            # l'anglès britànic: «Spotify» amb t i ɒ, com el diu un català
PLACEHOLDER = "Tumbalala"    # el comodí dels noms anglesos: eSpeak el diu igual en qualsevol context
SOUNDS = [  # so anglès -> el so català més proper (els diftongs primer)
    ("əʊ", "ɔw"), ("oʊ", "ɔw"), ("eə", "ɛə"), ("ɪə", "iə"), ("ʊə", "uə"), ("ɒ", "ɔ"), ("aɪ", "aj"), ("aʊ", "aw"),
    ("eɪ", "ej"), ("ɔɪ", "ɔj"), ("ɚ", "əɾ"), ("ɝ", "əɾ"), ("ɹ", "ɾ"), ("ɪ", "i"), ("ᵻ", "i"), ("ʊ", "u"), ("æ", "ɛ"),
    ("ʌ", "ə"), ("ɜ", "ə"), ("ɐ", "ə"), ("ɑ", "a"), ("v", "b"), ("θ", "t"), ("ɫ", "l"), ("ʔ", ""), ("h", ""), ("ː", ""),
    ("ˌ", ""),
]


def log(*a):
    print("veu:", *a, file=sys.stderr, flush=True)


def full_speed():
    """Fora d'EcoQoS (Windows porta els processos sense finestra als nuclis E) i amb prioritat per sobre del normal."""
    if os.name != "nt":
        return
    import ctypes
    from ctypes import wintypes as wt

    class Throttling(ctypes.Structure):
        _fields_ = [("Version", wt.ULONG), ("ControlMask", wt.ULONG), ("StateMask", wt.ULONG)]

    k = ctypes.windll.kernel32
    s = Throttling(1, 0x1, 0)   # PROCESS_POWER_THROTTLING_EXECUTION_SPEED: controlat, apagat
    k.SetProcessInformation(k.GetCurrentProcess(), 4, ctypes.byref(s), ctypes.sizeof(s))   # 4 = ProcessPowerThrottling
    k.SetPriorityClass(k.GetCurrentProcess(), 0x8000)   # ABOVE_NORMAL_PRIORITY_CLASS


# ---------------------------------------------------------------------------------------------
# DirectML: una còpia del model sense ConvTranspose
# ---------------------------------------------------------------------------------------------
def convertir_dml(src, dst):
    """Cada ConvTranspose 1D -> zeros intercalats (stride-1 després de cada mostra) + Conv amb el nucli girat;
    pads = [k-1-p, k-1-p+output_padding-(stride-1)]; pes [Cin, Cout/g, k] -> [Cout, Cin/g, k]. Equivalent: en CPU
    dona el mateix àudio que l'original (la diferència és la del soroll que el model ja fa servir)."""
    import numpy as np
    import onnx
    from onnx import helper, numpy_helper

    model = onnx.load(str(src))
    g = model.graph
    nodes, n = [], 0
    for node in g.node:
        if node.op_type != "ConvTranspose":
            nodes.append(node)
            continue
        a = {x.name: helper.get_attribute_value(x) for x in node.attribute}
        (k,), (s,) = a["kernel_shape"], a.get("strides", [1])
        p0, p1 = a.get("pads", [0, 0])
        op = a.get("output_padding", [0])[0]
        group = a.get("group", 1)
        if len(a["kernel_shape"]) != 1 or a.get("dilations", [1]) != [1]:
            raise ValueError(f"{node.name}: només sé reescriure ConvTranspose 1D sense dilatació")
        left, right = k - 1 - p0, k - 1 - p1 + op - (s - 1)
        if left < 0 or right < 0:
            raise ValueError(f"{node.name}: farciment negatiu")
        x, w, bias, t = node.input[0], node.input[1], node.input[2:3], f"{node.name}_dml"

        def const(name, arr):
            nodes.append(helper.make_node("Constant", [], [name], value=numpy_helper.from_array(np.asarray(arr), name)))

        const(f"{t}_zero", np.array(0, dtype=np.float32))
        nodes.append(helper.make_node("Mul", [x, f"{t}_zero"], [f"{t}_z"]))
        const(f"{t}_ax", np.array([3], dtype=np.int64))
        nodes.append(helper.make_node("Unsqueeze", [x, f"{t}_ax"], [f"{t}_xu"]))
        nodes.append(helper.make_node("Unsqueeze", [f"{t}_z", f"{t}_ax"], [f"{t}_zu"]))
        nodes.append(helper.make_node("Concat", [f"{t}_xu"] + [f"{t}_zu"] * (s - 1), [f"{t}_st"], axis=3))
        const(f"{t}_shape", np.array([0, 0, -1], dtype=np.int64))
        nodes.append(helper.make_node("Reshape", [f"{t}_st", f"{t}_shape"], [f"{t}_up"]))
        if group == 1:
            nodes.append(helper.make_node("Transpose", [w], [f"{t}_wt"], perm=[1, 0, 2]))
            w = f"{t}_wt"
        const(f"{t}_rev", np.arange(k - 1, -1, -1, dtype=np.int64))
        nodes.append(helper.make_node("Gather", [w, f"{t}_rev"], [f"{t}_wf"], axis=2))
        nodes.append(helper.make_node("Conv", [f"{t}_up", f"{t}_wf", *bias], list(node.output), name=t,
                                      kernel_shape=[k], strides=[1], pads=[left, right], dilations=[1], group=group))
        n += 1
    del g.node[:]
    g.node.extend(nodes)
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".tmp")
    onnx.save(model, str(tmp))
    os.replace(tmp, dst)
    return n


# ---------------------------------------------------------------------------------------------
# La veu
# ---------------------------------------------------------------------------------------------
class Veu:
    def __init__(self, voice_id, speed=1.0, device="auto"):
        import onnxruntime
        from phoonnx.config import Alphabet, Stages, SynthesisConfig
        from phoonnx.model_manager import TTSModelManager

        manager = TTSModelManager()
        manager.load()
        manager.merge_default_voices()
        info = manager.voices.get(voice_id)
        if info is None:
            raise SystemExit(f"la veu {voice_id} no és al catàleg de phoonnx")
        length = 1 / speed if speed and 0.5 <= speed <= 2 and speed != 1 else None
        self.cfg = SynthesisConfig(stages=Stages(chunk="sentence"), length_scale=length)
        self.ipa_cfg = SynthesisConfig(stages=Stages(chunk="sentence"), length_scale=length, input_alphabet=Alphabet.IPA)
        self.voice_id = voice_id
        self.voice, self.provider = None, "CPUExecutionProvider"
        if device != "cpu" and "DmlExecutionProvider" in onnxruntime.get_available_providers():
            try:
                providers = [("DmlExecutionProvider", {"device_id": self._best_gpu()}), "CPUExecutionProvider"]
                voice = info.load(providers=providers)
                dml = self._dml_model(voice.model_path)
                if dml:
                    voice.session = onnxruntime.InferenceSession(str(dml), providers=providers)
                self.voice = voice
                self._setup()
                list(self.voice.synthesize("Hola.", self.cfg))   # si DirectML hi falla, que sigui ara
                self.provider = voice.session.get_providers()[0]
            except Exception as e:
                log(f"DirectML no ha anat ({type(e).__name__}: {str(e).splitlines()[0][:200]}); faig servir la CPU")
                self.voice = None
        if self.voice is None:
            self.voice = info.load(providers=["CPUExecutionProvider"])
            self._setup()
            list(self.voice.synthesize("Hola.", self.cfg))

    def _setup(self):
        self.voice.phonemizer.keep_punctuation = True
        self.rate = 24000

    @staticmethod
    def _best_gpu():
        """El device_id de DirectML de la GPU amb més memòria pròpia (la dedicada, no l'integrada)."""
        try:
            import ctypes
            from ctypes import wintypes as wt

            class GUID(ctypes.Structure):
                _fields_ = [("a", ctypes.c_ulong), ("b", ctypes.c_ushort), ("c", ctypes.c_ushort), ("d", ctypes.c_ubyte * 8)]

            class DESC1(ctypes.Structure):
                _fields_ = [("Description", wt.WCHAR * 128), ("VendorId", wt.UINT), ("DeviceId", wt.UINT), ("SubSysId", wt.UINT),
                            ("Revision", wt.UINT), ("Dedicated", ctypes.c_size_t), ("DedicatedSystem", ctypes.c_size_t),
                            ("Shared", ctypes.c_size_t), ("Luid", ctypes.c_int64), ("Flags", wt.UINT)]

            iid = GUID(0x770AAE78, 0xF26F, 0x4DBA, (ctypes.c_ubyte * 8)(0xA8, 0x29, 0x25, 0x3C, 0x83, 0xD1, 0xB3, 0x87))
            factory = ctypes.c_void_p()
            if ctypes.windll.dxgi.CreateDXGIFactory1(ctypes.byref(iid), ctypes.byref(factory)):
                return 0
            vt = lambda o: ctypes.cast(o, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
            enum = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, wt.UINT, ctypes.POINTER(ctypes.c_void_p))(vt(factory)[12])
            best, best_mem, i = 0, -1, 0
            while True:
                adapter = ctypes.c_void_p()
                if enum(factory, i, ctypes.byref(adapter)):
                    break
                d = DESC1()
                ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(DESC1))(vt(adapter)[10])(adapter, ctypes.byref(d))
                if not d.Flags & 2 and d.Dedicated > best_mem:   # 2 = DXGI_ADAPTER_FLAG_SOFTWARE
                    best, best_mem = i, d.Dedicated
                i += 1
            return best
        except Exception:
            return 0

    @staticmethod
    def _dml_model(model_path):
        """La còpia per a DirectML, feta un cop per cada versió del model (la carpeta de la revisió li dona el nom)."""
        src = Path(model_path)
        dst = BASE / "models-dml" / f"{src.parent.name}-{src.stem}.onnx"
        if not dst.exists():
            import onnx  # noqa: F401  (només per fer-la)
            log(f"faig la còpia del model per a DirectML: {dst.name}")
            convertir_dml(src, dst)
        return dst

    # --- text ---
    def _ipa(self, text, lang=None):
        return " ".join("".join(c) if not isinstance(c, str) else c for c in self.voice.phonemize(text, lang=lang)).strip()

    def english(self, name):
        p = self._ipa(name, ENGLISH)
        for a, b in SOUNDS:
            p = p.replace(a, b)
        return p

    def pieces(self, text):
        """(text o fonemes, config) per a cada crida. Sense noms marcats, el camí normal de phoonnx."""
        names = re.findall(r"⟨([^⟨⟩]*)⟩", text)
        if not names:
            yield text, self.cfg
            return
        mark = self._ipa(PLACEHOLDER)
        sentences = ["".join(c) if not isinstance(c, str) else c
                     for c in self.voice.phonemize(re.sub(r"⟨[^⟨⟩]*⟩", PLACEHOLDER, text))]
        if sum(s.count(mark) for s in sentences) != len(names):   # el comodí no ha sortit igual: sense els noms
            log("no he trobat el comodí dels noms; ho dic sense fonemes anglesos")
            yield text.replace("⟨", "").replace("⟩", ""), self.cfg
            return
        it = iter(names)
        for s in sentences:
            while mark in s:
                s = s.replace(mark, self.english(next(it)), 1)
            if s.strip():
                yield s, self.ipa_cfg

    def say(self, text, cancelled=lambda: False):
        """Cada frase, a punt per sonar: float32 a self.rate, sense el clic final."""
        import numpy as np
        for piece, cfg in self.pieces(text):
            for c in self.voice.synthesize(piece, cfg):
                if cancelled():
                    return
                self.rate = c.sample_rate
                yield declick(np.asarray(c.audio_float_array, dtype=np.float32).reshape(-1), c.sample_rate)


def declick(a, rate):
    """Treu el pols final de StyleTTS2: si el tros acaba amb uns ms de so després d'almenys 20 ms de silenci,
    els talla i fa un esvaïment de 2 ms."""
    import numpy as np
    one = rate // 1000
    if len(a) < one * 60:
        return a
    level = float(np.sqrt(np.mean(np.square(a)))) + 1e-9
    db = lambda x: 20 * np.log10((float(np.sqrt(np.mean(np.square(x)))) + 1e-9) / level)
    ms = [db(a[len(a) - (k + 1) * one: len(a) - k * one]) for k in range(60)]   # [0] = l'últim ms
    click = 0
    while click < 15 and ms[click] > -45:
        click += 1
    if not click or not all(m <= -45 for m in ms[click:click + 20]):
        return a
    a = a[: len(a) - (click + 1) * one].copy()
    fade = rate // 500
    a[-fade:] *= np.linspace(1, 0, fade, dtype=np.float32)
    return a


def pcm16(a):
    import numpy as np
    return (np.clip(a, -1.0, 1.0) * 32767).astype("<i2").tobytes()


def write_wav(path, chunks, rate):
    import wave
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(int(rate))
        for c in chunks:
            w.writeframes(pcm16(c))


# ---------------------------------------------------------------------------------------------
# Usos
# ---------------------------------------------------------------------------------------------
def serveix(args, out):
    full_speed()
    lock = threading.Lock()

    def send(kind, rid, data=b""):
        with lock:
            out.write(struct.pack("<cII", kind, rid, len(data)) + data)
            out.flush()

    veu = Veu(args.veu, args.velocitat, args.dispositiu)
    send(b"R", 0, json.dumps({"rate": veu.rate, "provider": veu.provider, "voice": veu.voice_id}).encode())
    log(f"{veu.voice_id} a punt ({veu.provider})")

    wanted = {"id": 0}          # l'última petició: una de més nova o un «stop» aturen la que sona
    queue, ready = [], threading.Condition()

    def reader():
        for line in sys.stdin:
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            with ready:
                if "stop" in msg:
                    if wanted["id"] == msg["stop"]:
                        wanted["id"] = -1
                else:
                    wanted["id"] = msg["id"]
                    queue.append(msg)
                ready.notify()
        with ready:
            queue.append(None)
            ready.notify()

    threading.Thread(target=reader, daemon=True).start()
    while True:
        with ready:
            while not queue:
                ready.wait()
            msg = queue.pop(0)
        if msg is None:
            return
        rid = msg["id"]
        if wanted["id"] != rid:
            continue
        try:
            for chunk in veu.say(msg.get("text", ""), cancelled=lambda: wanted["id"] != rid):
                send(b"A", rid, pcm16(chunk))
            send(b"E", rid)
        except Exception as e:
            log(f"error: {type(e).__name__}: {e}")
            send(b"X", rid, f"{type(e).__name__}: {e}".encode())


def prepara(args):
    """Baixa la veu, fa la còpia per a DirectML i en mesura una frase. JSON a la sortida, per a l'instal·lador."""
    full_speed()
    t = time.perf_counter()
    veu = Veu(args.veu, args.velocitat, args.dispositiu)
    load = time.perf_counter() - t
    text = args.text or "D'acord, he obert ⟨Google Chrome⟩ a la pantalla gran. Vols que posi música a ⟨Spotify⟩?"
    list(veu.say("Hola, què tal?"))
    t = time.perf_counter()
    chunks, first = [], None
    for c in veu.say(text):
        if first is None:
            first = time.perf_counter() - t
        chunks.append(c)
    total = time.perf_counter() - t
    dur = sum(len(c) for c in chunks) / veu.rate
    if args.wav:
        write_wav(args.wav, chunks, veu.rate)
    print(json.dumps({"ok": bool(chunks), "voice": veu.voice_id, "provider": veu.provider, "load": round(load, 2),
                      "first": round(first or 0, 2), "rtf": round(total / max(dur, 1e-6), 3)}), file=sys.__stdout__, flush=True)


def diu(args):
    full_speed()
    veu = Veu(args.veu, args.velocitat, args.dispositiu)
    write_wav(args.diu[1], list(veu.say(args.diu[0])), veu.rate)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--serveix", action="store_true")
    p.add_argument("--prepara", action="store_true")
    p.add_argument("--diu", nargs=2, metavar=("TEXT", "WAV"))
    p.add_argument("--veu", default="bsc/ca-mar")
    p.add_argument("--velocitat", type=float, default=1.0)
    p.add_argument("--dispositiu", choices=("auto", "cpu"), default="auto")
    p.add_argument("--wav")
    p.add_argument("--text")
    args = p.parse_args()
    # la sortida binària, només per als missatges; tota la resta (també el que imprimeixin les llibreries) a stderr
    out = os.fdopen(os.dup(1), "wb")
    os.dup2(2, 1)
    sys.stdout = sys.stderr
    try:
        sys.stderr.reconfigure(encoding="utf-8")
    except Exception:
        pass
    if args.serveix:
        serveix(args, out)
    elif args.prepara:
        sys.__stdout__ = os.fdopen(os.dup(out.fileno()), "w", encoding="utf-8")
        prepara(args)
    elif args.diu:
        diu(args)
    else:
        p.print_help(sys.stderr)


if __name__ == "__main__":
    main()
