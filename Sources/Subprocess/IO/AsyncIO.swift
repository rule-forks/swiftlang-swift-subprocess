#if os(Linux) || os(macOS)

    #if canImport(System)
        import System
    #else
        import SystemPackage
    #endif

    @_spi(Syscall) import Kernel
    import Kernel_Event
    import Synchronization
    import Thread_Event

    final class AsyncIO: Sendable {
    }

    extension AsyncIO {
        func read(
            from diskIO: borrowing IODescriptor,
            for processIdentifier: ProcessIdentifier,
            upTo maxLength: Int
        ) async throws(SubprocessError) -> [UInt8]? {
            try await read(from: diskIO.descriptor(), for: processIdentifier, upTo: maxLength)
        }

        func read(
            from fileDescriptor: FileDescriptor,
            for processIdentifier: ProcessIdentifier,
            upTo maxLength: Int
        ) async throws(SubprocessError) -> [UInt8]? {
            guard maxLength > 0 else { return nil }
            let length = maxLength == .max ? Self.queryPipeBufferSize(for: fileDescriptor) : maxLength
            do throws(Errno) {
                if Self.attached(fileDescriptor) != nil, let bytes = try fileDescriptor.available(upTo: length) {
                    return bytes.isEmpty ? nil : bytes
                }
                return try await Self.receive(from: fileDescriptor, for: processIdentifier, upTo: length, on: Self.events())
            } catch {
                throw .failedToReadFromProcess(withUnderlyingError: error)
            }
        }

        private static func receive(
            from fileDescriptor: FileDescriptor,
            for processIdentifier: ProcessIdentifier,
            upTo length: Int,
            on events: isolated Kernel.Event.Actor
        ) async throws(Errno) -> [UInt8]? {
            let registration = try attach(fileDescriptor, to: processIdentifier, for: .read, on: events)
            while true {
                if let bytes = try fileDescriptor.available(upTo: length) { return bytes.isEmpty ? nil : bytes }
                guard try await registration.ready(for: .read) else { break }
            }
            let rest = try fileDescriptor.available(upTo: length) ?? []
            return rest.isEmpty ? nil : rest
        }

        func write(
            _ array: [UInt8],
            to diskIO: borrowing IODescriptor,
            for processIdentifier: ProcessIdentifier
        ) async throws(SubprocessError) -> Int {
            try await write(array._bytes, to: diskIO, for: processIdentifier)
        }

        func write(
            _ span: borrowing RawSpan,
            to diskIO: borrowing IODescriptor,
            for processIdentifier: ProcessIdentifier
        ) async throws(SubprocessError) -> Int {
            guard span.byteCount > 0 else { return 0 }
            let fileDescriptor = diskIO.descriptor()
            do throws(Errno) {
                var written = 0
                if Self.attached(fileDescriptor).map({ !$0.isCancelled }) == true {
                    while written < span.byteCount, let count = try fileDescriptor.accept(span.extracting(droppingFirst: written)) {
                        written += count
                    }
                    if written == span.byteCount { return written }
                }
                written = try await Self.send(span, from: written, to: fileDescriptor, for: processIdentifier, on: Self.events())
                return written
            } catch {
                throw .failedToWriteToProcess(withUnderlyingError: error)
            }
        }

        private static func send(
            _ span: borrowing RawSpan,
            from start: Int,
            to fileDescriptor: FileDescriptor,
            for processIdentifier: ProcessIdentifier,
            on events: isolated Kernel.Event.Actor
        ) async throws(Errno) -> Int {
            let registration = try attach(fileDescriptor, to: processIdentifier, for: .write, on: events)
            guard !registration.isCancelled else { return start }
            var written = start
            while written < span.byteCount {
                if let count = try fileDescriptor.accept(span.extracting(droppingFirst: written)) {
                    written += count
                } else {
                    guard try await registration.ready(for: .write) else { break }
                }
            }
            return written
        }
    }

    extension AsyncIO {
        func cancelAsyncIO(for processIdentifier: ProcessIdentifier) throws(SubprocessError) {
            for registration in Self.attachments.withLock({ $0.cancel(processIdentifier) }) {
                registration.cancel()
            }
        }

        func cleanup(processIdentifier: ProcessIdentifier) {
            Self.attachments.withLock { $0.forget(processIdentifier) }
        }

        func shutdown() {}

        func removeRegistration(for fileDescriptor: FileDescriptor) {
            _ = Self.attachments.withLock { $0.detach(fileDescriptor.platformDescriptor) }
        }

        private static func attached(_ fileDescriptor: FileDescriptor) -> Kernel.Event.Registration? {
            attachments.withLock { $0[fileDescriptor.platformDescriptor] }
        }

        private static func events() throws(Errno) -> Kernel.Event.Actor {
            do throws(Kernel.Event.Failure) {
                return try Kernel.Event.Actor.shared()
            } catch {
                throw Errno(error)
            }
        }

        private static func attach(
            _ fileDescriptor: FileDescriptor,
            to processIdentifier: ProcessIdentifier,
            for interest: Kernel.Event.Interest,
            on events: isolated Kernel.Event.Actor
        ) throws(Errno) -> Kernel.Event.Registration {
            if let registration = attached(fileDescriptor) { return registration }
            let duplicate: FileDescriptor
            do {
                duplicate = try fileDescriptor.safeDuplicate()
            } catch {
                throw error as? Errno ?? .badFileDescriptor
            }
            do throws(Kernel.Event.Failure) {
                let registration = try events.register(Kernel.Descriptor(_rawValue: duplicate.platformDescriptor), for: interest)
                if attachments.withLock({ $0.attach(registration, as: fileDescriptor.platformDescriptor, to: processIdentifier) }) {
                    registration.cancel()
                }
                return registration
            } catch {
                throw Errno(error)
            }
        }
    }

    extension Kernel.Event.Registration {
        fileprivate func ready(for interest: Kernel.Event.Interest) async throws(Errno) -> Bool {
            do throws(Kernel.Event.Failure) {
                try await wait(for: interest)
                return true
            } catch .left(.cancelled) {
                return false
            } catch {
                throw Errno(error)
            }
        }
    }

    extension AsyncIO {
        static let shared = AsyncIO()

        // SAFETY: a descriptor is closed and a child's transfers are cancelled from synchronous code, where no actor can own the list.
        private static let attachments = Mutex(Attachments())
    }

#endif
