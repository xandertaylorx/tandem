import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    if !DevTools.run(Array(CommandLine.arguments.dropFirst()), delegate) { app.delegate = delegate }
    withExtendedLifetime(delegate) { app.run() }
}
