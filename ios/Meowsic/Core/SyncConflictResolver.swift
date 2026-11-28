import Foundation

/// Pure conflict resolution and ordering rules matching SYNC_CONTRACT.md (v1)
/// across Android (SyncConflictResolver.kt), PC (storage.js), and iOS.
enum SyncConflictResolver {
    static let schemaVersion: Int = 1

    /// Rule 1: Larger `editedAt` wins; equal `editedAt` breaks ties by larger `deviceId` lexicographically.
    static func shouldAcceptRemote(
        localEditedAt: Int64,
        localDeviceId: String,
        remoteEditedAt: Int64,
        remoteDeviceId: String
    ) -> Bool {
        if remoteEditedAt != localEditedAt {
            return remoteEditedAt > localEditedAt
        }
        return remoteDeviceId > localDeviceId
    }

    /// Rule 2: Midpoint floating-point position calculation for playlist track ordering.
    static func computeInsertPosition(prevPos: Double?, nextPos: Double?) -> Double {
        switch (prevPos, nextPos) {
        case (nil, nil):
            return 1000.0
        case (nil, let next?):
            return next > 0.0 ? next / 2.0 : next - 1000.0
        case (let prev?, nil):
            return prev + 1000.0
        case (let prev?, let next?):
            return (prev + next) / 2.0
        }
    }

    /// Contract & firestore.rules only allow "youtube" and "soundcloud".
    static func toContractSource(_ source: MusicSource) -> String? {
        switch source {
        case .youtube: return "youtube"
        case .soundcloud: return "soundcloud"
        case .tiktok, .local: return nil
        }
    }

    static func fromContractSource(_ raw: String) -> MusicSource? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "youtube": return .youtube
        case "soundcloud": return .soundcloud
        default: return nil
        }
    }

    static func buildFavoriteDocId(source: MusicSource, sourceId: String) -> String? {
        guard let contractSource = toContractSource(source) else { return nil }
        let safeSourceId = sourceId
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
        guard !safeSourceId.isEmpty else { return nil }
        return "\(contractSource)_\(safeSourceId)"
    }
}
