# T3b — wyniki (iPhone 15 Pro, 8 GB RAM, iOS 27.2.1)

| Model | Rozmiar | Wynik | Czas | Ocena 1–5 |
|---|---|---|---|---|
| Bielik-Minitron-7B (PL) | 3,9 GB | ❌ aplikacja zamknięta po pobraniu, przy ładowaniu (najpewniej limit pamięci aplikacji) | — | — |
| Qwen3-4B Instruct | 2,3 GB | do zrobienia | | |
| Bielik-1.5B v3 (PL) | ok. 1 GB | ⚠️ działa, ale bezużyteczne: pętle powtórzeń, wymyślone decyzje i zadania, łączenie nie zadziałało (wynik = kopia notatek z części 1) | ładowanie 27 s, podsumowanie 3,5 min, 65 znaków/s; wolna pamięć 2,4 → 2,1 GB; temperatura wysoka | 1 (ocena PM) |
| Gemma-3n E4B | ok. 3 GB | do zrobienia | | |

Do sprawdzenia później: uprawnienie „Increased Memory Limit” (`com.apple.developer.kernel.increased-memory-limit`) może pozwolić na model 7B; dostępność przy darmowym koncie Apple — niepewna.

Obserwacja pamięci: przy modelu 1 GB aplikacja ma jeszcze 2,4 GB wolne → budżet aplikacji ok. 3,5 GB. Qwen3-4B (2,3 GB) powinien się zmieścić z niewielkim zapasem.
