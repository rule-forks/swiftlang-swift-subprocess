// ===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2025 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
//
// Changed from swiftlang/swift-subprocess 1.0.3: UTF-8 text is split by rule.codes' stream.
//
// ===----------------------------------------------------------------------===//

import Synchronization

#if canImport(System)
    import System
#else
    import SystemPackage
#endif

#if !os(Windows)

    #if SubprocessFoundation

        #if canImport(Darwin)
            internal import Foundation
        #else
            internal import FoundationEssentials
        #endif

    #endif
#endif

public struct SubprocessOutputSequence: AsyncSequence, Sendable {
    public typealias Failure = any Swift.Error
    public typealias Element = Buffer

    #if canImport(WinSDK)
        internal typealias DiskIO = HANDLE
    #else
        internal typealias DiskIO = FileDescriptor
    #endif

    public struct Iterator: AsyncIteratorProtocol {
        public typealias Element = Buffer

        private let diskIO: DiskIO
        private let processIdentifier: ProcessIdentifier
        private let preferredBufferSize: Int
        private var buffer: [Buffer]

        internal init(diskIO: DiskIO, processIdentifier: ProcessIdentifier) {
            self.diskIO = diskIO
            self.processIdentifier = processIdentifier
            self.buffer = []
            self.preferredBufferSize = AsyncIO.queryPipeBufferSize(for: diskIO)
        }

        public mutating func next(isolation actor: isolated (any Actor)?) async throws -> Buffer? {
            guard self.buffer.isEmpty else {
                return self.buffer.removeFirst()
            }
            let data = try await AsyncIO.shared.read(
                from: self.diskIO,
                for: self.processIdentifier,
                upTo: self.preferredBufferSize
            )
            guard let data else {
                return nil
            }
            return Buffer(data: data)
        }

        public mutating func next() async throws -> SubprocessOutputSequence.Buffer? {
            return try await self.next(isolation: nil)
        }
    }

    #if canImport(WinSDK)
        // SAFETY: a handle is a number the kernel gave out; nothing is read through it here.
        nonisolated(unsafe) private let diskIO: DiskIO
    #else
        private let diskIO: DiskIO
    #endif
    private let processIdentifier: ProcessIdentifier
    private let state: State

    internal init(diskIO: DiskIO, processIdentifier: ProcessIdentifier) {
        self.diskIO = diskIO
        self.processIdentifier = processIdentifier
        self.state = State()
    }

    public func makeAsyncIterator() -> Iterator {
        guard self.state.initializedCount() == 1 else {
            fatalError("SubprocessOutputSequence is single-pass. It can only be iterated once.")
        }
        return Iterator(diskIO: self.diskIO, processIdentifier: self.processIdentifier)
    }

    internal func close() throws(SubprocessError) {
        #if canImport(WinSDK)
            try _safelyClose(.handle(self.diskIO))
        #else
            try _safelyClose(.fileDescriptor(self.diskIO))
        #endif
    }

    public func strings(
        separatedBy separator: StringSequence<UTF8>.Separator = .lineBreaks,
        bufferingPolicy: StringSequence<UTF8>.BufferingPolicy = .maxLineLength(128 * 1024),
    ) -> StringSequence<UTF8> {
        return StringSequence(
            underlying: self,
            encoding: UTF8.self,
            bufferingPolicy: bufferingPolicy,
            separator: separator
        )
    }

    public func strings<Encoding: _UnicodeEncoding & Sendable>(
        separatedBy separator: StringSequence<Encoding>.Separator = .lineBreaks,
        bufferingPolicy: StringSequence<Encoding>.BufferingPolicy = .maxLineLength(128 * 1024),
        as encoding: Encoding.Type,
    ) -> StringSequence<Encoding> {
        return StringSequence(
            underlying: self,
            encoding: encoding,
            bufferingPolicy: bufferingPolicy,
            separator: separator
        )
    }
}

@available(*, unavailable)
extension SubprocessOutputSequence.Iterator: Sendable {}

extension SubprocessOutputSequence {
    private final class State: Sendable {
        private let value = Atomic(0)

