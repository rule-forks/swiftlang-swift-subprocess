import Byte
import Stream

extension SubprocessOutputSequence {
    struct Parts {
        private var decoder: Stream.Parts
        private let counted: Int
        private let limit: Int?
        private var pending: [Byte] = []
        private var start = 0
        private var ended = false

        init(separators: [[Byte]], counting counted: Int, limit: Int?) {
            self.decoder = Stream.Parts(separators: separators)
            self.counted = counted
            self.limit = limit.map { $0 < 0 ? 0 : $0 }
        }
    }
}

extension SubprocessOutputSequence.Parts {
    init?(separatedBy separator: [UInt8]?, limit: Int?) {
        guard let separator else {
            self.init(separators: Self.lineBreaks, counting: 1, limit: limit)
            return
        }
        guard !separator.isEmpty else { return nil }
        self.init(separators: [separator.map(Byte.init(bitPattern:))], counting: separator.count, limit: limit)
    }

    private static let lineBreaks: [[Byte]] = ["\n", "\u{0B}", "\u{0C}", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"]
        .map { $0.utf8.map(Byte.init(bitPattern:)) }
}

extension SubprocessOutputSequence.Parts {
    mutating func next(
        from source: inout SubprocessOutputSequence.Iterator,
        isolation actor: isolated (any Actor)?
    ) async throws -> String? {
        while true {
            if start < pending.count, case .message(let part, let consumed) = decoder.decode(pending.span.extracting(start...)) {
                start += consumed
                return try text(of: part)
            }
            guard !ended else { return nil }
            if let limit, pending.count - start > limit { throw SubprocessError.outputLimitExceeded(limit: limit) }
            guard let buffer = try await source.next(isolation: actor) else {
                ended = true
                return try decoder.end(pending.span.extracting(start...)).map(text(of:))
            }
            pending.removeFirst(start)
            start = 0
            buffer.withUnsafeBytes { pending.append(contentsOf: $0.bindMemory(to: Byte.self)) }
        }
    }

    private func text(of part: Stream.Part) throws(SubprocessError) -> String {
        if let limit, part.separator != nil, part.bytes.count + counted > limit {
            throw .outputLimitExceeded(limit: limit)
        }
        return part.bytes.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
    }
}
