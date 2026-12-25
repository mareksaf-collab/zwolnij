# Zwolnij na Androida

Natywna aplikacja na telefon pokazuje średnią prędkość podczas odcinkowego pomiaru, limit, pozostałą odległość i stan GPS. Interfejs Android Auto udostępnia rzeczywiste punkty początku i końca odcinków oraz tę samą sesję jazdy. Baza pochodzi z OpenStreetMap; aplikacja nie zawiera wymyślonych odcinków ani trybu demonstracyjnego.

## Budowanie i uruchomienie

Projekt wymaga JDK **17 lub nowszego**, Android SDK **36**, zaakceptowanych licencji SDK oraz Android Studio obsługującego użyty Android Gradle Plugin. Repozytorium zawiera wrapper **Gradle 9.8.0** i używa **AGP 9.4.1**. Wskaż lokalizację SDK przez lokalny `local.properties` (`sdk.dir=...`) lub `ANDROID_HOME`; nie dodawaj ścieżek swojego komputera do repozytorium.

Minimalna wersja aplikacji telefonicznej to **Android 8.0 / API 26**. Wymagania Android Auto i hosta samochodu mogą być wyższe. Pomiar na urządzeniu wymaga GPS i dokładnej lokalizacji.

Otwórz katalog `Android/` jako projekt Android Studio albo wykonaj z tego katalogu:

```sh
./gradlew :core:test :app:assembleDebug :app:lintDebug
```

APK debug powstaje w `app/build/outputs/apk/debug/app-debug.apk`. Po włączeniu debugowania USB i zaakceptowaniu połączenia na telefonie:

```sh
adb devices
./gradlew :app:installDebug
```

Otwórz **Zwolnij** na telefonie. Na postoju udziel dostępu do dokładnej lokalizacji podczas używania aplikacji, włącz GPS i zezwól na powiadomienia, gdy system o nie poprosi. Sprawdź ważność bazy i wybierz **Rozpocznij jazdę**. Sesję kończy przycisk **Zakończ jazdę** lub akcja w powiadomieniu.

Testy instrumentacyjne wymagają uruchomionego emulatora lub podłączonego urządzenia:

```sh
./gradlew :app:connectedDebugAndroidTest
```

Powyższe polecenia opisują procedurę weryfikacji; nie są raportem wykonanych testów. Testy GPS na drodze, działanie przy blokadzie, ograniczenia baterii oraz ekran samochodu wymagają osobnego sprawdzenia.

## Moduły

- `:core` — Kotlin/JVM: geometria, silnik pomiaru, walidacja katalogu i repozytorium HTTPS. Nie zależy od Android SDK; testy jednostkowe korzystają z JUnit 4.
- `:app` — telefon, usługa lokalizacji na pierwszym planie, powiadomienie, aktualizacje w tle i Android Auto. Korzysta z systemowej implementacji `org.json`; odrębna biblioteka JSON z modułu JVM nie jest pakowana do APK.

Kod źródłowy jest na [licencji MIT](../LICENSE). Baza i jej pochodne podlegają [ODbL 1.0](../Data/LICENSE), z atrybucją **© OpenStreetMap contributors**.

## Baza i aktualizacje

