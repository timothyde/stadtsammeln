import Foundation

// Abbilder der Sichten und RPC-Antworten. Schlüssel kommen in snake_case vom
// Server und werden beim Dekodieren umgewandelt. Fast alles ist optional, damit
// eine neue Spalte oder ein null die App nicht stolpern lässt.

struct Profile: Decodable, Equatable {
  let userId: UUID
  let pseudonym: String?
  let rankingConsent: Bool?
  let role: String?
  let isAdmin: Bool?
  let ageConfirmedAt: Date?
  let consentAt: Date?
}

/// Die Zahlen einer Challenge, so wie sie in `challenge.rules` stehen.
struct Rules: Decodable, Equatable {
  let minTileSeconds: Int?
  let sendIntervalSeconds: Int?
  let roundMin: Int?
  let bagsMax: Double?
  let bagsHintMin: Double?
  let photoRequired: Bool?
  let durationSeconds: Int?
  let potStart: Double?
  let potStep: Double?
  let potInterval: Int?
  let potMax: Double?
  let fadeStrong: Int?
  let fadeOpen: Int?
  let teamWindow: Int?
  let teamChangesMax: Int?
  let publicTeamMin: Int?
  let tileEdgeM: Double?
  let visibility: String?
}

struct MyChallenge: Decodable, Identifiable, Equatable {
  let id: UUID
  let name: String
  let template: String?
  let status: String
  let startsAt: Date
  let endsAt: Date
  let timezone: String?
  let visibility: String?
  let inviteCode: String?
  let lat: Double
  let lon: Double
  let radiusM: Int
  let rules: Rules?
  let isCreator: Bool?
  let teamId: UUID?
  let teamName: String?
  let teamIsOpen: Bool?
  let teamColorKey: String?
  let teamColor: String?
  let teamColorPale: String?
  let teamCode: String?
  let teamRole: String?
  let joinedAt: Date?
  let playableTiles: Int?
  let municipality: String?
}

/// Was der Erststart über eine Challenge zeigt (game.challenge_card): ohne Kacheln und Orte.
struct ChallengeCard: Decodable, Identifiable, Equatable {
  let id: UUID
  let name: String
  let municipality: String?
  let status: String
  let visibility: String?
  let startsAt: Date
  let endsAt: Date
  let timezone: String?
  let radiusM: Int?
  let members: Int?
  let teams: Int?
  let playableTiles: Int?
  let caredTiles: Int?
  let caredPercent: Double?
  let rules: Rules?

  var isPublic: Bool { visibility == "public" }
  var zone: TimeZone { Format.zone(timezone) }
}

/// Antwort von challenge_by_code: die Challenge und bei einem Teamcode das Team.
struct CodeLookup: Decodable, Equatable {
  struct Team: Decodable, Equatable {
    let id: UUID
    let name: String
    let color: String?
    let colorPale: String?
    let members: Int?
  }

  let challenge: ChallengeCard
  let team: Team?
}

struct ChallengeHeader: Decodable, Equatable {
  let challengeId: UUID
  let name: String
  let status: String
  let startsAt: Date
  let endsAt: Date
  let secondsLeft: Int?
  let playableTiles: Int?
  let caredTiles: Int?
  let caredPercent: Double?
  let teamId: UUID?
  let teamName: String?
  let teamIsOpen: Bool?
  let teamColor: String?
  let teamColorPale: String?
  let teamPoints: Int?
  let teamRank: Int?
  let teamCount: Int?
  let firstTeamName: String?
  let firstTeamPoints: Int?
  let gapToFirst: Int?
  let myPoints: Int?
  let myPointsPending: Int?
  let myTiles: Int?
  let myBags: Double?
  let activeNow: Int?
  let minTileSeconds: Int?
}

struct MapPublicRow: Decodable, Equatable {
  let tileKey: String
  let name: String
  let factor: Double?
  let lat: Double
  let lon: Double
  let state: String?
  let teamName: String?
  let teamColor: String?
  let teamColorPale: String?
  let lastScoredAt: Date?
  let paleAt: Date?
  let openAt: Date?
  let pot: Double?
  let potLevel: Int?
  let valueNow: Int?
}

