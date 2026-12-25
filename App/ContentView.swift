import ActivityKit
import CoreLocation
import OPPCatalog
import SwiftUI

private enum Palette {
    static let background = Color(red: 0.035, green: 0.055, blue: 0.085)
    static let card = Color(red: 0.075, green: 0.10, blue: 0.14)
    static let mint = Color(red: 0.43, green: 0.94, blue: 0.76)
    static let muted = Color(red: 0.64, green: 0.70, blue: 0.76)
}

struct ContentView: View {
    @ObservedObject var session: DriveSession
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Label("ZWOLNIJ", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.system(.subheadline, design: .rounded, weight: .bold)).tracking(2)
                        Spacer()
                        Text("CARPLAY").font(.caption2.weight(.bold)).tracking(1)
                            .foregroundStyle(Palette.mint).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Palette.mint.opacity(0.10), in: Capsule())
                    }
                    .padding(.top, 12)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(session.isRunning ? "Twoja sesja jazdy" : "Średnia pod kontrolą.")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        Text(session.isRunning ? "Pomiar od początku odcinka, razem z postojami." : "Odcinkowy pomiar prędkości. Aktualny wynik na ekranie CarPlay.")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    }

                    measurementCard
                    controls
                    if let message = session.gpsMessage, session.isRunning {
                        Label(message, systemImage: "location.slash")
                            .font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("gpsStatus")
                    }
                    setupCard
                    databaseCard
                    NavigationLink("Prywatność i dane") { PrivacyView(session: session) }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("privacyLink")
                    Text("Średnia jest szacunkiem GPS. Limity w aplikacji dotyczą samochodów osobowych; obowiązuje oznakowanie drogi.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
                .padding(24)
            }
            .background(Palette.background)
            .toolbar(.hidden, for: .navigationBar)
            .alert("Zwolnij", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })) {
                Button("OK") { session.errorMessage = nil }
            } message: { Text(session.errorMessage ?? "") }
        }
        .tint(Palette.mint)
    }

    private var measurementCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Circle().fill(session.isRunning ? Palette.mint : Palette.muted).frame(width: 7, height: 7)
                Text(statusTitle).font(.caption.weight(.semibold)).tracking(1)
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(averageText)
                    .font(.system(size: 76, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(exceedsLimit ? Color.orange : Color.white)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("averageSpeed")
                Text("km/h").font(.title3).foregroundStyle(Palette.muted)
                Spacer()
                if let limit = session.snapshot.speedLimitKmh {
                    Text(limit.formatted(.number.precision(.fractionLength(0))))
                        .font(.title2.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .overlay(Circle().strokeBorder(.red.opacity(0.9), lineWidth: 4))
                        .accessibilityLabel("Ograniczenie \(Int(limit)) kilometrów na godzinę")
                }
            }
            Text("ŚREDNIA GPS NA ODCINKU").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(Palette.muted)
            Divider().overlay(.white.opacity(0.1))
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.snapshot.sectionName ?? "Oczekiwanie na odcinek")
                        .font(.subheadline.weight(.semibold))
                    Text(cardMessage).font(.caption).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                if let remaining = session.snapshot.remainingMeters {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text((remaining / 1000).formatted(.number.precision(.fractionLength(1))) + " km")
                            .font(.headline).monospacedDigit()
                        Text("DO KOŃCA").font(.caption2).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .padding(24)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.06)))
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Button {
                run { if session.isRunning { await session.stop() } else { try await session.start() } }
            } label: {
                Label(session.isRunning ? "Zakończ sesję" : "Rozpocznij jazdę", systemImage: session.isRunning ? "stop.fill" : "car.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent).tint(Palette.mint).foregroundStyle(Palette.background)
            .disabled(busy || (!session.isRunning && !session.catalogReady)).accessibilityIdentifier("sessionButton")
        }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Automatyczny start").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: session.permissionsReady ? "checkmark.circle.fill" : "location.circle")
                    .foregroundStyle(session.permissionsReady ? Palette.mint : Palette.muted).font(.title2)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Lokalizacja").font(.subheadline.weight(.semibold))
                    Text(session.permissionsReady ? "Zawsze · dokładna lokalizacja" : "Zezwól na dostęp Zawsze i włącz dokładną lokalizację.")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(session.permissionsReady ? "Ustawienia" : "Zezwól") {
                    if session.permissionsReady { session.openSettings() }
                    else { session.requestLocation() }
                }
                    .font(.caption.weight(.semibold))
            }
            Divider()
            NavigationLink {
                AutomationGuideView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bolt.horizontal.circle").font(.title2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Połącz z CarPlay").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text("Ustaw raz w Skrótach. Start i koniec bez klikania.")
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
        }
        .padding(20).background(Palette.card, in: RoundedRectangle(cornerRadius: 22))
    }

    private var databaseCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Baza odcinków").font(.headline)
                    Text(session.catalogStatus)
                        .font(.caption).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("catalogStatus")
                }
                Spacer()
                Button { Task { await session.refreshCatalog() } } label: {
                    if session.isUpdatingCatalog { ProgressView() }
                    else { Image(systemName: "arrow.clockwise").font(.title3) }
                }
                    .disabled(session.isRunning || session.isUpdatingCatalog).accessibilityLabel("Aktualizuj bazę OPP")
            }
            if !session.sections.isEmpty {
                ForEach(session.sections.prefix(3), id: \.id) { section in
                    HStack {
                        Text(section.name).font(.caption)
                        Spacer()
                        Text("\(Int(section.speedLimitKmh)) km/h").font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                    }
                }
            }
            Text(session.catalogDetail)
                .font(.caption).foregroundStyle(Palette.muted)
            Text(session.catalogUpdateStatus)
                .font(.caption).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("catalogUpdateStatus")
            if let source = session.catalogSourceName {
                Text("Źródło: \(source)").font(.caption2).foregroundStyle(Palette.muted)
                Text("Dane społecznościowe. Baza może nie obejmować wszystkich czynnych odcinków.")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
            NavigationLink("Zasięg bazy w Europie") { CoverageView(session: session) }
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("coverageLink")
        }
        .padding(20).background(Palette.card, in: RoundedRectangle(cornerRadius: 22))
    }

    private var statusTitle: String {
        guard session.isRunning else { return "SESJA NIEAKTYWNA" }
        switch session.snapshot.phase {
        case .measuring: return "TRWA POMIAR"
        case .completed: return "ODCINEK ZAKOŃCZONY"
        case .unreliable: return "POMIAR NIEDOSTĘPNY"
        default: return "MONITOROWANIE OPP"
        }
    }

    private var averageText: String {
        guard session.isRunning, session.isGPSFresh && session.gpsMessage == nil,
              let value = session.snapshot.averageSpeedKmh else { return "—" }
        return OPPSpeedDisplay.text(value) ?? "—"
    }

    private var exceedsLimit: Bool {
        guard let speed = session.snapshot.averageSpeedKmh, let limit = session.snapshot.speedLimitKmh else { return false }
        return speed > limit
    }

    private var cardMessage: String {
        if !session.isRunning { return session.catalogReady ? "Gotowy do rozpoczęcia jazdy." : "Pobierz aktualną bazę odcinków przed jazdą." }
        if session.sections.isEmpty { return "Brak aktualnych danych odcinków." }
        return session.snapshot.message
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { session.errorMessage = error.localizedDescription }
        }
    }
}

