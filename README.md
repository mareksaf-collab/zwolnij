# Zwolnij

Zwolnij to otwarta aplikacja iPhone pokazująca szacunkową średnią prędkość podczas odcinkowego pomiaru prędkości. Rozpoznaje wjazd i wyjazd na podstawie GPS oraz przebiegu drogi z OpenStreetMap. Wynik jest dostępny w Live Activity na iPhonie i w CarPlay Dashboard. Automatyzacje w Skrótach mogą rozpoczynać sesję po połączeniu z CarPlay i kończyć ją po rozłączeniu.

Aplikacja oblicza średnią lokalnie, uwzględnia postoje i nie zapisuje historii pozycji. Wynik jest szacunkiem GPS; obowiązują oznakowanie drogi i warunki jazdy.

## Stan projektu

Projekt zawiera aplikację, rozszerzenie Live Activity, silnik pomiaru, walidator katalogu oraz importer i proces aktualizacji danych OSM. Nie jest opublikowanym wydaniem App Store. Testy GPS i automatyzacji w samochodzie pozostają osobnym etapem weryfikacji.

Publiczne repozytorium projektu: [mareksaf-collab/zwolnij](https://github.com/mareksaf-collab/zwolnij). Pierwszy przebieg harmonogramu wymaga osobnego sprawdzenia; obecność kodu workflow nie potwierdza jeszcze działającej usługi aktualizacji.

Automatyczna publikacja jest przygotowana w [GitHub Actions](.github/workflows/refresh-catalog.yml): codziennie o **03:23 UTC**, z możliwością ręcznego uruchomienia. Katalog ma trafiać do `current/catalog.json`, pod adres `https://raw.githubusercontent.com/mareksaf-collab/zwolnij/main/current/catalog.json`. Sam plik workflow nie potwierdza, że harmonogram i publiczny adres zostały już uruchomione. GitHub może opóźniać zadania zaplanowane.

## Wymagania i uruchomienie

- iPhone z **iOS 26 lub nowszym**; CarPlay do sprawdzenia karty w samochodzie.
- **Xcode 26 lub nowszy**. Ostatnie środowisko weryfikacji projektu: Xcode 27.3 i symulator iOS 26.4.
- Python 3 do importera danych; pakiety Swift są lokalne i nie pobierają zewnętrznych zależności.
- XcodeGen tylko do odtworzenia projektu po zmianie `project.yml`.

Otwórz `OPPPrototype.xcodeproj`, wybierz schemat **OPPPrototype** i symulator albo iPhone. Wewnętrzne nazwy targetów oraz identyfikatory wcześniejszej instalacji zachowano dla kompatybilności; nazwa aplikacji to **Zwolnij**.

Dla instalacji na własnym urządzeniu wybierz własny Team w **Signing & Capabilities** aplikacji i rozszerzenia **OPPLiveActivity**. Ustaw własne identyfikatory pakietów; identyfikator rozszerzenia musi zaczynać się identyfikatorem aplikacji i kropką. Zapisz te zmiany także w `project.yml`, jeśli regenerujesz projekt. Następnie włącz Developer Mode na urządzeniu, gdy wymaga tego Xcode, i wybierz **Run**.

Projekt można odtworzyć poleceniem:

```sh
xcodegen generate
```

Adres serwera jest ustawieniem kompilacji `OPP_CATALOG_URL`, przekazywanym do `OPPCatalogURL` w Info.plist. Aplikacja przyjmuje HTTPS i nie potrzebuje klucza API do pobierania publicznego katalogu. Fork projektu powinien wskazywać własny proces publikacji zamiast polegać na nieuzgodnionej usłudze innego projektu.

## Pierwsza sesja i CarPlay

Otwórz Zwolnij po instalacji. W **Ustawienia → Aplikacje → Zwolnij** ustaw lokalizację **Zawsze**, włącz **Dokładną lokalizację** oraz **Aktywności na żywo**. iOS może udzielać dostępu do lokalizacji etapami. Sprawdź ważność bazy, a następnie na postoju wykonaj **Rozpocznij jazdę** i **Zakończ sesję**.

Automatyzacje tworzy użytkownik w aplikacji Skróty. Zwolnij nie może dodać ich samodzielnie. Nazwy czynności pozostają **Rozpocznij jazdę OPP** i **Zakończ jazdę OPP**.

- **iOS 27:** utwórz dwa własne skróty z tymi czynnościami. W edycji każdego wybierz **Edit → Automation → CarPlay**, odpowiednio połączenie lub rozłączenie. W **Edit → ⓘ → Privacy** włącz **Allow Running When Locked** dla obu skrótów.
- **iOS 26:** **Skróty → Automatyzacja → + → CarPlay → Łączy się → Uruchamiaj natychmiast**, z czynnością rozpoczęcia. Utwórz drugą automatyzację dla **Rozłącza się**, z czynnością zakończenia.

Nazwy opcji zależą od języka systemu. Wykonaj oba skróty ręcznie przed próbą z autem i rozstrzygnij pytania o zgody. Pierwszą próbę połączenia i rozłączenia przeprowadź na postoju z zablokowanym iPhonem. Sama obecność karty nie potwierdza napływu świeżych danych GPS. [Instrukcja Apple dla iOS 27](https://support.apple.com/en-az/guide/shortcuts/apdfbdbd7123/10.0/ios/27), [automatyzacje osobiste](https://support.apple.com/pl-pl/guide/shortcuts/-apd602971e63/ios).

Live Activity pojawia się w **CarPlay Dashboard**. Nie jest stałą nakładką na pełnoekranową mapę innej aplikacji. System zarządza widocznością i odświeżaniem karty; standardowe aktualizacje aplikacji są wysyłane nie częściej niż co około 5 sekund oraz przy zmianie stanu. [Live Activities w CarPlay](https://developer.apple.com/videos/play/wwdc2025/216/).

## Dane i automatyczne aktualizacje

Źródłem są społecznościowe relacje [OpenStreetMap](https://www.openstreetmap.org/copyright). Importer przyjmuje tylko odcinki z jawnymi bramkami, kierunkiem, obsługiwanym limitem dla samochodu osobowego i spójną geometrią drogi. Kontrola struktury nie jest urzędowym potwierdzeniem czynności urządzenia ani kompletności wykazu.

Rejestr krajów wyznacza zakres sprawdzania. Kraj w rejestrze może nie mieć przyjętych odcinków. Raport odróżnia przyjęte dane, brak pasujących relacji, odrzucenia jakościowe, błąd pobierania i wyłączenie polityką produktu. **Nie deklarujemy pełnego pokrycia Europy.** Dostępność dokładnego OPP dla Niemiec, Szwajcarii, Francji i Liechtensteinu jest ograniczona zgodnie z [polityką krajów](Docs/EUROPE-COVERAGE-POLICY.md).

Przygotowany katalog z **25 grudnia 2026 r.** zawiera **323 kierunkowe odcinki**: Polska **194**, Czechy **126**, Andora **3**. Są to relacje OSM po kontroli struktury, nie liczba fizycznych instalacji ani pełne wykazy krajowe. Ważność pozostaje ograniczona najstarszym użytym snapshotem: **1 stycznia 2027, 12:40:02 UTC**.

Rejestr obejmuje **58 krajów i terytoriów**, z następującym wynikiem przygotowania katalogu:

| Stan | Kraje i terytoria |
| --- | ---: |
| Przyjęte odcinki | 3 |
| Poprawna odpowiedź bez pasujących relacji OSM | 4 |
| Dane niedostępne w tym przebiegu | 47 |
| Wyłączone polityką produktu | 4 |

Odpowiedzi źródła **HTTP 504 i 429** oraz przerwanie dalszych prób po kolejnych błędach uniemożliwiły ukończenie pobierania Europy. Stan „niedostępne” nie oznacza braku odcinkowych pomiarów w danym kraju. Nowe próby mogą rozszerzyć pokrycie dopiero po przejściu kontroli jakości i publikacji poprawnego katalogu.

- [Importer i proces publikacji](DataPipeline/README.md) opisują pobieranie, kontrolę jakości i odtworzenie katalogu.
- [Rejestr krajów](DataPipeline/countries.json) określa zakres procesu.
- [Raport przygotowanego katalogu](current/catalog.report.json) i [raport ostatniej próby aktualizacji](Data/latest-update-attempt.json) zawierają rzeczywiste wyniki. Nieudana próba aktualizacji może mieć inny stan niż ostatni poprawny katalog. Nie należy utożsamiać samego wpisu w rejestrze z dostępnymi pomiarami.
- `Resources/catalog.json` jest katalogiem startowym aplikacji. `Data/catalog.json` zawiera lokalny artefakt danych, a katalog publikowany przez workflow ma trafiać do `current/catalog.json`.

Aplikacja sprawdza aktualizacje przy powrocie na pierwszy plan, z odstępem **6 godzin po udanym sprawdzeniu** i ponawianiem po błędzie najwcześniej po 30 minutach. Rejestruje również odświeżanie w tle, którego termin i wykonanie zależą od iOS. To nie jest gwarancja uruchomienia co 6 godzin przy zamkniętej aplikacji.

Przed jazdą ważna baza lokalna pozwala rozpocząć sesję bez czekania na sieć. Przy jej braku lub wygaśnięciu aplikacja podejmuje ograniczoną czasowo próbę pobrania. Awaria aktualizacji nie nadpisuje poprawnej bazy. Trwający pomiar zachowuje jeden katalog; nowsze dane są przeznaczone dla kolejnej sesji.

Daty snapshotów i wygaśnięcia pochodzą z danych źródłowych. Ponowne sprawdzenie serwera nie przedłuża ważności starego pliku. Po wygaśnięciu katalogu aplikacja nie kontynuuje pomiarów na jego podstawie.

## Prywatność i ograniczenia pomiaru

Pozycja GPS jest przetwarzana na urządzeniu tylko podczas aktywnej sesji. Aplikacja nie wysyła jej do serwera katalogu ani do Overpass i nie zapisuje historii przejazdów. Serwer pobierania katalogu otrzymuje zwykłe dane połączenia, takie jak adres IP. Zakończenie sesji wyłącza pobieranie lokalizacji.

Pomiar wymaga zaobserwowania prawidłowego wjazdu. Start wewnątrz odcinka nie odtworzy brakującego czasu początku. Brak świeżego GPS, skok pozycji, zmiana zegara lub niejednoznaczne dopasowanie przerywają pomiar. Drogi równoległe, tunele i błędy mapy pozostają ograniczeniami. Po zakończeniu procesu poprzedni pomiar nie jest wznawiany; nieaktualna Live Activity ukrywa średnią. Sesja kończy się najpóźniej po 7 godzinach i 55 minutach.

## Testy i współpraca

Weryfikacja z **25 grudnia 2026 r.** zakończyła się powodzeniem: **124 testy, bez błędów**.

| Zestaw | Testy |
| --- | ---: |
| Silnik pomiaru OPPCore | 24 |
| Walidator danych OPPCatalog | 24 |
| Importer i publikacja danych — Python | 45 |
| Repozytorium i koordynator aktualizacji w aplikacji | 30 |
| Interfejs: nieaktywna sesja i atrybucja rzeczywistego katalogu | 1 |

Testy aplikacji i interfejsu wykonano przez `xcodebuild test` w Xcode 27.3 na symulatorze iOS 26.4. Kopie katalogu w `Data/`, `Resources/` i `current/` są identyczne; oba raporty katalogu także są zgodne. Ten wynik nie potwierdza jeszcze zdalnego uruchomienia GitHub Actions ani działania GPS i CarPlay w samochodzie.

Z katalogu projektu:

```sh
swift test --package-path Packages/OPPCore
swift test --package-path Packages/OPPCatalog
python3 -m unittest discover -s DataPipeline -p 'test_*.py' -v
```

Testy aplikacji i interfejsu uruchom przez **Product → Test** w schemacie **OPPPrototype** z wybranym symulatorem. Próby na rzeczywistym urządzeniu opisuje [plan testów GPS i CarPlay](Docs/TESTY-NA-IPHONE.md). Wyniki testów jednostkowych nie zastępują przejazdów i kontroli działania przy zablokowanym telefonie.

Przed publikacją w App Store potrzebne są działający proces aktualizacji i jego obserwacja, weryfikacja terenowa, publiczne informacje o prywatności i pomocy oraz przygotowanie i ocena wydania przez App Review. Wskazówki dotyczące zmian są w [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencje

Kod aplikacji, pakiety Swift, importer i dokumentacja projektu są dostępne na [licencji MIT](LICENSE).

Dane OpenStreetMap oraz bazy od nich pochodne podlegają **ODbL 1.0**, a nie MIT. Dotyczy to `DataPipeline/inputs/`, katalogów i raportów danych w `Data/`, `Resources/catalog.json` oraz danych publikowanych w `current/`. Zachowaj atrybucję **© OpenStreetMap contributors** i wymagane oznaczenia oraz obowiązki dotyczące dystrybucji baz pochodnych. [Informacja o licencji danych](Data/LICENSE), [pełna ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/), [zasady OSM](https://www.openstreetmap.org/copyright).
