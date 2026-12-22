import Foundation

public struct CaptureError: LocalizedError {
    public let errorDescription: String?
    public init(_ description: String) { errorDescription = description }
}
