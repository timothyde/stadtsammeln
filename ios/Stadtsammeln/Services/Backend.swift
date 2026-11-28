import Foundation
import Supabase

/// Fehler mit deutschem Text vom Server. `hint` trägt den Schlüssel aus SQL (z. B. unknown_code).
struct AppError: LocalizedError, Equatable {
  let message: String
  var hint: String? = nil
  var errorDescription: String? { message }

  static func wrap(_ error: Error) -> AppError {
    if let e = error as? AppError { return e }
    if let e = error as? PostgrestError { return AppError(message: e.message, hint: e.hint) }
    if let e = error as? FunctionsError, case let .httpError(code, data) = e {
      let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      return AppError(message: (body?["error"] as? String) ?? "Fehler \(code) vom Server.")
    }
    if let e = error as? StorageError { return AppError(message: e.message) }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain {
      return AppError(message: "Keine Verbindung zum Server. Bitte gleich noch einmal versuchen.")
    }
    if error is DecodingError {
      return AppError(message: "Die Antwort vom Server war unerwartet. (\(error))")
    }
    return AppError(message: error.localizedDescription)
  }
}

extension UUID {
  /// Postgres schreibt UUIDs klein, Pfade im Speicher hängen daran.
  var lower: String { uuidString.lowercased() }
}

/// Alle Aufrufe an Supabase. Die App schreibt nur über RPCs und Edge Functions
/// und liest über Sichten; Regeln rechnet der Server.
final class Backend: @unchecked Sendable {
  let client: SupabaseClient
  let isConfigured: Bool

  init() {
    let info = Bundle.main.infoDictionary ?? [:]
    let urlString = (info["SupabaseURL"] as? String) ?? ""
    let key = (info["SupabaseAnonKey"] as? String) ?? ""
    let url = URL(string: urlString)
    isConfigured = !key.isEmpty && url?.host?.isEmpty == false
    client = SupabaseClient(
      supabaseURL: url ?? URL(string: "https://nicht-eingerichtet.invalid")!,
      supabaseKey: key.isEmpty ? "fehlt" : key,
      options: SupabaseClientOptions(
        db: .init(decoder: Decoders.json),
        auth: .init(emitLocalSessionAsInitialSession: true)
      )
    )
  }

  // MARK: Anmeldung

  /// Anonym anmelden, wenn noch keine Sitzung im Schlüsselbund liegt.
  func ensureSession() async throws -> UUID {
    do {
      let session = try await client.auth.session
      return session.user.id
    } catch {
      do {
        let session = try await client.auth.signInAnonymously()
        return session.user.id
      } catch {
        throw AppError.wrap(error)
      }
    }
  }

  /// Gibt es schon eine Sitzung im Schlüsselbund? Meldet nicht an.
  func existingSession() -> UUID? {
    client.auth.currentSession?.user.id
  }

  // MARK: Hilfen

  func rpc<T: Decodable>(_ fn: String, _ params: [String: AnyJSON] = [:]) async throws -> T {
    do {
      if params.isEmpty { return try await client.rpc(fn).execute().value }
      return try await client.rpc(fn, params: params).execute().value
    } catch {
      throw AppError.wrap(error)
    }
  }

  func rpcEncodable<T: Decodable>(_ fn: String, _ params: some Encodable) async throws -> T {
    do {
      return try await client.rpc(fn, params: params).execute().value
    } catch {
      throw AppError.wrap(error)
    }
  }

  func rpcIgnoringResult(_ fn: String, _ params: [String: AnyJSON] = [:]) async throws {
    do {
      if params.isEmpty { try await client.rpc(fn).execute() } else { try await client.rpc(fn, params: params).execute() }
    } catch {
      throw AppError.wrap(error)
    }
  }

  func rows<T: Decodable>(_ view: String, challenge: UUID? = nil, order: String? = nil,
                          ascending: Bool = true) async throws -> [T] {
    do {
      let base = client.from(view).select()
      let filtered = challenge.map { base.eq("challenge_id", value: $0.lower) } ?? base
      if let order {
        return try await filtered.order(order, ascending: ascending).execute().value
      }
      return try await filtered.execute().value
    } catch {
      throw AppError.wrap(error)
    }
  }

  // MARK: Profil und Beitritt

  func profile() async throws -> Profile? {
    let list: [Profile] = try await rows("my_profile")
    return list.first
  }

  func confirmAge() async throws {
    try await rpcIgnoringResult("confirm_age")
  }

  func setProfile(pseudonym: String? = nil, rankingConsent: Bool? = nil) async throws {
    var p: [String: AnyJSON] = [:]
    if let pseudonym { p["p_pseudonym"] = .string(pseudonym) }
    if let rankingConsent { p["p_ranking_consent"] = .bool(rankingConsent) }
    try await rpcIgnoringResult("set_profile", p)
  }

  func joinChallenge(code: String) async throws -> JoinedChallenge {
    try await rpc("join_challenge", ["p_code": .string(code)])
  }

  func joinPublicChallenge(_ challenge: UUID) async throws -> JoinedChallenge {
    try await rpc("join_public_challenge", ["p_challenge": .string(challenge.lower)])
  }

