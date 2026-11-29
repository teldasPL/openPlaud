# T2 — Whisper PL na iPhonie

Aplikacja testowa: lokalna transkrypcja (WhisperKit, model large-v3 turbo) i pomiar czasu.

## Przygotowanie (Mac)

```
python3 -m pip install imageio-ffmpeg
cd ~/openPlaud/spikes/plaud_connect && python3 plaud_test.py
open ~/openPlaud/spikes/whisper_ios/OpenPlaudSpike.xcodeproj
```

Plik projektu `OpenPlaudSpike.xcodeproj` jest w repozytorium — Homebrew i XcodeGen nie są potrzebne
(Homebrew nie wspiera już Maców z Intelem). `project.yml` zostaje jako opis dla XcodeGen na Macu z M.

Skrypt `plaud_test.py` zapisuje w `spikes/plaud_connect/downloads/`:
- `<id>.ogg` — oryginał z PLAUD,
- `<id>.wav` — wersja dla iPhone'a (16 kHz, mono),
- `<id>_plaud_transkrypcja.txt` i `<id>_plaud_podsumowanie.md` — do porównania.

## Kryterium akceptacji

- Transkrypcja nagrania 25 min zakończona na iPhonie 15 Pro.
- Raport: czas, szybkość względem czasu rzeczywistego, bateria, temperatura.
- Ocena jakości 1–5 względem transkrypcji PLAUD.
