import Foundation
import Darwin

enum TempCleanupFailure: Error { case identity, removal, unexpectedContents }

// The directory is newly created, random, mode0700, in OS temporary storage.
// Cleanup does not recursively remove files: only our exact regular WAV and an
// empty directory, with recorded device/inode/owner/mode identity.
struct OwnedRecording {
    let directory: URL
    let directoryIdentity: TempIdentity
    let wav: URL
    var waveIdentity: TempIdentity?

    static func identity(_ url: URL) throws -> TempIdentity? {
        var st = stat()
        let result = url.path.withCString { Darwin.lstat($0, &st) }
        if result != 0 {
            if errno == ENOENT { return nil }
            throw TempCleanupFailure.identity
        }
        let type = st.st_mode & mode_t(S_IFMT)
        let kind: TempIdentity.Kind = type == mode_t(S_IFDIR) ? .directory :
            (type == mode_t(S_IFREG) ? .regular : .other)
        return TempIdentity(device: UInt64(bitPattern: Int64(st.st_dev)), inode: UInt64(st.st_ino),
                            owner: UInt32(st.st_uid), permissions: UInt16(st.st_mode & 0o777), kind: kind)
    }

    static func create() throws -> OwnedRecording {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GolosOpen-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        guard let id = try identity(directory), id.kind == .directory, id.permissions == 0o700,
              id.owner == getuid() else { throw TempCleanupFailure.identity }
        return OwnedRecording(directory: directory, directoryIdentity: id,
                              wav: directory.appendingPathComponent("recording.wav"), waveIdentity: nil)
    }

    mutating func rememberWave() throws {
        guard try OwnedRecording.identity(directory) == directoryIdentity,
              let id = try OwnedRecording.identity(wav), id.kind == .regular,
              id.owner == directoryIdentity.owner else { throw TempCleanupFailure.identity }
        waveIdentity = id
    }

    func readBounded() throws -> Data {
        guard try OwnedRecording.identity(directory) == directoryIdentity,
              let expected = waveIdentity, try OwnedRecording.identity(wav) == expected else { throw TempCleanupFailure.identity }
        let handle = try FileHandle(forReadingFrom: wav)
        defer { try? handle.close() }
        return try handle.read(upToCount: CloudCore.maxAudioBytes + 1) ?? Data()
    }

    // On failure the caller retains this object for retry; never forget an
    // unremoved recording. No upload or new recording while cleanup is pending.
    mutating func cleanup() throws {
        guard let actual = try OwnedRecording.identity(directory) else { return }
        guard CloudCore.mayCleanDirectory(expected: directoryIdentity, actual: actual) else { throw TempCleanupFailure.identity }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        guard names.allSatisfy({ $0 == "recording.wav" }) else { throw TempCleanupFailure.unexpectedContents }
        if names.contains("recording.wav") {
            // Recorder prepare can fail after creating its WAV. Remember the
            // regular owned inode if it exists in this exact private directory.
            if waveIdentity == nil { try rememberWave() }
            guard let expected = waveIdentity,
                  let observed = try OwnedRecording.identity(wav),
                  CloudCore.mayCleanWave(expected: expected, actual: observed, owner: directoryIdentity.owner),
                  try OwnedRecording.identity(directory) == directoryIdentity else { throw TempCleanupFailure.identity }
            guard wav.path.withCString({ Darwin.unlink($0) }) == 0 else { throw TempCleanupFailure.removal }
        }
        guard try OwnedRecording.identity(directory) == directoryIdentity,
              directory.path.withCString({ Darwin.rmdir($0) }) == 0 else { throw TempCleanupFailure.removal }
    }
}

