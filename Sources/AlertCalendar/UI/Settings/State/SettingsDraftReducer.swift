import Foundation

extension SettingsDraft {
    func applied(
        to currentSettings: AppSettings,
        availableEventCalendarIDs: Set<String>
    ) -> AppSettings {
        var settings = currentSettings

        settings.language = language
        settings.calendars = calendars
        settings.lookAheadHours = AppSettingsRules.normalizedDropdownWindowHours(lookAheadHours)
        settings.contextualPreviewLeadMinutes = AppSettingsRules.normalizedContextualPreviewLeadMinutes(
            contextualPreviewLeadMinutes,
            dropdownWindowHours: settings.lookAheadHours
        )
        settings.menuBarRotationWindowMinutes = AppSettingsRules.normalizedMenuBarRotationWindowMinutes(
            menuBarRotationWindowMinutes,
            dropdownWindowHours: settings.lookAheadHours
        )
        settings.focusMenuBarOnActiveEvents = focusMenuBarOnActiveEvents
        settings.alertLeadMinutes = alertLeadMinutes
        settings.concurrentEventRotationSeconds = concurrentEventRotationSeconds
        settings.maxListItems = AppSettingsRules.normalizedMaximumDropdownItems(maxListItems)
        settings.showAgendaSummary = showAgendaSummary
        settings.agendaSummaryMaximumWords = AppSettingsRules.normalizedAgendaSummaryMaximumWords(
            agendaSummaryMaximumWords
        )
        settings.useLinkedPagePreviewsInAgendaSummary = useLinkedPagePreviewsInAgendaSummary
        settings.enableBlinkAlert = enableBlinkAlert
        settings.menuBarFontSize = menuBarFontSize
        settings.useSimplifiedCountdown = useSimplifiedCountdown
        settings.activeEventDisplayMode = activeEventDisplayMode
        settings.useEventTitleEllipsis = useEventTitleEllipsis
        settings.eventTitleMaxCharacters = AppSettingsRules.normalizedEventTitleMaxCharacters(
            eventTitleMaxCharacters
        )
        settings.rewriteEventTitlesWithAppleIntelligence = useEventTitleEllipsis
            && AppSettingsRules.allowsAppleIntelligenceTitleRewrite(
                maximumCharacters: settings.eventTitleMaxCharacters
            )
            && rewriteEventTitlesWithAppleIntelligence
        settings.useRewrittenEventTitlesInDropdown = settings.useEventTitleEllipsis
            && useRewrittenEventTitlesInDropdown
        settings.useMailContextForEventTitleRewrite = settings.rewriteEventTitlesWithAppleIntelligence
            && useMailContextForEventTitleRewrite
        settings.includeAstronomy = includeAstronomy
        settings.includeSunriseSunset = includeSunriseSunset
        settings.includeSolarNoonMidnight = includeSolarNoonMidnight
        settings.includeMoonPhases = includeMoonPhases
        settings.includeOrbitalHighlights = includeOrbitalHighlights
        settings.useAutomaticAstronomyLocation = useAutomaticAstronomyLocation
        settings.astronomyColorID = astronomyColorID
        settings.astronomyLatitude = AppSettingsRules.roundedCoordinate(astronomyLatitude)
        settings.astronomyLongitude = AppSettingsRules.roundedCoordinate(astronomyLongitude)
        settings.calendars.calendarAlertRules = CalendarAlertRule.normalized(
            calendars.calendarAlertRules,
            validCalendarIDs: availableEventCalendarIDs.union(currentSettings.calendars.calendarAlertRules.map(\.calendarID))
        )
        settings.footballTargetCalendarID = footballTargetCalendarID
        settings.footballAutoAddCompetitionSlugs = Set(
            CalendarMonitor.normalizedFootballAutoAddCompetitionSlugs(
                Array(footballAutoAddCompetitionSlugs)
            )
        )
        settings.footballCalendarAlertOption = footballCalendarAlertOption
        settings.pinLiveFootballScoresInMenuBar = pinLiveFootballScoresInMenuBar
        settings.enableFootballGoalNotifications = enableFootballGoalNotifications
        settings.enableFootballDisallowedGoalNotifications = enableFootballDisallowedGoalNotifications
        settings.includeFootballGoalScorerInNotifications = includeFootballGoalScorerInNotifications
        settings.enableFootballFinalNotifications = enableFootballFinalNotifications
        settings.enableFootballAutoAddNotifications = enableFootballAutoAddNotifications
        settings.finishedFootballMatchLookbackDays = AppSettingsRules.normalizedFootballWindowDays(
            finishedFootballMatchLookbackDays
        )
        settings.footballMatchLookaheadDays = AppSettingsRules.normalizedFootballWindowDays(
            footballMatchLookaheadDays
        )
        settings.gameSaleTargetCalendarID = gameSaleTargetCalendarID
        settings.gameSaleCalendarAlertOption = gameSaleCalendarAlertOption
        settings.gameSaleAutoAddStores = gameSaleAutoAddStores
        settings.enableGameSaleAutoAddNotifications = enableGameSaleAutoAddNotifications
        settings.googleHolidayCountryIDs = GoogleHolidayCountry.normalizedCountryIDs(googleHolidayCountryIDs)
        settings.googleHolidayTargetCalendarID = googleHolidayTargetCalendarID
        settings.slackMeetingStatusText = SlackMeetingStatus.normalizedText(slackMeetingStatusText)
        settings.slackMeetingStatusEmoji = SlackMeetingStatus.normalizedEmoji(slackMeetingStatusEmoji)
        settings.slackStatusSyncRules = SlackStatusSyncRule.normalized(
            slackStatusSyncRules,
            validConnectionIDs: Set(settings.slackConnections.map(\.id)),
            validCalendarIDs: availableEventCalendarIDs.union(currentSettings.slackStatusSyncRules.map(\.calendarID))
        )
        settings.appleMusicStatus = appleMusicStatus.normalized(
            validConnectionIDs: Set(settings.slackConnections.map(\.id))
        )
        settings.meetingBrowserRouting = meetingBrowserRouting.normalized(
            availableCalendarIDs: availableEventCalendarIDs.union(currentSettings.meetingBrowserRouting.rules.flatMap(\.calendarIDs))
        )

        return settings
    }
}