        func initializedCount() -> Int {
            self.value.add(1, ordering: .sequentiallyConsistent).newValue
        }
    }
}

extension SubprocessOutputSequence {
    public struct StringSequence<Encoding: _UnicodeEncoding & Sendable>: AsyncSequence, Sendable {
        public typealias Element = String

        private let base: SubprocessOutputSequence
        private let bufferingPolicy: BufferingPolicy
        private let separator: Separator

        public struct AsyncIterator: nonisolated AsyncIteratorProtocol {
            public typealias Element = String

            private var source: SubprocessOutputSequence.AsyncIterator
            private var buffer: [Encoding.CodeUnit]
            private var underlyingBuffer: [Encoding.CodeUnit]
            private var underlyingBufferIndex: Array<Encoding.CodeUnit>.Index
            private var leftover: Encoding.CodeUnit?
            private var partialCodeUnitBytes: [UInt8]
            private var eofReached: Bool
            private let bufferingPolicy: BufferingPolicy
            private let separator: Separator
            private let separatorCodeUnits: [Encoding.CodeUnit]
            private var parts: SubprocessOutputSequence.Parts?

            internal init(
                underlyingIterator: SubprocessOutputSequence.AsyncIterator,
                bufferingPolicy: BufferingPolicy,
                separator: Separator
            ) {
                self.source = underlyingIterator
                self.buffer = []
                self.underlyingBuffer = []
                self.underlyingBufferIndex = self.underlyingBuffer.startIndex
                self.leftover = nil
                self.partialCodeUnitBytes = []
                self.eofReached = false
                self.bufferingPolicy = bufferingPolicy
                self.separator = separator
                switch separator.storage {
                case .lineBreaks:
                    self.separatorCodeUnits = []

                case .unicodeScalarSequence(let customScalars):
                    var result: [Encoding.CodeUnit] = []
                    for scalar in customScalars {
                        if let encoded = Encoding.encode(scalar) {
                            result.append(contentsOf: encoded)
                        }
                    }
                    self.separatorCodeUnits = result
                }
                if Encoding.self == UTF8.self {
                    let limit: Int? = if case .maxLineLength(let length) = bufferingPolicy { length } else { nil }
                    let units: [UInt8]? = separator.storage == .lineBreaks ? nil : self.separatorCodeUnits.map { UInt8($0) }
                    self.parts = SubprocessOutputSequence.Parts(separatedBy: units, limit: limit)
                }
            }

