# Współpraca przy Zwolnij

Opisz konkretny problem i zachowanie po zmianie. Do zgłoszenia błędu dołącz wersję aplikacji, iOS i katalogu oraz identyfikator odcinka, jeśli problem go dotyczy. Nie publikuj kluczy, tokenów, profili podpisywania ani prywatnych śladów GPS.

Przed zmianą silnika pomiaru uruchom testy `OPPCore`; przed zmianą katalogu — `OPPCatalog` oraz testy aplikacji. Zmiany importera i publikacji sprawdzaj testami Python z `DataPipeline`. Polecenia są w [README](README.md#testy-i-współpraca). Test nowej reguły powinien obejmować także błędne lub niejednoznaczne dane.

Nie dodawaj fikcyjnych odcinków do katalogu aplikacji. Syntetyczne przypadki należą do testów. Dla danych OSM zachowuj identyfikatory źródłowe, daty i licencję; nie przedłużaj ważności nieodświeżonych danych. Przed zmianą zasad krajowych sprawdź [politykę dostępności](Docs/EUROPE-COVERAGE-POLICY.md).

Kod i dokumentacja projektu są objęte MIT, a dane OSM i ich pochodne ODbL. Wysyłając zmianę, upewnij się, że masz prawo udostępnić jej treść na odpowiedniej licencji. Nie kopiuj baz innych dostawców do danych OSM bez zgodnych praw.
