# T3 — podsumowania po polsku

- **T3a:** podsumowanie dużym modelem online z transkrypcji openPlaud, porównane z podsumowaniem PLAUD.
- **T3b:** lokalne modele przez MLX (Mac z procesorem Apple M): `t3_local_summary.py`.

Treść nagrań i podsumowań **nie trafia do repozytorium** (`wyniki/` i `*_whisper.txt` są w `.gitignore`).

## Wzorzec z podsumowania PLAUD (obserwacje formatu, bez treści)

- „W skrócie” + sekcje tematyczne z punktami, pogrubione kwoty.
- Odnośniki do źródła przy punktach: `plaud://source?...start_time=<ms>&end_time=<ms>` — kliknięcie odtwarza fragment.
- „Action Items” pogrupowane wg mówcy (`@Speaker N`), checkboxy.
- Karta podsumowania (obraz) i karta „highlight”.

Wymagania do etapu 1: znaczniki czasu klikalne do odtwarzania, zadania jako checkboxy, przypisanie zadań do osób (po dodaniu rozpoznawania mówców).
