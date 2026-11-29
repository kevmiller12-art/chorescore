import Foundation

/// Stable error codes from blueprint section 23.
public enum ChoreScoreError: Error, Equatable, Sendable, LocalizedError {
    case unauthenticated
    case forbidden(String)
    case notFound
    case validation(String)
    /// The record changed since the client last read it. Refresh and try again.
    case conflict(String)
    case insufficientPoints(available: Int, needed: Int)
    case expired
    case rateLimited

    public var code: String {
        switch self {
        case .unauthenticated: return "UNAUTHENTICATED"
        case .forbidden: return "FORBIDDEN"
        case .notFound: return "NOT_FOUND"
        case .validation: return "VALIDATION"
        case .conflict: return "CONFLICT"
        case .insufficientPoints: return "INSUFFICIENT_POINTS"
        case .expired: return "EXPIRED"
        case .rateLimited: return "RATE_LIMITED"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unauthenticated: return "Please sign in again."
        case .forbidden(let why): return why
        case .notFound: return "We couldn't find that. It may have been removed."
        case .validation(let why): return why
        case .conflict(let why): return why
        case .insufficientPoints(let available, let needed):
            return "You need \(needed - available) more points for this one. Keep going."
        case .expired: return "That link has expired."
        case .rateLimited: return "Slow down a moment and try again."
        }
    }
}
