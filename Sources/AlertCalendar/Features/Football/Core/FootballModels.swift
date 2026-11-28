import Foundation

enum FootballFixtureStatusState: String, Codable, Hashable, Sendable {
    case scheduled
    case inProgress
    case finished
    case unknown
}

enum FootballFixtureStatusReliability: String, Codable, Hashable, Sendable {
    case reported
    case awaitingLiveData
    case delayedLiveData
}
struct FootballTeamSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let abbreviation: String
    let logoURL: URL?
    let countryName: String?
    let isNational: Bool

    func withResolvedDetails(countryName: String?, isNational: Bool, logoURL: URL?) -> FootballTeamSummary {
        let resolvedIsNational = isNational || self.isNational
        let clubCountry = resolvedIsNational ? nil : FootballClubCountryResolver.countryName(teamID: id, name: name)
        let resolvedCountryName = clubCountry ?? countryName ?? self.countryName
        let resolvedLogoURL = FootballNationalLogoResolver.resolvedLogoURL(
            existingLogoURL: logoURL ?? self.logoURL,
            teamID: id,
            name: name,
            abbreviation: abbreviation,
            countryName: resolvedCountryName,
            isNational: resolvedIsNational
        )

        return FootballTeamSummary(
            id: id,
            name: name,
            abbreviation: abbreviation,
            logoURL: resolvedLogoURL,
            countryName: resolvedCountryName,
            isNational: resolvedIsNational
        )
    }
}

struct FootballFixtureSeriesSummary: Codable, Hashable, Sendable {
    let legNumber: Int?
    let legLabel: String?
    let seriesTitle: String?
    let totalLegs: Int?
    let homeAggregateScore: Int?
    let awayAggregateScore: Int?

    var hasAggregateScore: Bool {
        homeAggregateScore != nil && awayAggregateScore != nil
    }

    var aggregateScoreText: String? {
        guard let homeAggregateScore, let awayAggregateScore else { return nil }
        return "Agg \(homeAggregateScore)-\(awayAggregateScore)"
    }

    var isSecondLeg: Bool {
        if let legNumber {
            return legNumber >= 2
        }

        let normalizedLabel = (legLabel ?? "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .uppercased()
        return normalizedLabel.contains("2ND LEG") || normalizedLabel.contains("SECOND LEG")
    }

    var isAggregateLevel: Bool? {
        guard let homeAggregateScore, let awayAggregateScore else { return nil }
        return homeAggregateScore == awayAggregateScore
    }
}

struct FootballFixtureMatch: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let competitionSlug: String
    let competitionName: String
    let competitionStage: String?
    let seasonSlug: String?
    let competitionNote: String?
    let seriesSummary: FootballFixtureSeriesSummary?
    let competitionLogoURL: URL?
    let locationText: String?
    let startDate: Date
    let actualStartDate: Date?
    let actualEndDate: Date?
    let statusState: FootballFixtureStatusState
    let statusText: String
    let statusDetailText: String?
    let statusPeriod: Int?
    let statusReliability: FootballFixtureStatusReliability
    let homeTeam: FootballTeamSummary
    let awayTeam: FootballTeamSummary
    let homeScore: String
    let awayScore: String
    let homeYellowCards: Int
    let awayYellowCards: Int
    let homeRedCards: Int
    let awayRedCards: Int
    let officialWinner: FootballScoreSide?
    let homeShootoutScore: Int?
    let awayShootoutScore: Int?
    let pregameOutcomeProbabilities: FootballMatchOutcomeProbabilities?
    let outcomeProbabilities: FootballMatchOutcomeProbabilities?

