import Foundation
import Darwin

/// A process-lifetime advisory lock. Never unlink the file: competing launches must
/// always lock the same inode, including after a crash or an atomic app replacement.
final class SingleInstanceOwnership {
    private let descriptor: Int32
    let acquired: Bool

    init(url: URL) throws {
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            descriptor = fd
            acquired = true
        } else {
            let code = errno
            close(fd)
            guard code == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            descriptor = -1
            acquired = false
        }
    }

    deinit {
        if descriptor >= 0 { close(descriptor) }
    }
}
