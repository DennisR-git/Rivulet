// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

extension JellyfinProvider {

    /// Movies and episodes: their audio tracks, 50 per request. Shows: their next unwatched episode
    /// (`Shows/NextUp`), six at a time; a show NextUp leaves out (never started, or all watched)
    /// is judged by its first regular episode.
    func audioLanguageAvailability(_ language: String, for items: [MediaItem]) async -> [MediaItemRef: Bool] {
        let fields = URLQueryItem(name: "fields", value: "MediaSources")
        @Sendable func answer(_ dto: JFItem) -> Bool? {
            let audio = (dto.mediaSources ?? []).flatMap { $0.mediaStreams ?? [] }.filter { $0.type == "Audio" }
            guard !audio.isEmpty else { return nil }
            return audio.contains { TrackLanguage.normalize($0.language) == language }
        }
        var out: [MediaItemRef: Bool] = [:]

        let direct = items.filter { $0.kind != .show }
        for start in stride(from: 0, to: direct.count, by: 50) {
            let chunk = direct[start..<min(start + 50, direct.count)]
            let ids = URLQueryItem(name: "ids", value: chunk.map(\.ref.itemID).joined(separator: ","))
            guard let result: JFQueryResult = try? await client.get("Items", [ids, fields]) else { continue }
            for dto in result.items ?? [] {
                guard let item = chunk.first(where: { $0.ref.itemID == dto.id }), let has = answer(dto) else { continue }
                out[item.ref] = has
            }
        }

        let shows = items.filter { $0.kind == .show }
        let client = client
        await withTaskGroup(of: (MediaItemRef, Bool?).self) { group in
            var next = shows.makeIterator()
            func add() {
                guard let show = next.next() else { return }
                group.addTask {
                    let series = URLQueryItem(name: "seriesId", value: show.ref.itemID)
                    let limit = URLQueryItem(name: "limit", value: "1")
                    guard let result: JFQueryResult = try? await client.get("Shows/NextUp", [series, limit, fields])
                    else { return (show.ref, nil) }
                    if let episode = result.items?.first { return (show.ref, answer(episode)) }
                    // NextUp can be empty for a series never started: read its first episodes instead.
                    let first = URLQueryItem(name: "limit", value: "5")
                    guard let all: JFQueryResult = try? await client.get("Shows/\(show.ref.itemID)/Episodes", [first, fields])
                    else { return (show.ref, nil) }
                    let episodes = all.items ?? []
                    guard let episode = episodes.first(where: { $0.parentIndexNumber != 0 }) ?? episodes.first
                    else { return (show.ref, nil) }
                    return (show.ref, answer(episode))
                }
            }
            for _ in 0..<6 { add() }
            while let (ref, has) = await group.next() {
                if let has { out[ref] = has }
                add()
            }
        }
        return out
    }
}
