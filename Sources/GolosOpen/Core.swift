import Foundation

enum SpeechModel: String, CaseIterable {
    case accurate = "whisper-large-v3"
    case fast = "whisper-large-v3-turbo"
}

enum CloudFailure: String, Error {
    case notConfigured = "Cloud is not enabled"
    case invalidAudio = "Audio could not be prepared"
    case authentication = "Check your Groq API key"
    case rateLimit = "Groq rate limit reached"
    case service = "Groq request failed"
    case connectivity = "Network request failed"
    case invalidResponse = "No usable transcript returned"
    case cancelled = "Cancelled"
}

struct TempIdentity: Equatable {
    enum Kind: Equatable { case directory, regular, other }
    let device: UInt64
    let inode: UInt64
    let owner: UInt32
    let permissions: UInt16
    let kind: Kind
}

enum RecordingEnd: Equatable { case released, maximumDuration, recorderStopped, focusChanged, cancelled }

enum CloudCore {
    static let endpoint = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!
    static let maxAudioBytes = 2_100_000
    static let maxResponseBytes = 65_536
    static let maxTranscriptCharacters = 20_000

    static func validKey(_ key: String) -> Bool {
        let b = Array(key.utf8)
        return (20...512).contains(b.count) && b.allSatisfy { (33...126).contains($0) }
    }

    // A bounded RIFF/WAVE payload, not an arbitrary file or URL supplied to the API.
    static func validWAV(_ audio: Data) -> Bool {
        guard audio.count >= 44, audio.count <= maxAudioBytes else { return false }
        return audio.prefix(4) == Data("RIFF".utf8) &&
            audio.subdata(in: 8..<12) == Data("WAVE".utf8)
    }

    static func request(audio: Data, key: String, model: SpeechModel,
                        boundary: String = "golos-" + UUID().uuidString) -> Result<URLRequest, CloudFailure> {
        guard validKey(key) else { return .failure(.notConfigured) }
        guard validWAV(audio), (8...80).contains(boundary.utf8.count),
              boundary.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || $0 == 45 }),
              audio.range(of: Data(boundary.utf8)) == nil else { return .failure(.invalidAudio) }
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model.rawValue)
        field("language", "ru")
        field("response_format", "json")
        field("temperature", "0")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return .success(request)
    }

    static func transcript(status: Int, data: Data) -> Result<String, CloudFailure> {
        if status == 401 || status == 403 { return .failure(.authentication) }
        if status == 429 { return .failure(.rateLimit) }
        guard status == 200 else { return .failure(.service) }
        guard data.count <= maxResponseBytes,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["text"] as? String,
              raw.count <= maxTranscriptCharacters else { return .failure(.invalidResponse) }
        // Never synthesize a Return key or paste a multi-line command. Keep text,
        // turn whitespace/control boundaries into spaces, and do not invent words.
        let text = raw.components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty else { return .failure(.invalidResponse) }
        return .success(text)
    }

    static func allowPaste(expectedPID: Int32, currentPID: Int32?, secureInput: Bool) -> Bool {
        expectedPID > 0 && currentPID == expectedPID && !secureInput
    }

    static func allowFocusedTarget(expectedPID: Int32, currentPID: Int32?,
                                   sameProcessIdentity: Bool, sameWindow: Bool, sameElement: Bool,
                                   editable: Bool, secure: Bool) -> Bool {
        allowPaste(expectedPID: expectedPID, currentPID: currentPID, secureInput: secure)
            && sameProcessIdentity && sameWindow && sameElement && editable
    }

    static func mayCleanDirectory(expected: TempIdentity, actual: TempIdentity) -> Bool {
        expected.kind == .directory && expected.permissions == 0o700 && expected == actual
    }

    static func mayCleanWave(expected: TempIdentity, actual: TempIdentity, owner: UInt32) -> Bool {
        expected.kind == .regular && expected.owner == owner && expected == actual
    }

    static func mayTerminate(cleanupPending: Bool) -> Bool { !cleanupPending }
}

struct SessionGate {
    enum Phase: Equatable { case disabled, idle, recording(UUID), requesting(UUID) }
    private(set) var phase = Phase.disabled
    mutating func enable() { if phase == .disabled { phase = .idle } }
    mutating func disable() { phase = .disabled }
    mutating func start(_ id: UUID) -> Bool {
        guard phase == .idle else { return false }
        phase = .recording(id)
        return true
    }
    mutating func request(_ id: UUID, reason: RecordingEnd, released: Bool, recorderWasRunning: Bool, cleanupSucceeded: Bool, focusStable: Bool) -> Bool {
        guard phase == .recording(id), reason == .released, released, recorderWasRunning, cleanupSucceeded, focusStable else { return false }
        phase = .requesting(id)
        return true
    }
    mutating func cancelRecording(_ id: UUID) {
        if phase == .recording(id) { phase = .idle }
    }
    mutating func complete(_ id: UUID) -> Bool {
        guard phase == .requesting(id) else { return false }
        phase = .idle
        return true
    }
}