    init(
        id: String,
        competitionSlug: String,
        competitionName: String,
        competitionStage: String?,
        seasonSlug: String? = nil,
        competitionNote: String? = nil,
        seriesSummary: FootballFixtureSeriesSummary? = nil,
        competitionLogoURL: URL?,
        locationText: String?,
        startDate: Date,
        actualStartDate: Date? = nil,
        actualEndDate: Date? = nil,
        statusState: FootballFixtureStatusState,
        statusText: String,
        statusDetailText: String? = nil,
        statusPeriod: Int? = nil,
        statusReliability: FootballFixtureStatusReliability = .reported,
        homeTeam: FootballTeamSummary,
        awayTeam: FootballTeamSummary,
        homeScore: String,
        awayScore: String,
        homeYellowCards: Int = 0,
        awayYellowCards: Int = 0,
        homeRedCards: Int = 0,
        awayRedCards: Int = 0,
        officialWinner: FootballScoreSide? = nil,
        homeShootoutScore: Int? = nil,
        awayShootoutScore: Int? = nil,
        pregameOutcomeProbabilities: FootballMatchOutcomeProbabilities? = nil,
        outcomeProbabilities: FootballMatchOutcomeProbabilities? = nil
    ) {
        self.id = id
        self.competitionSlug = competitionSlug
        self.competitionName = competitionName
        self.competitionStage = competitionStage
        self.seasonSlug = seasonSlug
        self.competitionNote = competitionNote
        self.seriesSummary = seriesSummary
        self.competitionLogoURL = competitionLogoURL
        self.locationText = locationText
        self.startDate = startDate
        self.actualStartDate = actualStartDate
        self.actualEndDate = actualEndDate
        self.statusState = statusState
        self.statusText = statusText
        self.statusDetailText = statusDetailText
        self.statusPeriod = statusPeriod
        self.statusReliability = statusReliability
        self.homeTeam = homeTeam
        self.awayTeam = awayTeam
        self.homeScore = homeScore
        self.awayScore = awayScore
        self.homeYellowCards = homeYellowCards
        self.awayYellowCards = awayYellowCards
        self.homeRedCards = homeRedCards
        self.awayRedCards = awayRedCards
        self.officialWinner = officialWinner
        self.homeShootoutScore = homeShootoutScore
        self.awayShootoutScore = awayShootoutScore
        self.pregameOutcomeProbabilities = pregameOutcomeProbabilities
        self.outcomeProbabilities = outcomeProbabilities
    }

    var hasInterruptedStatus: Bool {
        FootballStatusText.indicatesInterruptedPlay(FootballStatusText.normalized(statusText))
    }

    var hasVisibleScore: Bool {
        switch statusState {
        case .scheduled:
            return false
        case .inProgress:
            return true
        case .finished, .unknown:
            return !hasInterruptedStatus
        }
    }

    var homeGoals: Int {
        Int(homeScore) ?? 0
    }

    var awayGoals: Int {
        Int(awayScore) ?? 0
    }

    var totalGoals: Int {
        max(0, homeGoals) + max(0, awayGoals)
    }

    var competitionCategory: FootballCompetitionCategory {
        FootballCompetitionPreset.category(forCompetitionSlug: competitionSlug)
    }

    var competitionRegion: FootballCompetitionRegion {
        FootballCompetitionPreset.region(forCompetitionSlug: competitionSlug)
    }
}

struct FootballMenuCompetitionSection: Identifiable, Equatable {
    let competition: FootballCompetitionPreset
    let matches: [FootballFixtureMatch]
    let errorMessage: String?
    let isLoading: Bool
    let hasLoaded: Bool
    var checkedWindow: FootballCompetitionAvailabilityWindow? = nil

    var id: String { competition.id }

    static func placeholder(for competition: FootballCompetitionPreset) -> FootballMenuCompetitionSection {
        FootballMenuCompetitionSection(
            competition: competition,
            matches: [],
            errorMessage: nil,
            isLoading: false,
            hasLoaded: false
        )
    }
}

struct FootballMatchesOverviewSection: Equatable {
    let title: String
    let matches: [FootballFixtureMatch]
    let errorMessage: String?
    let isLoading: Bool
    let hasLoaded: Bool

    static func placeholder(title: String) -> FootballMatchesOverviewSection {
        FootballMatchesOverviewSection(
            title: title,
            matches: [],
            errorMessage: nil,
            isLoading: false,
            hasLoaded: false
        )
    }
}

enum FootballScoreSide: String, Codable, Hashable, Sendable {
    case home
    case away
}

struct FootballMenuBarDisplay: Equatable {
    let accessibilityText: String
    let competitionName: String
    let competitionStage: String?
    let homeAbbreviation: String
    let awayAbbreviation: String
    let showsScore: Bool
    let homeScore: String
    let awayScore: String
    let competitionLocalLogoPath: String?
    let homeLocalLogoPath: String?
    let awayLocalLogoPath: String?
    let homeLogoUsesCircularOutline: Bool
    let awayLogoUsesCircularOutline: Bool
}

