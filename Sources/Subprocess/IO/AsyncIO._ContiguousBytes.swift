#if os(Linux) || os(macOS)

    #if canImport(System)
        import System
    #else
        import SystemPackage
    #endif

    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #endif

    import Kernel
    import Kernel_Event
    import Thread_Event

    extension AsyncIO {
        protocol _ContiguousBytes {
            var count: Int { get }

            func withUnsafeBytes<ResultType>(
                _ body: (UnsafeRawBufferPointer) throws -> ResultType
            ) rethrows -> ResultType
        }

        static func queryPipeBufferSize(for fileDescriptor: FileDescriptor) -> Int {
            #if os(Linux)
                let pipeCapacityQuery: CInt = 1032
                let size = Int(fcntl(fileDescriptor.platformDescriptor, pipeCapacityQuery))
            #else
                var status = stat()
                let size = fstat(fileDescriptor.platformDescriptor, &status) == 0 ? Int(status.st_blksize) : 0
            #endif
            return size > 0 ? size : systemPageSize
        }
    }

    extension Array: AsyncIO._ContiguousBytes where Element == UInt8 {}

    extension FileDescriptor {
        func available(upTo length: Int) throws(Errno) -> [UInt8]? {
            var failure: Errno?
            let bytes = [UInt8](unsafeUninitializedCapacity: length) { buffer, count in
                do {
                    count = try read(into: UnsafeMutableRawBufferPointer(buffer))
                } catch {
                    failure = error as? Errno ?? .ioError
                }
            }
            switch failure {
            case nil: return bytes
            case .some(.resourceTemporarilyUnavailable): return nil
            case .some(let error): throw error
            }
        }

        func accept(_ bytes: borrowing RawSpan) throws(Errno) -> Int? {
            do {
                return try bytes.withUnsafeBytes { try write($0) }
            } catch {
                guard let error = error as? Errno else { throw .ioError }
                guard error == .resourceTemporarilyUnavailable else { throw error }
                return nil
            }
        }
    }

    extension Errno {
        init(_ failure: Kernel.Event.Failure) {
            switch failure {
            case .left(.cancelled): self = .canceled
            case .right(.platform(let code)): self = code.posix.map(Errno.init(rawValue:)) ?? .ioError
            case .right(.invalidDescriptor): self = .badFileDescriptor
            case .left, .right: self = .ioError
            }
        }
    }

#endif