Aplikacja zaczyna od `app/src/main/assets/catalog.json`, a następnie pobiera [publiczny katalog projektu](https://raw.githubusercontent.com/mareksaf-collab/zwolnij/main/current/catalog.json). Katalog startowy jest kopią dołączoną do konkretnego wydania; zdalny plik może mieć nowszą rewizję.

Opublikowana rewizja **1798208137** zawiera **323 kierunkowe odcinki**: Polska **194**, Czechy **126**, Andora **3**, z ważnością do **1 stycznia 2027, 13:14:21 UTC**. W rejestrze 58 krajów i terytoriów 3 mają przyjęte dane, 5 zwróciło poprawną odpowiedź bez pasujących relacji, 46 ma stan niedostępny, a 4 wyłączono polityką produktu. Te liczby opisują konkretną rewizję, nie pełne wykazy kontroli w Europie. Aktualny stan pokazują [katalog i raport](../current/) oraz [polityka pokrycia](../Docs/EUROPE-COVERAGE-POLICY.md).

Sprawdzenie aktualizacji następuje z odstępem **6 godzin po sukcesie** i najwcześniej **30 minut po błędzie**; użytkownik może wymusić sprawdzenie. `JobScheduler` rejestruje również okresową pracę wymagającą sieci. Android decyduje o jej terminie i może ją opóźniać, m.in. przez oszczędzanie energii. Harmonogram nie gwarantuje pobrania co sześć godzin.

Pobranie jest ograniczone czasowo i do 20 MB, przyjmuje HTTPS oraz przekierowania wyłącznie w obrębie tego samego hosta i portu. Przed atomowym zapisem sprawdzane są dane, ważność, tożsamość zbioru i monotoniczność rewizji. Błędna odpowiedź lub anulowanie pobierania nie zastępują ostatniej poprawnej kopii. Ponowne sprawdzenie serwera nie przedłuża ważności źródła; wygasła baza nie pozwala prowadzić pomiaru. Rozpoczęta sesja zachowuje jeden katalog, a nowe dane są przeznaczone dla kolejnej jazdy.

## Lokalizacja i prywatność

Po ręcznym rozpoczęciu sesji działa usługa pierwszego planu typu `location`, z powiadomieniem o aktywnej jeździe. Nie żąda dostępu `ACCESS_BACKGROUND_LOCATION`. Uruchomienie z tła może zostać ograniczone przez Androida; wtedy rozpocznij sesję w otwartej aplikacji na telefonie, na postoju.

GPS jest przetwarzany lokalnie podczas aktywnej sesji. Aplikacja nie wysyła współrzędnych do serwera katalogu ani do Overpass i nie zapisuje historii przejazdu. Zakończenie sesji wyłącza odbieranie lokalizacji. Serwer katalogu otrzymuje zwykłe dane połączenia, m.in. adres IP. Wybranie nawigacji do punktu w Android Auto przekazuje współrzędne tego punktu wybranej aplikacji nawigacyjnej.

Brak świeżego GPS, skok pozycji, niejednoznaczne dopasowanie lub wygaśnięcie danych wstrzymują wiarygodny wynik. Start wewnątrz odcinka nie odtwarza brakującego czasu wjazdu. Wynik jest szacunkiem GPS; obowiązują oznakowanie drogi i warunki jazdy.

## Android Auto i wydanie

Podłączenie Android Auto **nie rozpoczyna automatycznie jazdy**, a rozłączenie **nie kończy sesji**. Użytkownik korzysta z przycisków rozpoczęcia i zakończenia. To osobny ekran aplikacji, bez nakładki na Google Maps i bez odpowiednika iOS Live Activity.

Instalacja APK debug na telefonie nie oznacza wydania w Google Play ani gwarancji pojawienia się na ekranie samochodu. Do testów służą oficjalny **Desktop Head Unit (DHU)** i procedury deweloperskie Google. W prawdziwym aucie aplikacje Car App Library wymagają zaufanego źródła instalacji, np. **Internal App Sharing** lub **Internal Test Track** w Google Play. Opcja Android Auto „Unknown sources” nie obejmuje tej biblioteki. [Oficjalne zasady testowania](https://developer.android.com/training/cars/testing).

Projekt deklaruje kategorię POI, z rzeczywistymi punktami drogowymi. Akceptacja tego zastosowania przez Google nie została potwierdzona. Publiczna dystrybucja wymaga podpisanego wydania, przygotowania informacji sklepowych i prywatności oraz oceny zgodności Google Play i Android Auto. Szczegóły kategorii, uprawnień, walidacji hosta i testów opisuje [Android Auto](../Docs/ANDROID-AUTO.md).

## Zweryfikowany stan — 25 grudnia 2026

- 51 testów JVM: 27 silnika pomiaru i 24 katalogu, wszystkie zaliczone.
- 19 testów instrumentacyjnych na dedykowanym emulatorze API 35: 17 szablonów Android Auto oraz 2 testy platformowego parsera JSON i atomowego cache. Wszystkie zaliczone.
- Kompilacje debug i unsigned release oraz lint zakończone powodzeniem. Lint zgłasza ostrzeżenia, m.in. o dostępnych nowszych zależnościach i lokalizacji tekstów.
- Uruchomiono rzeczywistą aplikację na emulatorze. Nie wykonano testów DHU, fizycznego telefonu ani przejazdu z Android Auto; nie uzyskano zatwierdzenia Google Play.
