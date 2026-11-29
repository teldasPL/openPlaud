# Rejestr decyzji (ADR)

| # | Data | Decyzja | Uzasadnienie |
|---|---|---|---|
| D1 | 2026-11-26 | Natywny Swift/SwiftUI na iPhone/iPad/Mac + aplikacja webowa dla Windows/Mac Intel | iPhone wykonuje ciężką pracę (WhisperKit/Core ML najszybszy natywnie); inne urządzenia głównie przeglądają |
| D2 | 2026-11-26 | Transkrypcja lokalna: Whisper large-v3-turbo przez WhisperKit | Apple SpeechTranscriber nie obsługuje polskiego |
| D3 | 2026-11-26 | Chmura jako opcja „lepsza transkrypcja / lepsze podsumowanie” z własnym kluczem API | Wymaganie właściciela produktu |
| D4 | 2026-11-26 | Źródło nagrań nr 1: konto PLAUD przez OAuth (jak oficjalny Plaud CLI), pobranie `presigned_url` | Transfer do konta PLAUD nie zużywa minut; brak inżynierii wstecznej BLE na start |
| D5 | 2026-11-26 | Źródło nr 2: import plików (Pliki / Udostępnij). Źródło nr 3 (etap 3): BLE bezpośrednio z Note Pro | Odporność na zmiany API PLAUD |
| D6 | 2026-11-26 | Rozmowy telefoniczne: tryb rozmów PLAUD Note Pro → konto PLAUD → openPlaud | Aplikacje firm trzecich na iOS nie mogą nagrywać rozmów |
| D7 | 2026-11-26 | Backend: Supabase UE; logowanie Google + e-mail w etapie 1, Apple po zakupie konta Apple Developer | Sign in with Apple wymaga płatnego członkostwa |
| D8 | 2026-11-26 | W aplikacji PLAUD wyłączona Auto-transkrypcja | Inaczej zużywa 300 min |
| D9 | 2026-11-26 | Budowanie aplikacji iOS na MacBooku M5 | MacBook Intel może nie uruchomić najnowszego Xcode (do weryfikacji) |
| D10 | 2026-11-29 | Plik projektu Xcode trzymany w repozytorium; ffmpeg z pip (`imageio-ffmpeg`) | Homebrew od 09.2026 nie wspiera Maców Intel (XcodeGen i ffmpeg nie instalują się) |
| D11 | 2026-11-29 | Model transkrypcji: large-v3-v20240930_626MB (bez turbo), tryb dokładny + automatyczna naprawa luk | Wyniki T2: turbo 2/5; pełny model ok. 3,5–4/5; naprawa luk 76% → 89% pokrycia |
| D12 | 2026-11-29 | Lokalne podsumowania testujemy bezpośrednio na iPhonie (MLX Swift), nie na Macu | Mac właściciela ma procesor Intel (i9) — MLX nie działa; iPhone to i tak urządzenie docelowe |
| D13 | 2026-11-29 | **Podsumowania online** (własny klucz API) w etapie 1; transkrypcja zostaje lokalna. Warstwa AI za wspólnym interfejsem (lokalny / chmurowy model wymienny) | T3b: modele mieszczące się w pamięci iPhone'a 15 Pro dają jakość 1/5, lepsze się nie mieszczą (aplikacja się zamyka) |
| D14 | 2026-11-29 | Podsumowania: **domyślnie online (Claude)**, do wyboru OpenAI, Gemini i **własny serwer** (API zgodne z OpenAI, np. Ollama na Macu) — wszystko z własnym kluczem | Wybór właściciela produktu (wariant 3), wzorem BetterScribe |
| D15 | 2026-11-29 | Etap 1, wersja 0.1: tylko iPhone/iPad, dane lokalnie (SwiftData). Logowanie Apple/Google/e-mail, synchronizacja i www — wersja 0.2+ | Najpierw wartość (zamiennik limitu minut), potem konta i synchronizacja |
