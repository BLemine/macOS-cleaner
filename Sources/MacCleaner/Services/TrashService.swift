import CoreServices
import Foundation

protocol TrashServicing: Sendable {
    func trashItem(at url: URL) async throws
}

struct TrashService: TrashServicing {
    func trashItem(at url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            var resultingItemURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingItemURL)
        }.value
    }

    /// Whether a failed move was caused by filesystem or privacy permissions rather than, for example, a missing item.
    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        switch nsError.domain {
        case NSCocoaErrorDomain where nsError.code == NSFileWriteNoPermissionError || nsError.code == NSFileReadNoPermissionError:
            return true
        case NSPOSIXErrorDomain where nsError.code == Int(EACCES) || nsError.code == Int(EPERM):
            return true
        default:
            break
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }
}

// MARK: - Finder-mediated Trash

enum FinderTrashError: LocalizedError, Equatable {
    case automationDenied
    case userCancelled
    case finderTimedOut
    case finderFailed(code: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .automationDenied:
            return "MacCleaner is not allowed to control Finder. Allow it in System Settings → Privacy & Security → Automation, or move the item to Trash in Finder."
        case .userCancelled:
            return "Administrator authorization was cancelled."
        case .finderTimedOut:
            return "Finder did not respond in time. Try again, or move the item to Trash in Finder."
        case .finderFailed(let code, let message):
            return "Finder could not move the item to Trash (\(message ?? "error \(code)"))."
        }
    }

    static func from(code: Int, message: String?) -> FinderTrashError {
        switch code {
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent):
            return .automationDenied
        case Int(userCanceledErr):
            return .userCancelled
        case Int(errAETimeout):
            return .finderTimedOut
        default:
            return .finderFailed(code: code, message: message)
        }
    }
}

/// Asks Finder to move an item to Trash with an Apple Event. Finder presents its own administrator
/// authorization when the item is not writable by the current user, and "Put Back" keeps working.
/// MacCleaner never receives or handles the password.
struct FinderTrashService: TrashServicing {
    /// Leaves time for the user to read and answer Finder's password prompt.
    var timeout: TimeInterval = 600

    func trashItem(at url: URL) async throws {
        let timeout = timeout
        try await Task.detached(priority: .userInitiated) {
            let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kAECoreSuite),
                eventID: AEEventID(kAEDelete),
                targetDescriptor: finder,
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
            event.setParam(NSAppleEventDescriptor(fileURL: url.standardizedFileURL), forKeyword: keyDirectObject)

            let reply: NSAppleEventDescriptor
            do {
                reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
            } catch {
                let nsError = error as NSError
                throw FinderTrashError.from(code: nsError.code, message: nsError.localizedDescription)
            }

            if let code = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, code != 0 {
                let message = reply.paramDescriptor(forKeyword: keyErrorString)?.stringValue
                throw FinderTrashError.from(code: Int(code), message: message)
            }
        }.value
    }
}

// MARK: - Preflight access

enum TrashAccess: Equatable, Sendable {
    /// The current user can move the item without additional authorization.
    case direct
    /// Moving the item needs administrator authorization, for example a root-owned app bundle.
    case requiresAdministrator
    /// Nothing exists at the path any more.
    case unavailable
}

protocol TrashAccessChecking: Sendable {
    func access(forItemAt url: URL) -> TrashAccess
}

/// Best-effort preflight based on POSIX permissions. It cannot see privacy protections such as
/// App Management, so cleanup must still handle permission errors at runtime.
struct FileSystemTrashAccessChecker: TrashAccessChecking {
    func access(forItemAt url: URL) -> TrashAccess {
        let fileManager = FileManager.default
        let path = url.standardizedFileURL.path
        guard let attributes = try? fileManager.attributesOfItem(atPath: path) else {
            return .unavailable
        }

        // Moving an item needs write access to its parent directory.
        let parentPath = url.standardizedFileURL.deletingLastPathComponent().path
        guard fileManager.isWritableFile(atPath: parentPath) else {
            return .requiresAdministrator
        }

        // In a sticky directory only the item's or directory's owner may move it.
        let userID = Int(getuid())
        if let parentAttributes = try? fileManager.attributesOfItem(atPath: parentPath),
           let parentMode = (parentAttributes[.posixPermissions] as? NSNumber)?.intValue,
           parentMode & Int(S_ISVTX) != 0 {
            let owner = (attributes[.ownerAccountID] as? NSNumber)?.intValue
            let parentOwner = (parentAttributes[.ownerAccountID] as? NSNumber)?.intValue
            if owner != userID && parentOwner != userID {
                return .requiresAdministrator
            }
        }

        // Moving a directory to a different parent also rewrites its ".." entry, which needs
        // write access to the directory itself. Root-owned app bundles fail this check.
        if attributes[.type] as? FileAttributeType == .typeDirectory,
           !fileManager.isWritableFile(atPath: path) {
            return .requiresAdministrator
        }

        return .direct
    }
}
