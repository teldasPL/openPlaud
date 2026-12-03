# Rejestr ryzyk

| # | Ryzyko | Wpływ | Prawdop. | Działanie |
|---|---|---|---|---|
| R1 | API PLAUD (klient Plaud CLI) nie jest przeznaczone dla aplikacji firm trzecich — może się zmienić lub zostać zablokowane; kwestia regulaminu | Wysoki | Średnie | Zapas: import plików; etap 3: BLE. Przed publikacją w App Store — analiza regulaminu |
| R2 | Logowanie PLAUD na iOS: adres zwrotny OAuth to `http://localhost:8199`. Logowanie Google zwykle nie działa w osadzonym WebView | Średni | Średnie | Test: ASWebAuthenticationSession + lokalny nasłuch na porcie 8199; zapas: WKWebView + hasło do konta PLAUD (ustawiane przez „Nie pamiętam hasła”) |
| R3 | Czas transkrypcji długich nagrań (targi, kilka godzin) i ograniczenia iOS w tle | Średni | Wysokie | Kolejka nocna podczas ładowania; pomiar w iteracji 0; zapas: Mac M5 |
| R4 | Jakość lokalnych podsumowań po polsku; nieznane wsparcie PL w Apple Foundation Models | Średni | Średnie | Test w iteracji 0; opcja klucza API lub własnego serwera (np. Ollama) |
| R5 | Prawne aspekty nagrywania rozmów i spotkań (RODO, dobra osobiste) | Wysoki | Niskie–średnie | Przypomnienia o informowaniu uczestników; polityka prywatności; konsultacja prawna przed publikacją |
| R6 | Darmowe konto Apple: aplikacja wygasa po 7 dniach, brak TestFlight i Sign in with Apple | Niski | Pewne | Zakup konta 99 USD przed etapem 2 |
| R7 | Nazwa i znak towarowy: nie można używać „PLAUD” w nazwie aplikacji | Niski | — | Nazwa repozytorium „openPlaud” (prywatnie OK); przed App Store zmiana nazwy — istnieje już projekt OpenPlaud (ByteFine/openplaud) i znak PLAUD |
| R8 | Przechowywanie audio w chmurze (do odtwarzania na www) — koszty po przekroczeniu darmowych limitów | Niski | Średnie | Domyślnie synchronizujemy tylko tekst; audio opcjonalnie |
| R9 | PLAUD zwraca audio jako Ogg/Opus (`audio/ogg`). AVFoundation na iOS nie czyta kontenera Ogg — potrzebny dekoder Opus w aplikacji | Średni | Pewne | Pakiet Swift z libopus/libogg; w teście T2 konwersja na Macu |
| R10 | Apple Foundation Models (model AI na iPhonie) wymaga obsługiwanego języka systemu; polski nie jest obsługiwany, a Siri AI na iPhonie jest zablokowana w UE | Średni | Pewne (na dziś) | Lokalne podsumowania przez otwarty model (np. polski Bielik lub Qwen/Gemma przez MLX) — test T3; opcja online z własnym kluczem |
| R11 | Halucynacje Whispera na ciszy i pętle powtórzeń | Średni | Wysokie | Filtr w potoku transkrypcji (warunek T2) |
| R12 | Nagrzewanie iPhone'a przy długich transkrypcjach | Średni | Średnie | Kolejka nocna przy ładowaniu, przetwarzanie w częściach, przerwy przy stanie „wysoka” |
| R13 | Podsumowania online: treść firmowych spotkań trafia do dostawcy AI; koszty API przy 60–120 h nagrań miesięcznie | Średni | Pewne | Własny klucz właściciela; wysyłany tylko tekst (nie audio); wybór dostawcy bez trenowania na danych z API; licznik kosztów w aplikacji |
| R14 | Dekoder Ogg (SwiftOGG) i WhisperKit wczytywały całe nagranie do pamięci — przy nagraniach > 2 h brak pamięci | Średni | Średnie | **0.2: przetwarzanie w kawałkach (D19)** — do potwierdzenia testem nagrania ≥ 2 h |
| R15 | Bezpośredni Bluetooth z Note Pro (firmware 1.8.1): szyfrowany protokół (prawdopodobnie wersja 30, ECDH P-256), nieopisany publicznie; aktualizacja firmware może zmienić protokół | Wysoki (dla etapu 3) | Wysokie | Etap 3 dopiero po diagnostyce BLE (D18); ścieżka przez konto PLAUD zostaje jako zapas |
| R16 | Aplikacja PLAUD musi przesłać nagranie do konta, zanim openPlaud je zobaczy; iOS może usypiać ją w tle | Średni | Średnie | Test T5: czy PLAUD przesyła w tle bez otwierania; jeśli nie — etap 3 (BLE) |
| R17 | iOS decyduje, kiedy budzi aplikację w tle (odświeżanie) i może przerwać pracę w tle | Niski | Pewne | Przerwane zadania wracają do kolejki; synchronizacja przy każdym otwarciu aplikacji |
| R18 | Bezpośredni BLE opiera się na inżynierii wstecznej i nieoficjalnych endpointach PLAUD (device-app); aktualizacja firmware może go zepsuć; publikacja w App Store wymaga analizy regulaminu | Wysoki | Średnie | Zapas: konto PLAUD (chmura); docelowo oficjalny SDK PLAUD po uzyskaniu dostępu partnerskiego (dev.plaud.ai/contact) |
| R19 | Nagrania zrobione, gdy Plaud był powiązany z BetterScribe (od 29.11), są zaszyfrowane kluczem BetterScribe — openPlaud ich nie odczyta | Średni | Pewne | Aplikacja oznacza je i zostawia na urządzeniu |