struct MapTeamRow: Decodable, Equatable {
  let tileKey: String
  let state: String?
  let ours: Bool?
  let ownerName: String?
  let ownerColor: String?
  let ownerColorPale: String?
  let ownerIsOpen: Bool?
  let contested: Bool?
  let ourMinutes: Int?
  let otherMinutes: Int?
  let lastScoredAt: Date?
  let paleAt: Date?
  let openAt: Date?
  let pot: Double?
  let valueNow: Int?
}

struct MapOwnRow: Decodable, Equatable {
  let tileKey: String
  let lastScoredAt: Date?
  let points: Int?
  let provisional: Bool?
}

struct TodayRow: Decodable, Equatable {
  let tileKey: String
  let seconds: Int?
  let minSeconds: Int?
  let scored: Bool?
}

/// Was man in einer Kachel jetzt bekäme, fertig vom Server (`map_for_me`): 0 mit `scoredToday`, wenn man sie
/// heute schon gewertet hat. Sonst gilt `basePoints + potPointsForMe = valueForMe`, Topfpunkte wie in der
/// Wertung gerundet (Topf × `factor`). Nur in laufenden Challenges.
struct MapForMeRow: Decodable, Equatable {
  let tileKey: String
  let scoredToday: Bool?
  let valueForMe: Int?
  let basePoints: Int?
  let potPointsForMe: Int?
  let factor: Double?
}

/// Tag der Challenge (`challenge_day`): `secondsLeft` bis zur Tagesgrenze, gezählt ab der Abfrage.
struct ChallengeDay: Decodable, Equatable {
  let challengeId: UUID
  let day: String?
  let secondsLeft: Int?
}

struct RoundInfo: Decodable, Equatable, Identifiable {
  let id: UUID
  let challengeId: UUID
  let status: String
  let startedAt: Date
  let endedAt: Date?
  let endReason: String?
  let voidReason: String?
  let collectSeconds: Int?
  let bags: Double?
  let destination: String?
  let photoPath: String?
  let points: Int?
  let tilesScored: Int?
  let roundMin: Int?
  let bagsMax: Double?
  let bagsHintMin: Double?
  let photoRequired: Bool?
  let minTileSeconds: Int?
  let trackBufferSeconds: Int?
  let sendIntervalSeconds: Int?
}

struct TileInfo: Decodable, Equatable {
  let tileKey: String
  let name: String?
  let factor: Double?
  let playable: Bool?
  let state: String?
  let secondsToday: Int?
  let minSeconds: Int?
  let pointsToday: Int?
  let pot: Double?
  let valueNow: Int?
}

struct ScoreItem: Decodable, Equatable, Identifiable {
  var id: String { tileKey + (scoredAt.map { "\($0.timeIntervalSince1970)" } ?? "") }
  let tileKey: String
  let name: String?
  let base: Int?
  let pot: Double?
  let factor: Double?
  let potPoints: Int?
  let points: Int
  let valid: Bool?
  let scoredAt: Date?
}

struct PartialItem: Decodable, Equatable, Identifiable {
  var id: String { tileKey }
  let tileKey: String
  let name: String?
  let secondsToday: Int?
  let minSeconds: Int?
}

struct TeamStanding: Decodable, Equatable {
  let id: UUID?
  let name: String?
  let rank: Int?
  let color: String?
  let teams: Int?
  let points: Int?
  let isOpen: Bool?
  let colorPale: String?
  let firstName: String?
  let firstPoints: Int?
  let gapToFirst: Int?
}

struct TrackResponse: Decodable {
  let round: RoundInfo
  let accepted: Int?
  let tile: TileInfo?
  let inside: Bool?
  let scored: [ScoreItem]?
  let ended: Bool?
}

struct RoundSummary: Decodable, Equatable {
  let round: RoundInfo
  let scores: [ScoreItem]?
  let partial: [PartialItem]?
  let team: TeamStanding?
  let myPoints: Int?
  let teamBefore: TeamStanding?
}

struct JoinedChallenge: Decodable {
  let id: UUID
  let name: String?
  let status: String?
}

struct TeamRankingRow: Decodable, Identifiable, Equatable {
  var id: UUID { teamId }
  let teamId: UUID
  let name: String
  let color: String?
  let isOpen: Bool?
  let points: Int?
  let members: Int?
  let rank: Int?
  let isMine: Bool?
}

