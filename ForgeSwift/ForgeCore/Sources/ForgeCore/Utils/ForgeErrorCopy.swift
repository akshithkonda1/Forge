import Foundation

/// A plain sentence for a system error: what happened and what to do.
/// `error.localizedDescription` reads like "The operation couldn't be
/// completed. (NSURLErrorDomain error -1009.)", so screens show this instead
/// and keep the raw error in logs. Unrecognised errors get the caller's
/// `fallback`, which says what failed in that screen's own words.
public enum ForgeErrorCopy {
    public static let offline = "No connection right now. Check your internet and try again."
    public static let timedOut = "That took too long. Try again in a moment."
    public static let outOfSpace = "Your iPhone is out of storage. Free up some space and try again."

    public static func message(for error: Error, fallback: String) -> String {
        let ns = error as NSError
        switch (ns.domain, ns.code) {
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            return timedOut
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet),
             (NSURLErrorDomain, NSURLErrorNetworkConnectionLost),
             (NSURLErrorDomain, NSURLErrorCannotFindHost),
             (NSURLErrorDomain, NSURLErrorCannotConnectToHost),
             (NSURLErrorDomain, NSURLErrorDataNotAllowed):
            return offline
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
             (NSPOSIXErrorDomain, Int(ENOSPC)):
            return outOfSpace
        default:
            return fallback
        }
    }
}
