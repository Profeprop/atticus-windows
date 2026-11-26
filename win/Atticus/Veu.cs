// atticus-catala: la veu catalana d'Atticus. Tot el codi nou de veu és aquí, i als fitxers d'Atticus només hi ha uns
// ganxos (Voice.Say i Voice.Shush i Launch a Program.cs, Unmark a Overlay.cs): així les versions noves d'Atticus es
// fusionen amb la branca «catala» sense conflictes. Vegeu catala/README.md.
//   · voiceEngine "phoonnx": una veu de phoonnx (phoonnxVoice, p. ex. bsc/ca-mar, StyleTTS2 del BSC) que serveix
//     catala/veu.py, un procés de Python que es queda carregat (GPU per DirectML si n'hi ha) i envia l'àudio frase a frase.
//   · voiceEngine "piper": Piper (%LOCALAPPDATA%\Atticus\piper, piperVoice); també és la reserva de phoonnx.
//   · Si no, o si totes dues fallen, la veu de Windows (Voice, l'original).
// Els noms anglesos de les respostes arriben marcats ⟨així⟩ (atticus.py ho demana a Claude): veu.py els diu en anglès
// amb la mateixa veu, i Unmark treu les marques de tot el que es veu o es copia.
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Threading.Channels;
using NAudio.Wave;

namespace Atticus;

static class Veu
{
    static int turn;          // cada Say o Stop en comença un; l'àudio i els avisos d'un torn vell es descarten
    static WaveOut player;
    static Process piper;
    static bool bypass;       // la reserva final: Voice.Say amb la veu de Windows, sense passar per aquí
    static SynchronizationContext ui;   // el fil de la interfície (el de Voice.Say)
    static DateTime asked;
    public static string Engine = "";   // qui ha parlat l'última vegada, i quan ha començat a sonar (per a --diu)
    public static double FirstAudio;

    static void Post(Action a) { if (ui != null) ui.Post(_ => a(), null); else Program.Post(a); }

    public static string Unmark(string t) => t?.Replace("⟨", "").Replace("⟩", "");
    // El que ha de llegir una veu: sense marques de markdown ni enllaços (les ⟨⟩ es queden per a veu.py).
    public static string Plain(string t) => Regex.Replace(Regex.Replace(t ?? "", @"https?://\S+|[*_`#>|]+", " "), @"\s+", " ").Trim();
    public static bool SelfTest() => Plain("**Fet.** Mira https://example.com\n`ok`") == "Fet. Mira ok"
                                  && Unmark("He obert ⟨Google Chrome⟩.") == "He obert Google Chrome.";

