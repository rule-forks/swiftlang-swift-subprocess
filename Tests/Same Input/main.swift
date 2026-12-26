#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

signal(SIGPIPE, SIG_IGN)

Same(
    make: { random in Talk(&random) },
    show: { talk in "\(talk)" },
    causes: [
        ("a line break after a cut-off character", { talk in talk.mended })
    ],
    operations: [
        ("lines", { talk in try talk.lines() }),
        ("bytes", { talk in try talk.bytes() }),
        ("dialogue", { talk in try talk.dialogue() }),
        ("ending", { talk in try talk.ending() }),
    ]
).run()
