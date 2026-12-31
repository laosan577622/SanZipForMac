import CryptoKit
import Foundation

public struct FileHashes: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let bytes: Int64
    public let results: [(algorithm: String, digest: String)]

    public func matchingAlgorithm(_ reference: String) -> String? {
        let input = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return results.first { $0.digest == input }?.algorithm
    }

    public static func calculate(_ url: URL, progress: @escaping ProgressHandler = { _ in }) async throws -> Self {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]
        let before = try url.resourceValues(forKeys: keys)
        guard before.isRegularFile == true else { throw ArchiveError.message("请选择一个普通文件计算哈希。") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var sha256 = SHA256(), sha512 = SHA512(), sha1 = Insecure.SHA1(), md5 = Insecure.MD5()
        var read: Int64 = 0
        var last = -1
        let size = Int64(before.fileSize ?? 0)
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            sha256.update(data: chunk)
            sha512.update(data: chunk)
            sha1.update(data: chunk)
            md5.update(data: chunk)
            read += Int64(chunk.count)
            let percent = min(99, Int(100 * Double(read) / Double(max(1, size))))
            if percent != last { progress(Double(percent) / 100); last = percent }
        }
        try Task.checkCancellation()
        let after = try URL(fileURLWithPath: url.path).resourceValues(forKeys: keys)
        guard read == size, before.fileSize == after.fileSize, before.contentModificationDate == after.contentModificationDate,
              before.fileResourceIdentifier?.isEqual(after.fileResourceIdentifier) != false else {
            throw ArchiveError.message("计算期间文件已变化，请重新校验。")
        }
        func hex<D: Digest>(_ digest: D) -> String {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        progress(1)
        return Self(name: url.lastPathComponent, bytes: read, results: [
            ("SHA-256", hex(sha256.finalize())), ("SHA-512", hex(sha512.finalize())),
            ("SHA-1", hex(sha1.finalize())), ("MD5", hex(md5.finalize()))
        ])
    }
}