private struct AutomationGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "car.side.fill").font(.system(size: 42)).foregroundStyle(Palette.mint)
                Text("Wsiadasz.\nPomiar jest gotowy.").font(.largeTitle.bold())
                Text("Jednorazowo utwórz dwie automatyzacje na swoim iPhonie. Aplikacja nie może ustawić ich za Ciebie.")
                    .foregroundStyle(Palette.muted)
                step("01", title: "Przygotuj uprawnienia", text: "W Ustawieniach → Aplikacje → Zwolnij ustaw lokalizację Zawsze, włącz Dokładną lokalizację i Aktywności na żywo. Najpierw uruchom ręcznie sesję, aby sprawdzić konfigurację.")
                step("02", title: "Po połączeniu z CarPlay", text: startInstructions)
                step("03", title: "Po rozłączeniu CarPlay", text: stopInstructions)
                step("04", title: "Sprawdź na postoju", text: "Zablokuj iPhone’a i połącz go z autem. Na ekranie Dashboard powinien pojawić się kafelek monitorowania. Na pełnoekranowej mapie panel nie jest stale widoczny; wjazd i wyjazd mogą wyświetlić powiadomienie.")
                Text("Live Activity działa od iOS 26. Tryb skupienia i ustawienia CarPlay mogą ograniczać powiadomienia. Jeśli czynności nie widać w Skrótach, otwórz aplikację po instalacji.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }.padding(24)
        }
        .background(Palette.background)
        .navigationTitle("Automatyczny start")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var startInstructions: String {
        if #available(iOS 27.0, *) {
            return "W Skrótach utwórz skrót z czynnością Rozpocznij jazdę OPP. W jego edycji wybierz Automation / Automatyzacja → CarPlay → połączenie. Następnie Edit / Edycja → ⓘ → Privacy / Prywatność → włącz Allow Running When Locked (uruchamianie przy blokadzie). Nazwy opcji zależą od języka systemu."
        }
        return "Skróty → Automatyzacja → + → CarPlay → Łączy się → Uruchamiaj natychmiast. Dodaj czynność Zwolnij: Rozpocznij jazdę OPP. Zapisz."
    }

    private var stopInstructions: String {
        if #available(iOS 27.0, *) {
            return "Utwórz drugi skrót z czynnością Zakończ jazdę OPP. W jego edycji dodaj automatyzację CarPlay → rozłączenie. Także dla tego skrótu w sekcji Privacy / Prywatność włącz Allow Running When Locked."
        }
        return "Utwórz drugą automatyzację: CarPlay → Rozłącza się → Uruchamiaj natychmiast → Zakończ jazdę OPP."
    }

    private func step(_ number: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(number).font(.headline.monospacedDigit()).foregroundStyle(Palette.mint)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
    }
}