struct FootballMatchGoalScorer: Identifiable, Hashable {
    let id: String
    let athleteID: String?
    let name: String
    let minute: String?
    let countryName: String?
    let isOwnGoal: Bool
    let isPenalty: Bool

    init(
        id: String,
        athleteID: String? = nil,
        name: String,
        minute: String?,
        countryName: String? = nil,
        isOwnGoal: Bool = false,
        isPenalty: Bool = false
    ) {
        self.id = id
        self.athleteID = athleteID
        self.name = name
        self.minute = minute
        self.countryName = countryName
        self.isOwnGoal = isOwnGoal
        self.isPenalty = isPenalty
    }
}

struct FootballMatchGoalScorers: Hashable {
    let home: [FootballMatchGoalScorer]
    let away: [FootballMatchGoalScorer]
}

struct FootballMatchStatistic: Identifiable, Hashable {
    let id: String
    let label: String
    let homeValue: String
    let awayValue: String
}

struct FootballGoalHighlight: Equatable {
    let matchID: String
    let scoringSide: FootballScoreSide
    var firstShownInMenuBarAt: Date?
}

struct ManagedFootballFixtureReference: Hashable {
    static let scheme = "alertcalendar-football"
    static let host = "fixture"

    let matchID: String
    let competitionSlug: String

    var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "matchID", value: matchID),
            URLQueryItem(name: "competition", value: competitionSlug),
        ]
        return components.url
    }

    static func parse(from url: URL?) -> ManagedFootballFixtureReference? {
        guard let url,
              url.scheme == Self.scheme,
              url.host == Self.host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return nil
        }

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] where item.name == "matchID" || item.name == "competition" {
            guard values.updateValue(item.value ?? "", forKey: item.name) == nil else { return nil }
        }
        guard let matchID = values["matchID"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !matchID.isEmpty,
              let competitionSlug = values["competition"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !competitionSlug.isEmpty else {
            return nil
        }

        return ManagedFootballFixtureReference(
            matchID: matchID,
            competitionSlug: competitionSlug
        )
    }
}

struct ManagedFootballEventRecord: Codable, Hashable {
    let matchID: String
    let competitionSlug: String
    let calendarIdentifier: String
    let eventIdentifier: String?
    let eventUID: String?
    let startDate: Date

    var reference: ManagedFootballFixtureReference {
        ManagedFootballFixtureReference(
            matchID: matchID,
            competitionSlug: competitionSlug
        )
    }
}

enum FootballCalendarAlertOption: String, CaseIterable, Identifiable {
    case none
    case atTimeOfEvent
    case fiveMinutesBefore
    case tenMinutesBefore
    case fifteenMinutesBefore
    case thirtyMinutesBefore
    case oneHourBefore
    case twoHoursBefore
    case oneDayBefore
    case twoDaysBefore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none:
            return L10n.text("None")
        case .atTimeOfEvent:
            return L10n.text("At time of event")
        case .fiveMinutesBefore:
            return L10n.text("5 minutes before")
        case .tenMinutesBefore:
            return L10n.text("10 minutes before")
        case .fifteenMinutesBefore:
            return L10n.text("15 minutes before")
        case .thirtyMinutesBefore:
            return L10n.text("30 minutes before")
        case .oneHourBefore:
            return L10n.text("1 hour before")
        case .twoHoursBefore:
            return L10n.text("2 hours before")
        case .oneDayBefore:
            return L10n.text("1 day before")
        case .twoDaysBefore:
            return L10n.text("2 days before")
        }
    }

    func relativeOffset() -> TimeInterval? {
        switch self {
        case .none:
            return nil
        case .atTimeOfEvent:
            return 0
        case .fiveMinutesBefore:
            return -5 * 60
        case .tenMinutesBefore:
            return -10 * 60
        case .fifteenMinutesBefore:
            return -15 * 60
        case .thirtyMinutesBefore:
            return -30 * 60
        case .oneHourBefore:
            return -60 * 60
        case .twoHoursBefore:
            return -2 * 60 * 60
        case .oneDayBefore:
            return -24 * 60 * 60
        case .twoDaysBefore:
            return -2 * 24 * 60 * 60
        }
    }
}
