import Foundation

enum ListenOutcome {
    case completed
    case repeated
    case lateSkip
    case midSkip
    case earlySkip
}

enum RecommendationService {
    static let maxSingleTrackDurationMs: Int64 = 6 * 60 * 1000
    static let minSingleTrackDurationMs: Int64 = 45 * 1000
    private static let dayMs: Double = 24 * 60 * 60 * 1000

    struct GenreDef {
        let key: String
        let label: String
        let query: String
        let keywords: [String]
        let artists: [String]
    }

    /// Full 35-genre taxonomy ported from pc/lib/recommendation.js
    static let genreDefinitions: [GenreDef] = [
        GenreDef(key: "pop", label: "Pop", query: "nhạc pop hay mới nhất",
                 keywords: ["pop", "v-pop", "vpop", "k-pop", "kpop", "c-pop", "cpop", "us-uk", "usuk", "synthpop", "electropop", "nhac tre", "nhạc trẻ"],
                 artists: ["son tung", "sơn tùng", "my tam", "mỹ tâm", "hoang thuy linh", "amee", "erik", "duc phuc", "min", "bich phuong", "toc tien", "mono", "taylor swift", "ariana grande", "dua lipa", "bruno mars", "the weeknd", "justin bieber", "blackpink", "bts", "newjeans", "aespa", "iu"]),
        GenreDef(key: "ballad", label: "Ballad", query: "nhạc ballad việt buồn hay",
                 keywords: ["ballad", "nhac buon", "nhạc buồn", "tinh ca", "tình ca"],
                 artists: ["ha anh tuan", "hà anh tuấn", "huong tram", "hương tràm", "trung quan", "trung quân", "bui anh tuan", "mr siro", "phan manh quynh", "khac viet", "trinh dinh quang", "quan a.p", "hoa minzy", "van mai huong", "bao anh", "le bao binh"]),
        GenreDef(key: "rock", label: "Rock", query: "nhạc rock hay chọn lọc",
                 keywords: ["rock", "hard rock", "soft rock", "pop rock", "classic rock", "post-rock"],
                 artists: ["buc tuong", "bức tường", "microwave", "ngu cung", "queen", "linkin park", "coldplay", "imagine dragons", "nirvana", "foo fighters", "ac/dc", "bon jovi", "muse"]),
        GenreDef(key: "heavy_metal", label: "Heavy Metal", query: "heavy metal rock music",
                 keywords: ["heavy metal", "death metal", "thrash metal", "black metal", "metalcore", "nu metal"],
                 artists: ["metallica", "iron maiden", "slipknot", "black sabbath", "megadeth", "avenged sevenfold", "korn", "system of a down", "rammstein"]),
        GenreDef(key: "punk", label: "Punk", query: "punk rock hits",
                 keywords: ["punk", "pop punk", "punk rock", "post-punk"],
                 artists: ["green day", "blink-182", "blink 182", "paramore", "my chemical romance", "sum 41", "fall out boy"]),
        GenreDef(key: "indie_alternative", label: "Indie / Alternative", query: "nhạc indie alternative việt hay",
                 keywords: ["indie", "alternative", "alt-rock", "alt pop", "dream pop", "shoegaze", "bedroom pop"],
                 artists: ["ngot", "ngọt", "ca hoi hoang", "cá hồi hoang", "chillies", "thinh suy", "thịnh suy", "thai dinh", "madihu", "da lab", "trang", "nguyen ha", "vu.", "vũ.", "lana del rey", "arctic monkeys", "billie eilish", "cigarettes after sex", "radiohead", "tame impala", "clairo"]),
        GenreDef(key: "hiphop_rap", label: "Hip-hop / Rap", query: "rap việt hip-hop hay",
                 keywords: ["hip-hop", "hip hop", "hiphop", "rap viet", "rap việt", "boom bap", "cypher", "rap"],
                 artists: ["den vau", "đen vâu", "binz", "karik", "suboi", "rhymastic", "wowy", "justatee", "b ray", "obito", "rpt mck", "mck", "tlinh", "low g", "hieuthuhai", "andree", "eminem", "kendrick lamar", "drake", "kanye west", "j. cole"]),
        GenreDef(key: "trap", label: "Trap", query: "trap hip hop beats",
                 keywords: ["trap", "dark trap", "trap soul", "drill", "phonk"],
                 artists: ["travis scott", "future", "playboi carti", "lil baby", "21 savage", "metro boomin", "central cee"]),
        GenreDef(key: "rnb", label: "R&B", query: "nhạc r&b hay nhẹ nhàng",
                 keywords: ["r&b", "rnb", "rhythm and blues"],
                 artists: ["soobin", "wren evans", "marzuz", "vu cat tuong", "rhyder", "frank ocean", "sza", "usher", "daniel caesar", "khalid", "chris brown"]),
        GenreDef(key: "soul", label: "Soul", query: "soul neo soul classics",
                 keywords: ["neo-soul", "neo soul", "soul music", "soulful", "motown"],
                 artists: ["adele", "amy winehouse", "alicia keys", "john legend", "sam smith", "marvin gaye", "stevie wonder"]),
        GenreDef(key: "funk", label: "Funk", query: "funk groove music",
                 keywords: ["funk", "funky", "electro-funk", "g-funk"],
                 artists: ["daft punk", "anderson paak", "james brown", "vulfpeck", "jamiroquai", "silk sonic"]),
        GenreDef(key: "disco", label: "Disco", query: "disco nu-disco hits",
                 keywords: ["disco", "nu-disco", "euro disco"],
                 artists: ["bee gees", "abba", "boney m", "earth wind & fire", "kylie minogue"]),
        GenreDef(key: "edm", label: "EDM", query: "nhạc edm sôi động remix hay",
                 keywords: ["edm", "vinahouse", "nonstop", "electro dance", "electronic", "big room", "future bass", "hardstyle", "remix"],
                 artists: ["alan walker", "martin garrix", "avicii", "calvin harris", "marshmello", "kygo", "zedd", "masew", "hoaprox", "k-icm", "the chainsmokers", "david guetta"]),
        GenreDef(key: "house", label: "House", query: "deep house tropical house mix",
                 keywords: ["deep house", "tropical house", "tech house", "progressive house", "future house", "slap house", "house music"],
                 artists: ["disclosure", "fred again", "fisher", "meduza", "robin schulz", "lost frequencies", "claptone"]),
        GenreDef(key: "techno", label: "Techno", query: "techno melodic techno tracks",
                 keywords: ["techno", "melodic techno", "hard techno", "acid techno"],
                 artists: ["charlotte de witte", "amelie lens", "boris brejcha", "carl cox", "anyma"]),
        GenreDef(key: "trance", label: "Trance", query: "uplifting trance vocal trance",
                 keywords: ["trance", "psytrance", "uplifting trance", "vocal trance"],
                 artists: ["armin van buuren", "tiesto", "tiësto", "above & beyond", "paul van dyk"]),
        GenreDef(key: "dubstep", label: "Dubstep", query: "dubstep melodic dubstep",
                 keywords: ["dubstep", "melodic dubstep", "brostep", "riddim"],
                 artists: ["skrillex", "excision", "illenium", "seven lions", "slander"]),
        GenreDef(key: "dnb", label: "Drum & Bass", query: "drum and bass liquid dnb",
                 keywords: ["drum and bass", "drum & bass", "dnb", "liquid dnb"],
                 artists: ["pendulum", "chase & status", "netsky", "sub focus", "dimension"]),
        GenreDef(key: "lofi", label: "Lo-fi", query: "lofi chill dễ ngủ nhạc nhẹ",
                 keywords: ["lo-fi", "lofi", "chillhop", "study beats", "chill beats", "slowed", "reverb"],
                 artists: ["nujabes", "jinsang", "idealism", "lofi girl", "potsu", "eevee"]),
        GenreDef(key: "ambient", label: "Ambient", query: "ambient chill relaxing music",
                 keywords: ["ambient", "soundscape", "atmospheric", "sleep music", "meditation music"],
                 artists: ["brian eno", "tycho", "max richter", "olafur arnalds", "nils frahm"]),
        GenreDef(key: "classical", label: "Classical", query: "nhạc cổ điển không lời classical",
                 keywords: ["classical", "co dien", "cổ điển", "symphony", "concerto", "sonata", "nocturne", "giao huong", "orchestra"],
                 artists: ["mozart", "beethoven", "chopin", "bach", "vivaldi", "tchaikovsky", "debussy", "yiruma", "ludovico einaudi", "richard clayderman"]),
        GenreDef(key: "opera", label: "Opera", query: "classical opera aria",
                 keywords: ["opera", "aria", "soprano", "tenor", "bel canto"],
                 artists: ["pavarotti", "andrea bocelli", "maria callas", "sarah brightman"]),
        GenreDef(key: "jazz", label: "Jazz", query: "smooth jazz cafe music",
                 keywords: ["jazz", "smooth jazz", "bossa nova", "bebop", "acid jazz"],
                 artists: ["miles davis", "frank sinatra", "chet baker", "norah jones", "laufey", "ella fitzgerald", "michael buble"]),
        GenreDef(key: "blues", label: "Blues", query: "blues guitar soul classics",
                 keywords: ["blues", "blues rock", "delta blues"],
                 artists: ["b.b. king", "bb king", "eric clapton", "stevie ray vaughan", "john mayer", "gary moore"]),
        GenreDef(key: "country", label: "Country", query: "country music hits",
                 keywords: ["country music", "nhac dong que", "nhạc đồng quê", "americana", "bluegrass"],
                 artists: ["morgan wallen", "luke combs", "chris stapleton", "johnny cash", "dolly parton", "zach bryan"]),
        GenreDef(key: "folk", label: "Folk", query: "folk acoustic indie folk",
                 keywords: ["folk", "indie folk", "folk pop", "folk rock", "du ca"],
                 artists: ["bob dylan", "fleet foxes", "bon iver", "the lumineers", "noah kahan", "phoebe bridgers"]),
        GenreDef(key: "reggae", label: "Reggae", query: "reggae chill classics",
                 keywords: ["reggae", "dancehall", "ska", "dub reggae"],
                 artists: ["bob marley", "ub40", "sean paul", "damian marley", "shaggy"]),
        GenreDef(key: "latin", label: "Latin", query: "latin reggaeton hits",
                 keywords: ["latin", "reggaeton", "salsa", "bachata", "flamenco", "samba"],
                 artists: ["bad bunny", "shakira", "j balvin", "daddy yankee", "maluma", "karol g", "rosalia"]),
        GenreDef(key: "gospel", label: "Gospel", query: "gospel worship music",
                 keywords: ["gospel", "worship", "thanh ca", "thánh ca", "christian music"],
                 artists: ["hillsong", "kirk franklin", "elevation worship", "maverick city"]),
        GenreDef(key: "acoustic", label: "Acoustic", query: "nhạc acoustic mộc hay",
                 keywords: ["acoustic", "unplugged", "guitar moc", "guitar mộc", "nhac moc", "nhạc mộc"],
                 artists: ["may lang thang", "mây lang thang", "lullaby acoustic"]),
        GenreDef(key: "bolero", label: "Bolero", query: "nhạc bolero trữ tình hay",
                 keywords: ["bolero", "nhac vang", "nhạc vàng", "tru tinh", "trữ tình", "que huong"],
                 artists: ["le quyen", "lệ quyên", "quang le", "dan nguyen", "nhu quynh", "truong vu", "manh quynh", "phi nhung", "che linh", "tuan vu", "cam ly", "ngoc son", "phuong my chi"]),
        GenreDef(key: "tien_chien", label: "Nhạc Tiền chiến", query: "nhạc tiền chiến bất hủ hay",
                 keywords: ["nhac tien chien", "nhạc tiền chiến", "tien chien", "tan nhac"],
                 artists: ["van cao", "pham duy", "doan chuan", "tuan ngoc", "thai thanh"]),
        GenreDef(key: "nhac_trinh", label: "Nhạc Trịnh", query: "nhạc trịnh công sơn bất hủ",
                 keywords: ["nhac trinh", "nhạc trịnh", "trinh cong son", "trịnh công sơn"],
                 artists: ["trinh cong son", "trịnh công sơn", "khanh ly", "khánh ly", "hong nhung", "quang dung"]),
        GenreDef(key: "nhac_do", label: "Nhạc Đỏ", query: "nhạc đỏ cách mạng hào hùng",
                 keywords: ["nhac do", "nhạc đỏ", "cach mang", "cách mạng", "truong son"],
                 artists: ["trong tan", "trọng tấn", "anh tho", "dang duong", "viet hoan", "thu hien"]),
        GenreDef(key: "dan_toc", label: "Nhạc dân tộc", query: "nhạc dân tộc quan họ cải lương chèo",
                 keywords: ["cai luong", "cải lương", "quan ho", "quan họ", "hat cheo", "hát chèo", "ca tru", "dan ca", "dân ca", "vong co"],
                 artists: ["ut tra on", "minh vuong", "le thuy", "bach tuyet", "xuan hinh", "tu long"])
    ]

