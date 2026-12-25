# Zwolnij — baza OSM i automatyczne aktualizacje

Kod Pythona korzysta tylko z biblioteki standardowej. `import_osm.py` sprawdza zapisane odpowiedzi OSM. `update_catalog.py` pobiera snapshoty, waliduje je, zachowuje nadal ważne dane przy awarii źródła i przygotowuje atomową publikację. Telefony pobierają gotowy JSON; nie wysyłają GPS do tego procesu ani nie wywołują Overpass.

## Aktualna publikacja

`current/catalog.json` jest przygotowaną publikacją **323 kierunkowych odcinków**:

| Kraj | Relacje źródłowe | Przyjęte kierunki | Odrzucone |
| --- | ---: | ---: | ---: |
| Polska | 233 | 194 | 39 |
| Czechy | 194 | 126 | 68 |
| Andora | 10 | 3 | 7 |

Pierwotne 320 rekordów PL/CZ zachowano dokładnie wraz z `checkedAt`, pochodzeniem i wcześniejszym terminem ważności. Trzy rekordy Andory pochodzą z nowszego, odrębnego snapshotu i dodatkowo przeszły kontrolę przynależności wierzchołków do kraju. Wspólna ważność nadal kończy się **1 stycznia 2027, 12:40:02 UTC**. Data publikacji nie jest datą ponownego sprawdzenia urządzeń.

Rejestr `countries.json` obejmuje **58 państw i terytoriów szeroko rozumianej Europy**, w tym całe państwa transkontynentalne. W bieżącej publikacji 3 mają dostępne odcinki, 4 zwróciły brak kwalifikujących się relacji OSM, 47 nie ma gotowego źródła, a DE/CH/FR/LI są wyłączone przez politykę produktu dotyczącą dokładnych lokalizacji pomiarów. Rejestr jest zakresem pobierania, a nie deklaracją pokrycia całej Europy ani certyfikacją zgodności prawnej we wszystkich pozostałych krajach.

W tym wydaniu `Data/catalog.json` i `Resources/catalog.json` są identycznymi kopiami sprawdzonego `current/catalog.json` z 323 odcinkami; raport w `Data/` odpowiada tej samej publikacji. Usługa i workflow aktualizują wyłącznie `current/catalog.json`. Kopie w `Data/` i zasobach aplikacji należy odświeżać po sprawdzeniu publikacji przy przygotowywaniu kolejnego wydania. Nie zmieniaj zawartości istniejącej rewizji ręcznie.

## Uruchomienie

Z katalogu głównego projektu:

```sh
export OPP_CONTACT_URL='https://github.com/mareksaf-collab/zwolnij'
python3 -m unittest discover -s DataPipeline -p 'test_*.py' -v
python3 DataPipeline/update_catalog.py --output-dir current --previous current/catalog.json
```

