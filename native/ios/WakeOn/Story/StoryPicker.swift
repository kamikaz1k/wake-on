import Accelerate
import Foundation

/// One photo as the storybook sees it: what iOS already knows about it, and what Vision found on
/// the phone. No picture data; that stays in the photo library. Saved between scans, which take
/// long to redo: anything added here must be optional, or the saved photos can't be read.
struct StoryPhoto: Codable, Equatable, Identifiable {
    /// The photo library's local identifier.
    var id: String
    var date: Date
    var modified: Date?
    var latitude: Double?
    var longitude: Double?
    var favorite = false
    var faces = 0
    /// The best face's capture quality (sharp, lit, eyes open), 0…1.
    var faceQuality = 0.0
    /// Vision's overall look of the photo, -1…1; 0 when iOS can't tell (before iOS 18).
    var look = 0.0
    /// Vision thinks it's a receipt, a document or a snap of something to remember.
    var utility = false
    var pet = false
    /// Vision's feature print (32-bit floats), for telling near-duplicates apart.
    var print: Data?
}

/// Chooses the year's photos: groups them into moments, scores them, and takes the best few of
/// each month, spread over different moments. Plain rules, so they can be tested and tuned.
enum StoryPicker {
    static let perMonth = 5
    /// Candidates kept for a month: the picks and what can be swapped in.
    static let keep = 40
    /// A pause this long, or a move this far, starts a new moment.
    static let momentGap: TimeInterval = 3 * 3600
    static let momentMetres = 2000.0
    /// Feature prints closer than this are the same shot taken again: reframed shots measured
    /// 0.18–0.45, different photos 0.65 and up (2026-12-18).
    static let duplicateDistance = 0.5

    struct Month: Equatable, Identifiable {
        /// The first instant of the month.
        var start: Date
        /// Best first. The first `perMonth` are the picks; the rest stand by for swaps.
        var candidates: [StoryPhoto]
        /// Photos from this month that were good enough to consider.
        var total: Int
        var id: Date { start }
        var picks: [StoryPhoto] { candidates.prefix(StoryPicker.perMonth).sorted { $0.date < $1.date } }
        func contains(_ photo: StoryPhoto) -> Bool {
            Calendar.current.isDate(photo.date, equalTo: start, toGranularity: .month)
        }
    }

    /// The twelve months ending with the one `now` is in: in December, January to December.
    static func months(endingAt now: Date, calendar: Calendar = .current) -> [Date] {
        let this = calendar.dateInterval(of: .month, for: now)!.start
        return (0..<12).reversed().map { calendar.date(byAdding: .month, value: -$0, to: this)! }
    }

    /// `rejected`: photos the user swapped out. `chosen`: photos the user picked themselves.
    static func year(_ photos: [StoryPhoto], now: Date, rejected: Set<String> = [], chosen: Set<String> = [],
                     calendar: Calendar = .current) -> [Month] {
        let byMonth = Dictionary(grouping: photos) { calendar.dateInterval(of: .month, for: $0.date)!.start }
        return months(endingAt: now, calendar: calendar).map {
            month($0, photos: byMonth[$0] ?? [], rejected: rejected, chosen: chosen)
        }
    }

    static func month(_ start: Date, photos: [StoryPhoto], rejected: Set<String>, chosen: Set<String>) -> Month {
        let photos = photos.filter { !$0.utility || chosen.contains($0.id) }
        return Month(start: start, candidates: ranked(photos, rejected: rejected, chosen: chosen), total: photos.count)
    }

    /// Photos taken together: close in time, and in place when both know theirs.
    static func moments(_ photos: [StoryPhoto]) -> [[StoryPhoto]] {
        var moments: [[StoryPhoto]] = []
        for photo in photos.sorted(by: { $0.date < $1.date }) {
            if let last = moments.last?.last, photo.date.timeIntervalSince(last.date) < momentGap,
               (metres(last, photo) ?? 0) < momentMetres {
                moments[moments.count - 1].append(photo)
            } else {
                moments.append([photo])
            }
        }
        return moments
    }

    /// Best first: the best of every moment, then every moment's second best, and so on, leaving
    /// out near-duplicates of what's already chosen. Rejected photos are ranked too and taken out
    /// at the end, so a swap brings in the next in line and never the rejected photo's twin.
    /// What the user chose comes first, whatever its score.
    static func ranked(_ photos: [StoryPhoto], rejected: Set<String> = [], chosen mine: Set<String> = []) -> [StoryPhoto] {
        var rounds: [[(photo: StoryPhoto, score: Double)]] = []
        for moment in moments(photos) {
            // Many photos of one thing means it mattered.
            let bonus = min(0.3, 0.06 * log2(Double(moment.count)))
            var kept: [StoryPhoto] = []
            for photo in moment.sorted(by: { ($0.score, $1.id) > ($1.score, $0.id) })
            where !kept.contains(where: { isDuplicate($0, photo) }) {
                if rounds.count == kept.count { rounds.append([]) }
                rounds[kept.count].append((photo, photo.score + bonus))
                kept.append(photo)
            }
        }
        var chosen = photos.filter { mine.contains($0.id) }.sorted { $0.date < $1.date }
        let keep = keep + photos.filter { rejected.contains($0.id) }.count
        for next in rounds.flatMap({ $0.sorted { ($0.score, $1.photo.id) > ($1.score, $0.photo.id) } }) where chosen.count < keep {
            // The same shot can come back on another day (saved again, or the same view).
            if !mine.contains(next.photo.id), !chosen.contains(where: { (distance($0.print, next.photo.print) ?? .infinity) < duplicateDistance }) {
                chosen.append(next.photo)
            }
        }
        return chosen.filter { mine.contains($0.id) || !rejected.contains($0.id) }
    }

    static func isDuplicate(_ a: StoryPhoto, _ b: StoryPhoto) -> Bool {
        if let d = distance(a.print, b.print) { return d < duplicateDistance }
        // Without prints: taken within seconds of each other.
        return abs(a.date.timeIntervalSince(b.date)) < 10
    }

    /// How different two feature prints are (Euclidean, as Vision measures it).
    static func distance(_ a: Data?, _ b: Data?) -> Double? {
        guard let a, let b, !a.isEmpty, a.count == b.count, a.count % 4 == 0 else { return nil }
        func floats(_ data: Data) -> [Float] {
            [Float](unsafeUninitializedCapacity: data.count / 4) { buffer, count in
                count = data.copyBytes(to: buffer) / 4
            }
        }
        return Double(vDSP.distanceSquared(floats(a), floats(b)).squareRoot())
    }

    private static func metres(_ a: StoryPhoto, _ b: StoryPhoto) -> Double? {
        guard let la = a.latitude, let oa = a.longitude, let lb = b.latitude, let ob = b.longitude else { return nil }
        let y = (lb - la) * 111_320, x = (ob - oa) * 111_320 * cos(la * .pi / 180)
        return hypot(x, y)
    }
}

extension StoryPhoto {
    /// For a family story: people first, then pets, then how good the photo looks. A favourite
    /// beats nearly everything, as the user already chose it.
    var score: Double {
        var s = look
        if favorite { s += 0.8 }
        switch faces {
        case 0: break
        case 1...5: s += 0.35 + 0.35 * faceQuality
        default: s += 0.1 // a crowd
        }
        if pet { s += 0.2 }
        return s
    }
}
