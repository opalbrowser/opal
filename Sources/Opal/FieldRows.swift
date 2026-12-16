import Foundation

/// How many rows the field lists, Settings › Field's Results shown: one
/// number for the empty field's list and, three fewer, for the places under
/// words typed. Eight unless changed, and at eight both lists stand as they
/// did before there was a number. The range is Vane's (MIT).
enum FieldRows {
    static let key = "field.rows"
    static let usual = 8
    static let range = 6...12

    static func clamped(_ rows: Int) -> Int { min(max(rows, range.lowerBound), range.upperBound) }

    /// The places a typed list keeps: five at the usual eight.
    static func places(_ rows: Int) -> Int { clamped(rows) - 3 }

    /// The number as saved, the usual one when none is or it isn't a number.
    /// Read as a number of either kind: one that came by sync is a double.
    static func saved(in settings: UserDefaults = Store.settings) -> Int {
        (settings.object(forKey: key) as? NSNumber).map { clamped($0.intValue) } ?? usual
    }

    static var shown: Int { saved() }
}
