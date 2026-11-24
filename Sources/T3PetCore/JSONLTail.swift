import Darwin
import Foundation

struct TailState: Codable {
    let offset, inode, size: UInt64

    func follows(_ previous: TailState) -> Bool {
        inode == previous.inode && size >= previous.size && size >= previous.offset
    }
}

enum JSONLTail {
    static func readNewLines(url: URL, state: TailState?) throws -> (lines: [Data], newState: TailState) {
        let file = try openLog(url)
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { throw POSIXError(.EIO) }
        let observed = TailState(offset: 0, inode: info.st_ino, size: UInt64(info.st_size))
        let offset = state.flatMap { observed.follows($0) ? $0.offset : nil } ?? 0
        guard observed.size > offset else { return ([], TailState(offset: offset, inode: observed.inode, size: observed.size)) }
        try file.seek(toOffset: offset)
        let data = try file.read(upToCount: Int(observed.size - offset)) ?? Data()
        let end = data.lastIndex(of: 0x0a).map { $0 + 1 } ?? 0
        let lines = data[..<end].split(separator: 0x0a).map { Data($0.last == 0x0d ? $0.dropLast() : $0) }
        return (lines, TailState(offset: offset + UInt64(end), inode: observed.inode, size: observed.size))
    }
}

func openLog(_ url: URL) throws -> FileHandle {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
        close(descriptor)
        throw POSIXError(.EINVAL)
    }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
}

package struct LogFile {
    let url: URL
    let inode, size: UInt64
    let modifiedAt: Date
}

package func recentJSONLFiles(in root: URL, now: Date, recursive: Bool = true) -> [LogFile] {
    let cutoff = now - 8 * 86_400
    let options: FileManager.DirectoryEnumerationOptions = recursive ? .skipsHiddenFiles : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
    guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                       options: options) else { return [] }
    return entries.compactMap { entry in
        guard let url = entry as? URL, url.pathExtension == "jsonl" else { return nil }
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let stamp = info.st_mtimespec
        let modifiedAt = Date(timeIntervalSince1970: Double(stamp.tv_sec) + Double(stamp.tv_nsec) / 1_000_000_000)
        guard modifiedAt >= cutoff else { return nil }
        return LogFile(url: url, inode: info.st_ino, size: UInt64(info.st_size), modifiedAt: modifiedAt)
    }
}
