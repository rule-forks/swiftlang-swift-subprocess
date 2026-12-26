import Subprocess
import Testing

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

#if canImport(System)
    import System
#else
    import SystemPackage
#endif

@Suite struct `Subprocess Fork Tests` {

    @Test func `writing to a child that closed its input is an error, not the end of the program`() async {
        await #expect(processExitsWith: .success) {
            let result = try await run(
                .path("/bin/sh"),
                arguments: ["-c", "exec 0<&-; echo closed; sleep 30"],
                input: .inputWriter,
                output: .sequence,
                error: .discarded
            ) { execution in
                for try await _ in execution.standardOutput { break }
                let failure = await #expect(throws: SubprocessError.self) {
                    _ = try await execution.standardInputWriter.write([UInt8](repeating: 0, count: 1))
                }
                try execution.send(signal: .kill)
                return failure?.code
            }
            #expect(result.closureResult == .failedToWriteToSubprocess)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\u{85}", "\u{2028}"])
    func `a line ends at its break, also after a cut-off character`(ending: String) async throws {
        let bytes: [UInt8] = Array("one".utf8) + [0xE2] + Array(ending.utf8) + Array("two".utf8)
        let result = try await run(.path("/bin/cat"), input: .array(bytes), output: .sequence, error: .discarded) { execution in
            var lines: [String] = []
            for try await line in execution.standardOutput.strings() { lines.append(line) }
            return lines
        }
        #expect(result.closureResult == ["one\u{FFFD}", "two"])
    }

    @Test func `many waits for a child that has already ended all return`() async throws {
        let result = try await run(.path("/bin/sleep"), arguments: ["30"], input: .none, output: .discarded, error: .discarded) { execution in
            await execution.teardown(using: [])
            return await withTaskGroup(of: Void.self, returning: Int.self) { group in
                for _ in 0..<8 { group.addTask { await execution.teardown(using: []) } }
                return await group.reduce(into: 0) { count, _ in count += 1 }
            }
        }
        #expect(result.closureResult == 8)
        #expect(result.terminationStatus == .signaled(SIGKILL))
    }
}
