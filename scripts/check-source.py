#!/usr/bin/env python3
"""Offline source-package checks. No provider calls, microphone or app launch."""
from pathlib import Path
import plistlib
import re

root = Path(__file__).resolve().parent.parent
allow = {
    ".gitignore", "LICENSE", "README.md", "RELEASE-STATUS.md", "SECURITY.md",
    "Resources/Info.plist", "Sources/GolosOpen/Core.swift",
    "Sources/GolosOpen/HUD.swift", "Sources/GolosOpen/App.swift",
    "Sources/GolosOpen/FocusGuard.swift", "Sources/GolosOpen/OwnedRecording.swift",
    "Tests/CoreTests.swift", "scripts/build.sh", "scripts/test.sh",
    "scripts/check-source.py",
}
checks = []
def check(name, condition):
    checks.append((name, bool(condition)))
    print(("PASS " if condition else "FAIL ") + name)
actual = set()
for path in root.rglob("*"):
    rel = path.relative_to(root)
    if rel.parts[0] in {".git", ".build"}:
        continue
    if path.is_file() or path.is_symlink():
        actual.add(str(rel))
check("allowlisted source tree only", actual == allow)
for name in sorted(allow):
    path = root / name
    check("regular UTF-8 " + name, path.is_file() and not path.is_symlink())
    path.read_text(encoding="utf-8")
