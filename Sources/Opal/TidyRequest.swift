import Foundation

/// The local arrangement and document identities that a Tidy answer describes.
/// Nothing in this snapshot is sent to the model.
@MainActor
struct TidyRequest {
    private struct Document: Equatable {
        let object: ObjectIdentifier
        let store: ObjectIdentifier
        let id: UUID
        let url: URL?
        let title: String
        let gone: Bool
        let started: Date?
        let home: UUID?
        let parent: UUID?
        let opener: UUID?
        let linked: UUID?

        @MainActor init(_ tab: Tab) {
            object = ObjectIdentifier(tab)
            store = ObjectIdentifier(tab.store)
            id = tab.id
            url = tab.pending ?? tab.address
            title = tab.title
            gone = tab.gone
            started = tab.loadStarted
            home = tab.homeSpace
            parent = tab.from
            opener = tab.opener
            linked = tab.linkedFrom
        }
    }

    /// A folder of today's the answer may add to, as it was asked about:
    /// one renamed or gone since makes the answer stale.
    private struct Folder: Equatable {
        let object: ObjectIdentifier
        let name: String
        let today: Bool

        @MainActor init(_ nest: Nest) {
            object = ObjectIdentifier(nest)
            name = nest.name
            today = nest.today
        }
    }

    private let shape: RowShape
    private let documents: [Document]
    private let eligible: [UUID]
    private let folders: [Folder]

    init(_ browser: Browser) {
        shape = RowShape(browser)
        documents = browser.tidyTabsLoose.map { Document($0) }
        eligible = browser.tidyTabsLoose.map(\.id)
        folders = browser.tidyTabFolders.map { Folder($0) }
    }

    func matches(_ browser: Browser) -> Bool {
        shape.same(as: RowShape(browser))
            && documents == browser.tidyTabsLoose.map { Document($0) }
            && eligible == browser.tidyTabsLoose.map(\.id)
            && folders == browser.tidyTabFolders.map { Folder($0) }
    }
}
