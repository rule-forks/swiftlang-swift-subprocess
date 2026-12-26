import Subprocess

struct Talk {
    var pieces: [[UInt8]]
    var separator: [Unicode.Scalar]?
    var limit: Int?
    var wide: Bool
    var code: Int
    var signal: Int?
}

extension Talk {
    init(_ random: inout Random) {
        let words: [[UInt8]] = [
            Array("a".utf8), Array("line".utf8), Array("é".utf8), Array("€".utf8), Array("™".utf8), Array("😀".utf8),
            Array("\n".utf8), Array("\r".utf8), Array("\r\n".utf8), Array("\u{0B}".utf8), Array("\u{0C}".utf8),
            Array("\u{85}".utf8), Array("\u{2028}".utf8), Array("\u{2029}".utf8), Array("--".utf8), Array("-".utf8), [0],
        ]
        let broken: [[UInt8]] = [[0xC2], [0xE2], [0xE2, 0x80], [0xFF], [0x85]]
        let damaged = random.chance(20)
        let count = random.number(0...12)
        var pieces: [[UInt8]] = []
        for _ in 0..<count {
            var piece: [UInt8] = []
            for _ in 0..<random.number(1...6) {
                piece += damaged && random.chance(20) ? random.pick(broken) : random.pick(words)
            }
            if random.chance(3) { piece = Array(repeating: piece, count: 20_000).flatMap { $0 } }
            pieces.append(piece)
        }
        self.pieces = pieces
        self.separator =
            random.chance(50) ? nil : random.pick([["-"], ["-", "-"], ["\n"], ["\0"], ["é"], ["a", "\n"], []])
        self.limit = random.chance(40) ? nil : random.pick([1, 2, 3, 5, 8, 16, 64, 131_072])
        self.wide = random.chance(10)
        self.code = random.number(0...255)
        self.signal = random.chance(20) ? random.pick([1, 2, 9, 15]) : nil
    }

    var whole: [UInt8] { pieces.flatMap { $0 } }

    var mended: Talk {
        var talk = self
        talk.pieces = [Array(String(decoding: whole, as: UTF8.self).utf8)]
        return talk
    }
}

extension Talk {
    private var shell: Executable { .path("/bin/sh") }

    func lines() throws -> String {
        var given: [String] = []
        do {
            try waited {
                _ = try await run(.path("/bin/cat"), input: .array(whole), output: .sequence, error: .discarded) { execution in
                    if wide {
                        try await gather(UTF16.self, from: execution.standardOutput) { given.append($0) }
                    } else {
                        try await gather(UTF8.self, from: execution.standardOutput) { given.append($0) }
                    }
                }
            }
        } catch {
            throw Refusal(given: given, error: error)
        }
        return given.map { $0.debugDescription }.joined(separator: "\n")
    }

    private func gather<Encoding>(
        _ encoding: Encoding.Type,
        from output: SubprocessOutputSequence,
        _ take: (String) -> Void
    ) async throws where Encoding: _UnicodeEncoding & Sendable {
        let strings = output.strings(
            separatedBy: separator.map { .unicodeScalarSequence($0) } ?? .lineBreaks,
            bufferingPolicy: limit.map { .maxLineLength($0) } ?? .unbounded,
            as: encoding
        )
        for try await string in strings { take(string) }
    }

    func bytes() throws -> String {
        try waited {
            do {
                let result = try await run(
                    .path("/bin/cat"),
                    input: .array(whole),
                    output: .bytes(limit: limit ?? .max),
                    error: .string(limit: 1024)
                )
                return "\(result.terminationStatus) \(result.standardError) \(result.standardOutput)"
            } catch let error as SubprocessError where isCut(by: error) {
                return "cut at \(limit ?? .max)"
            }
        }
    }

    // Reading past the limit closes the output, which ends the child, so a write still under way fails too.
    // Which of the two errors `run` throws is a race in the original as well. Input that fits in a pipe is written before that.
    private func isCut(by error: SubprocessError) -> Bool {
        guard let limit, whole.count > max(limit, 16_384) else { return false }
        return error.code == .outputLimitExceeded
            || error.code == .failedToWriteToSubprocess && error.underlyingError == .brokenPipe
    }

    func dialogue() throws -> String {
        try waited {
            var heard: [UInt8] = []
            let result = try await run(
                .path("/bin/cat"),
                input: .inputWriter,
                output: .sequence,
                error: .discarded
            ) { execution in
                var iterator = execution.standardOutput.makeAsyncIterator()
                var said = 0
                for piece in pieces where piece.count < 4096 {
                    said += try await execution.standardInputWriter.write(piece)
                    while heard.count < said, let buffer = try await iterator.next() {
                        buffer.withUnsafeBytes { heard.append(contentsOf: $0) }
                    }
                }
                try await execution.standardInputWriter.finish()
                while let buffer = try await iterator.next() {
                    buffer.withUnsafeBytes { heard.append(contentsOf: $0) }
                }
                return said
            }
            return "\(result.terminationStatus) \(result.closureResult) \(heard)"
        }
    }

    func ending() throws -> String {
        try waited {
            let script = signal.map { "echo out; echo err >&2; kill -\($0) $$; sleep 5" } ?? "echo out; echo err >&2; exit \(code)"
            let result = try await run(shell, arguments: ["-c", script], output: .string(limit: 64), error: .combinedWithOutput)
            return "\(result.terminationStatus) \(result.standardOutput)"
        }
    }
}