private struct PrivacyView: View {
    @ObservedObject var session: DriveSession
    var body: some View {
        List {
            Section("Lokalizacja") {
                Text("Pozycja GPS jest przetwarzana na Twoim iPhonie wyłącznie w aktywnej sesji jazdy. Aplikacja nie wysyła jej na serwer ani nie zapisuje historii przejazdów.")
                Text("Zakończenie sesji wyłącza pobieranie lokalizacji. Uprawnienia możesz zmienić w Ustawieniach iPhone’a.")
                Button("Ustawienia uprawnień") { session.openSettings() }
            }
            Section("Aktualizacje odcinków") {
                Text("Baza jest przechowywana na telefonie. Aktualizacje przez HTTPS nie zawierają pozycji GPS. Serwer źródłowy otrzymuje standardowe dane połączenia, takie jak adres IP.")
                Text("Nowe dane są sprawdzane automatycznie po otwarciu aplikacji oraz w tle, gdy pozwoli na to iOS. Ważna baza pozwala rozpocząć jazdę bez internetu.")
                Text("Aplikacja sprawdza ważność bazy. Nie rozpoczyna pomiaru na podstawie brakujących lub wygasłych danych.")
            }
            if let catalog = session.catalog {
                Section("Źródło danych") {
                    Text(catalog.source.attribution)
                        .accessibilityIdentifier("catalogAttribution")
                    Link(catalog.source.name, destination: catalog.source.url)
                    Link(catalog.source.licenseName, destination: catalog.source.licenseURL)
                    Text("Wersja danych: \(catalog.revision)")
                    Text("Kraje w bazie: \(catalog.countries.sorted().joined(separator: ", "))")
                    Text("Dane społecznościowe po kontroli struktury. Nie są urzędowym potwierdzeniem działania urządzeń ani pełnym wykazem odcinków.")
                }
            }
            Section("Pomiar") {
                Text("Średnia GPS jest estymacją z przebiegu drogi i czasu przejazdu, z uwzględnieniem postojów. Przerwa w lokalizacji lub niejednoznaczna trasa przerywa pomiar. Wynik wyświetlamy z dokładnością do 0,1 km/h, zaokrąglając w górę.")
                Text("Wyświetlane limity dotyczą samochodów osobowych. Zawsze obowiązują znaki i warunki na drodze.")
            }
        }
        .navigationTitle("Prywatność i dane")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CoverageView: View {
    @ObservedObject var session: DriveSession

    var body: some View {
        List {
            Section {
                Text("Baza obejmuje wybrane kierunki pomiaru zapisane w OpenStreetMap. Dostępne dane nie oznaczają kompletnego pokrycia kraju.")
                Text(session.catalogUpdateStatus)
                    .foregroundStyle(.secondary)
            }
            if let catalog = session.catalog {
                if let coverage = catalog.countryCoverage {
                    Section("Dostępność według kraju") {
                        ForEach(sorted(coverage), id: \.countryCode) { country in
                            countryRow(country, catalogIsFresh: catalog.expiresAt > Date())
                        }
                    }
                } else {
                    Section("Kraje z odcinkami w tej bazie") {
                        ForEach(catalog.countries.sorted(), id: \.self) { countryCode in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(countryName(countryCode, fallback: countryCode))
                                Text("\(catalog.activeSectionCountsByCountry[countryCode, default: 0]) kierunkowych odcinków")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("coverage-\(countryCode)")
                        }
                    }
                    Section {
                        Text("Ta wersja bazy nie zawiera raportu dostępności pozostałych krajów. Brak danych nie oznacza braku odcinkowych pomiarów.")
                    }
                }
            } else {
                Section { Text("Brak ważnej bazy. Po pobraniu danych pojawi się ich rzeczywisty zasięg.") }
            }
        }
        .navigationTitle("Zasięg bazy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("coverageList")
    }

    private func sorted(_ coverage: [CatalogCountryCoverage]) -> [CatalogCountryCoverage] {
        coverage.sorted {
            if ($0.status == .available) != ($1.status == .available) { return $0.status == .available }
            return countryName($0.countryCode, fallback: $0.name)
                .localizedStandardCompare(countryName($1.countryCode, fallback: $1.name)) == .orderedAscending
        }
    }

    private func countryName(_ code: String, fallback: String) -> String {
        Locale(identifier: "pl_PL").localizedString(forRegionCode: code) ?? fallback
    }

    private func countryRow(_ country: CatalogCountryCoverage, catalogIsFresh: Bool) -> some View {
        let status: CatalogCountryCoverage.Status = !catalogIsFresh && country.status == .available ? .stale : country.status
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(countryName(country.countryCode, fallback: country.name)).font(.headline)
                Spacer()
                Text(country.countryCode).font(.caption).foregroundStyle(.secondary)
            }
            Text(statusText(status, count: country.acceptedSections))
                .font(.subheadline)
                .foregroundStyle(status == .available ? Palette.mint : Palette.muted)
            if let snapshot = country.snapshotAt {
                Text("Dane z \(snapshot.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if status == .noMappedSections {
                Text("To nie potwierdza braku pomiarów w tym kraju.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if status == .available && ["failedUsingCache", "deferredUsingCache", "retainedPreviousCatalog", "retainedSnapshot"].contains(country.updateStatus) {
                Text("Aktualizacja odroczona; używana jest ostatnia ważna baza.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("coverage-\(country.countryCode)")
    }

    private func statusText(_ status: CatalogCountryCoverage.Status, count: Int) -> String {
        switch status {
        case .available: return "\(count) kierunkowych odcinków · częściowe pokrycie"
        case .noMappedSections: return "Brak odcinków w źródle OSM"
        case .rejected: return "Dane nie przeszły kontroli jakości"
        case .unavailable: return "Dane niedostępne"
        case .excludedByPolicy: return "Funkcja niedostępna w tym kraju"
        case .stale: return "Dane nieaktualne"
        }
    }
}
