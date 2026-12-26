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

    @Sendable
    func waitForProcessTermination(for processIdentifier: ProcessIdentifier) async throws(SubprocessError) {
        let uncancelled = Task { () -> Result<Void, Errno> in
            do throws(Errno) {
                return .success(try await processIdentifier.exited())
            } catch {
                return .failure(error)
            }
        }
        do throws(Errno) {
            try await uncancelled.value.get()
        } catch {
            throw .failedToMonitor(withUnderlyingError: error)
        }
    }

    func _setupMonitorSignalHandler() {
        _ = try? Kernel.Event.Actor.shared()
    }

    extension ProcessIdentifier {
        fileprivate func exited() async throws(Errno) {
            guard try !peekIfExited() else { return }
            do throws(Kernel.Event.Failure) {
                try await Kernel.Event.Actor.shared().wait(exit: ISO.`9945`.Kernel.Process.ID(value))
            } catch {
                guard try !peekIfExited() else { return }
                let failure = Errno(error)
                guard failure.rawValue == ENOSYS else { throw failure }
                try await polled()
            }
        }

        private func polled() async throws(Errno) {
            while try !peekIfExited() {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

#endif