  // MARK: Erststart, auch ohne Konto

  /// Öffentliche Challenges an einem Punkt. Der Punkt wird vorher auf zwei Nachkommastellen
  /// (rund 1 km) gerundet und nur im Body eines POST geschickt, nie in der URL. Der Server
  /// speichert ihn nicht, die App auch nicht.
  func findChallenges(lat: Double, lon: Double) async throws -> [ChallengeCard] {
    let rlat = (lat * 100).rounded() / 100
    let rlon = (lon * 100).rounded() / 100
    return try await rpc("find_challenges", ["p_lat": .double(rlat), "p_lon": .double(rlon)])
  }

  /// Ortssuche in den Namen öffentlicher Challenges und ihrer Kommunen.
  func searchChallenges(_ query: String) async throws -> [ChallengeCard] {
    try await rpc("search_challenges", ["p_query": .string(query)])
  }

  /// Einladungs- oder Teamcode vorab prüfen, ohne beizutreten.
  func challengeByCode(_ code: String) async throws -> CodeLookup {
    try await rpc("challenge_by_code", ["p_code": .string(code)])
  }

  func suggestPseudonym() async throws -> String {
    try await rpc("suggest_pseudonym")
  }

  func adminSetMunicipality(_ challenge: UUID, _ name: String) async throws {
    try await rpcIgnoringResult("admin_set_municipality", ["p_challenge": .string(challenge.lower),
                                                           "p_municipality": .string(name)])
  }

  func myChallenges() async throws -> [MyChallenge] {
    try await rows("my_challenges", order: "joined_at", ascending: false)
  }

  // MARK: Karte und Kopfzeile

  func header(_ challenge: UUID) async throws -> ChallengeHeader? {
    let list: [ChallengeHeader] = try await rows("challenge_header", challenge: challenge)
    return list.first
  }

  func mapPublic(_ challenge: UUID) async throws -> [MapPublicRow] {
    try await tileRows("map_public", challenge: challenge)
  }

  func mapTeam(_ challenge: UUID) async throws -> [MapTeamRow] {
    try await tileRows("map_team", challenge: challenge)
  }

  func mapOwn(_ challenge: UUID) async throws -> [MapOwnRow] {
    try await tileRows("map_own", challenge: challenge)
  }

  func today(_ challenge: UUID) async throws -> [TodayRow] {
    try await tileRows("my_today", challenge: challenge)
  }

  func mapForMe(_ challenge: UUID) async throws -> [MapForMeRow] {
    try await tileRows("map_for_me", challenge: challenge)
  }

  func challengeDay(_ challenge: UUID) async throws -> ChallengeDay? {
    let list: [ChallengeDay] = try await rows("challenge_day", challenge: challenge)
    return list.first
  }

  /// Kachel-Sichten seitenweise nach `tile_key`. Die API gibt je Abfrage höchstens `max_rows`
  /// Zeilen zurück und schneidet den Rest stillschweigend ab. Seiten zu 1.000 passen unter jede
  /// Einstellung ab dem Standard von Supabase, eine kürzere Seite ist die letzte.
  private func tileRows<T: Decodable>(_ view: String, challenge: UUID, pageSize: Int = 1000) async throws -> [T] {
    var out: [T] = []
    var from = 0
    do {
      while true {
        let page: [T] = try await client.from(view).select()
          .eq("challenge_id", value: challenge.lower)
          .order("tile_key")
          .range(from: from, to: from + pageSize - 1)
          .execute().value
        out += page
        if page.count < pageSize { return out }
        from += pageSize
      }
    } catch {
      throw AppError.wrap(error)
    }
  }

  func tileOutlines(_ challenge: UUID) async throws -> Data {
    do {
      return try await client.storage.from("tiles").download(path: "\(challenge.lower).geojson")
    } catch {
      throw AppError.wrap(error)
    }
  }

  // MARK: Runde

  func startRound(_ challenge: UUID) async throws -> RoundInfo {
    try await rpc("start_round", ["p_challenge": .string(challenge.lower)])
  }

  private struct SendTrackParams: Encodable {
    let p_round: String
    let p_device_now: String
    let p_points: [TrackPoint]
  }

  func sendTrack(round: UUID, points: [TrackPoint]) async throws -> TrackResponse {
    try await rpcEncodable("send_track", SendTrackParams(p_round: round.lower,
                                                         p_device_now: Decoders.iso(Date()),
                                                         p_points: points))
  }

  func endRound(_ round: UUID) async throws -> RoundSummary {
    try await rpc("end_round", ["p_round": .string(round.lower)])
  }

  func roundResult(_ round: UUID) async throws -> RoundSummary {
    try await rpc("round_result", ["p_round": .string(round.lower)])
  }

  func uploadBagPhoto(challenge: UUID, round: UUID, jpeg: Data) async throws {
    do {
      try await client.storage.from("bags").upload(
        "\(challenge.lower)/\(round.lower).jpg", data: jpeg,
        options: FileOptions(contentType: "image/jpeg", upsert: true))
    } catch {
      throw AppError.wrap(error)
    }
  }