    static let starterProbes: [String] = [
        "nhạc việt thịnh hành",
        "nhạc chill việt nhẹ nhàng",
        "rap việt hay mới nhất",
        "acoustic việt buồn",
        "lofi chill dễ ngủ",
        "us-uk hits popular",
        "v-pop ballad buồn",
        "indie việt chill"
    ]

    private static let moodKeywords: [(String, String)] = [
        ("acoustic", "Acoustic"), ("lofi", "Lofi"), ("lo-fi", "Lofi"), ("chill", "Chill"),
        ("remix", "Remix"), ("nonstop", "Nonstop"), ("ballad", "Ballad"), ("rap", "Rap"),
        ("hiphop", "Hip-hop"), ("hip-hop", "Hip-hop"), ("indie", "Indie"), ("piano", "Piano"),
        ("cover", "Cover"), ("bolero", "Bolero"), ("edm", "EDM"), ("house", "House"),
        ("phonk", "Phonk"), ("vinahouse", "Vinahouse"), ("r&b", "R&B"), ("rnb", "R&B"),
        ("jazz", "Jazz"), ("rock", "Rock"), ("kpop", "K-Pop"), ("us-uk", "US-UK"),
        ("vpop", "V-Pop"), ("nhạc trẻ", "Nhạc trẻ"), ("nhạc buồn", "Nhạc buồn"),
        ("speed up", "Speed Up"), ("slowed", "Slowed"), ("mashup", "Mashup")
    ]

