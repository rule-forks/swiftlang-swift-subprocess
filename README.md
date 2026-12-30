# swiftlang-swift-subprocess

A fork of [swiftlang/swift-subprocess](https://github.com/swiftlang/swift-subprocess) 1.0.3: its API over rule.codes' packages. Not affiliated with swiftlang.

The original is the work of swiftlang, under the Apache 2.0 licence, and is available at the link above. Its code in this fork keeps that licence and its notice (`LICENSE-APACHE`). rule.codes' own code is under the AGPL 3.0 only, so the package as a whole is under the AGPL 3.0 (`LICENSE`), or under the [commercial licence](https://rule.codes/licence), which is not on sale yet.

The API of [swift-subprocess](https://github.com/swiftlang/swift-subprocess) 1.0.3, over rule.codes' [thread](https://github.com/rule-codes/thread) and [stream](https://github.com/rule-codes/stream).

Code that is written against the original builds against this one when its manifest changes the lines below. The module is still `Subprocess`, and the original's own tests pass against it, unchanged.

| The original's part | What gives it here |
|---|---|
| Reading a child's output and writing its input, on Linux and macOS | the event loop of rule.codes' thread (`Kernel.Event.Actor`): one loop for the whole process, on epoll or kqueue |
| Waiting for a child to end, on Linux and macOS | the same loop, on a process descriptor on Linux and a kqueue filter on macOS |
| `strings()` over UTF-8 | `Stream.Parts` of rule.codes' stream |
| `strings()` over another encoding | the original's code: `Stream.Parts` splits bytes, and a separator of UTF-16 may only begin at a whole code unit |
| `FilePath`, `FileDescriptor` and `Errno`, off Apple's platforms | the module `SystemPackage` of the fork [swift-system](https://github.com/rule-forks/swift-system) |
| Starting a child, its options, its errors, ending it in steps, and all of Windows | the original's code, see below |

```swift
// The original
.package(url: "https://github.com/swiftlang/swift-subprocess", from: "1.0.3")
.product(name: "Subprocess", package: "swift-subprocess")

// This fork
.package(url: "https://github.com/rule-forks/swiftlang-swift-subprocess", branch: "main")
.product(name: "Subprocess", package: "swiftlang-swift-subprocess")
```

On Apple platforms the manifest also declares at least version 27 of macOS, because this package does:

```swift
platforms: [.macOS("27.0")]
```

Where another dependency still takes the original, the root package also sets a mirror, and SwiftPM fetches this fork in its place:

```sh
swift package config set-mirror --original https://github.com/swiftlang/swift-subprocess --mirror https://github.com/rule-forks/swiftlang-swift-subprocess
swift package config set-mirror --original https://github.com/swiftlang/swift-subprocess.git --mirror https://github.com/rule-forks/swiftlang-swift-subprocess
```

A scratch package on Linux with Swift 6.4.4 proved these lines on 26 December 2026, beside a dependency that takes the original from version 1.0.3. On Apple platforms a mirror helps only where that dependency declares version 27 too: SwiftPM refuses a package that depends on one with a higher minimum version than its own.

A package that also names Apple's swift-system names the fork of it instead, `https://github.com/rule-forks/swift-system`, so that both use one `FilePath`.

Name the branch `main`: there are no version tags until rule.codes' packages have theirs. It builds with Swift 6.4 and is checked on Linux and macOS. The code for Windows is the original's and is not checked here. The original also builds for Android, FreeBSD and OpenBSD; this fork does not, because the packages of rule.codes beneath it do not.

Writing to a child that has closed its input is an error. In the original the signal `SIGPIPE` ends the whole program first, unless the program ignores that signal itself; here the first write to a child gives `SIGPIPE` a handler that does nothing, unless the program has set its own. `Fork Tests` holds a test of it.

The folder `Tests/Same Input` gives the fork and the original the same input, made from a seed, and compares what comes out. Where a child's output passes its limit while a large input is still being written, `run` throws either the error for the limit or the one for the broken pipe, whichever comes first, in the original as well; the comparison takes the two as one answer there.

No rule.codes package depends on this one.

## What differs from swiftlang/swift-subprocess

- input `a line break after a cut-off character`: where the bytes of a child are not valid UTF-8 and a character is cut off right before a line break, the original takes the line break into the damaged character and joins two lines. Here the line ends there, as the Unicode Standard asks (section 3.9: a damaged sequence never takes in the byte that begins the next character).

## What is kept from swiftlang/swift-subprocess

- `Sources/Subprocess/API.swift`: the `run` functions are the API, and join the parts above
- `Sources/Subprocess/Buffer.swift`: the original's type for a piece of output
- `Sources/Subprocess/Configuration.swift`: the API's types for a program, its arguments and its environment, which keep raw bytes and print themselves as the original does
- `Sources/Subprocess/Error.swift`: the original's errors, with its messages
- `Sources/Subprocess/Execution.swift`: the API of a running child
- `Sources/Subprocess/IO/AsyncIO+Windows.swift`: reading and writing on Windows, where the API shows handles that `Process` of rule.codes keeps to itself
- `Sources/Subprocess/IO/Input.swift`: the API's kinds of input
- `Sources/Subprocess/IO/Output.swift`: the API's kinds of output
- `Sources/Subprocess/Platforms/Subprocess+Darwin.swift`: the options for macOS, one of which hands the caller the raw attributes of `posix_spawn`
- `Sources/Subprocess/Platforms/Subprocess+Spawn.swift`: starting a child. `Process.Spawn` of rule.codes does not hand out the raw attributes of `posix_spawn`, on purpose, and one way of starting serves every option
- `Sources/Subprocess/Platforms/Subprocess+Unix.swift`: signals, looking up a program, and reaping, over the C library
- `Sources/Subprocess/Platforms/Subprocess+Windows.swift`: starting a child on Windows, where a caller changes the raw start information
- `Sources/Subprocess/Result.swift`: the API's result
- `Sources/Subprocess/Span+Subprocess.swift`: a view of an array's bytes
- `Sources/Subprocess/SubprocessFoundation`: input and output as Foundation's `Data`
- `Sources/Subprocess/Teardown.swift`: ending a child in steps: `Process.Spawn.Ending` of rule.codes belongs to its own way of starting
- `Sources/Subprocess/Thread.swift`: the thread on which a child is started
- `Sources/_SubprocessCShims`: the C calls of the original's way of starting, which its tests call too

## Notice

The names, tests, documentation and the code marked above as the original's are Apple's and the Swift project authors', under the Apache 2.0 licence with Runtime Library Exception in `LICENSE-APACHE`. Each file that comes from the upstream keeps its header, and a changed one says so.

## License

- rule.codes' own code: the AGPL 3.0 only (`LICENSE`), or the [commercial licence](https://rule.codes/licence), which is not on sale yet.
- The original's code: the Apache 2.0 licence (`LICENSE-APACHE`).
