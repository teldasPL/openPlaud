# Backlog i kryteria akceptacji

## Iteracja 0 — testy wykonalności (zamknięta 2026-11-29)

Wynik: źródło nagrań przez konto PLAUD ✅, transkrypcja lokalna ✅ (4/5, 1 h ≈ 15 min), podsumowania lokalne ❌ → online.

| # | Test | Kryterium akceptacji | Status |
|---|---|---|---|
| T1 | Połączenie z kontem PLAUD (`spikes/plaud_connect`) | Logowanie w przeglądarce, lista nagrań, pobrany plik audio; żadna minuta transkrypcji nie zużyta | ✅ Zaliczony 2026-11-26 (patrz `spikes/plaud_connect/RESULTS.md`) |
| T2 | Whisper PL na iPhonie 15 Pro (`spikes/whisper_ios`) | Transkrypcja 25 min prawdziwego nagrania; zmierzony czas i oceniona jakość | ✅ Zaliczony warunkowo 2026-11-29: 1 h ≈ 15 min, pokrycie 89% (patrz RESULTS.md) |
| T3a | Podsumowanie online z transkrypcji openPlaud vs podsumowanie PLAUD | Ocena 1–5: czy nasza transkrypcja (4/5) daje podsumowanie na poziomie PLAUD | Przygotowany wariant C; ocena właściciela w toku |
| T3b | Podsumowanie lokalne na iPhonie 15 Pro (MLX: Qwen3-4B, Gemma-3n E4B, Bielik-1.5B, Bielik-Minitron-7B) — `spikes/summary_ios` | Ocena 1–5 każdego modelu, czas, pamięć | ❌ Niezaliczony 2026-11-29 — patrz `spikes/summary_ios/RESULTS.md` |
| T4 | Logowanie PLAUD z poziomu iOS (ryzyko R2) | Token uzyskany w aplikacji testowej na iPhonie | Do zrobienia |

## Etap 1 — szkielet (MVP)

**Wersja 0.1 (2026-11-29): zbudowana.**
**Wersja 0.2 (2026-12-01): napisana, czeka na zbudowanie i test na iPhonie** — synchronizacja automatyczna i w tle, przetwarzanie po wyjściu z aplikacji, długie nagrania w kawałkach, diagnostyka Bluetooth, dziennik. Zakres i testy: `apps/apple/OpenPlaud/README.md`, `apps/apple/OpenPlaud/TESTING.md`.

| # | Test 0.2 | Kryterium | Status |
|---|---|---|---|
| T5 | Czy aplikacja PLAUD przesyła nagrania do konta w tle, bez otwierania (R16) | Nagranie pojawia się w openPlaud bez otwierania aplikacji PLAUD | Do zrobienia |
| T6 | Diagnostyka BLE na firmware 1.8.1 | Odczytana wersja protokołu i lista usług | Do zrobienia |
| T7 | Nagranie ≥ 2 h (R14) | Transkrypcja bez zamknięcia aplikacji | Do zrobienia |

1. Źródła nagrań: konto PLAUD, import plików, nagrywanie w aplikacji.
2. Transkrypcja lokalna: polski domyślnie, automatyczne wykrywanie języka, słownik własnych terminów.
3. Podsumowania: szablony (spotkanie, szkolenie, rozmowa, targi), własne polecenia, lista zadań, mapa myśli.
4. Własne notatki: tekst i głos, przypięte do nagrania lub samodzielne.
5. Wyszukiwanie, foldery, tagi, eksport TXT/DOCX/PDF/SRT/Markdown.
6. Logowanie Google + e-mail, synchronizacja tekstu, aplikacja webowa do podglądu i edycji.
7. Interfejs PL/EN według języka systemu.
8. **Podsumowania online (domyślnie)** przez własny klucz API — decyzja D13; opcja „lepsza transkrypcja online”.

## Etap 2

- Sign in with Apple, TestFlight.
- Rozpoznawanie mówców (TODO z wymagań) + rozpoznawanie znanych głosów w kolejnych nagraniach (inspiracja: BetterScribe).
- Przypomnienia i wydarzenia w kalendarzu wyciągane z nagrań (BetterScribe).
- „Zapytaj AI” o wszystkie nagrania.
- Nagrywanie z Apple Watch (BetterScribe).
- Audio na www, dopracowanie iPada i Maca.

## Etap 3

- Lokalne podsumowania na iPhonie 18 Pro (większy RAM; kandydaci: Bielik-Minitron-7B, Qwen3-4B) i ewentualnie uprawnienie „Increased Memory Limit”.

- Bezpośrednia synchronizacja z PLAUD Note Pro przez BLE (inżynieria wsteczna) — po teście T6 (decyzja D18). Prototyp: handshake protokołu 20/30 → lista nagrań → pobranie → odszyfrowanie kontenera PLAUD.AI.
- Lokalna transkrypcja na Windows (opcjonalny pomocnik whisper.cpp).
- Przygotowanie do App Store: polityka prywatności, analiza regulaminu PLAUD, nazwa.

## Wersja 0.3 (plan, 2026-12-02)

1. Rozpoznawanie mówców lokalnie na iPhonie (diarization) — „Mówca 1, 2…” w transkrypcji i podsumowaniu.
2. Ręczne nazwanie mówcy (opcjonalnie) + zapis próbki głosu, żeby rozpoznawać go w kolejnych nagraniach (wzór: BetterScribe).
3. Wybór usługi i modelu AI osobno dla każdego szablonu (D20).
4. Profile podsumowań jak w PLAUD: gotowe zestawy szablon + profil.
