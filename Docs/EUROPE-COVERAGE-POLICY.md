# Zakres Europy i zasady dostępności OPP

Stan sprawdzenia źródeł: **25 grudnia 2026 r.** Dokument dotyczy obecnej funkcji: rozpoznawania dokładnych bramek OPP, komunikatów o początku i końcu kontroli oraz średniej przypisanej do tego odcinka. Nie rozstrzyga zasad zwykłego licznika średniej, który nie korzysta z lokalizacji kontroli.

## Zakres danych

Rekomendowany rejestr obejmuje kraje europejskie, mikropaństwa oraz kraje leżące częściowo w Europie. Zapytanie po granicy administracyjnej kraju transkontynentalnego obejmuje cały kraj, nie wyłącznie jego część europejską.

Zakres roboczy: `AD AL AM AT AZ BA BE BG BY CH CY CZ DE DK EE ES FI FR GB GE GR HR HU IE IS IT KZ LI LT LU LV MC MD ME MK MT NL NO PL PT RO RS RU SE SI SK SM TR UA VA XK`. Europejskie terytoria drogowe do osobnego ujęcia: `AX FO GG GI IM JE`; `SJ` można zachować w rejestrze bez obietnicy odcinków. `XK` jest technicznym kodem użytym w rejestrze, nie oficjalnie przydzielonym kodem ISO 3166-1. Powtórzone relacje między obszarami nadrzędnymi i terytoriami trzeba rozstrzygać po identyfikatorze OSM.

Obecność kraju w rejestrze oznacza zakres sprawdzania danych. **Nie oznacza kompletnego pokrycia, występowania OPP ani zatwierdzenia prawnego funkcji.** Faktyczne liczby, daty i przyczyny odrzuceń muszą wynikać z raportu konkretnego uruchomienia importera.

Raport powinien odróżniać: przyjęte dane, poprawny wynik bez relacji źródłowych, wszystkie relacje odrzucone, niedostępność pobierania oraz wyłączenie polityką produktu. Błąd HTTP lub częściowa odpowiedź nie jest pustą bazą.

[Schemat OSM enforcement](https://wiki.openstreetmap.org/wiki/Relation:enforcement) dopuszcza różne zestawy członków relacji. Sam tag `enforcement=average_speed` nie gwarantuje kompletnej geometrii potrzebnej aplikacji. Nieobsługiwane przypadki należy pomijać bez odtwarzania brakujących tras na podstawie domysłów.

## Wyłączenia dla obecnej funkcji

Poniższe wyłączenia są zachowawczą decyzją produktu na podstawie wskazanych źródeł. Nie są opinią prawną obejmującą całą Europę.

| Kraj | Ustalenie i zalecenie |
| --- | --- |
| Niemcy (`DE`) | § 23 ust. 1c StVO zabrania kierującemu używania funkcji urządzeń wielofunkcyjnych wskazujących działania kontroli ruchu. Wyłączyć dokładne odcinki i komunikaty OPP; nie przedstawiać tego jako zakazu posiadania każdego smartfona lub zwykłej nawigacji. [StVO § 23](https://www.gesetze-im-internet.de/stvo_2013/__23.html) |
| Szwajcaria (`CH`) | Art. 98a SVG obejmuje m.in. publiczne ostrzeżenia o kontrolach oraz używanie w tym celu urządzeń o innym podstawowym przeznaczeniu. ASTRA odnosi ograniczenia również do zapisanych punktów ostrzegawczych GPS dotyczących szwajcarskich kontroli. Nie publikować ani dostarczać szwajcarskich dokładnych odcinków OPP do aplikacji; samo wyciszenie dźwięku nie rozwiązuje problemu. [Fedlex, SVG art. 98a](https://www.fedlex.admin.ch/eli/cc/1959/679_705_685/de), [ASTRA — GPS w pojazdach](https://www.astra.admin.ch/dam/astra/de/dokumente/fahrzeuge/gps-geraete_in_fahrzeugen.pdf.download.pdf/gps-geraete_in_fahrzeugen.pdf), [urząd celny](https://www.bazg.admin.ch/de/radarwarngeraete-verboten-schweiz) |
| Francja (`FR`) | Art. R413-15, część V, obejmuje produkty informujące o położeniu urządzeń służących wykrywaniu wykroczeń. Rząd rozróżnia dokładne położenie radarów i ogólne strefy niebezpieczeństwa. Wyłączyć dokładne odcinki OPP. Przemianowanie bramek na „strefę” nie stanowi wdrożenia zgodnego trybu stref niebezpieczeństwa. [Code de la route R413-15](https://www.legifrance.gouv.fr/codes/article_lc/LEGIARTI000025111528), [odpowiedź rządu dotycząca stref](https://www.assemblee-nationale.fr/dyn/13/questions/QANR5L13QE124381) |
| Liechtenstein (`LI`) | Art. 53a SVG zawiera szeroki zakaz obrotu i używania urządzeń utrudniających kontrole ruchu, w tym ostrzegaczy radarowych. Nie potwierdzono odrębnej interpretacji konkretnej funkcji aplikacji GPS. Wyłączyć zachowawczo do czasu oceny tej funkcji; nie deklarować potwierdzonego orzecznictwa o tej aplikacji. [Oficjalny SVG, art. 53a, s. 28](https://www.gesetze.li/konso/pdf/1978018000?version=30) |

Wyłączenie powinno dotyczyć opublikowanego katalogu i kopii na urządzeniu, nie wyłącznie interfejsu. Aktualizacja nie może przywracać tych rekordów ze starszego cache. Przebieg przekraczający granicę wymaga osobnej kontroli: trafienie relacji do zapytania `rel(area)` nie dowodzi, że wszystkie jej punkty leżą w danym kraju.

Pozostałe kraje nie otrzymały w ramach tego przeglądu kompletnej analizy prawnej. Nie należy oznaczać ich jako „prawnie zatwierdzone” tylko dlatego, że istnieją dane OSM. Apple wymaga zgodności z lokalnym prawem w miejscach dystrybucji. [App Review Guidelines, część 5](https://developer.apple.com/app-store/review/guidelines/#legal)

## Źródło automatycznych aktualizacji

[Private.coffee](https://overpass.private.coffee/) jawnie dopuszcza użycie instancji Overpass w projektach komercyjnych. Warunki z 10 kwietnia 2026 r. wymagają optymalizacji zapytań, ograniczenia równoległości i braku danych osobowych w zapytaniach. Zalecają POST oraz User-Agent z nazwą projektu i rzeczywistym kontaktem lub adresem projektu. Duże operacje wymagają wcześniejszego uzgodnienia; przykłady operatora to ponad 10 zapytań na sekundę lub 10 jednoczesnych zapytań. Usługa nie gwarantuje dostępności.

Aktualizacje powinien wykonywać jeden proces publikujący. Telefony pobierają gotowy katalog przez HTTPS; pozycja użytkownika nie jest potrzebna do zapytań Overpass. Główna instancja `overpass-api.de` ma obecnie ograniczenia dotyczące stałego wykorzystania przez komercyjne aplikacje i nie powinna być automatycznym źródłem zapasowym tego harmonogramu tylko dlatego, że obsłużyła jednorazowe zapytanie badawcze. [Wykaz instancji i zasady użycia](https://wiki.openstreetmap.org/wiki/Overpass_API#Public_Overpass_API_instances)

Licencja danych jest niezależna od dostawcy API. Oznaczenie źródła i obowiązki ODbL dotyczą także gotowej, znormalizowanej bazy do pobrania. [Licencja i atrybucja OSM](https://www.openstreetmap.org/copyright)
