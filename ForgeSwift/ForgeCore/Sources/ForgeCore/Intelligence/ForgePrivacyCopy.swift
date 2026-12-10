import Foundation

/// The product promise Akshith locked, and its one opt-in exception.
/// User-facing health privacy copy uses `healthStaysOnDevice` verbatim.
/// Typography stays with the caller.
public enum ForgePrivacyCopy: Sendable {
    /// The promise, word for word.
    public static let healthPromise =
        "Health data always stays on device, never goes to a server."

    /// The one exception: the 30-day context-file link "Delete local data"
    /// can make. The file is encrypted on the iPhone and the key stays in the
    /// link, so Forge's servers hold only a copy they can't read.
    public static let contextLinkException =
        "The one exception is a context-file link you choose to make. It's encrypted on this iPhone first, so Forge can't read it."

    /// What every user-facing health privacy line says: the promise, then the exception.
    public static let healthStaysOnDevice = healthPromise + " " + contextLinkException
}