app = (root/"Sources/GolosOpen/App.swift").read_text()
core = (root/"Sources/GolosOpen/Core.swift").read_text()
hud = (root/"Sources/GolosOpen/HUD.swift").read_text()
tests = (root/"Tests/CoreTests.swift").read_text()
readme = (root/"README.md").read_text()
focus = (root/"Sources/GolosOpen/FocusGuard.swift").read_text()
owned = (root/"Sources/GolosOpen/OwnedRecording.swift").read_text()
allcode = app + core + hud + focus + owned
check("no private home pathname", "/Users/" not in allcode)
check("no original app data directory", "Application Support/Golos" not in allcode)
check("no key file", not any(x in allcode for x in ("groqkey.txt", "apikey.txt")))
check("no plaintext key persistence", "saveSecret" not in allcode and "write(toFile" not in allcode)
check("no log file", ".log" not in allcode and "func log(" not in allcode)
check("no clipboard access", "NSPasteboard" not in allcode)
check("no Anthropic endpoint", "api.anthropic.com" not in allcode)
check("no local third-party CLI invocation", "Process()" not in allcode and "whisper-cli" not in allcode)
check("no automatic key check", "checkGroqKey" not in allcode and "/v1/models" not in allcode)
check("one official endpoint", core.count("https://api.groq.com/openai/v1/audio/transcriptions") == 1)
check("no credential-like literal", not re.search(r"(?:gsk_|sk-ant-|sk-[A-Za-z0-9]{10})[A-Za-z0-9_-]{15,}", allcode))
check("no private email", not re.search(r"[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}", allcode))
check("session-only secret", 'private var key = ""' in app and 'key = ""' in app)
check("secure key entry", "NSSecureTextField" in app and 'field.stringValue = ""' in app)
check("cloud disabled by default", "var phase = Phase.disabled" in core)
launch = app.split("func applicationDidFinishLaunching",1)[1].split("@objc private func toggleCloud",1)[0]
check("launch has no permission calls", "requestAccess(" not in launch and "AXIsProcessTrustedWithOptions" not in launch)
check("launch has no provider calls", "dataTask(" not in launch and "job.start(" not in launch)
check("explicit opt-in dialog", "Enable for this session" in app and "Do not dictate sensitive information" in app)
check("explicit cancel", 'dialog.addButton(withTitle: "Cancel")' in app)
check("microphone after opt-in", app.index("guard dialog.runModal()") < app.index("AVCaptureDevice.requestAccess"))
check("monitor after accessibility", "AXIsProcessTrustedWithOptions" in app and "self.installMonitors()" in app)
check("disable removes all monitors", "monitorTokens.forEach { NSEvent.removeMonitor($0) }" in app)
check("secure input guards", focus.count("IsSecureEventInputEnabled()") >= 2)
check("focus process and AX identity guarded", "current.application.launchDate == application.launchDate" in focus and "current.application.bundleIdentifier == application.bundleIdentifier" in focus and "CFEqual(window, current.window)" in focus and "CFEqual(element, current.element)" in focus)
check("focus guard before cloud request", app.index('notice("No safe recording to upload")') < app.index("CloudCore.request(audio:"))
check("focus guard while insertion", "guard target.matchesCurrent()" in app and "postToPid(pid)" in app)
check("no explicit Return or clipboard shortcut", "virtualKey: 0" in app and "virtualKey: 36" not in app and "virtualKey: 9" not in app)
check("synthetic events tagged", "eventSourceUserData" in app and "syntheticTag" in app)
check("record count bounded", "maximumSeconds = 60.0" in app and "record(forDuration: maximumSeconds)" in app)
check("monotonic elapsed", "ProcessInfo.processInfo.systemUptime" in app)
check("private unique recording directory", '"GolosOpen-" + UUID().uuidString' in owned and ".posixPermissions: 0o700" in owned)
check("bounded audio read", "read(upToCount: CloudCore.maxAudioBytes + 1)" in owned)
check("cleanup before upload", app.index("let removed = cleanupRecording()") < app.index("CloudCore.request(audio:"))
check("cleanup error blocks upload", "Temporary audio cleanup failed; no recording or upload" in app and "guard removed else" in app)
check("bounded WAV", "maxAudioBytes = 2_100_000" in core and "validWAV(audio)" in core)
check("constant multipart file name", 'filename=\\"recording.wav\\"' in core)
check("no key in multipart fields", 'field("key"' not in core)
check("fixed language documented", 'field("language", "ru")' in core and "Russian" in readme)
check("bounded responses", "maxResponseBytes = 65_536" in core and "body.count + data.count <= CloudCore.maxResponseBytes" in app)
check("redirect denied", "completionHandler(nil)" in app)
check("ephemeral network", "URLSessionConfiguration.ephemeral" in app and "config.httpCookieStorage = nil" in app and "config.urlCache = nil" in app)
check("bounded network time", "timeoutIntervalForRequest = 20" in app and "timeoutIntervalForResource = 25" in app)
check("no raw provider error output", "error.localizedDescription" not in app and "print(" not in allcode)
check("only one data task creation", app.count("session.dataTask(with: request)") == 1)
check("cancel active transport", "transport?.cancel()" in app)
check("stale callback blocked", "self.gate.complete(id)" in app and "phase == .requesting(id)" in core)
check("record only idle", "guard phase == .idle" in core)
check("request only matching recording", "guard phase == .recording(id)" in core)
check("no multiline auto insertion", ".whitespacesAndNewlines.union(.controlCharacters)" in core)
check("release only upload condition", "reason == .released, released, recorderWasRunning, cleanupSucceeded, focusStable" in core)
check("release checks recorder still running", "let recorderWasRunning = r.isRecording" in app and "guard recorderWasRunning else" in app)
check("normal quit retains pending owned cleanup", "applicationShouldTerminate" in app and ".terminateCancel" in app and "mayTerminate(cleanupPending: ownedRecording != nil)" in app)
check("cap and unexpected recorder stop cancel", 'notice("Recording limit or unexpected stop; no upload")' in app and "self.cancelRecording()" in app)
check("AX focused role restricted", "role == kAXTextFieldRole || role == kAXTextAreaRole" in focus)
check("AX secure role blocked", "subrole != kAXSecureTextFieldSubrole" in focus)
check("AX editable capability without value read", "AXUIElementIsAttributeSettable" in focus and "stringAttribute(element, kAXValueAttribute)" not in focus)
check("focus notifications and periodic guard", "kAXFocusedUIElementChangedNotification" in app and "kAXFocusedWindowChangedNotification" in app and "focusTimer" in app)
check("workspace activation cancellation", "NSWorkspace.didActivateApplicationNotification" in app and "cancelForFocusDrift" in app)
check("cleanup retains exact owned identity", "ownedRecording = owned" in app and "Retry temporary cleanup" in app)
check("no recursive delete in app or owned cleanup", "removeItem(at:" not in app and "removeItem(at:" not in owned)
check("cleanup only exact regular file and empty dir", "Darwin.unlink" in owned and "Darwin.rmdir" in owned and "mayCleanWave" in owned)
check("cleanup rejects unexpected entries", "names.allSatisfy" in owned)

check("bounded insertion", "text.count <= 5000" in app)
check("synthetic test does not use network", "URLSession" not in tests and "CloudTransport" not in tests)
check("synthetic key", 'String(repeating: "A", count: 32)' in tests)
check("document no free promise", "не обещает бесплатное использование" in readme)
check("document provider processing", "Groq получает аудио" in readme and "may process/store" in readme)
check("document no binary parity", "does not replace" in readme and "exact reproduction" in readme)
check("document old app features excluded", "Claude" in readme and "local Whisper" in readme and "remote-desktop-specific" in readme)
p = plistlib.loads((root/"Resources/Info.plist").read_bytes())
check("distinct bundle", p["CFBundleIdentifier"] == "org.golosopen.dictation")
check("accessory app", p["LSUIElement"] is True)
check("microphone disclosure", "sent to Groq" in p["NSMicrophoneUsageDescription"])
check("macOS minimum", p["LSMinimumSystemVersion"] == "12.0")
check("build doesn't install or launch", "no install or launch performed" in (root/"scripts/build.sh").read_text())
check("standard MIT draft", "MIT License" in (root/"LICENSE").read_text() and "buyfieldru-svg" in (root/"LICENSE").read_text())
print(f"TOTAL {sum(v for _,v in checks)}/{len(checks)}")
assert all(v for _,v in checks)

