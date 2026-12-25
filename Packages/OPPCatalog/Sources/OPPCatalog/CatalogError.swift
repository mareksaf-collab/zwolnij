import Foundation

public enum CatalogError: Error, LocalizedError, Equatable, Sendable {
    case dataTooLarge
    case malformedJSON(String)
    case unsupportedSchema(Int)
    case invalidMetadata(String)
    case invalidSource(String)
    case invalidCountry(String)
    case duplicateCountry(String)
    case invalidDate(String)
    case expired
    case invalidValidityPeriod
    case invalidSectionCount
    case duplicateSectionID(String)
    case invalidSection(id: String, reason: String)
    case unsupportedActiveSection(String)
    case tooManyVertices

    public var errorDescription: String? {
        switch self {
        case .dataTooLarge:
            return "Plik katalogu przekracza dozwolone 20 MB."
        case .malformedJSON(let location):
            return "Nieprawidłowy format JSON katalogu: \(location)."
        case .unsupportedSchema(let version):
            return "Nieobsługiwana wersja katalogu: \(version). Wymagana jest wersja 1."
        case .invalidMetadata(let field):
            return "Brak lub nieprawidłowa wartość pola katalogu: \(field)."
        case .invalidSource(let field):
            return "Niepełne dane źródła lub licencji katalogu: \(field). Adresy muszą używać HTTPS bez danych logowania."
        case .invalidCountry(let code):
            return "Nieprawidłowy lub niezadeklarowany kod kraju: \(code). Wymagany jest dwuliterowy kod zapisany wielkimi literami."
        case .duplicateCountry(let code):
            return "Kraj \(code) występuje w katalogu więcej niż raz."
        case .invalidDate(let field):
            return "Nieprawidłowa lub przyszła data w katalogu: \(field)."
        case .expired:
            return "Katalog OPP utracił ważność. Pobierz aktualną wersję danych."
        case .invalidValidityPeriod:
            return "Katalog musi wygasać po publikacji, najpóźniej w ciągu 30 dni."
        case .invalidSectionCount:
            return "Katalog musi zawierać od 1 do 10 000 odcinków."
        case .duplicateSectionID(let id):
            return "Powtórzony identyfikator odcinka: \(id)."
        case .invalidSection(let id, let reason):
            return "Nieprawidłowy odcinek \(id): \(reason)"
        case .unsupportedActiveSection(let id):
            return "Aktywny odcinek \(id) musi opisywać przebieg drogi dla samochodu osobowego."
        case .tooManyVertices:
            return "Katalog przekracza limit 1 000 000 punktów geometrii."
        }
    }
}
