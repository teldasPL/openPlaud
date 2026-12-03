# openPlaud — aplikacja iOS/iPadOS (wersja 0.2)

Zamiennik aplikacji PLAUD bez limitu minut i bez abonamentu: nagrania z Plaud Note Pro → transkrypcja na iPhonie → podsumowanie przez Twój klucz API.

## Jak to działa

```
Plaud Note Pro ──BLE──▶ aplikacja PLAUD ──▶ konto PLAUD (przesyłanie nie zużywa minut)
                                                 │
                                   oficjalne API PLAUD (OAuth, jak Plaud CLI)
                                                 ▼
openPlaud: pobranie audio ▶ WAV 16 kHz ▶ Whisper large-v3 na iPhonie ▶ podsumowanie (Claude / OpenAI / Gemini / własny serwer)
```

## Co nowego w 0.2

| Obszar | Zmiana |
|---|---|
| Synchronizacja | Automatycznie: przy otwarciu aplikacji, co N min (domyślnie 5), w tle (iOS budzi aplikację), powiadomienie o nowych nagraniach |
| Praca w tle | Po rozpoczęciu przetwarzania można wyjść z aplikacji — iOS 26+ pokazuje postęp na ekranie blokady; przerwane zadania wracają do kolejki |
| Długie nagrania | Dekodowanie i transkrypcja w kawałkach (5 / 10 min, cięcie w ciszy) — stała pamięć także dla sesji kilkugodzinnych |
| Powiadomienia | „Gotowe: <tytuł>” po zakończeniu w tle |
| Diagnostyka | Bluetooth Plaud Note Pro (tylko odczyt: wersja protokołu, usługi, bateria), dziennik zdarzeń z eksportem |

## Co jest zweryfikowane, a co nie

| Element | Status |
|---|---|
| Logowanie do PLAUD, lista nagrań, pobranie audio | ✅ test T1 (Mac) i wersja 0.1 |
| Transkrypcja PL (large-v3, 1 h ≈ 15 min na iPhonie 15 Pro, jakość 4/5) | ✅ test T2 |
| Podział Ogg/Opus na kawałki | ✅ sprawdzony na pliku testowym 12 min (ffmpeg); ⏳ do sprawdzenia na iPhonie z prawdziwym nagraniem |
| Kod 0.2 kompiluje się | ⏳ napisany bez Xcode — do sprawdzenia przy pierwszym budowaniu |
| Praca w tle (BGContinuedProcessingTask) | ⏳ API iOS 26 — do sprawdzenia na iPhonie |
| Aplikacja PLAUD przesyła nagrania w tle bez otwierania | ❓ test T5 |
| Bezpośredni Bluetooth z firmware 1.8.1 | ❓ test T6 (diagnostyka), pobieranie — etap 3 |

## Budowanie

1. `cd ~/openPlaud && git pull`
2. Projekt jest w repozytorium: `apps/apple/OpenPlaud/OpenPlaud.xcodeproj`. Po zmianie listy plików: `python3 tools/gen_xcodeproj.py apps/apple/OpenPlaud/project.json`.
3. Zespół podpisywania (DEVELOPMENT_TEAM) jest zapisany w `project.json`.

Testy krok po kroku: `TESTING.md`.
