# openPlaud 0.2 — testy na iPhonie

Wynik każdego testu: OK / błąd + zrzut ekranu. Dziennik: **Ustawienia → Dziennik zdarzeń → ikona udostępniania**.

## Przygotowanie (raz)

1. Aplikacja PLAUD: **Ustawienia → Transkrypcja i podsumowanie** → wyłącz automatyczne generowanie (żeby nie zużywało minut).
2. Plaud powiązany z aplikacją PLAUD (jeśli usunąłeś go dla BetterScribe — dodaj go z powrotem w aplikacji PLAUD).
3. openPlaud: **Ustawienia → Połącz z kontem PLAUD**, wpisz klucz API (Claude), zezwól na powiadomienia.

## T-A: Połączenie i synchronizacja (priorytet 1)

1. Nagraj Plaudem 1 minutę mowy. Zatrzymaj.
2. Otwórz aplikację PLAUD i poczekaj, aż nagranie się pojawi. Zamknij ją.
3. Otwórz openPlaud. **Oczekiwane:** w ciągu kilkunastu sekund nagranie na liście, potem „Transkrypcja…”, potem „Podsumowane”.

## T-B: Bez przełączania aplikacji (T5)

1. Nagraj Plaudem 1 minutę. Zatrzymaj. **Nie otwieraj aplikacji PLAUD.**
2. Odczekaj 15 minut, potem otwórz openPlaud.
3. **Oczekiwane:** nagranie jest. Jeśli nie ma — zapisz to (wynik T5: PLAUD nie przesyła w tle).

## T-C: Praca w tle

1. Uruchom transkrypcję nagrania ≥ 10 min.
2. Gdy pasek postępu ruszy, wyjdź z aplikacji (gest do ekranu głównego) i zablokuj iPhone'a.
3. **Oczekiwane:** na ekranie blokady pasek „openPlaud: przetwarzanie”, na końcu powiadomienie „Gotowe”.

## T-D: Długie nagranie (T7)

1. Wybierz nagranie ≥ 2 h (np. szkolenie), iPhone na ładowarce.
2. **Oczekiwane:** postęp „część 1/12, 2/12…”, aplikacja nie zamyka się, transkrypcja kompletna (sprawdź koniec nagrania).

## T-E: Diagnostyka Bluetooth (T6)

1. Zamknij aplikację PLAUD. Krótko naciśnij przycisk Plauda (ekran ma świecić).
2. openPlaud → **Ustawienia → Diagnostyka Bluetooth**.
3. Gdy pojawi się Plaud: zapisz **Wersję protokołu**, potem **Połącz i pokaż usługi**.
4. Ikona udostępniania → wyślij raport.

## T-F: Podsumowania

1. W szczegółach nagrania zmień szablon (Spotkanie, Rozmowa, Mapa myśli).
2. **Ustawienia → własne polecenie** → dodaj swój szablon i użyj go.
3. Oceń jakość 1–5 w porównaniu z PLAUD.
