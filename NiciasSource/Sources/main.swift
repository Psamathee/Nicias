import AppKit

let arguments = CommandLine.arguments
if let idx = arguments.firstIndex(of: "--import-nicias") {
    let paths = Array(arguments.dropFirst(idx + 1))
    exit(await WorkflowImportCLI.run(paths: paths))
}
if arguments.contains("--self-test") {
    await SelfTest.run(online: arguments.contains("--online"))
    exit(SelfTest.failures == 0 ? 0 : 1)
}

@MainActor
func launchApplication() {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    application.delegate = appDelegate
    application.setActivationPolicy(.accessory)
    withExtendedLifetime(appDelegate) { application.run() }
}

launchApplication()
