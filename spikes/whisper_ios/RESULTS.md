# T2 — wyniki

## Próba 1 (2026-11-29) — iPhone 15 Pro, large-v3-v20240930_turbo_632MB, PL, VAD

**Ocena jakości: 2/5**

| Oryginał (fragment) | Whisper |
|---|---|
| to co, chcecie mi wpierdolić kukułcze jajo | to co, chcecie mi to w piwnię doreszcie w oku, czy jaja? |
| 50 koła | 50 ko |

Problemy:
1. Brakujące fragmenty i ucięte słowa — prawdopodobnie dzielenie wg ciszy (VAD) i próg „brak mowy”.
2. Przekręcone słowa w mowie potocznej — słabość modelu turbo (okrojony dekoder).

## Próba 2 — do wykonania

Model `large-v3-v20240930_626MB` (pełny dekoder), tryb dokładny (bez VAD, bez progu ciszy).
Zapas: `large-v3_947MB`. Jeśli nadal < 4/5 — rozważyć opcję online jako domyślną dla nagrań trudnych akustycznie.

## Próba 2 (2026-11-29) — large-v3-v20240930_626MB, tryb dokładny (bez VAD)

| Fragment | v1 (turbo, VAD) | v2 (pełny, bez VAD) |
|---|---|---|
| 0:58 „kukułcze jajo” | przekręcone | **pominięte** — puste okno 30 s |
| 2:28 „50 koła” | „50 ko”, ucięte zdanie | prawie poprawne: pełne zdanie, „50 koła”; drobne błędy („chceszy”, „wpisek”), halucynacja „M.S.:” |

Wnioski: pełny model wyraźnie lepiej rozumie mowę; bez VAD Whisper pomija całe okna.
Poprawki: usunięte znaczniki techniczne (`skipSpecialTokens`), raport pokazuje pokrycie i luki > 20 s.
Próba 3: pełny model + VAD (tryb dokładny wyłączony) — porównanie pokrycia.

## Próba 3B (2026-11-29) — large-v3-v20240930_626MB, tryb dokładny, iPhone 15 Pro, iOS 27.2.1

| Miara | Wynik |
|---|---|
| Ładowanie modelu | 150 s (pierwsze, z kompilacją) |
| Transkrypcja 24:38 | **5:03 → 4,9× czasu rzeczywistego, 1 h ≈ 12 min** |
| Bateria / temperatura | 95% → 95% (ładowarka) / podwyższona |
| Pokrycie tekstem | **75%** — 7 luk po dokładnie 30 s (puste okna Whispera) |
| Jakość tam, gdzie jest tekst | ok. 3,5–4/5 (wstępna ocena PM): liczby i nazwy w większości poprawne, błędy przy mowie kilku osób naraz |

Wnioski:
1. **Szybkość: zaliczone.** 2–4 h nagrań dziennie = 25–50 min pracy iPhone'a 15 Pro.
2. **Pokrycie: niezaliczone.** Puste okna 30 s → automatyczna naprawa luk (wycinek z zapasem 3 s, temperatura 0,2, VAD).

## Próba 4 — do wykonania

Ten sam model, tryb dokładny + naprawa luk. Cel: pokrycie ≥ 95%, brak luk 30 s.
