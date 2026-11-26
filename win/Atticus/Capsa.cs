// atticus-catala: què mostra la finestra de resposta.
// showTranscript (per defecte true): la bombolla amb el que ha entès Whisper. En català, Whisper s'hi equivoca sovint
// (paraules i accents), mentre que Claude ho reinterpreta bé; amb false, la finestra mostra només els passos i la resposta.
namespace Atticus;

static class Capsa
{
    public static string Script => Prefs.Bool("showTranscript") ? "" : @"
addEventListener('DOMContentLoaded', () => {
  const s = document.createElement('style');
  s.textContent = '.q { display: none !important; }';
  document.head.append(s);
});";
}
