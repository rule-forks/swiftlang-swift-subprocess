#if os(Linux) || os(macOS)

    import Kernel
    import Kernel_Event
    import Thread_Event

    extension AsyncIO {
        struct Attachments {
            private var registrations: [PlatformFileDescriptor: Kernel.Event.Registration] = [:]
            private var owners: [PlatformFileDescriptor: ProcessIdentifier] = [:]
            private var cancelled: Set<ProcessIdentifier> = []
        }
    }

    extension AsyncIO.Attachments {
        subscript(descriptor: PlatformFileDescriptor) -> Kernel.Event.Registration? { registrations[descriptor] }

        mutating func attach(
            _ registration: Kernel.Event.Registration,
            as descriptor: PlatformFileDescriptor,
            to process: ProcessIdentifier
        ) -> Bool {
            registrations[descriptor] = registration
            owners[descriptor] = process
            return cancelled.contains(process)
        }

        mutating func detach(_ descriptor: PlatformFileDescriptor) -> Kernel.Event.Registration? {
            owners[descriptor] = nil
            return registrations.removeValue(forKey: descriptor)
        }

        mutating func cancel(_ process: ProcessIdentifier) -> [Kernel.Event.Registration] {
            cancelled.insert(process)
            return owners.compactMap { $0.value == process ? registrations[$0.key] : nil }
        }

        mutating func forget(_ process: ProcessIdentifier) {
            cancelled.remove(process)
        }
    }

#endif