            public mutating func next(isolation actor: isolated (any Actor)?) async throws -> String? {
                if self.parts != nil {
                    return try await self.parts?.next(from: &self.source, isolation: actor)
                }

                func loadBuffer() async throws -> [Encoding.CodeUnit]? {
                    let codeUnitSize = MemoryLayout<Encoding.CodeUnit>.size
                    while !self.eofReached {
                        guard let buffer = try await self.source.next(isolation: actor) else {
                            self.eofReached = true
                            guard self.partialCodeUnitBytes.isEmpty else {
                                self.partialCodeUnitBytes = []
                                return Array(Encoding.encodedReplacementCharacter)
                            }
                            return nil
                        }
                        if self.partialCodeUnitBytes.isEmpty && buffer.count % codeUnitSize == 0 {
                            let count = buffer.count / codeUnitSize
                            guard count > 0 else {
                                continue
                            }
                            return Array(unsafeUninitializedCapacity: count) { codeUnits, initializedCount in
                                buffer.withUnsafeBytes { source in
                                    UnsafeMutableRawBufferPointer(codeUnits).copyMemory(from: source)
                                }
                                initializedCount = count
                            }
                        }
                        var bytes = self.partialCodeUnitBytes
                        buffer.withUnsafeBytes { bytes.append(contentsOf: $0) }
                        let count = bytes.count / codeUnitSize
                        self.partialCodeUnitBytes = Array(bytes[(count * codeUnitSize)...])
                        guard count > 0 else {
                            continue
                        }
                        return Array(unsafeUninitializedCapacity: count) { codeUnits, initializedCount in
                            bytes.withUnsafeBytes { source in
                                UnsafeMutableRawBufferPointer(codeUnits).copyMemory(
                                    from: UnsafeRawBufferPointer(rebasing: source[..<(count * codeUnitSize)])
                                )
                            }
                            initializedCount = count
                        }
                    }
                    return nil
                }

                func yield() -> String? {
                    defer {
                        self.buffer.removeAll(keepingCapacity: true)
                    }
                    if self.buffer.isEmpty {
                        return ""
                    }
                    return String(decoding: self.buffer, as: Encoding.self)
                }

                func nextFromSource() async throws -> Encoding.CodeUnit? {
                    if underlyingBufferIndex >= underlyingBuffer.count {
                        guard let buf = try await loadBuffer() else {
                            return nil
                        }
                        underlyingBuffer = buf
                        underlyingBufferIndex = buf.startIndex
                    }
                    let result = underlyingBuffer[underlyingBufferIndex]
                    underlyingBufferIndex = underlyingBufferIndex.advanced(by: 1)
                    return result
                }

                func nextCodeUnit() async throws -> Encoding.CodeUnit? {
                    defer { leftover = nil }
                    if let leftover {
                        return leftover
                    }
                    return try await nextFromSource()
                }

                let lineFeed = Encoding.CodeUnit(0x0A)
                let carriageReturn = Encoding.CodeUnit(0x0D)
                let newLine1: Encoding.CodeUnit
                let newLine2: Encoding.CodeUnit
                let lineSeparator1: Encoding.CodeUnit
                let lineSeparator2: Encoding.CodeUnit
                let lineSeparator3: Encoding.CodeUnit
                let paragraphSeparator1: Encoding.CodeUnit
                let paragraphSeparator2: Encoding.CodeUnit
                let paragraphSeparator3: Encoding.CodeUnit
                switch Encoding.CodeUnit.self {
                case is UInt8.Type:
                    newLine1 = Encoding.CodeUnit(0xC2)
                    newLine2 = Encoding.CodeUnit(0x85)

                    lineSeparator1 = Encoding.CodeUnit(0xE2)
                    lineSeparator2 = Encoding.CodeUnit(0x80)
                    lineSeparator3 = Encoding.CodeUnit(0xA8)

                    paragraphSeparator1 = Encoding.CodeUnit(0xE2)
                    paragraphSeparator2 = Encoding.CodeUnit(0x80)
                    paragraphSeparator3 = Encoding.CodeUnit(0xA9)

                case is UInt16.Type, is UInt32.Type:
                    newLine1 = Encoding.CodeUnit(0x0085)
                    newLine2 = Encoding.CodeUnit(0x0085)

                    lineSeparator1 = Encoding.CodeUnit(0x2028)
                    lineSeparator2 = Encoding.CodeUnit(0x2028)
                    lineSeparator3 = Encoding.CodeUnit(0x2028)

                    paragraphSeparator1 = Encoding.CodeUnit(0x2029)
                    paragraphSeparator2 = Encoding.CodeUnit(0x2029)
                    paragraphSeparator3 = Encoding.CodeUnit(0x2029)

                default:
                    fatalError("Unknown encoding type \(Encoding.self)")
                }

                while let first = try await nextCodeUnit() {
                    if case .maxLineLength(let maxLength) = self.bufferingPolicy, buffer.count >= maxLength {
                        throw SubprocessError.outputLimitExceeded(limit: maxLength)
                    }

                    switch self.separator.storage {
                    case .lineBreaks:
                        switch first {
                        case carriageReturn:
                            guard let next = try await nextFromSource() else {
                                return yield()
                            }
                            guard next == lineFeed else {
                                leftover = next
                                return yield()
                            }
                            return yield()

                        case newLine1 where Encoding.CodeUnit.self is UInt8.Type:
                            guard let next = try await nextFromSource() else {
                                buffer.append(first)
                                return yield()
                            }
                            guard next == newLine2 else {
                                buffer.append(first)
                                buffer.append(next)
                                continue
                            }
                            return yield()

                        case lineSeparator1 where Encoding.CodeUnit.self is UInt8.Type,
                            paragraphSeparator1 where Encoding.CodeUnit.self is UInt8.Type:
                            guard let next = try await nextFromSource() else {
                                buffer.append(first)
                                return yield()
                            }
                            guard next == lineSeparator2 || next == paragraphSeparator2 else {
                                buffer.append(first)
                                buffer.append(next)
                                continue
                            }
                            guard let fin = try await nextFromSource() else {
                                buffer.append(first)
                                buffer.append(next)
                                return yield()
                            }
                            guard fin == lineSeparator3 || fin == paragraphSeparator3 else {
                                buffer.append(first)
                                buffer.append(next)
                                buffer.append(fin)
                                continue
                            }
                            return yield()

                        case lineFeed..<carriageReturn, newLine1, lineSeparator1, paragraphSeparator1:
                            return yield()

                        default:
                            buffer.append(first)
                            continue
                        }

                    case .unicodeScalarSequence:
                        buffer.append(first)
                        guard buffer.count >= self.separatorCodeUnits.count else {
                            continue
                        }
                        if buffer.suffix(
                            self.separatorCodeUnits.count
                        ).elementsEqual(self.separatorCodeUnits) {
                            buffer.removeLast(self.separatorCodeUnits.count)
                            return yield()
                        }
                        continue
                    }
                }

                if !buffer.isEmpty {
                    return yield()
                }
                return nil
            }

