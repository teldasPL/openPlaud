# T3b — lokalne podsumowanie po polsku na iPhonie (MLX)

Aplikacja testowa: wczytuje transkrypcję z T2 (`*_whisper.txt`), streszcza ją lokalnie wybranym modelem
(map-reduce: części po ok. 6000 znaków → jedno podsumowanie) i mierzy czas oraz pamięć.

Modele do porównania: Qwen3-4B Instruct, Gemma-3n E4B, Bielik-1.5B v3 (PL), Bielik-Minitron-7B (PL).

Projekt Xcode generowany skryptem `tools/gen_xcodeproj.py spikes/summary_ios/project.json` (bez XcodeGen/Homebrew).

Uwaga: MLX działa na iPhonie i Macu z Apple M, nie na Macu z Intelem ani w symulatorze.
