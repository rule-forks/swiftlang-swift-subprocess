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

    @_spi(Syscall) import Kernel
    import Kernel_Event
    import Thread_Event

    @Sendable
    func waitForProcessTermination(for processIdentifier: ProcessIdentifier) async throws(SubprocessError) {
        do throws(Errno) {
            try await withTaskCancellationShield { () async throws(Errno) in
                try await processIdentifier.exited()
            }
        } catch {
            throw .failedToMonitor(withUnderlyingError: error)
        }
    }

    func _setupMonitorSignalHandler() {
        _ = try? Kernel.Event.Actor.shared()
    }

    extension ProcessIdentifier {
        fileprivate func exited() async throws(Errno) {
            if processDescriptor == .invalidDescriptor {
                guard try !peekIfExited() else { return }
            }
            do throws(Kernel.Event.Failure) {
                try await awaitExit(on: Kernel.Event.Actor.shared())
            } catch {
                guard try !peekIfExited() else { return }
                let failure = Errno(error)
                guard failure.rawValue == ENOSYS else { throw failure }
                try await polled()
            }
        }

        private func awaitExit(on events: Kernel.Event.Actor) async throws(Kernel.Event.Failure) {
            #if os(Linux)
                if processDescriptor != .invalidDescriptor {
                    let process = Kernel.Descriptor(_rawValue: processDescriptor)
                    do throws(Kernel.Event.Failure) {
                        try await events.wait(exit: process)
                    } catch {
                        _ = process.take()
                        throw error
                    }
                    _ = process.take()
                    return
                }
            #endif
            try await events.wait(exit: ISO.`9945`.Kernel.Process.ID(value))
        }

        private func polled() async throws(Errno) {
            while try !peekIfExited() {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

#endif
