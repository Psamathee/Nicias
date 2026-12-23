import AppKit

let arguments = CommandLine.arguments
if let idx = arguments.firstIndex(of: "--import-nicias") {
    let paths = Array(arguments.dropFirst(idx + 1))
    exit(WorkflowImportCLI.run(paths: paths))
}
if arguments.contains("--self-test") {
    SelfTest.run(online: arguments.contains("--online"))
    exit(SelfTest.failures == 0 ? 0 : 1)
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
