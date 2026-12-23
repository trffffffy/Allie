import AppKit

signal(SIGPIPE, SIG_IGN) // writing to a media helper that just exited must not kill us

// Called from a coding agent's hook: pass the news to the running Allie and leave.
if AgentHook.runIfRequested() { exit(0) }

if MainActor.assumeIsolated({ Snapshot.runIfRequested() }) { exit(0) }

if MainActor.assumeIsolated({ OnboardingSnapshot.runIfRequested() }) { exit(0) }

// Bring settings and files forward from the previous app identities, once.
Migration.toAllie()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