    private static let genericArtists: Set<String> = [
        "youtube", "soundcloud", "tiktok", "unknown", "unknown artist", "various artists",
        "nghệ sĩ không rõ", "nghe si khong ro", "music", "audio", "official",
        "channel", "nhạc việt", "nhac viet", "topic", "vevo", "tv", "records", "trong máy"
    ]

    static func stripDiacritics(_ str: String) -> String {
        str.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
            .lowercased()
    }

    static func classifyListenOutcome(listenedMs: Int64, durationMs: Int64, wasRepeat: Bool) -> ListenOutcome {
        if wasRepeat { return .repeated }
        if durationMs <= 0 {
            return listenedMs >= 45_000 ? .completed : (listenedMs < 15_000 ? .earlySkip : .midSkip)
        }
        let ratio = Double(listenedMs) / Double(durationMs)
        if ratio >= 0.72 || listenedMs >= durationMs - 15_000 { return .completed }
        if ratio >= 0.45 { return .lateSkip }
        if ratio >= 0.15 && listenedMs >= 15_000 { return .midSkip }
        return .earlySkip
    }

    static func splitArtists(title: String, artist: String) -> [(key: String, name: String)] {
        let cleaned = LrcParser.cleanTrackMetadata(rawTitle: title, rawArtist: artist)
        var rawParts: [String] = []
        let sepPattern = "\\s+(?:ft\\.?|feat\\.?|featuring|prod\\.?\\s*by|prod\\.?|with|vs\\.?)\\s+|\\s+[x×]\\s+|[,;&/]+"
        if !cleaned.artist.isEmpty {
            rawParts.append(contentsOf: cleaned.artist.replacingOccurrences(of: sepPattern, with: "|", options: [.regularExpression, .caseInsensitive]).components(separatedBy: "|"))
        }
        if let parenRange = title.range(of: "[\\(\\[](?:ft\\.?|feat\\.?|featuring)\\s*([^)\\]]+)[\\)\\]]", options: [.regularExpression, .caseInsensitive]) {
            let sub = String(title[parenRange])
            rawParts.append(contentsOf: sub.replacingOccurrences(of: sepPattern, with: "|", options: [.regularExpression, .caseInsensitive]).components(separatedBy: "|"))
        }

        var result: [(String, String)] = []
        var seen = Set<String>()
        for part in rawParts {
            let clean = part
                .replacingOccurrences(of: "\\s*-\\s*Topic$", with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "\\b(?:official|channel|records?|entertainment|vevo|studio|media|music)\\b", with: " ", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "[()\\[\\]{}]", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-–—•· ").union(.whitespacesAndNewlines))
            let low = clean.lowercased()
            guard clean.count >= 2, !genericArtists.contains(low) else { continue }
            if seen.insert(low).inserted {
                result.append((low, clean))
            }
        }
        return result
    }

    static func artistKeyOf(title: String, artist: String) -> String {
        splitArtists(title: title, artist: artist).first?.key ?? ""
    }

    static func classifyGenres(title: String, artist: String) -> [GenreDef] {
        let cleaned = LrcParser.cleanTrackMetadata(rawTitle: title, rawArtist: artist)
        let combined = stripDiacritics("\(title) \(cleaned.title) \(artist) \(cleaned.artist)")
        let artistStr = stripDiacritics("\(cleaned.artist) \(artist)")

        var matched: [(GenreDef, Double)] = []
        for def in genreDefinitions {
            var score = 0.0
            for kw in def.keywords {
                if combined.contains(stripDiacritics(kw)) {
                    score = 1.0
                    break
                }
            }
            if score == 0.0 {
                for a in def.artists {
                    let norm = stripDiacritics(a)
                    if artistStr.contains(norm) || combined.contains(norm) {
                        score = 0.9
                        break
                    }
                }
            }
            if score > 0 { matched.append((def, score)) }
        }
        return matched.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func extractMoods(title: String, artist: String) -> [String] {
        let low = "\(title) \(artist)".lowercased()
        var out: [String] = []
        var seen = Set<String>()
        for (kw, label) in moodKeywords {
            if low.contains(kw) && seen.insert(label).inserted {
                out.append(label)
            }
        }
        return out
    }

    static func isNoiseTrack(_ track: Track) -> Bool {
        let low = track.title.lowercased()
        let noiseTerms = ["karaoke", "teaser", "trailer", "reaction", "hậu trường", "behind the scenes", "10 hours", "full album", "nhạc chuông"]
        return noiseTerms.contains { low.contains($0) }
    }

    static func canonicalSongKey(_ track: Track) -> String {
        let cleaned = LrcParser.cleanTrackMetadata(rawTitle: track.title, rawArtist: track.artist)
        let t = stripDiacritics(cleaned.title).replacingOccurrences(of: "[^a-z0-9]+", with: "", options: .regularExpression)
        let a = stripDiacritics(cleaned.artist).replacingOccurrences(of: "[^a-z0-9]+", with: "", options: .regularExpression)
        return "\(t)|\(a)"
    }

    // MARK: - Build Taste Profile + Daily Mix 1..4

    static func buildTasteProfile(
        likedTracks: [Track],
        historyTracks: [Track],
        playlists: [PlaylistRecord],
        playlistTracksProvider: (String) -> [Track],
        signals: [ListeningSignalRecord],
        transitions: [ArtistTransitionRecord],
        nowMs: Int64 = TimeFormatters.nowMs()
    ) -> TasteProfile {
        let plTracks = playlists.flatMap { playlistTracksProvider($0.id) }
        let allTracks = likedTracks + plTracks + historyTracks
        if allTracks.isEmpty && signals.isEmpty {
            return TasteProfile()
        }

        var artistScores: [String: Double] = [:]
        var artistDisplay: [String: String] = [:]
        var artistBestSeed: [String: Track] = [:]
        var genreScores: [String: Double] = [:]
        var moodScores: [String: Double] = [:]
        var disliked: Set<String> = []
        var trackById: [String: Track] = [:]
        for t in allTracks where trackById[t.id] == nil { trackById[t.id] = t }

        func addTrackWeight(_ track: Track, weight: Double) {
            let artists = splitArtists(title: track.title, artist: track.artist)
            for (idx, a) in artists.enumerated() {
                let mult = idx == 0 ? 1.0 : 0.65
                artistScores[a.key, default: 0] += weight * mult
                if artistDisplay[a.key] == nil { artistDisplay[a.key] = a.name }
                if track.source != .local && artistBestSeed[a.key] == nil && weight > 0 {
                    artistBestSeed[a.key] = track
                }
            }
            for g in classifyGenres(title: track.title, artist: track.artist) {
                genreScores[g.label, default: 0] += weight
            }
            for m in extractMoods(title: track.title, artist: track.artist) {
                moodScores[m, default: 0] += weight * 0.8
            }
        }

        for sig in signals {
            let ageDays = max(0.0, Double(nowMs - sig.lastPlayedAt) / dayMs)
            let decay = pow(0.5, ageDays / 35.0)
            let raw = Double(sig.completeCount) * 1.0 + Double(sig.repeatCount) * 2.0 + Double(sig.lateSkipCount) * 0.3
                - Double(sig.midSkipCount) * 0.35 - Double(sig.earlySkipCount) * 1.1
            let w = raw * decay
            let track = trackById[sig.trackId] ?? Track(source: sig.source, sourceId: sig.trackId, title: sig.title, artist: sig.artist, durationMs: sig.durationMs)
            if w < -0.25 && !sig.artistKey.isEmpty {
                disliked.insert(sig.artistKey)
            } else if w > 0 {
                addTrackWeight(track, weight: w)
            }
        }

        for (idx, t) in likedTracks.prefix(50).enumerated() {
            addTrackWeight(t, weight: 2.2 * max(0.4, 1.0 - Double(idx) * 0.01))
        }
        for (idx, t) in plTracks.prefix(60).enumerated() {
            addTrackWeight(t, weight: 1.6 * max(0.4, 1.0 - Double(idx) * 0.01))
        }
        for (idx, t) in historyTracks.prefix(80).enumerated() {
            addTrackWeight(t, weight: max(0.25, 1.1 - Double(idx) * 0.012))
        }

        var coListen: [String: [String: Double]] = [:]
        for tr in transitions {
            let ageDays = max(0.0, Double(nowMs - tr.updatedAt) / dayMs)
            let w = Double(tr.count) * pow(0.5, ageDays / 14.0)
            guard w > 0.1 else { continue }
            coListen[tr.fromArtistKey, default: [:]][tr.toArtistKey, default: 0] += w
        }

        let topArtistKeys = artistScores
            .filter { $0.value > 0 && !disliked.contains($0.key) }
            .sorted { $0.value > $1.value }
            .map(\.key)
        let topArtists = topArtistKeys.prefix(6).compactMap { artistDisplay[$0] ?? $0 }
        let topGenres = genreScores.sorted { $0.value > $1.value }.prefix(4).map(\.key)
        let topMoods = moodScores.sorted { $0.value > $1.value }.prefix(4).map(\.key)

        let summaryParts = [
            topArtists.prefix(3).joined(separator: ", "),
            (topGenres.prefix(2) + topMoods.prefix(1)).joined(separator: ", ")
        ].filter { !$0.isEmpty }
        let summaryVi = summaryParts.isEmpty
            ? "Nghe vài bài đầu để Meowsic học gu nhạc của bạn"
            : "Gu của bạn: \(summaryParts.joined(separator: " · "))"

        // Build up to 4 Daily Mix clusters
        var clusters: [DailyMixCluster] = []
        var usedArtists = Set<String>()
        for seedKey in topArtistKeys.prefix(12) {
            if usedArtists.contains(seedKey) { continue }
            if clusters.count >= 4 { break }
            var members = [seedKey]
            usedArtists.insert(seedKey)
            let neighbors = coListen[seedKey] ?? [:]
            let peers = topArtistKeys.filter { !usedArtists.contains($0) }
                .sorted { (neighbors[$0] ?? 0) > (neighbors[$1] ?? 0) }
                .prefix(2)
            for p in peers where (neighbors[p] ?? 0) > 0.25 {
                members.append(p)
                usedArtists.insert(p)
            }
            let names = members.map { artistDisplay[$0] ?? $0 }
            let seedTrack = members.compactMap { artistBestSeed[$0] }.first
            let moodLabel = topMoods.indices.contains(clusters.count) ? topMoods[clusters.count] : (topGenres.first ?? "")
            let num = clusters.count + 1
            clusters.append(DailyMixCluster(
                id: "daily-mix-\(num)",
                title: "Daily Mix \(num)",
                subtitle: (names.prefix(2) + (moodLabel.isEmpty ? [] : [moodLabel])).joined(separator: " · "),
                artists: names,
                moods: moodLabel.isEmpty ? [] : [moodLabel],
                query: "\(names.first ?? "") \(moodLabel)".trimmingCharacters(in: .whitespaces),
                seedTrack: seedTrack
            ))
        }

        let seedTracks = Array((likedTracks + historyTracks).filter { $0.source != .local }.prefix(8))

        return TasteProfile(
            topArtists: topArtists,
            topGenres: topGenres,
            topMoods: topMoods,
            seedCount: allTracks.count + signals.count,
            summaryVi: summaryVi,
            artistScores: artistScores,
            genreScores: genreScores,
            moodScores: moodScores,
            dislikedArtistKeys: disliked,
            coListenNeighbors: coListen,
            clusters: clusters,
            seedTracks: seedTracks
        )
    }

    static func buildDiscoveryQueries(profile: TasteProfile, seed: Int = 0) -> [String] {
        if profile.topArtists.isEmpty && profile.topGenres.isEmpty {
            let rotated = (0..<3).map { starterProbes[(seed + $0 * 3) % starterProbes.count] }
            return rotated
        }
        var queries: [String] = []
        for artist in profile.topArtists.prefix(3) {
            queries.append("\(artist) nhạc hay")
        }
        for genre in profile.topGenres.prefix(2) {
            if let def = genreDefinitions.first(where: { $0.label == genre }) {
                queries.append(def.query)
            } else {
                queries.append("nhạc \(genre) hay")
            }
        }
        if !profile.topMoods.isEmpty {
            let m = profile.topMoods[seed % profile.topMoods.count]
            queries.append("nhạc \(m) mới hay")
        }
        if queries.isEmpty { queries.append(starterProbes[seed % starterProbes.count]) }
        return Array(NSOrderedSet(array: queries).compactMap { $0 as? String }.prefix(5))
    }

    static func rankAndMixRecommendations(
        candidates: [Track],
        profile: TasteProfile,
        playedIds: Set<String>,
        likedIds: Set<String>,
        maxDurationMs: Int64 = maxSingleTrackDurationMs,
        limit: Int = 24,
        seedTrack: Track? = nil
    ) -> [Track] {
        var seenCanonical = Set<String>()
        if let seedTrack { seenCanonical.insert(canonicalSongKey(seedTrack)) }

        var scored: [(track: Track, score: Double)] = []
        for var t in candidates {
            guard t.source != .local else { continue }
            if t.durationMs > 0 && (t.durationMs < minSingleTrackDurationMs || t.durationMs > maxDurationMs) {
                continue
            }
            if isNoiseTrack(t) { continue }
            let key = canonicalSongKey(t)
            guard seenCanonical.insert(key).inserted else { continue }

            let artists = splitArtists(title: t.title, artist: t.artist)
            if artists.contains(where: { profile.dislikedArtistKeys.contains($0.key) }) { continue }

            var s = 0.25
            for a in artists {
                s += min(1.5, (profile.artistScores[a.key] ?? 0) * 0.18)
            }
            for g in classifyGenres(title: t.title, artist: t.artist) {
                s += min(0.8, (profile.genreScores[g.label] ?? 0) * 0.10)
            }
            if !playedIds.contains(t.id) { s += 0.15 } else { s -= 0.10 }
            if likedIds.contains(t.id) { s += 0.08 }

            if let seedTrack {
                let seedArtist = artistKeyOf(title: seedTrack.title, artist: seedTrack.artist)
                if artists.first?.key == seedArtist {
                    t.recoReason = "Cùng nghệ sĩ"
                    s += 0.20
                } else if t.recoReason == nil {
                    t.recoReason = profile.topGenres.first.map { "Hợp gu \($0)" } ?? "Gợi ý cho bạn"
                }
            } else if let topA = artists.first?.name, profile.artistScores[artists.first?.key ?? ""] ?? 0 > 0.5 {
                t.recoReason = "Bạn thích \(topA)"
            } else {
                t.recoReason = profile.topGenres.first.map { "Hợp gu \($0)" } ?? "Khám phá mới"
            }

            s += Double.random(in: 0...0.08)
            scored.append((t, s))
        }

        scored.sort { $0.score > $1.score }

        // Diversity pass: max 3 tracks per primary artist and avoid back-to-back repeats
        var output: [Track] = []
        var artistCount: [String: Int] = [:]
        var lastArtist = ""
        var deferred: [Track] = []

        for item in scored {
            let ak = artistKeyOf(title: item.track.title, artist: item.track.artist)
            let cnt = artistCount[ak, default: 0]
            if !ak.isEmpty && cnt >= 3 { continue }
            if !ak.isEmpty && ak == lastArtist {
                deferred.append(item.track)
                continue
            }
            output.append(item.track)
            if !ak.isEmpty {
                artistCount[ak, default: 0] += 1
                lastArtist = ak
            }
            if output.count >= limit { break }
        }
        for d in deferred where output.count < limit {
            output.append(d)
        }
        return output
    }
}