            public mutating func next() async throws -> String? {
                return try await self.next(isolation: nil)
            }
        }

        public func makeAsyncIterator() -> AsyncIterator {
            return AsyncIterator(
                underlyingIterator: self.base.makeAsyncIterator(),
                bufferingPolicy: self.bufferingPolicy,
                separator: self.separator
            )
        }

        internal init(
            underlying: SubprocessOutputSequence,
            encoding: Encoding.Type,
            bufferingPolicy: BufferingPolicy,
            separator: Separator
        ) {
            self.base = underlying
            self.bufferingPolicy = bufferingPolicy
            self.separator = separator
        }
    }
}

@available(*, unavailable)
extension SubprocessOutputSequence.StringSequence.AsyncIterator: Sendable {}

extension SubprocessOutputSequence.StringSequence {
    public enum BufferingPolicy: Sendable {
        case unbounded
        case maxLineLength(Int)
    }

    public struct Separator: Sendable, Hashable {
        internal enum Storage: Sendable, Hashable {
            case lineBreaks
            case unicodeScalarSequence(Array<Unicode.Scalar>)
        }

        internal let storage: Storage

        internal init(_ storage: Storage) {
            self.storage = storage
        }

        public static var lineBreaks: Self { .init(.lineBreaks) }

        public static func unicodeScalarSequence(
            _ separators: some Sequence<Unicode.Scalar>
        ) -> Self {
            return .init(.unicodeScalarSequence(Array(separators)))
        }

        public static func unicodeScalarSequence(
            _ separators: Array<Unicode.Scalar>
        ) -> Self {
            return .init(.unicodeScalarSequence(separators))
        }
    }
}

#if !SUBPROCESS_SINGLE_MODULE
    import _SubprocessCShims
#endif

#if canImport(Darwin)
    import Darwin
    internal import MachO.dyld

    private let _pageSize: Int = {
        Int(_subprocess_vm_size())
    }()
#elseif canImport(WinSDK)
    @preconcurrency import WinSDK
    private let _pageSize: Int = {
        var sysInfo: SYSTEM_INFO = SYSTEM_INFO()
        GetSystemInfo(&sysInfo)
        return Int(sysInfo.dwPageSize)
    }()
#elseif os(WASI)
    private let _pageSize: Int = 65_536
#elseif canImport(Android)
    @preconcurrency import Android
    private let _pageSize: Int = Int(getpagesize())
#elseif canImport(Glibc)
    @preconcurrency import Glibc
    private let _pageSize: Int = Int(getpagesize())
#elseif canImport(Musl)
    @preconcurrency import Musl
    private let _pageSize: Int = Int(getpagesize())
#elseif canImport(C)
    private let _pageSize: Int = Int(getpagesize())
#endif

@inline(__always)
internal var systemPageSize: Int {
    return _pageSize
}