struct PersonRankingRow: Decodable, Identifiable, Equatable {
  var id: String { (pseudonym ?? "") + "\(rank ?? 0)" + (isMe == true ? "-ich" : "") }
  let pseudonym: String?
  let points: Int?
  let tiles: Int?
  let isMe: Bool?
  let consent: Bool?
  let rank: Int?
  let inMyTeam: Bool?
}

struct MyTeam: Decodable, Equatable {
  let id: UUID
  let challengeId: UUID
  let name: String
  let colorKey: String?
  let color: String?
  let colorPale: String?
  let code: String?
  let role: String?
  let points: Int?
  let rank: Int?
  let members: Int?
  let teams: Int?
  let tilesInColor: Int?
  let gapToFirst: Int?
  /// Offen: jede*r aus der Challenge tritt ohne Code bei. Sonst nur mit Teamcode.
  let joinWithoutCode: Bool?
}

/// Ein Team aus der Teamliste einer Challenge (`challenge_teams`): offene Teams immer, geschlossene erst ab
/// der Mindestgröße, das Sammelteam nie. Ohne Code.
struct ChallengeTeam: Decodable, Identifiable, Equatable {
  let id: UUID
  let name: String
  let colorKey: String?
  let color: String?
  let colorPale: String?
  let joinWithoutCode: Bool
  let members: Int?
  let points: Int?
  let rank: Int?
  let isMine: Bool?
}

struct TeamColorOption: Decodable, Identifiable, Equatable {
  var id: String { key }
  let key: String
  let name: String
  let strong: String
  let pale: String
  let sort: Int?
  let taken: Bool?
}

struct MyRound: Decodable, Identifiable, Equatable {
  let id: UUID
  let challengeId: UUID
  let status: String
  let startedAt: Date
  let endedAt: Date?
  let endReason: String?
  let voidReason: String?
  let collectSeconds: Int?
  let bags: Double?
  let destination: String?
  let points: Int?
  let tilesScored: Int?
}

struct AdminChallenge: Decodable, Identifiable, Equatable {
  let id: UUID
  let name: String
  let template: String?
  let status: String
  let visibility: String?
  let startsAt: Date
  let endsAt: Date
  let inviteCode: String?
  let radiusM: Int?
  let createdAt: Date?
  let members: Int?
  let rounds: Int?
  let scores: Int?
  let tiles: Int?
  let playableTiles: Int?
}

struct RuleTemplate: Decodable, Identifiable, Equatable {
  var id: String { key }
  let key: String
  let name: String
  let description: String?
}

struct CreatedChallenge: Decodable {
  let id: UUID
  let inviteCode: String?
  let tiles: Int?
  let playable: Int?
  let named: Int?
  let osm: Bool?
  let warning: String?
  let error: String?
}

/// Ein Spurpunkt, wie send_track ihn erwartet.
struct TrackPoint: Encodable, Sendable {
  let t: String
  let lat: Double
  let lon: Double
  let acc: Double
  let sim: Bool
}

extension ChallengeHeader {
  var isRunning: Bool { status == "running" }
}

enum Decoders {
  /// snake_case zu camelCase und Zeitstempel aus Postgres mit bis zu sechs Nachkommastellen.
  static let json: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    d.dateDecodingStrategy = .custom { decoder in
      let c = try decoder.singleValueContainer()
      let s = try c.decode(String.self)
      if let date = parseDate(s) { return date }
      throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unbekanntes Datum: \(s)")
    }
    return d
  }()

  static func parseDate(_ raw: String) -> Date? {
    var s = raw.replacingOccurrences(of: " ", with: "T")
    // Nachkommastellen auf drei kürzen, das versteht ISO8601DateFormatter sicher.
    if let dot = s.firstIndex(of: ".") {
      var end = s.index(after: dot)
      while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
      let fraction = s[s.index(after: dot)..<end]
      let ms = String((fraction + "000").prefix(3))
      s.replaceSubrange(dot..<end, with: "." + ms)
    }
    if s.hasSuffix("+00") { s += ":00" }
    let withFraction = ISO8601DateFormatter()
    withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = withFraction.date(from: s) { return d }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: s)
  }

  static func iso(_ date: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
  }
}
