import Foundation

/// Local ancestry only. The caller supplies eligible tabs, so an excluded
/// parent never pulls its already-filed children into a new folder. A
/// family is a hint to the model, not a rule: each member goes where the
/// answer files it, and one left out holds back none of the others (the
/// owner, 2026-12-08: too many tabs stayed loose when a family moved only whole).
@MainActor
enum TidyFamilies {
    /// Each component's earliest input index, aligned with the supplied row.
    /// An iterative union keeps damaged or cyclic ancestry bounded.
    static func labels(for tabs: [Tab]) -> [Int] {
        let indices = Dictionary(tabs.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: min)
        var roots = Array(tabs.indices)
        func root(_ index: Int) -> Int {
            var at = index
            while roots[at] != at {
                roots[at] = roots[roots[at]]
                at = roots[at]
            }
            return at
        }
        for (index, tab) in tabs.enumerated() {
            guard let parent = tab.linkedFrom ?? tab.opener ?? tab.from,
                  let other = indices[parent] else { continue }
            let first = root(index), second = root(other)
            roots[max(first, second)] = min(first, second)
        }
        return tabs.indices.map { root($0) }
    }
}
