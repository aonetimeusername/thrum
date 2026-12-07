import AppKit

// Command-line checks (--probe, --selftest, ...) run without any UI; otherwise start the menu bar app.
if let code = CLI.run(CommandLine.arguments) {
    Log.flush()
    exit(code)
}
ThrumApp.main()
