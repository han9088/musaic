import Foundation

func invalidSource(_ message: String) -> PigeonError {
    PigeonError(code: "source", message: message, details: nil)
}

/// Leaves have reference identity. Groups have value semantics so a rejected
/// edit to a repeated or nested playlist cannot partially mutate the queue.
indirect enum AudioSource {
    case leaf(UriAudioSource)
    case group(id: String, kind: SourceKind, lazy: Bool?, children: [AudioSource], order: [Int])

    init(_ source: SourceMessage, inheritedLazy: Bool? = nil) throws {
        switch source.kind {
        case .uri, .clipping:
            self = .leaf(try UriAudioSource(source, lazy: inheritedLazy ?? false))
        case .concatenating:
            let lazy = inheritedLazy ?? source.lazy
            let children = try (source.children ?? []).map { try AudioSource($0, inheritedLazy: lazy) }
            self = .group(id: source.id, kind: source.kind, lazy: lazy, children: children,
                          order: try Self.validOrder(source.order ?? [], count: children.count))
        case .looping:
            guard let child = source.children?.first, let repeats = source.repeats, repeats >= 0 else {
                throw invalidSource("Invalid looping audio source")
            }
            let children = try (0..<repeats).map { _ in try AudioSource(child, inheritedLazy: inheritedLazy) }
            self = .group(id: source.id, kind: source.kind, lazy: inheritedLazy,
                          children: children, order: Array(children.indices))
        }
    }

    static func validOrder(_ order: [Int64], count: Int) throws -> [Int] {
        let indices = order.map(Int.init)
        guard indices.count == count, Set(indices) == Set(0..<count) else {
            throw invalidSource("Invalid playlist shuffle order")
        }
        return indices
    }

    func flatten(into tracks: inout [UriAudioSource]) -> [Int] {
        switch self {
        case .leaf(let track):
            let index = tracks.count
            tracks.append(track)
            return [index]
        case .group(_, _, _, let children, let order):
            let childOrders = children.map { $0.flatten(into: &tracks) }
            return order.flatMap { childOrders[$0] }
        }
    }
}
