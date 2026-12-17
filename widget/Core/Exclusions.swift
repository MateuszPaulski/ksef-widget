import Foundation

private struct ExclusionFile: Decodable {
    let excluded: [String]?
}

/// A missing file excludes nothing; a file that cannot be read excludes nothing either and is reported (7.12.1).
func readEstimateExclusions(_ url: URL) -> (excluded: Set<String>, unreadable: Bool) {
    do {
        guard let data = try readIfExists(url) else { return ([], false) }
        return (Set(try JSONDecoder().decode(ExclusionFile.self, from: data).excluded ?? []), false)
    } catch {
        return ([], true)
    }
}

/// Only the KSeF-number pattern is checked; offering the toggle for purchases alone is the view's job. An unreadable
/// list is replaced.
public func setEstimateExclusion(_ ksefNumber: String, excluded: Bool, url: URL) throws {
    guard ksefNumber.wholeMatch(of: ksefNumberPattern) != nil else { throw KsefError("Nieprawidłowy numer KSeF") }
    var numbers = readEstimateExclusions(url).excluded
    if excluded { numbers.insert(ksefNumber) } else { numbers.remove(ksefNumber) }
    let json = JSONValue.object([("excluded", .array(numbers.sorted().map(JSONValue.string)))]).compact() + "\n"
    try writePrivately(Data(json.utf8), to: url)
}
