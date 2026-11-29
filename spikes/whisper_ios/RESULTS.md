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
