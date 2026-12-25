# Testy Zwolnij na iPhonie i w CarPlay

Poniższe scenariusze są planem prób, nie raportem ich wykonania. Testy pakietów potwierdzają działanie obliczeń i walidacji struktury katalogu; nie potwierdzają pracy GPS w samochodzie ani automatycznego startu po połączeniu CarPlay.

Punkt odniesienia z 25 grudnia 2026 r.: testy na symulatorze iOS 26.4 w Xcode 27.3 zakończyły się powodzeniem — 30 testów repozytorium i koordynatora aktualizacji oraz 1 test interfejsu nieaktywnej sesji i atrybucji danych. Osobno przeszły 24 testy OPPCore, 24 OPPCatalog i 45 testów Python. Te wyniki nie odznaczają żadnej z poniższych prób urządzenia ani nie potwierdzają działania harmonogramu na GitHub.

Zapisz model telefonu, wersję iOS, model samochodu lub stacji CarPlay, rodzaj połączenia, numer aplikacji oraz rewizję i datę ważności katalogu. Konfigurację sprawdź na postoju. Wyniki przejazdu powinien obserwować pasażer lub osoba przeprowadzająca test bez angażowania kierowcy w obsługę telefonu.

## Przygotowanie

Wybierz własny zespół podpisywania oraz identyfikatory aplikacji i rozszerzenia. Wewnętrzne nazwy targetów zachowano dla kompatybilności wcześniejszych instalacji. Odznaczaj poniższe punkty dopiero po wykonaniu czynności dla testowanej wersji.

- [ ] Aplikacja i rozszerzenie są podpisane tym samym Team i zainstalowane na iPhonie z iOS 26+.
- [ ] Zwolnij otwarto po instalacji. Lokalizacja ma dostęp **Zawsze** i włączoną **Dokładną lokalizację**.
- [ ] **Ustawienia → Aplikacje → Zwolnij → Aktywności na żywo** są włączone; ustawienia CarPlay i skupienia pozwalają na prezentację karty.
- [ ] Katalog jest dostępny i ważny. Zapisano kraj, identyfikator relacji OSM oraz kierunek testowanego odcinka.
- [ ] Osobno sprawdzono rzeczywiste bramki, przebieg drogi, oznakowanie i limit dla samochodu osobowego. Status rekordu OSM nie stanowi urzędowej weryfikacji.
- [ ] Dwie automatyzacje wywołują dokładnie **Rozpocznij jazdę OPP** i **Zakończ jazdę OPP**.

**iOS 27, w tym 27.3:** utwórz dwa własne skróty z tymi czynnościami. W każdym dodaj wyzwalacz przez **Edit → Automation → CarPlay**, odpowiednio połączenie lub rozłączenie. W **Edit → ⓘ → Privacy** włącz **Allow Running When Locked** osobno dla obu skrótów.

**iOS 26:** utwórz dwie automatyzacje przez **Automatyzacja → + → CarPlay**, wybierz połączenie lub rozłączenie, **Uruchamiaj natychmiast** i odpowiednią czynność aplikacji.

- [ ] Oba skróty wykonano ręcznie przed próbą z autem; rozstrzygnięto pytania o zgody.
- [ ] Na iOS 27 oba skróty mogą działać przy blokadzie telefonu.

