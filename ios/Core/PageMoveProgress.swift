/// One reviewed sequence belongs to one document, including its navigation
/// revision. A handback must never bind it to the page the owner opened next.
struct PageMoveProgress<Document: Equatable> {
    private var document: Document?
    private var pending: [PageInstruction]
    private(set) var focus: String?

    init(_ moves: [PageInstruction], document: Document?) {
        pending = moves
        self.document = document
    }

    mutating func bind(_ current: Document) -> Bool {
        if document == nil { document = current }
        return canResume(on: current)
    }

    func canResume(on current: Document?) -> Bool {
        document != nil && document == current
    }

    // Consume before dispatch. A cancelled WebKit callback does not tell us
    // whether the page already scrolled. Only a live run can retry a rejection.
    mutating func next() -> PageInstruction? {
        document == nil || pending.isEmpty ? nil : pending.removeFirst()
    }

    mutating func retry(_ move: PageInstruction) {
        pending.insert(move, at: 0)
    }

    mutating func finish(focus label: String?) {
        if let label { focus = label }
    }
}
