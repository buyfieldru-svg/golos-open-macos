import Foundation

@main
struct CoreTests {
    static func main() {
        var count = 0
        func check(_ name: String, _ condition: @autoclosure () -> Bool) {
            guard condition() else { fatalError("FAIL: \(name)") }
            count += 1
            print("PASS \(name)")
        }
        let key = String(repeating: "A", count: 32) // Synthetic, never a real key.
        check("key valid", CloudCore.validKey(key))
        check("key min valid", CloudCore.validKey(String(repeating: "x", count: 20)))
        check("key max valid", CloudCore.validKey(String(repeating: "x", count: 512)))
        for invalid in ["", "short", String(repeating:"x",count:513), key+" ", key+"\n",
                        key+"\r", key+"\t", key+"é", key+"\u{0000}", key+"\u{007F}"] {
            check("invalid key \(count)", !CloudCore.validKey(invalid))
        }
        var wav = Data(repeating: 0, count: 64)
        wav.replaceSubrange(0..<4, with: Data("RIFF".utf8))
        wav.replaceSubrange(8..<12, with: Data("WAVE".utf8))
        check("WAV accepted", CloudCore.validWAV(wav))
        check("short audio rejected", !CloudCore.validWAV(wav.prefix(43)))
        check("oversized audio rejected", !CloudCore.validWAV(Data(repeating: 0, count: CloudCore.maxAudioBytes+1)))
        var wrong = wav; wrong[0] = 0
        check("non-RIFF rejected", !CloudCore.validWAV(wrong))
        wrong = wav; wrong[8] = 0
        check("non-WAVE rejected", !CloudCore.validWAV(wrong))
        let boundary = "golos-test-boundary"
        let req: URLRequest
        switch CloudCore.request(audio: wav, key: key, model: .fast, boundary: boundary) {
        case .success(let request): req = request
        case .failure: fatalError("request rejected")
        }
        check("fixed HTTPS scheme", req.url?.scheme == "https")
        check("fixed official host", req.url?.host == "api.groq.com")
        check("fixed endpoint path", req.url?.path == "/openai/v1/audio/transcriptions")
        check("no URL query", req.url?.query == nil)
        check("POST only", req.httpMethod == "POST")
        check("synthetic bearer header", req.value(forHTTPHeaderField:"Authorization") == "Bearer "+key)
        check("multipart content type", req.value(forHTTPHeaderField:"Content-Type") == "multipart/form-data; boundary="+boundary)
        check("bounded timeout", req.timeoutInterval == 20)
        check("cache disabled", req.cachePolicy == .reloadIgnoringLocalCacheData)
        let body = req.httpBody!
        let textBody = String(decoding: body, as: UTF8.self)
        check("fast model", textBody.contains("whisper-large-v3-turbo"))
        check("RU language", textBody.contains("name=\"language\"\r\n\r\nru"))
        check("JSON response", textBody.contains("name=\"response_format\"\r\n\r\njson"))
        check("zero temperature", textBody.contains("name=\"temperature\"\r\n\r\n0"))
        check("constant filename", textBody.contains("filename=\"recording.wav\""))
        check("WAV mime", textBody.contains("Content-Type: audio/wav"))
        check("exact audio bytes", body.range(of:wav) != nil)
        check("boundary closing", textBody.hasSuffix("--"+boundary+"--\r\n"))
        check("no key in body", !textBody.contains(key))
        if case .success(let accurate) = CloudCore.request(audio:wav,key:key,model:.accurate,boundary:boundary) {
            check("accurate model", String(decoding:accurate.httpBody!,as:UTF8.self).contains("whisper-large-v3\r\n"))
        } else { fatalError("accurate request rejected") }
        for badBoundary in ["short","unsafe\r\nvalue", "unsafe space", String(repeating:"A",count:81), "unicode-ééé"] {
            if case .failure(.invalidAudio) = CloudCore.request(audio:wav,key:key,model:.fast,boundary:badBoundary) {check("boundary rejection \(count)",true)} else {fatalError("boundary accepted")}
        }
        var collision = wav; collision.append(Data(boundary.utf8))
        if case .failure(.invalidAudio) = CloudCore.request(audio:collision,key:key,model:.fast,boundary:boundary) {check("boundary collision rejected",true)} else {fatalError("collision accepted")}
        if case .failure(.notConfigured) = CloudCore.request(audio:wav,key:"",model:.fast,boundary:boundary) {check("missing key rejected",true)} else {fatalError("missing key accepted")}
        func json(_ text: String) -> Data { try! JSONSerialization.data(withJSONObject:["text":text]) }
        if case .success(let t) = CloudCore.transcript(status:200,data:json("  Привет, мир!  \n")) { check("Russian transcript preserved",t=="Привет, мир!") } else { fatalError("valid transcript rejected") }
        if case .success(let t) = CloudCore.transcript(status:200,data:json("команда\nвторая\tчасть\u{0000}")) {check("control and newlines flattened", t=="команда вторая часть")} else {fatalError("transcript rejected")}
        if case .success(let t) = CloudCore.transcript(status:200,data:json("emoji 🐝 и текст")) {check("Unicode preserved",t=="emoji 🐝 и текст")} else {fatalError("Unicode rejected")}
        for (status,error) in [(401,CloudFailure.authentication),(403,.authentication),(429,.rateLimit),(400,.service),(500,.service),(302,.service)] {
            if case .failure(let got) = CloudCore.transcript(status:status,data:json("secret provider error")) {check("status \(status) redacted",got==error)} else {fatalError("error passed as text")}
        }
        for bad in [Data(),Data("not JSON".utf8),Data("{\"text\":42}".utf8),json(" \n "),json(String(repeating:"a",count:20001)),Data(repeating:0,count:65537)] {
            if case .failure(.invalidResponse) = CloudCore.transcript(status:200,data:bad) {check("invalid response \(count)",true)} else {fatalError("invalid response accepted")}
        }
        check("focus same PID allowed",CloudCore.allowPaste(expectedPID:42,currentPID:42,secureInput:false))
        check("focus changed blocked",!CloudCore.allowPaste(expectedPID:42,currentPID:43,secureInput:false))
        check("missing focus blocked",!CloudCore.allowPaste(expectedPID:42,currentPID:nil,secureInput:false))
        check("secure input blocked",!CloudCore.allowPaste(expectedPID:42,currentPID:42,secureInput:true))
        check("invalid PID blocked",!CloudCore.allowPaste(expectedPID:0,currentPID:0,secureInput:false))
        var gate = SessionGate();let id=UUID(), other=UUID()
        check("disabled default",gate.phase == .disabled)
        check("cannot record before consent",!gate.start(id))
        check("cannot request before recording",!gate.request(id, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
        gate.enable();check("consent enables idle",gate.phase == .idle)
        check("start once",gate.start(id));check("second start refused",!gate.start(other))
        check("wrong UUID request refused",!gate.request(other, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
        check("correct UUID request one time",gate.request(id, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
        check("duplicate upload refused",!gate.request(id, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
        check("no overlapping recording",!gate.start(other))
        check("wrong UUID completion refused",!gate.complete(other))
        check("correct completion idle",gate.complete(id) && gate.phase == .idle)
        check("late completion refused",!gate.complete(id))
        check("start after completion",gate.start(other))
        gate.cancelRecording(id);check("wrong cancellation no effect",gate.phase == .recording(other))
        gate.cancelRecording(other);check("correct cancellation idle",gate.phase == .idle)
        check("start before disable",gate.start(id))
        gate.disable();check("disable cancels gate",gate.phase == .disabled)
        check("disabled refuses stale upload",!gate.request(id, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
        gate.enable();check("re-enable permits new session",gate.start(other))
        check("new request",gate.request(other, reason: .released, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true));gate.disable();check("late callback cannot insert",!gate.complete(other))
        // Release is the sole upload trigger. Cap, unexpected stop, focus loss
        // and cancellation never advance recording to requesting.
        for reason in [RecordingEnd.maximumDuration, .recorderStopped, .focusChanged, .cancelled] {
            var isolated = SessionGate(); isolated.enable(); let token = UUID()
            check("new record for denied reason", isolated.start(token))
            check("non-release reason rejects upload", !isolated.request(token, reason: reason, released: true, recorderWasRunning: true, cleanupSucceeded: true, focusStable: true))
            check("non-release cannot complete as request", !isolated.complete(token))
            isolated.cancelRecording(token)
            check("non-release cancels to idle", isolated.phase == .idle)
        }
        for flags in [(false,true,true),(true,false,true),(true,true,false)] {
            var isolated = SessionGate(); isolated.enable(); let token = UUID()
            check("blocked release setup",isolated.start(token))
            check("release requires actual release cleanup and focus",!isolated.request(token, reason:.released,released:flags.0,recorderWasRunning:true,cleanupSucceeded:flags.1,focusStable:flags.2))
            check("blocked stays recording, not upload",isolated.phase == .recording(token))
        }

        var stopped = SessionGate(); stopped.enable(); let stoppedID = UUID()
        check("unexpected recorder stop setup",stopped.start(stoppedID))
        check("genuine release after recorder stopped refuses upload",!stopped.request(stoppedID,reason:.released,released:true,recorderWasRunning:false,cleanupSucceeded:true,focusStable:true))
        check("stopped recorder cannot complete request",!stopped.complete(stoppedID))
        stopped.cancelRecording(stoppedID)
        check("normal quit blocked during pending cleanup",!CloudCore.mayTerminate(cleanupPending:true))
        check("normal quit allowed after cleanup",CloudCore.mayTerminate(cleanupPending:false))
        check("same editable exact AX target allowed",CloudCore.allowFocusedTarget(expectedPID:42,currentPID:42,sameProcessIdentity:true,sameWindow:true,sameElement:true,editable:true,secure:false))
        for flags in [(false,true,true,true,false),(true,false,true,true,false),(true,true,false,true,false),(true,true,true,false,false),(true,true,true,true,true)] {
            check("AX uncertainty fails closed \(count)",!CloudCore.allowFocusedTarget(expectedPID:42,currentPID:42,sameProcessIdentity:flags.0,sameWindow:flags.1,sameElement:flags.2,editable:flags.3,secure:flags.4))
        }
        check("AX different PID blocked",!CloudCore.allowFocusedTarget(expectedPID:42,currentPID:43,sameProcessIdentity:true,sameWindow:true,sameElement:true,editable:true,secure:false))

        let directory = TempIdentity(device:1,inode:2,owner:501,permissions:0o700,kind:.directory)
        let wave = TempIdentity(device:1,inode:3,owner:501,permissions:0o600,kind:.regular)
        check("owned directory exact identity",CloudCore.mayCleanDirectory(expected:directory,actual:directory))
        check("owned WAV exact identity",CloudCore.mayCleanWave(expected:wave,actual:wave,owner:501))
        for changed in [
            TempIdentity(device:9,inode:2,owner:501,permissions:0o700,kind:.directory),
            TempIdentity(device:1,inode:9,owner:501,permissions:0o700,kind:.directory),
            TempIdentity(device:1,inode:2,owner:9,permissions:0o700,kind:.directory),
            TempIdentity(device:1,inode:2,owner:501,permissions:0o755,kind:.directory),
            TempIdentity(device:1,inode:2,owner:501,permissions:0o700,kind:.other)] {
            check("foreign directory cannot be cleaned",!CloudCore.mayCleanDirectory(expected:directory,actual:changed))
        }
        check("wrong WAV owner blocked",!CloudCore.mayCleanWave(expected:wave,actual:wave,owner:502))
        check("WAV new inode blocked",!CloudCore.mayCleanWave(expected:wave,actual:TempIdentity(device:1,inode:9,owner:501,permissions:0o600,kind:.regular),owner:501))

        // Real local file tests, exclusively generated synthetic byte buffers.
        do {
            var owned = try OwnedRecording.create()
            defer { try? FileManager.default.removeItem(at: owned.directory) }
            check("actual private directory mode",owned.directoryIdentity.permissions == 0o700)
            try wav.write(to:owned.wav)
            try owned.rememberWave()
            let read = try owned.readBounded(); check("actual synthetic WAV read exact",read == wav)
            try owned.cleanup()
            check("actual cleanup removes owned directory",!FileManager.default.fileExists(atPath:owned.directory.path))
            try owned.cleanup()
            check("already removed retry is harmless",!FileManager.default.fileExists(atPath:owned.directory.path))
        } catch { fatalError("owned recording synthetic test failed") }
        do {
            var owned = try OwnedRecording.create()
            defer { try? FileManager.default.removeItem(at:owned.directory) }
            try wav.write(to:owned.wav);try owned.rememberWave()
            let foreign = owned.directory.appendingPathComponent("synthetic-foreign")
            try Data("foreign".utf8).write(to:foreign)
            do { try owned.cleanup(); fatalError("unexpected content removed") }
            catch { check("cleanup failure retains exact WAV and foreign entry",FileManager.default.fileExists(atPath:owned.wav.path) && FileManager.default.fileExists(atPath:foreign.path)) }
            try FileManager.default.removeItem(at:foreign)
            try owned.cleanup()
            check("owned cleanup retry works",!FileManager.default.fileExists(atPath:owned.directory.path))
        } catch { fatalError("cleanup retry test failed") }
        do {
            var owned = try OwnedRecording.create()
            defer { try? FileManager.default.removeItem(at:owned.directory) }
            try wav.write(to:owned.wav);try owned.rememberWave()
            let foreign = owned.directory.appendingPathComponent("synthetic-other")
            try Data("foreign".utf8).write(to:foreign)
            try FileManager.default.removeItem(at:owned.wav)
            try FileManager.default.moveItem(at:foreign,to:owned.wav)
            do { try owned.cleanup(); fatalError("foreign inode removed") }
            catch { let bytes = try Data(contentsOf:owned.wav); check("foreign replacement inode preserved",bytes==Data("foreign".utf8)) }
        } catch { fatalError("foreign inode test failed") }
        print("TOTAL \(count)")
    }
}

