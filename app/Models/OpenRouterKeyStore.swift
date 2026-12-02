import Darwin
import Foundation

/// Stores the API key in a user-private file, separate from settings and logs.
enum OpenRouterKeyStore {
    private static var defaultURL: URL {
        DiaryEnvironment.diaryHome.appendingPathComponent("key")
    }

    static func load(from url: URL = defaultURL) throws -> String? {
        guard let data = try snapshot(from: url, requirePrivate: true) else { return nil }
        guard let key = String(data: data, encoding: .utf8), !key.isEmpty,
              !key.contains("\n"), !key.contains("\r") else {
            throw SettingsError.message("The saved OpenRouter key could not be read. Save it again in Settings.")
        }
        return key
    }

    /// Capture the previous bytes for rollback, including a malformed or overly readable file.
    static func snapshot(from url: URL = defaultURL, requirePrivate: Bool = false) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw SettingsError.message("Could not read the saved OpenRouter key. Check file permissions in .bitacora.")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), (!requirePrivate || (info.st_mode & 0o077) == 0) else {
            throw SettingsError.message("The saved OpenRouter key file must be owned by your account and private. Check its permissions.")
        }
        return try handle.readToEnd() ?? Data()
    }

    static func save(_ value: String, to url: URL = defaultURL) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains("\n"), !key.contains("\r") else {
            throw SettingsError.message("Enter a valid OpenRouter API key.")
        }
        try restore(Data(key.utf8), to: url)
    }

    /// Restores raw previous bytes privately if a settings transaction fails.
    static func restore(_ data: Data, to url: URL = defaultURL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(".openrouter-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SettingsError.message("Could not save the OpenRouter key.") }
        defer { close(fd); unlink(temporary.path) }
        let written = data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return bytes.isEmpty }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
        guard written, fchmod(fd, 0o600) == 0, fsync(fd) == 0,
              rename(temporary.path, url.path) == 0 else {
            throw SettingsError.message("Could not save the OpenRouter key.")
        }
    }

    static func delete(from url: URL = defaultURL) throws {
        guard unlink(url.path) == 0 || errno == ENOENT else {
            throw SettingsError.message("Could not remove the saved OpenRouter key.")
        }
    }
}
