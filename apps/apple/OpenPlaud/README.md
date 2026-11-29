# openPlaud — aplikacja iOS/iPadOS (etap 1, wersja 0.1)

## Co działa w 0.1

| Obszar | Funkcja |
|---|---|
| Źródła | Konto PLAUD (OAuth jak Plaud CLI, synchronizacja listy, pobieranie audio), import plików audio, notatki tekstowe |
| Audio | Ogg/Opus (PLAUD) i inne formaty → WAV 16 kHz mono (SwiftOGG + vDSP) |
| Transkrypcja | Lokalnie, WhisperKit large-v3 (D11): tryb dokładny, naprawa pustych okien, filtr halucynacji, słownik terminów |
| Podsumowania | Online (D13/D14): Claude, OpenAI, Gemini, własny serwer (API zgodne z OpenAI); 6 szablonów + własne polecenia; map-reduce dla małych modeli |
| Czytanie | Podsumowanie z klikalnymi znacznikami czasu, transkrypcja zsynchronizowana z odtwarzaczem, notatki |
| Eksport | Markdown, TXT, SRT |
| Prywatność | Audio i transkrypcje lokalnie; do AI tylko tekst; sekrety w pęku kluczy |

## Kryteria akceptacji 0.1

1. Połączenie z PLAUD z poziomu iPhone'a (ryzyko R2) i lista nagrań po synchronizacji.
2. Nagranie z PLAUD: pobranie → transkrypcja → podsumowanie bez ręcznych kroków.
3. Rozmowa telefoniczna z trybu rozmów Note Pro przetworzona tak samo.
4. Notatka tekstowa bez nagrania.
5. Eksport Markdown otwiera się w Notatkach/Plikach.

## Poza zakresem 0.1 (backlog)

Logowanie Apple/Google/e-mail, synchronizacja, www, praca w tle, nagrywanie w aplikacji, rozpoznawanie mówców,
widok mapy myśli (na razie lista), interfejs EN (String Catalog), Bluetooth z Note Pro.

## Budowanie

Projekt Xcode generowany skryptem: `python3 tools/gen_xcodeproj.py apps/apple/OpenPlaud/project.json`.
