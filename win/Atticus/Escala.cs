// atticus-catala: l'escala real de la pàgina de la finestra de resposta.
// Atticus convertia les mides de la pàgina amb DeviceDpi / 96 (l'escala de la pantalla), però WebView2 també hi aplica la
// mida del text de Windows (Accessibilitat → Mida del text). Amb la pantalla al 110 % i el text al 125 %, la pàgina es
// dibuixa a 1,38 i Atticus la creia a 1,10: la finestra quedava un 25 % més petita que el text, que es tallava, i les
// vores per redimensionar no anaven bé. La pàgina diu la seva escala (devicePixelRatio) i Overlay la fa servir.
namespace Atticus;

static class Escala
{
    // missatge «s»: la pàgina en carregar-se, i cada vegada que canvia (una altra pantalla, una altra mida de text)
    public const string Script = @"
addEventListener('DOMContentLoaded', () => {
  const send = () => chrome.webview.postMessage({ n: 's', b: devicePixelRatio });
  let mq = null;
  const watch = () => { mq = matchMedia(`(resolution: ${devicePixelRatio}dppx)`); mq.addEventListener('change', () => { send(); watch(); }, { once: true }); };
  send(); watch();
});";
}
