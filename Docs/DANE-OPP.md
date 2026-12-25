# Rzeczywista baza OPP: OpenStreetMap

Obecna wersja zawiera rzeczywiste dane społecznościowe OpenStreetMap dla części Polski, Czech i Andory. Baza nie zawiera demonstracyjnych tras. Nie jest pełnym wykazem krajowym ani bazą całej Europy.

| Kraj | Relacje w użytym snapshocie OSM | Przyjęte kierunki | Odrzucone |
| --- | ---: | ---: | ---: |
| Polska | 233 | 194 | 39 |
| Czechy | 194 | 126 | 68 |
| Andora | 10 | 3 | 7 |
| Razem | 437 | 323 | 114 |

Jedna relacja opisuje kierunek pomiaru; dwa kierunki tej samej instalacji mogą być dwoma rekordami. Dane pochodzą ze snapshotów z 25 grudnia 2026 r.: PL 12:45:05 UTC, CZ 12:40:02 UTC i AD 13:14:21 UTC. Katalog wygasa **1 stycznia 2027 r. o 12:40:02 UTC**. Rekordy Polski i Czech zachowano z wcześniejszego poprawnego katalogu; nie odnowiono ich snapshotów ani ważności po nieudanym pobraniu.

Rejestr aktualizacji obejmuje 58 krajów i terytoriów. Przyjęte odcinki są dostępne dla 3, poprawne odpowiedzi bez pasujących relacji uzyskano dla 4, dane 47 pozostają niedostępne w tym przebiegu, a 4 są wyłączone polityką produktu. Błędy HTTP 504/429 i odłożenie dalszych prób po kolejnych awariach uniemożliwiły ukończenie pobierania Europy. Szczegóły zawiera `current/catalog.report.json`; wyłączenia opisuje [polityka krajów](EUROPE-COVERAGE-POLICY.md).

## Co sprawdzono

Importer przyjmuje wyłącznie relacje [enforcement=average_speed](https://wiki.openstreetmap.org/wiki/Tag:enforcement%3Daverage_speed) z jawnymi bramkami, pełną geometrią członków `section`, jednoznacznym łańcuchem dróg oraz określonym limitem. Nie tworzy prostych między kamerami, nie dopasowuje brakujących bramek do najbliższej drogi i nie wyznacza domyślnej trasy przez luki.

Odrzucenia obejmują m.in. brak bramek lub dróg, rozgałęzienia, sprzeczne limity, ograniczenia warunkowe, budowę i nieobsługiwane role członków. Raport w `Data/catalog.report.json` zawiera wynik bieżącego importu oraz metadane odcinków zachowanych z wcześniejszej wersji; zachowanych rekordów nie należy traktować jako ponownie zweryfikowanych w źródle. Przykładowe rekordy źródłowe to [relacja 6694827](https://www.openstreetmap.org/relation/6694827) i [relacja 6694845](https://www.openstreetmap.org/relation/6694845).

To **kontrola struktury danych**, a nie potwierdzenie czynności urządzenia przez CANARD, inny urząd lub przejazd terenowy. `checkedAt` wskazuje snapshot poddany tej kontroli. `status: active` opisuje stan wynikający z tagów OSM. OSM może zawierać pominięcia i nieaktualne informacje; świeża data edycji nie jest urzędowym potwierdzeniem pomiaru.

## Licencja i aktualizacje

[Dane OSM](https://www.openstreetmap.org/copyright) są dostępne również do zastosowań komercyjnych na ODbL 1.0. Normalizowany katalog jest udostępniany na tej samej licencji w `Data/catalog.json`, razem z informacją `Data/LICENSE`. Zasób aplikacji `Resources/catalog.json` jest identyczną kopią. Katalog zachowuje oznaczenie źródła i odnośniki do poszczególnych relacji; dalsza dystrybucja musi spełniać warunki licencji, w tym odpowiednie wymagania dotyczące oznaczenia źródła i baz pochodnych.

Pobieranie danych nie wymaga płatnej subskrypcji dostawcy. Utrzymanie aktualizacji, infrastruktury i kontroli jakości pozostaje pracą potrzebną do rozwijania produktu. Nie uruchomiono jeszcze usługi automatycznie publikującej kolejne katalogi. Publiczny Overpass jest narzędziem do przygotowania danych, a nie backendem aplikacji na każdym telefonie. Procedurę odtworzenia i aktualizacji opisuje `DataPipeline/README.md`.

## Dlaczego nie skopiowano mapy CANARD

[Oficjalna mapa CANARD](https://canard.gitd.gov.pl/mapa) pozostaje pomocna przy weryfikacji Polski. Jej frontend obsługuje bramki, nazwy kierunków, limity i długości, ale nie potwierdzono eksportu pełnych tras ani warunków redystrybucji konkretnego zbioru mapy. Próba odczytu API bez uwierzytelnienia zwróciła HTTP 401; chronionych danych nie pobrano.

[Zbiór CANARD 4364 w dane.gov.pl](https://api.dane.gov.pl/1.4/datasets/4364) ma CC0, lecz obejmuje liczby mandatów i urządzeń, a nie geometrię lokalizacji. Tej licencji nie przypisano danym mapy. Wybrany katalog pochodzi z OSM i podlega ODbL.