Adres kontaktowy służy wyłącznie do identyfikacji projektu w nagłówku User-Agent. Polecenie nie wymaga klucza API. Domyślne źródło to [Overpass Private.coffee](https://overpass.private.coffee/), którego operator dopuszcza zastosowania komercyjne. Główny publiczny `overpass-api.de` nie jest fallbackiem dla automatycznych aktualizacji tej aplikacji. Własną dozwoloną instancję można ustawić przez `OPP_OVERPASS_URL`.

Aby przetworzyć już pobrane dane bez sieci:

```sh
python3 DataPipeline/update_catalog.py --offline --output-dir current --previous current/catalog.json
```

Do odtworzenia pierwotnego katalogu PL/CZ służy:

```sh
python3 DataPipeline/import_osm.py --input-dir DataPipeline/inputs --countries PL CZ --output /tmp/opp-original-catalog.json
```

Nie używaj tego ostatniego polecenia do nadpisania nowszej publikacji. Po kolejnych pobraniach snapshoty PL/CZ zmienią się i pierwotnego pliku nie da się odtworzyć z bieżących wejść. Do odtworzenia historycznego zestawu użyj właściwej wersji snapshotów z historii repozytorium; `Data/catalog.json` zawiera obecnie pełny zestaw 323 odcinków, a nie osobną kopię pierwotnych 320 odcinków PL/CZ.

## Pobieranie i odporność na awarie

- Zapytania są sekwencyjne, z przerwą co najmniej 15 sekund. Kraje obecne w poprzedniej publikacji są odnawiane w pierwszej kolejności.
- HTTP 429 lub 403 albo trzy kolejne awarie źródła przerywają kolejne żądania w danym przebiegu. Dalsze pobrania są odroczone; nie ma agresywnej pętli ponowień ani automatycznego przełączania na cudze serwery.
- Świeży snapshot jest ponownie używany do 20 godzin. Błędna, częściowa, zbyt duża lub wygasła odpowiedź nie zastępuje wcześniejszego pliku. Limit odpowiedzi wynosi 64 MB.
- Przy niedostępnym wejściu wolno zachować dokładne rekordy z poprzedniej publikacji tylko przed jej pierwotnym wygaśnięciem i przed upływem 7 dni od `checkedAt`. Nie zmienia się ich sprawdzenia źródłowego ani długości ważności. `updateStatus: retainedSnapshot` i `detail` opisują ten stan.
- Świeży snapshot z zerem rekordów albo dużym spadkiem nie jest zastępowany poprzednimi rekordami. Utrata wszystkich odcinków wcześniejszego kraju lub spadek o ponad 20% blokuje publikację do kontroli. Opcji `--allow-coverage-change` harmonogram nie używa.
- Rewizja publikacji rośnie monotonicznie, także gdy ręcznie wskazano starszą bazę niż istniejący `current/catalog.json`. Ważność pozostaje ograniczona najstarszym użytym snapshotem + 7 dni oraz terminem zachowanych rekordów poprzedniej publikacji.
- Najpierw przygotowywane są wszystkie dane. `catalog.json` jest zastępowany atomowo i stanowi punkt publikacji dla aplikacji. GitHub zapisuje cały zestaw w jednym commicie.

`Data/latest-update-attempt.json` opisuje próbę pobrania, również nieudaną. `current/initial-publication-report.json` zapisuje początkową publikację wykonaną offline. `current/catalog.report.json` i `current/coverage.json` opisują aktualnie opublikowany zestaw. Stan pokrycia nie jest urzędowym potwierdzeniem działania urządzeń.

## Kryteria przyjęcia odcinka

- Jedna jawna bramka `from` i jedna `to`; kompletne człony `section`, identyfikatory węzłów i geometria.
- Jeden spójny łańcuch bez rozgałęzień, pętli i braków. Łączenie wykorzystuje identyfikatory węzłów, nie podobieństwo współrzędnych. Nie powstają zgadywane drogi między kamerami.
- Kierunek `from → to` zgadza się z `oneway`, także domyślną jednokierunkowością `motorway` i ronda.
- Prosty liczbowy limit km/h lub mph; mph jest przeliczane przez `1.609344`. Limity nieznane, wielokrotne, warunkowe, zależne od pasa albo sprzeczne z drogą są odrzucane.
- Odrzucane są nieobsługiwane drogi, budowa, planowanie, wyłączenie i przyszłe lub niejednoznaczne daty uruchomienia. Dla częściowego roku lub miesiąca przyjęto najpóźniejszy możliwy dzień.
- Trasa ma 50 m–100 km i 2–10 000 punktów. `length` z OSM jest wyłącznie kontrolą zgodności geometrii w granicach 20%; nie jest urzędową kalibracją pomiaru.
- Nowe snapshoty zwracają granicę administracyjną i identyfikatory węzłów znajdujących się w jej obszarze. Każdy wierzchołek zmierzonej trasy musi być w tym zbiorze. Brak potwierdzenia lub przekroczenie granicy odrzuca rekord. To kontrola wierzchołków OSM, nie pełne przycinanie każdego segmentu do wielokąta granicy.
- Pierwotne PL/CZ nie zawierają dodatkowych identyfikatorów przynależności do kraju. Mogą być wyłącznie zachowane dokładnie z wcześniejszej publikacji do pierwotnego terminu; kolejne pobranie będzie już sprawdzane nową metodą.

`checkedAt` oznacza sprawdzany strukturalnie snapshot, a `status: active` — stan wynikający z tagów OSM. Nie oznaczają sprawdzenia w terenie. Oryginalna data edycji relacji pozostaje w `provenance.relationEditedAt`. Dane i zapisane snapshoty podlegają ODbL 1.0; zobacz `Data/LICENSE`.

## Schemat pokrycia

Opcjonalne `countryCoverage` zawiera wpis dla każdego kraju/terytorium z rejestru:

- `countryCode`, `name`, `status`, `detail`, `updateStatus`;
- `sourceRelations`, `acceptedSections`, `rejectedRelations`;
- `snapshotAt` i `lastAttemptAt` jako ISO 8601 lub `null`.

Stany: `available`, `noMappedSections`, `rejected`, `unavailable`, `excludedByPolicy`, `stale`. Kraje z zerem relacji są odróżniane od awarii i niekompletnych rekordów. `countries` nadal wymienia wyłącznie kraje z rzeczywistymi odcinkami. `acceptedSections` musi zgadzać się z aktywnymi rekordami katalogu. Nie publikuj samej listy 58 nazw jako pokrycia danych.

## Harmonogram GitHub

`.github/workflows/refresh-catalog.yml` jest przygotowany dla całego publicznego repozytorium Zwolnij. Codziennie o **03:23 UTC** uruchamia testy Python, pobieranie i publikację. Zmienia automatycznie tylko `current/`, `Data/latest-update-attempt.json` i `DataPipeline/inputs`. Kod aplikacji nie jest modyfikowany przez harmonogram.

Workflow używa wyłącznie repozytoryjnego `GITHUB_TOKEN` z prawem zapisu zawartości. Udane częściowe pobrania i raporty są zachowywane również przy zablokowanej publikacji. Źródłowe GitHub Actions przypięto do zweryfikowanych commitów: `actions/checkout` v7.0.1 oraz `actions/setup-python` v7.1.0. Awaria źródła i mniej niż 48 godzin ważności dają ostrzeżenie w logu, a podsumowanie zadania pokazuje stan wszystkich krajów.

Samo umieszczenie pliku na dysku nie uruchamia harmonogramu: potrzebne są publikacja repozytorium, włączone Actions i pierwszy pomyślny przebieg. Publiczne harmonogramy mogą być opóźniane lub wyłączane po okresie braku aktywności, dlatego należy obserwować wynik zadania i datę ważności.

## Weryfikacja tej wersji

Przeszły **45 testów Python**: 19 importera oraz 26 pobierania, pamięci podręcznej, kontroli pokrycia i publikacji. Obejmują wygaśnięcie poprzednich danych, zachowanie identycznej treści, brak obejścia wyłączeń krajów, brak cofania rewizji oraz przerwanie zapytań po ograniczeniu serwera.

Ostatnia próba sieciowa zwróciła HTTP 504 dla Czech, Polski i Armenii, po czym automatyczny wyłącznik przerwał dalsze żądania. Dane nie zostały odświeżone pozorną zmianą daty: pierwotne PL/CZ pozostały z wcześniejszą datą sprawdzenia, a dołączono wyłącznie trzy poprawne, już pobrane odcinki Andory. Pozostałe kraje wymagają kolejnych udanych pobrań; nie ma deklaracji pełnego pokrycia Europy.
