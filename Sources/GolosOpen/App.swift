import Cocoa
import AVFoundation
import Carbon.HIToolbox

private let syntheticTag: Int64 = 0x474F4C4F53
private let tailSeconds = 0.7
private let maximumSeconds = 60.0

// Ephemeral, bounded response transport. Only CloudCore constructs the endpoint.
final class CloudTransport: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var body = Data()
    private var status = -1
    private var rejected: CloudFailure?
    private let completion: (Result<String, CloudFailure>) -> Void

    init(completion: @escaping (Result<String, CloudFailure>) -> Void) {
        self.completion = completion
    }

    func start(_ request: URLRequest) {
        guard request.url == CloudCore.endpoint else { completion(.failure(.invalidAudio)); return }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        rejected = .service
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard response.expectedContentLength <= Int64(CloudCore.maxResponseBytes) else {
            rejected = .invalidResponse
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard body.count + data.count <= CloudCore.maxResponseBytes else {
            rejected = .invalidResponse
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<String, CloudFailure>
        if let rejected = rejected { result = .failure(rejected) }
        else if let error = error as? URLError {
            result = .failure(error.code == .cancelled ? .cancelled : .connectivity)
        } else if error != nil { result = .failure(.connectivity) }
        else { result = CloudCore.transcript(status: status, data: body) }
        body.removeAll()
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async { [completion] in completion(result) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var enableItem: NSMenuItem!
    private var headerItem: NSMenuItem!
    private var hud: HUD!
    private var gate = SessionGate()
    private var key = ""      // Session only. Never on disk, clipboard or logs.
    private var model = SpeechModel.fast
    private var hotKey = hotKeys[0]
    private var modelItems: [NSMenuItem] = []
    private var hotItems: [NSMenuItem] = []
    private var monitorTokens: [Any] = []
    private var permissionTimer: Timer?
    private var meterTimer: Timer?
    private var setupID: UUID?
    private var recorder: AVAudioRecorder?
    private var ownedRecording: OwnedRecording?
    private var recordingID: UUID?
    private var startUptime: TimeInterval = 0
    private var held = false
    private var focusTarget: FocusTarget?
    private var focusObserver: AXObserver?
    private var focusTimer: Timer?
    private var workspaceToken: NSObjectProtocol?
    private var transport: CloudTransport?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        hud = HUD()
        let menu = NSMenu()
        headerItem = NSMenuItem(title: "Cloud dictation is off", action: nil, keyEquivalent: "")
        menu.addItem(headerItem)
        enableItem = NSMenuItem(title: "Enable cloud dictation…", action: #selector(toggleCloud), keyEquivalent: "")
        enableItem.target = self
        menu.addItem(enableItem)
        let keyItem = NSMenuItem(title: "Recording key", action: nil, keyEquivalent: "")
        let keys = NSMenu()
        for k in hotKeys {
            let item = NSMenuItem(title: k.title, action: #selector(chooseKey(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = k.id; item.state = k.id == hotKey.id ? .on : .off
            keys.addItem(item); hotItems.append(item)
        }
        keyItem.submenu = keys; menu.addItem(keyItem)
        let modelItem = NSMenuItem(title: "Transcription model", action: nil, keyEquivalent: "")
        let models = NSMenu()
        for m in SpeechModel.allCases {
            let item = NSMenuItem(title: m.rawValue, action: #selector(chooseModel(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = m.rawValue; item.state = m == model ? .on : .off
            models.addItem(item); modelItems.append(item)
        }
        modelItem.submenu = models; menu.addItem(modelItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        updateStatus()
        // No permission prompt, event monitor, microphone, API key read or network
        // request at startup. The user must explicitly enable a cloud session.
    }

    @objc private func toggleCloud() {
        if gate.phase != .disabled || setupID != nil { disable(); return }
        guard cleanupRecording() else { enableItem.title = "Retry temporary cleanup"; notice("Temporary audio cleanup failed; no recording or upload"); return }
        let dialog = NSAlert()
        dialog.messageText = "Enable cloud dictation?"
        dialog.informativeText = "Holding the selected modifier records audio and releasing it sends the recording to Groq for Russian speech transcription. Groq may charge or retain data under its own terms. Do not dictate sensitive information. Your own API key is kept only in memory until you disable or quit. Microphone and Accessibility permissions will be requested. No request is sent to verify the key."
        dialog.addButton(withTitle: "Enable for this session")
        dialog.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "Your Groq API key"
        dialog.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        dialog.window.initialFirstResponder = field
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let supplied = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.stringValue = ""
        guard CloudCore.validKey(supplied) else { notice("Invalid API key format"); return }
        key = supplied
        let id = UUID(); setupID = id
        enableItem.title = "Cancel setup"
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, self.setupID == id else { return }
                guard granted else { self.disable(); self.notice("Microphone permission denied"); return }
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                if AXIsProcessTrustedWithOptions(options) && self.installMonitors() {
                    self.finishEnable(id)
                } else {
                    self.headerItem.title = "Waiting for Accessibility permission"
                    self.permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                        guard let self = self, self.setupID == id else { timer.invalidate(); return }
                        if AXIsProcessTrusted() && self.installMonitors() { self.finishEnable(id) }
                    }
                }
            }
        }
    }

    private func finishEnable(_ id: UUID) {
        guard setupID == id else { return }
        permissionTimer?.invalidate(); permissionTimer = nil; setupID = nil
        gate.enable(); enableItem.title = "Disable cloud dictation"
        headerItem.title = "Hold \(hotKey.short) to dictate (RU)"
        updateStatus()
    }

    private func installMonitors() -> Bool {
        if !monitorTokens.isEmpty { return true }
        var registered: [Any] = []
        if let token = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in self?.handle(event) }) { registered.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in self?.handle(event); return event }) { registered.append(token) }
        if let token = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in self?.otherKey(event) }) { registered.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in self?.otherKey(event); return event }) { registered.append(token) }
        guard registered.count == 4 else { registered.forEach { NSEvent.removeMonitor($0) }; return false }
        monitorTokens = registered
        return true
    }

    private func disable() {
        setupID = nil; permissionTimer?.invalidate(); permissionTimer = nil
        gate.disable(); held = false; key = ""
        monitorTokens.forEach { NSEvent.removeMonitor($0) }; monitorTokens.removeAll()
        transport?.cancel(); transport = nil
        // Revocation cannot undo audio already sent to the provider.
        stopFocusObservation()
        let cleaned = cleanupRecording()
        hud?.hide()
        enableItem?.title = cleaned ? "Enable cloud dictation…" : "Retry temporary cleanup"
        headerItem?.title = cleaned ? "Cloud dictation is off" : "Cleanup outstanding — cloud off"
        updateStatus()
        if !cleaned { notice("Temporary audio cleanup failed; no recording or upload") }
    }

    @objc private func chooseKey(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let chosen = hotKeys.first(where: { $0.id == id }) else { return }
        if case .requesting = gate.phase { cancelForFocusDrift() } else { cancelRecording() }
        held = false; hotKey = chosen
        for x in hotItems { x.state = (x.representedObject as? String) == id ? .on : .off }
        if gate.phase != .disabled { headerItem.title = "Hold \(chosen.short) to dictate (RU)" }
    }
    @objc private func chooseModel(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let chosen = SpeechModel(rawValue: raw) else { return }
        model = chosen
        for x in modelItems { x.state = (x.representedObject as? String) == raw ? .on : .off }
    }

    private func handle(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != syntheticTag,
              gate.phase != .disabled else { return }
        guard event.keyCode == hotKey.keyCode else { if recorder != nil { cancelRecording() }; held = false; return }
        let down = (event.modifierFlags.rawValue & hotKey.mask) != 0
        if down && !held { held = true; startRecording() }
        else if !down && held {
            held = false
            guard let id = recordingID else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + tailSeconds) { [weak self] in
                guard let self = self, !self.held, self.recordingID == id else { return }
                self.stopRecording(id, reason: .released)
            }
        }
    }

    private func otherKey(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != syntheticTag else { return }
        // No keystroke content is collected. Any other physical key cancels the recording.
        if recorder != nil { cancelRecording() }
        else if case .requesting = gate.phase { cancelForFocusDrift() }
        held = false
    }

    private func beginFocusObservation(_ target: FocusTarget) -> Bool {
        guard target.matchesCurrent() else { return false }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, context in
            guard let context = context else { return }
            let owner = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            owner.cancelForFocusDrift()
        }
        guard AXObserverCreate(target.application.processIdentifier, callback, &observer) == .success,
              let observer = observer else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification]
        var registered: [String] = []
        for name in notifications {
            guard AXObserverAddNotification(observer, target.applicationElement, name as CFString, context) == .success else {
                for previous in registered { AXObserverRemoveNotification(observer, target.applicationElement, previous as CFString) }
                return false
            }
            registered.append(name)
        }
        focusTarget = target
        focusObserver = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        workspaceToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.cancelForFocusDrift() }
        focusTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let target = self.focusTarget else { return }
            if !target.matchesCurrent() { self.cancelForFocusDrift() }
        }
        return true
    }

    private func stopFocusObservation() {
        focusTimer?.invalidate(); focusTimer = nil
        if let token = workspaceToken { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        workspaceToken = nil
        if let observer = focusObserver, let target = focusTarget {
            AXObserverRemoveNotification(observer, target.applicationElement, kAXFocusedUIElementChangedNotification as CFString)
            AXObserverRemoveNotification(observer, target.applicationElement, kAXFocusedWindowChangedNotification as CFString)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        focusObserver = nil; focusTarget = nil
    }

    private func cancelForFocusDrift() {
        switch gate.phase {
        case .recording:
            held = false; cancelRecording()
            if gate.phase != .disabled { notice("Focus changed; recording cancelled") }
        case .requesting(let id):
            _ = gate.complete(id)
            transport?.cancel(); transport = nil; stopFocusObservation()
            updateStatus(); notice("Focus changed; result discarded")
        default: stopFocusObservation()
        }
    }

    private func startRecording() {
        guard gate.phase == .idle else { return }
        guard ownedRecording == nil else { disable(); return }
        guard let target = FocusTarget.capture() else { notice("Focused editable field is not safely available"); return }
        let id = UUID()
        guard gate.start(id) else { return }
        guard beginFocusObservation(target) else { gate.cancelRecording(id); notice("Focused field cannot be safely observed"); return }
        do {
            ownedRecording = try OwnedRecording.create()
            guard let url = ownedRecording?.wav else { throw CloudFailure.invalidAudio }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.prepareToRecord() else { throw CloudFailure.invalidAudio }
            try ownedRecording?.rememberWave()
            guard r.record(forDuration: maximumSeconds) else { throw CloudFailure.invalidAudio }
            recorder = r; recordingID = id; startUptime = ProcessInfo.processInfo.systemUptime
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self, self.recordingID == id, let r = self.recorder else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - self.startUptime
                if elapsed >= maximumSeconds || !r.isRecording {
                    self.held = false; self.cancelRecording()
                    if self.gate.phase != .disabled { self.notice("Recording limit or unexpected stop; no upload") }
                    return
                }
                r.updateMeters()
                let level = CGFloat(max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 45)))
                self.hud.recording(level: level, seconds: Int(elapsed))
            }
            updateStatus()
        } catch {
            gate.cancelRecording(id); stopFocusObservation()
            if !cleanupRecording() { disable(); return }
            notice("Recording could not start")
        }
    }

    @discardableResult
    private func cleanupRecording() -> Bool {
        recorder?.stop(); recorder = nil; recordingID = nil
        meterTimer?.invalidate(); meterTimer = nil
        guard var owned = ownedRecording else { return true }
        do {
            try owned.cleanup()
            ownedRecording = nil
            return true
        } catch {
            // Keep exact owned path and identity for a later cleanup retry.
            // The caller turns cloud off, blocks new recordings and reports the failure.
            ownedRecording = owned
            return false
        }
    }

    private func cancelRecording() {
        if case .recording(let id) = gate.phase { gate.cancelRecording(id) }
        stopFocusObservation()
        guard cleanupRecording() else { disable(); return }
        hud.hide(); updateStatus()
    }

    private func stopRecording(_ id: UUID, reason: RecordingEnd) {
        guard reason == .released, !held, recordingID == id, let r = recorder else { return }
        let recorderWasRunning = r.isRecording
        guard recorderWasRunning else { cancelRecording(); if gate.phase != .disabled { notice("Recorder stopped; no upload") }; return }
        r.stop()
        let elapsed = ProcessInfo.processInfo.systemUptime - startUptime
        let target = focusTarget
        let audio = try? ownedRecording?.readBounded()
        let removed = cleanupRecording()
        guard removed else { gate.cancelRecording(id); disable(); return }
        guard elapsed >= 0.4, elapsed < maximumSeconds, let audio = audio, let target = target,
              target.matchesCurrent() else { gate.cancelRecording(id); stopFocusObservation(); notice("No safe recording to upload"); return }
        let request: URLRequest
        switch CloudCore.request(audio: audio, key: key, model: model) {
        case .success(let value): request = value
        case .failure(let failure): gate.cancelRecording(id); stopFocusObservation(); notice(failure.rawValue); return
        }
        guard gate.request(id, reason: reason, released: !held, recorderWasRunning: recorderWasRunning, cleanupSucceeded: removed, focusStable: target.matchesCurrent()) else {
            gate.cancelRecording(id); stopFocusObservation(); notice("Recording cancelled; no upload"); return
        }
        hud.processing(); updateStatus()
        let job = CloudTransport { [weak self] result in
            guard let self = self, self.gate.complete(id) else { return }
            self.transport = nil; self.updateStatus()
            let stillFocused = target.matchesCurrent()
            self.stopFocusObservation()
            switch result {
            case .success(let text):
                if stillFocused && self.insert(text, into: target) { self.hud.hide() }
                else { self.notice("Target changed or secure input; text discarded") }
            case .failure(let failure):
                self.notice(failure.rawValue)
            }
        }
        transport = job; job.start(request)
    }

    // No clipboard read or write. No Return, Tab, shortcuts or shell execution.
    // Insert Unicode only into the same frontmost process as at recording start.
    private func insert(_ text: String, into target: FocusTarget) -> Bool {
        guard text.count <= 5000, target.matchesCurrent() else { return false }
        let pid = target.application.processIdentifier
        let source = CGEventSource(stateID: .privateState)
        for character in text {
            guard target.matchesCurrent() else { return false }
            var units = Array(String(character).utf16)
            guard !units.isEmpty, units.count <= 20,
                  let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
            down.flags = []; up.flags = []
            down.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
            up.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            down.postToPid(pid); up.postToPid(pid)
        }
        return true
    }

    private func notice(_ message: String) {
        hud.show(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, self.recorder == nil else { return }
            if case .requesting = self.gate.phase { return }
            self.hud.hide()
        }
    }

    private func updateStatus() {
        guard let button = statusItem?.button else { return }
        let image: String
        switch gate.phase {
        case .disabled: image = "mic.slash"
        case .idle: image = "mic"
        case .recording: image = "mic.fill"
        case .requesting: image = "ellipsis.circle"
        }
        button.image = NSImage(systemSymbolName: image, accessibilityDescription: "Golos Open")
        button.title = button.image == nil ? "Golos" : ""
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        disable()
        // A normal quit must not forget an owned recording that could not be
        // removed. The user can retry cleanup; forced termination remains possible.
        guard CloudCore.mayTerminate(cleanupPending: ownedRecording != nil) else {
            notice("Cleanup outstanding; retry before quitting")
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { disable() }
}

@main
struct GolosOpen {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

