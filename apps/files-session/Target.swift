import Darwin
import Foundation

/// A path can survive replacement. Keep the parent and the directory entry
/// as separate lifetimes, including the birth time when the volume offers it.
struct Node: Equatable, Sendable, Codable {
    let device: Int32
    let inode: UInt64
    let seconds, nanos: Int
    let kind: UInt16

    init(_ path: String) throws {
        var info = stat()
        guard !path.utf8.contains(0), lstat(path, &info) == 0 else {
            if errno == EACCES || errno == EPERM { throw FileIssue.permission }
            throw FileIssue.invalidTarget
        }
        device = info.st_dev
        inode = info.st_ino
        seconds = info.st_birthtimespec.tv_sec
        nanos = info.st_birthtimespec.tv_nsec
        kind = info.st_mode & S_IFMT
    }
}

package struct FileTarget: Sendable {
    package let parent: String
    package let name: String?
    let directory: Node
    let file: Node?

    package init(_ url: URL, reveal: Bool? = nil) throws {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              !url.path.utf8.contains(0), url.path.hasPrefix("/"), url.path.utf8.count < PATH_MAX,
              url.user == nil, url.password == nil, url.port == nil,
              !url.absoluteString.lowercased().contains("%00") else { throw FileIssue.invalidTarget }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let browse = reveal.map { !$0 } ?? isFolder
        let folder = browse ? url : url.deletingLastPathComponent()
        parent = try PrivateStore.canonical(folder.path)
        directory = try Node(parent)
        guard directory.kind == S_IFDIR else { throw FileIssue.invalidTarget }
        guard access(parent, R_OK | X_OK) == 0 else { throw FileIssue.permission }
        if browse {
            name = nil
            file = nil
        } else {
            let leaf = url.lastPathComponent
            guard leaf != ".", leaf != "..", !leaf.contains("/"), !leaf.isEmpty,
                  !leaf.utf8.contains(0), leaf.utf8.count <= 512 else { throw FileIssue.invalidTarget }
            name = leaf
            file = try Node(Self.join(parent, leaf))
        }
    }

    static func join(_ folder: String, _ name: String) -> String {
        (folder == "/" ? "/" : folder + "/") + name
    }

    package func current() -> Bool {
        guard (try? Node(parent)) == directory else { return false }
        guard let name, let file else { return true }
        return (try? Node(Self.join(parent, name))) == file
    }

    func check() throws {
        guard current() else { throw FileIssue.changedTarget }
    }
}
