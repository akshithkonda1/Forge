import Foundation

/// The product promise Akshith locked, and its one opt-in exception.
/// User-facing health privacy copy uses `healthStaysOnDevice` verbatim.
/// Typography stays with the caller.
public enum ForgePrivacyCopy: Sendable {
    /// The promise, word for word.
    public static let healthPromise =
        "Health data always stays on device, never goes to a server."

    /// The one exception: the departure copy "Export and delete" can upload.
    /// It is sealed on the iPhone with a passphrase that never leaves it, so
    /// Forge's servers hold only ciphertext, for up to 30 days.
    public static let departureCopyException =
        "The one exception is the encrypted departure copy you choose to make when you leave. It's sealed on this iPhone first, so Forge can't read it."

    /// What every user-facing health privacy line says: the promise, then the exception.
    public static let healthStaysOnDevice = healthPromise + " " + departureCopyException
}
