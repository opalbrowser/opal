import Testing

/// For suites whose tests change something the whole test process shares
/// and wait while it is changed. `.serialized` orders a suite's own tests
/// only, and Swift Testing runs suites beside one another in one process;
/// a suite marked `.alone(thing)` runs while no other suite marked with the
/// same thing does. A suite names everything it shares in its one trait,
/// and takes them all at once: two suites can't each hold one thing and
/// wait for the other's. Never on a suite and on one inside it: the inner
/// one would wait for the outer, which waits for it.
///
/// - `spacesList`: the test world's spaces list (spaces.json:
///   `Spaces.write`, and every `switchSpace` through `keepPaint`). Each
///   write posts `Spaces.changed` and every live Browser reloads its spaces
///   from the file, so a test of one such suite takes away the made-up
///   spaces of a test of another running beside it. SharedPinsTests' call
///   test lost its "Work" space while it waited for its page as
///   AssistantTabSpaceTests' worlds came and went, and its switch there
///   went nowhere. Every suite that writes the list carries it, through
///   Browser too (adding, deleting, moving or renaming a space, its look,
///   search or sign-ins; an import; sync's `adopt`), and so does every
///   suite that waits while it holds spaces of its own. A list without the
///   first space, or with that space's sign-ins changed, moves or remakes
///   every window's row, spaces of its own or not: SafeBrowsingTests lost
///   its tab that way beside SyncStaleReturnTests.
/// - `tidy`: Tidy's stand-in answer (`TidyTabs.benchAnswer`) and its switch
///   ("tidy.tabs"). A Tidy request reads both after it starts, across its
///   1.2 s wait, and each of these suites sets them and puts them back
///   around awaits of its own. Run beside each other, TidyWorkflowTests'
///   125 tabs were filed by FirstFiveScenarioTests' answer (tab 0 with
///   tab 1, not 61 and 124), and FirstFiveScenarioTests' six tabs were left
///   loose, their answer or switch changed by another suite meanwhile.
/// - `side`: how the tabs' side stands ("sidebar", "sidebar.shut",
///   "sidebar.flank", its width), kept in the settings every live Browser
///   reads, and the room a whole window measured for the chat
///   (`ChatLook.widest`). A suite that sets one and waits, or holds a whole
///   window (ContentView) across a wait, carries it: ColumnAttachmentTests'
///   column was turned over and ChatEmptyWindowTests' chat measured against
///   another suite's window while they waited for their own.
///   And which spaces are folded (`Folders.shutSpaces`): a space folded by
///   ColumnDragArcHabitsTests hid CollapsedPairProjectionTests' pair.
/// - `agents`: the window agents' work shows in
///   (`Agents.shared.browser`, `AgentNotices.shared.browser`), set and put
///   back around waits: a notice clicked in one suite opened its chat in
///   another's window. And whether there is an agent at all
///   (`Agents.assumedInTests`), for a suite that waits while it says so.
struct Alone: SuiteTrait, TestScoping {
    enum Thing: Hashable, Sendable {
        case spacesList
        case tidy
        case side
        case agents
    }

    typealias TestScopeProvider = Alone

    let things: Set<Thing>

    // Not recursive: the scope is the whole suite's, once (a recursive suite
    // trait goes onto each test function, which takes only test traits).
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await Turns.shared.take(things, function)
    }

    private actor Turns {
        static let shared = Turns()
        private var held: Set<Thing> = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func take(_ things: Set<Thing>, _ body: @Sendable () async throws -> Void) async throws {
            while !held.isDisjoint(with: things) { await withCheckedContinuation { waiting.append($0) } }
            held.formUnion(things)
            defer {
                held.subtract(things)
                // Each waiter looks again: what it waits for may still be held.
                let woken = waiting
                waiting = []
                woken.forEach { $0.resume() }
            }
            try await body()
        }
    }
}

extension Trait where Self == Alone {
    /// Runs while no other suite with any of these things runs.
    static func alone(_ things: Alone.Thing...) -> Self { Self(things: Set(things)) }
    static var spacesListAlone: Self { Self(things: [.spacesList]) }
    static var sideAlone: Self { Self(things: [.side]) }
}