Instrukcje: [README](../README.md#pierwsza-sesja-i-carplay), [Apple: automatyzacje iOS 27](https://support.apple.com/en-az/guide/shortcuts/apdfbdbd7123/10.0/ios/27), [Apple: ustawienia Live Activity](https://support.apple.com/guide/iphone/view-live-activities-iph3d92302ee/27/ios/27). Nazwy opcji zależą od języka systemu.

## Sesja i CarPlay

| Próba | Oczekiwany wynik |
| --- | --- |
| Ręczny start i zakończenie | Jedna Live Activity; zakończenie usuwa kartę i zatrzymuje lokalizację. |
| Brak wymaganych uprawnień lub wyłączone Live Activities | Czytelny komunikat konfiguracji; brak pozornej aktywnej sesji. |
| Start bez ważnego katalogu i bez dostępnej aktualizacji | Po ograniczonej czasowo próbie naprawy start jest zablokowany; brak pozornej aktywnej sesji. |
| Połączenie CarPlay przy zablokowanym iPhonie | Automatyzacja rozpoczyna sesję bez otwierania ekranu Zwolnij. Karta pojawia się w Dashboard i otrzymuje świeże dane GPS. |
| Połączenie po dłuższym pozostawieniu aplikacji w tle | Sprawdzone oddzielnie: wykonanie skrótu, utworzenie karty i napływ GPS. |
| Ponowne „Rozpocznij jazdę OPP” podczas sesji | Nie powstaje druga karta i nie jest zerowany prawidłowy pomiar. |
| Rozłączenie przy zablokowanym telefonie | Sesja kończy się, karta znika, lokalizacja zostaje zatrzymana. |
| Szybkie połączenie i rozłączenie | Polecenie zakończenia nie zostaje zgubione; sesja nie pozostaje aktywna po rozłączeniu. |
| Ponowne połączenie po zakończeniu lub usunięciu karty | Rozpoczyna się nowa sesja, bez użycia zakończonej aktywności. |
| Pełnoekranowa mapa innej aplikacji | Wynik pozostaje dostępny w Dashboard; brak stałej nakładki OPP na mapę. Sprawdź prezentację powiadomień wjazdu i wyjazdu. |
| CarPlay przewodowy i bezprzewodowy | Osobny wynik startu, stopu i chwilowych rozłączeń dla każdego używanego połączenia. |

## Rozpoznawanie odcinka i obliczenia

| Próba | Kryterium |
| --- | --- |
| Wjazd zgodny z kierunkiem | Potwierdzone przekroczenie bramki rozpoczyna pomiar jednego właściwego odcinka. |
| Przeciwny kierunek | Nie uruchamia relacji zapisanej dla kierunku przeciwnego. Osobna relacja dla tego kierunku może uruchomić własny pomiar. |
| Start sesji wewnątrz odcinka | Brak fikcyjnej średniej liczonej od niezaobserwowanego początku. |
| Postój przed bramką i dryf GPS | Postój nie uruchamia pomiaru. |
| Postój podczas pomiaru | Czas postoju obniża średnią; drobny dryf nie powiększa sztucznie dystansu. |
| Zakręty i długa trasa | Dystans biegnie po polilinii drogi; wynik porównano z niezależnym czasem między bramkami i sprawdzonym przebiegiem. |
| Droga równoległa, serwisowa lub inna jezdnia | Brak fałszywego wjazdu. Każdy fałszywy wynik wymaga wycofania rekordu lub poprawy rozpoznawania przed wydaniem. |
| Rozwidlenie lub konkurujące odcinki | Aplikacja nie wybiera przypadkowej relacji; brak wiarygodnego dopasowania uniemożliwia pomiar. |
| Zjazd z mierzonej drogi albo zawrócenie | Pomiar jest przerywany i nie pokazuje dalszej pozornie poprawnej średniej. |
| Wyjazd przez właściwą bramkę | Potwierdzony koniec daje wynik końcowy, a następnie powrót do monitorowania. |

Kontrola geometrii importera nie wykrywa wszystkich błędów mapy ani nie odróżnia niezapisanej drogi równoległej. Zapisz identyfikator każdego odcinka z błędnym rozpoznaniem; nie uogólniaj wyniku jednej próby na cały kraj.

## GPS, zegar i przerwania

| Próba | Oczekiwany wynik |
| --- | --- |
| Początkowe oczekiwanie na GPS | Widoczny stan oczekiwania, bez wymyślonej średniej. |
| Brak świeżych pozycji lub tunel | Średnia znika; pomiar staje się niedostępny. Zmierz opóźnienie przejścia karty w ten stan. |
| Słaba dokładność lub skok pozycji | Nie pojawia się błędna średnia uznana za poprawną; pomiar zostaje przerwany. |
| Powrót GPS wewnątrz odcinka | Przerwany pomiar nie jest odtwarzany. Potrzebny jest nowy wiarygodny wjazd. |
| Zmiana zegara podczas pomiaru | Bieżący pomiar zostaje unieważniony; nie są łączone próbki z różnych podstaw czasu. Próbę wykonaj poza jazdą. |
| Zakończenie procesu aplikacji | Nie zakładaj automatycznego wznowienia przez standardowy GPS. Zachowana karta ukrywa średnią po utracie aktualności. |
| Ponowne otwarcie lub start po zakończeniu procesu | Poprzedni wynik nie jest kontynuowany. Nowa sesja wymaga nowego wjazdu. |
| Odebranie dostępu Zawsze lub wyłączenie dokładnej lokalizacji | Sesja kończy się; użytkownik otrzymuje informację o konfiguracji. |
| Usunięcie Live Activity | Aplikacja rozpoznaje zakończenie karty i zatrzymuje monitorowanie. |
| Telefon, przełączenie mapy, chwilowa utrata CarPlay | Brak podwójnej karty i przywracania starszego stanu. Sprawdź, czy automatyzacja rozłączenia zakończyła sesję. |
| Limit 7 godzin i 55 minut | Sesja kończy się i można rozpocząć kolejną z aktualną bazą. |

## Katalog i działanie offline

Katalog ma określoną datę ważności zależną od snapshotów OSM. Próby sieciowe wymagają działającego źródła HTTPS wskazanego przez `OPP_CATALOG_URL` i powtarzalnych odpowiedzi serwera. Nie oznaczaj ich jako wykonanych na podstawie samego testu lokalnego pliku. Odświeżanie w tle jest wykonywane według decyzji iOS; brak wywołania w określonej godzinie nie dowodzi błędu aplikacji.

| Próba | Oczekiwany wynik |
| --- | --- |
| Start bez internetu, z ważnym katalogiem | Lokalny pomiar działa bez połączenia sieciowego. |
| Aktualizacja bez skonfigurowanego adresu | Czytelny komunikat; ważna baza lokalna pozostaje dostępna. |
| Wygaśnięcie przed startem, dostępna nowa baza | Ograniczona czasowo próba pobrania dostarcza ważny katalog i dopiero wtedy rozpoczyna sesję. |
| Wygaśnięcie przed startem, błąd lub timeout aktualizacji | Start zostaje zablokowany; wygasły katalog nie zostaje przywrócony do użytku. |
| Wygaśnięcie podczas sesji | Sesja kończy się; dalszy pomiar nie korzysta z wygasłej bazy. |
| Nowy poprawny katalog z HTTPS | Widoczne nowe dane, rewizja, źródło, pokrycie krajów i data ważności. |
| Błąd sieci, HTTP, format lub niezgodna tożsamość katalogu | Czytelny błąd, bez utraty ostatniej ważnej bazy. |
| Starsza rewizja lub niespójny zapis | Dane nie cofają się do odrzuconej wersji. |
| Aktualizacja zbiegająca się ze startem sesji | Trwający pomiar zachowuje jeden spójny katalog. Ważna baza lokalna pozwala rozpocząć jazdę bez czekania na trwające pobieranie. |
| Powrót na pierwszy plan po udanym sprawdzeniu | Przed upływem 6 godzin nie jest wysyłane kolejne automatyczne żądanie; po tym czasie aplikacja może rozpocząć nowe sprawdzenie. |
| Powrót na pierwszy plan po błędzie | Automatyczne ponowienie uwzględnia odstęp 30 minut. Ręczne odświeżenie i naprawa przed jazdą mają odrębne zasady. |
| Zadanie odświeżania w tle | Jeśli iOS wykona zadanie, poprawny katalog jest zapisywany. Wygaśnięcie czasu zadania kończy pobieranie bez utraty poprzedniej ważnej bazy. |
| Aktualizacja podczas aktywnego pomiaru | Nowa wersja może zostać zapisana, lecz nie zmienia geometrii ani limitu w bieżącej sesji; jest użyta przy następnej. |
| Odpowiedź HTTP 304 | Można zachować tylko w pełni zweryfikowaną, nadal ważną bazę; potwierdzenie serwera nie odnawia jej daty ważności. |
| Kraje i wyłączenia | Kraj bez przyjętych relacji nie jest prezentowany jako obsługiwany. Rekordy wyłączone polityką produktu nie uruchamiają pomiaru. |
| Aktualizacja aplikacji z istniejącym cache | Nowszy, ważny katalog dołączony do aplikacji zastępuje starszy cache. Uszkodzona kopia nie blokuje poprawnej bazy; nowsza, wygasła rewizja nie pozwala cofnąć się do starszej. |
| Ekran „Prywatność i dane” | Oznaczenie OSM, ODbL, rewizja i kraje odpowiadają używanemu katalogowi. |

## Wynik próby i zgłoszenie problemu

Dla każdego scenariusza zapisz **wykonany / niewykonany**, wynik, datę, wersję aplikacji i danych oraz ograniczenia próby. Przy błędzie zanotuj godzinę, czynność, blokadę telefonu, widok CarPlay, treść komunikatu i ostatni stan karty. Sprawdź osobno wykonanie automatyzacji, utworzenie Live Activity i dostarczenie świeżego GPS.

Aplikacja nie zapisuje śladu przejazdu ani nie wysyła telemetrii GPS. Do odtworzenia problemu potrzebne są użyta wersja katalogu, identyfikator relacji i opis próby; nie zakładaj istnienia serwerowego dziennika pozycji.