  func finishRound(_ round: UUID, bags: Double, destination: String) async throws -> RoundSummary {
    try await rpc("finish_round", ["p_round": .string(round.lower), "p_bags": .double(bags),
                                   "p_destination": .string(destination)])
  }

  func myRounds(_ challenge: UUID) async throws -> [MyRound] {
    try await rows("my_rounds", challenge: challenge, order: "started_at", ascending: false)
  }

  // MARK: Teams und Ranglisten

  func myTeam(_ challenge: UUID) async throws -> MyTeam? {
    let list: [MyTeam] = try await rows("my_team", challenge: challenge)
    return list.first
  }

  func teamColors(_ challenge: UUID) async throws -> [TeamColorOption] {
    try await rows("challenge_team_colors", challenge: challenge, order: "sort")
  }

  func createTeam(_ challenge: UUID, name: String, color: String, joinWithoutCode: Bool) async throws {
    try await rpcIgnoringResult("create_team", ["p_challenge": .string(challenge.lower), "p_name": .string(name),
                                                "p_color": .string(color),
                                                "p_join_without_code": .bool(joinWithoutCode)])
  }

  func joinTeam(code: String) async throws {
    try await rpcIgnoringResult("join_team", ["p_code": .string(code)])
  }

  /// Offene und (ab der Mindestgröße) geschlossene Teams der Challenge, offene zuerst.
  func challengeTeams(_ challenge: UUID) async throws -> [ChallengeTeam] {
    try await rpc("challenge_teams", ["p_challenge": .string(challenge.lower)])
  }

  /// Beitritt ohne Code in ein offenes Team.
  func joinOpenTeam(_ team: UUID) async throws -> JoinedChallenge {
    try await rpc("join_open_team", ["p_team": .string(team.lower)])
  }

  /// Offen oder nur mit Code, nur für die Person, die das Team gegründet hat.
  func setTeamAccess(_ team: UUID, joinWithoutCode: Bool) async throws {
    try await rpcIgnoringResult("set_team_access", ["p_team": .string(team.lower),
                                                    "p_join_without_code": .bool(joinWithoutCode)])
  }

  func leaveTeam(_ challenge: UUID) async throws {
    try await rpcIgnoringResult("leave_team", ["p_challenge": .string(challenge.lower)])
  }

  func rankingTeams(_ challenge: UUID) async throws -> [TeamRankingRow] {
    try await rows("ranking_team", challenge: challenge, order: "points", ascending: false)
  }

  func rankingPersons(_ challenge: UUID) async throws -> [PersonRankingRow] {
    try await rows("ranking_person", challenge: challenge, order: "points", ascending: false)
  }

  // MARK: Admin

  func templates() async throws -> [RuleTemplate] {
    try await rows("rule_templates", order: "sort")
  }

  func adminChallenges() async throws -> [AdminChallenge] {
    try await rows("admin_challenges", order: "created_at", ascending: false)
  }

  struct CreateChallengeBody: Encodable {
    let name: String
    let lat: Double
    let lon: Double
    let radius_m: Int
    let template: String
    let ends_at: String?
    let timezone: String
  }

  func createChallenge(_ body: CreateChallengeBody) async throws -> CreatedChallenge {
    do {
      return try await client.functions.invoke(
        "create_challenge", options: FunctionInvokeOptions(body: body, timeoutInterval: 120),
        decoder: Decoders.json)
    } catch {
      throw AppError.wrap(error)
    }
  }

  func startChallenge(_ challenge: UUID) async throws {
    try await rpcIgnoringResult("admin_start_challenge", ["p_challenge": .string(challenge.lower)])
  }

  func endChallenge(_ challenge: UUID) async throws {
    try await rpcIgnoringResult("admin_end_challenge", ["p_challenge": .string(challenge.lower)])
  }

  private struct DeleteBody: Encodable { let challenge_id: String }

  func deleteChallenge(_ challenge: UUID) async throws {
    do {
      try await client.functions.invoke(
        "delete_challenge", options: FunctionInvokeOptions(body: DeleteBody(challenge_id: challenge.lower)))
    } catch {
      throw AppError.wrap(error)
    }
  }

  // MARK: Realtime

  /// Lauscht auf `team:<id>` bzw. `challenge:<id>` und ruft bei jeder Nachricht `onEvent`.
  /// Das Abonnieren läuft nebenher: Lehnt der Server den Kanal ab oder ist Realtime nicht
  /// erreichbar, versucht der Client es immer wieder, und das darf das Laden nicht aufhalten.
  func listen(topic: String, onEvent: @escaping @Sendable () async -> Void) async -> RealtimeChannelV2 {
    let channel = client.channel(topic) { $0.isPrivate = true }
    for event in ["tile", "score"] {
      let stream = channel.broadcastStream(event: event)
      Task {
        for await _ in stream { await onEvent() }
      }
    }
    Task { await channel.subscribe() }
    return channel
  }

  func stopListening(_ channel: RealtimeChannelV2) async {
    await client.removeChannel(channel)
  }
}