    // Diagnòstic (--transcriu fitxer.wav [model]): un WAV qualsevol (es passa a 16 kHz mono) pel mateix camí que la veu
    // que parla a Atticus, amb un altre model de Whisper si se'n dona un (només aquesta vegada). L'instal·lador el fa servir
    // per triar el model: imprimeix el text i «[x,xx s]», el temps d'una transcripció un cop carregat el model.
    public static void Transcriu(string wav, string model)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (model != null) Prefs.D["speechModel"] = model;   // no es desa
        Program.Speech.Load().Wait();
        if (!Program.Speech.Ready) { Console.Error.WriteLine("no speech model: " + Paths.Model + " " + Program.Speech.Error); Environment.Exit(1); }
        using var r = new AudioFileReader(wav);
        ISampleProvider src = r;
        if (src.WaveFormat.Channels == 2) src = new NAudio.Wave.SampleProviders.StereoToMonoSampleProvider(src);
        if (src.WaveFormat.SampleRate != 16000) src = new NAudio.Wave.SampleProviders.WdlResamplingSampleProvider(src, 16000);
        var all = new List<float>(); var buf = new float[16000]; int n;
        while ((n = src.Read(buf.AsSpan())) > 0) all.AddRange(buf.Take(n));
        var audio = all.ToArray();
        Program.Speech.TranscribeOnce(audio).Wait();   // escalfament
        var t0 = DateTime.Now;
        Console.WriteLine(Program.Speech.TranscribeOnce(audio).Result + $"  [{(DateTime.Now - t0).TotalSeconds:0.00} s]");
    }

    // En engegar Atticus: la veu de phoonnx triga uns segons a carregar-se; que no els esperi la primera resposta.
    public static void Warm() { if (Prefs.Str("voiceEngine") == "phoonnx") Server.Start(); }

    // Voice.Say ho pregunta primer (en el fil de la interfície): true si se n'encarrega una veu d'aquí.
    public static bool Say(string text, Action done)
    {
        ui ??= SynchronizationContext.Current;
        asked = DateTime.Now; FirstAudio = 0;
        if (bypass) return false;
        var engine = Prefs.Str("voiceEngine");
        text = Plain(text);
        if (engine == "phoonnx" && Server.Available) { Engine = "phoonnx"; Voice.Speaking = true; SayServer(text, done); return true; }
        if (engine is "phoonnx" or "piper" && PiperReady && SayPiper(Unmark(text), done)) { Engine = "piper"; return true; }
        Engine = "windows";
        return false;
    }

    // Diagnòstic (--diu "text"): el text pel mateix camí que una resposta d'Atticus (la veu configurada, amb les
    // reserves), i diu qui ha parlat i quan ha començat a sonar. L'instal·lador el fa servir per provar la veu.
    public static void Diu(string text)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        ApplicationConfiguration.Initialize();
        var ctx = new ApplicationContext();
        var code = 1;
        var limit = new System.Windows.Forms.Timer { Interval = 120_000 };
        limit.Tick += (_, _) => { Console.Error.WriteLine("temps esgotat"); ctx.ExitThread(); };
        Application.Idle += Go;
        void Go(object s, EventArgs e)
        {
            Application.Idle -= Go;
            limit.Start();
            Voice.Say(text, () => { code = 0; ctx.ExitThread(); });
        }
        Application.Run(ctx);
        Console.WriteLine($"veu: {Engine} · comença a sonar en {FirstAudio:0.00} s · {Server.Provider}");
        Voice.Shush();
        Environment.Exit(code);
    }

    // Voice.Shush el crida: atura el que soni d'aquí.
    public static void Stop()
    {
        turn++;
        Server.Cancel();
        Release();
    }

    static void Release()
    {
        var p = piper; var o = player;
        piper = null; player = null;
        try { if (p != null && !p.HasExited) p.Kill(); } catch { }
        try { p?.Dispose(); } catch { }
        try { o?.Stop(); } catch { }
        try { o?.Dispose(); } catch { }
    }

    // La següent veu: Piper si n'hi ha i no és la que ha fallat; si no, la de Windows. En el fil de la interfície.
    static void Fallback(string text, Action done, bool piperFailed)
    {
        Program.Err($"veu: {Engine} no ha sonat; faig servir la reserva");
        if (!piperFailed && PiperReady && SayPiper(Unmark(text), done)) { Engine = "piper (reserva)"; return; }
        Engine = "windows (reserva)";
        bypass = true;
        try { Voice.Say(Unmark(text), done); } finally { bypass = false; }
    }

    // Reprodueix el PCM de 16 bits mono que arriba per `chunks` a mesura que arriba. -> si s'ha sentit alguna cosa.
    static async Task<bool> Play(int me, int rate, ChannelReader<byte[]> chunks)
    {
        var buf = new BufferedWaveProvider(new WaveFormat(rate, 16, 1), TimeSpan.FromMinutes(5));
        var o = await OnUi(() => { var w = new WaveOut(); w.Init(buf); if (me == turn) player = w; return w; });
        if (me != turn) { if (player != o) o.Dispose(); return false; }
        var heard = false;
        await foreach (var b in chunks.ReadAllAsync())
        {
            if (me != turn) return heard;
            buf.AddSamples(b, 0, b.Length);
            if (!heard) { heard = true; o.Play(); FirstAudio = (DateTime.Now - asked).TotalSeconds; }
        }
        while (me == turn && buf.BufferedBytes > 0) await Task.Delay(40);
        if (heard) await Task.Delay(250);   // els últims búfers del dispositiu
        return heard;
    }

    static Task<T> OnUi<T>(Func<T> f)
    {
        var t = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        Post(() => { try { t.SetResult(f()); } catch (Exception e) { t.SetException(e); } });
        return t.Task;
    }

    static void Finish(int me, bool heard, string text, Action done, bool piperFailed)
    {
        Post(() =>
        {
            if (me != turn || !Voice.Speaking) return;
            Release();
            if (heard) { Voice.Speaking = false; done(); }
            else Fallback(text, done, piperFailed);
        });
    }

    // ---- phoonnx (catala/veu.py) ----
    static void SayServer(string text, Action done)
    {
        var me = turn;
        _ = Task.Run(async () =>
        {
            var heard = false;
            try
            {
                if (!await Server.WaitReady(TimeSpan.FromSeconds(30), () => me == turn) || me != turn) return;
                var req = Server.Ask(text);
                if (req == null) return;
                heard = await Play(me, Server.Rate, req.Audio.Reader);
                if (!heard && req.Error != null) Program.Err("veu: " + req.Error);
            }
            catch (Exception e) { Program.Err("veu: " + e.Message); }
            finally { if (me == turn) Finish(me, heard, text, done, false); }
        });
    }

    sealed class Request
    {
        public int Id;
        public string Error;
        public readonly Channel<byte[]> Audio = Channel.CreateUnbounded<byte[]>();
    }

    static class Server
    {
        static readonly object sync = new();
        static Process p;
        static Stream stdin;
        static TaskCompletionSource<bool> ready;
        static Request current;
        static int nextId, failures;
        static string lastErr = "";
        public static int Rate = 24000;
        public static string Provider = "";   // DmlExecutionProvider (GPU) o CPUExecutionProvider, quan és a punt

        static string Dir => Path.Combine(Paths.Local, "veu");
        static string Python => Path.Combine(Dir, "venv", "Scripts", "python.exe");
        static string Script => Path.Combine(Paths.App, "veu.py");
        // Tres caigudes seguides: fins que Atticus torni a engegar, Piper o la veu de Windows.
        public static bool Available => Prefs.Str("phoonnxVoice").Length > 0 && File.Exists(Python) && File.Exists(Script) && failures < 3;

        public static void Start()
        {
            lock (sync)
            {
                if (p is { HasExited: false } || !Available) return;
                ready = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                try
                {
                    var si = new ProcessStartInfo(Python) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Dir,
                        RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardErrorEncoding = new UTF8Encoding(false) };
                    var speed = Prefs.Num("phoonnxSpeed");
                    foreach (var a in new[] { "-I", Script, "--serveix", "--veu", Prefs.Str("phoonnxVoice"),
                                              "--velocitat", (speed > 0 ? speed : 1).ToString("0.###", CultureInfo.InvariantCulture),
                                              "--dispositiu", Prefs.Str("phoonnxDevice") == "cpu" ? "cpu" : "auto" })   // auto: la GPU si n'hi ha
                        si.ArgumentList.Add(a);
                    var proc = Process.Start(si)!;
                    try { Native.AssignProcessToJobObject(Native.Job, proc.Handle); } catch { }   // acaba amb Atticus
                    proc.ErrorDataReceived += (_, e) => { if (e.Data is { Length: > 0 } l) { lastErr = l; if (l.StartsWith("veu:")) Program.Err(l); } };
                    proc.BeginErrorReadLine();
                    p = proc; stdin = proc.StandardInput.BaseStream;
                    var r = ready;
                    new Thread(() => Read(proc, proc.StandardOutput.BaseStream, r)) { IsBackground = true, Name = "veu" }.Start();
                }
                catch (Exception e) { failures++; Program.Err("veu: no puc engegar veu.py: " + e.Message); ready.TrySetResult(false); }
            }
        }

        public static async Task<bool> WaitReady(TimeSpan max, Func<bool> wanted)
        {
            Start();
            var r = ready;
            if (r == null) return false;
            var until = DateTime.Now + max;
            while (!r.Task.IsCompleted && wanted() && DateTime.Now < until) await Task.WhenAny(r.Task, Task.Delay(100));
            return r.Task.IsCompleted && r.Task.Result;
        }

        public static Request Ask(string text)
        {
            lock (sync)
            {
                if (p is not { HasExited: false }) return null;
                current?.Audio.Writer.TryComplete();
                var req = new Request { Id = ++nextId };
                current = req;
                if (!Send(JsonSerializer.Serialize(new { id = req.Id, text }))) { current = null; return null; }
                return req;
            }
        }

        public static void Cancel()
        {
            lock (sync)
            {
                if (current == null) return;
                Send(JsonSerializer.Serialize(new { stop = current.Id }));
                current.Audio.Writer.TryComplete();
                current = null;
            }
        }

        static bool Send(string line)   // amb el lock
        {
            try { var b = Encoding.UTF8.GetBytes(line + "\n"); stdin.Write(b); stdin.Flush(); return true; }
            catch { return false; }
        }

        // Missatges de veu.py: tipus (1 byte), id (uint32), mida (uint32), contingut.
        static void Read(Process proc, Stream s, TaskCompletionSource<bool> r)
        {
            var head = new byte[9];
            try
            {
                while (ReadAll(s, head))
                {
                    var kind = (char)head[0]; var id = BitConverter.ToInt32(head, 1); var n = BitConverter.ToInt32(head, 5);
                    var data = new byte[n];
                    if (!ReadAll(s, data)) break;
                    if (kind == 'R')
                    {
                        try
                        {
                            var info = JsonNode.Parse(Encoding.UTF8.GetString(data));
                            Rate = info?["rate"]?.GetValue<int>() ?? 24000;
                            Provider = info?["provider"]?.GetValue<string>() ?? "";
                        }
                        catch { }
                        failures = 0;
                        r.TrySetResult(true);
                        continue;
                    }
                    var req = current;
                    if (req == null || req.Id != id) continue;
                    if (kind == 'A') req.Audio.Writer.TryWrite(data);
                    else if (kind == 'E') req.Audio.Writer.TryComplete();
                    else if (kind == 'X') { req.Error = Encoding.UTF8.GetString(data); req.Audio.Writer.TryComplete(); }
                }
            }
            catch { }
            lock (sync)
            {
                if (p == proc) { p = null; failures++; }
                current?.Audio.Writer.TryComplete();
            }
            r.TrySetResult(false);
            Program.Err("veu: veu.py s'ha aturat. " + lastErr);
        }

        static bool ReadAll(Stream s, byte[] b)
        {
            for (int got = 0, n; got < b.Length; got += n)
                if ((n = s.Read(b, got, b.Length - got)) <= 0) return false;
            return true;
        }
    }

    // ---- Piper ----
    static string PiperDir => Path.Combine(Paths.Local, "piper");
    static string PiperExe => Path.Combine(PiperDir, "piper.exe");
    static string PiperModel => Path.Combine(PiperDir, "voices", Prefs.Str("piperVoice") + ".onnx");
    public static bool PiperReady => Prefs.Str("piperVoice").Length > 0 && File.Exists(PiperExe) && File.Exists(PiperModel);

    // Piper llegeix una línia JSON i dona PCM de 16 bits mono a mesura que el fa: sona des de la primera frase.
    static bool SayPiper(string text, Action done)
    {
        var me = turn;
        try
        {
            var rate = 22050;
            try { rate = JsonNode.Parse(File.ReadAllText(PiperModel + ".json"))?["audio"]?["sample_rate"]?.GetValue<int>() ?? 22050; } catch { }
            var si = new ProcessStartInfo(PiperExe) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = PiperDir,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardInputEncoding = new UTF8Encoding(false) };
            foreach (var a in new[] { "--model", PiperModel, "--json-input", "--output_raw", "--quiet" }) si.ArgumentList.Add(a);
            var speed = Prefs.Num("piperSpeed");
            if (speed >= 0.5 && speed <= 2 && speed != 1) { si.ArgumentList.Add("--length_scale"); si.ArgumentList.Add((1 / speed).ToString("0.###", CultureInfo.InvariantCulture)); }
            var proc = Process.Start(si)!;
            piper = proc;
            try { Native.AssignProcessToJobObject(Native.Job, proc.Handle); } catch { }
            proc.ErrorDataReceived += (_, _) => { };   // buidat, perquè un error llarg no el bloquegi
            proc.BeginErrorReadLine();
            proc.StandardInput.WriteLine(JsonSerializer.Serialize(new { text }));
            proc.StandardInput.Close();
            Voice.Speaking = true;
            var chunks = Channel.CreateUnbounded<byte[]>();
            _ = Task.Run(async () =>
            {
                var b = new byte[16384]; int n;
                try { while ((n = await proc.StandardOutput.BaseStream.ReadAsync(b)) > 0) chunks.Writer.TryWrite(b[..n]); }
                catch { }
                chunks.Writer.TryComplete();
            });
            _ = Task.Run(async () =>
            {
                var heard = false;
                try { heard = await Play(me, rate, chunks.Reader); } catch { }
                finally { if (me == turn) Finish(me, heard, text, done, true); }
            });
            return true;
        }
        catch
        {
            Release();
            return false;
        }
    }
}
