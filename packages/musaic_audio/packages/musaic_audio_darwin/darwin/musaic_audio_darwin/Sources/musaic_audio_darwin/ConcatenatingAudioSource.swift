import Foundation

enum PlaylistEdit {
    case insert(Int, [SourceMessage])
    case remove(Int, Int)
    case move(Int, Int)

    func apply(to children: inout [AudioSource], lazy: Bool?) throws {
        switch self {
        case let .insert(index, sources):
            let offset = index < 0 ? children.count : index
            guard (0...children.count).contains(offset) else { throw invalidSource("Invalid insertion index") }
            let additions = try sources.map { try AudioSource($0, inheritedLazy: lazy) }
            children.insert(contentsOf: additions, at: offset)
        case let .remove(start, end):
            let limit = end < 0 ? children.count : end
            guard start >= 0, start <= limit, limit <= children.count else { throw invalidSource("Invalid removal range") }
            children.removeSubrange(start..<limit)
        case let .move(from, to):
            guard children.indices.contains(from), children.indices.contains(to) else { throw invalidSource("Invalid move") }
            children.insert(children.remove(at: from), at: to)
        }
    }
}

extension AudioSource {
    func editing(id target: String, edit: PlaylistEdit, order replacement: [Int64]) throws -> Self {
        guard case let .group(id, kind, lazy, children, order) = self else { return self }
        if kind == .concatenating && id == target {
            var next = children
            try edit.apply(to: &next, lazy: lazy)
            return .group(id: id, kind: kind, lazy: lazy, children: next,
                          order: try Self.validOrder(replacement, count: next.count))
        }
        return .group(id: id, kind: kind, lazy: lazy,
                      children: try children.map { try $0.editing(id: target, edit: edit, order: replacement) },
                      order: order)
    }

    func reordering(_ message: SourceMessage) throws -> Self {
        guard case let .group(id, kind, lazy, children, order) = self else { return self }
        guard id == message.id, kind == message.kind else { throw invalidSource("Playlist changed before shuffle") }
        let next: [AudioSource]
        let nextOrder: [Int]
        if kind == .looping, let template = message.children?.first {
            next = try children.map { try $0.reordering(template) }
            nextOrder = order
        } else {
            guard let updates = message.children, updates.count == children.count else {
                throw invalidSource("Playlist children changed before shuffle")
            }
            next = try zip(children, updates).map { try $0.reordering($1) }
            nextOrder = try Self.validOrder(message.order ?? [], count: next.count)
        }
        return .group(id: id, kind: kind, lazy: lazy, children: next, order: nextOrder)
    }
}
