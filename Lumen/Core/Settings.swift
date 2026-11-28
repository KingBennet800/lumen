import Foundation
import Observation
import SwiftUI

enum SponsorAction: String, CaseIterable, Identifiable, Codable {
    case skip, ask, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .skip: return "Skip automatically"
        case .ask: return "Show a skip button"
        case .off: return "Do nothing"
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case raspberry, ocean, mint, sunset, violet, graphite
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .raspberry: return Color(red: 1.0, green: 0.24, blue: 0.42)
        case .ocean: return Color(red: 0.16, green: 0.55, blue: 1.0)
        case .mint: return Color(red: 0.16, green: 0.82, blue: 0.62)
        case .sunset: return Color(red: 1.0, green: 0.52, blue: 0.2)
        case .violet: return Color(red: 0.62, green: 0.38, blue: 1.0)
        case .graphite: return Color(white: 0.62)
        }
    }
}

@MainActor @Observable
final class AppSettings {
    enum Key {
        static let pauseHistory = "pauseHistory"
        static let quality = "quality"
        static let allowAV1 = "allowAV1"
        static let backgroundPlayback = "backgroundPlayback"
        static let autoplay = "autoplay"
        static let resume = "resume"
        static let speed = "speed"
        static let captions = "captions"
        static let captionLanguage = "captionLanguage"
        static let captionSize = "captionSize"
        static let sponsorBlock = "sponsorBlock"
        static let sponsorActions = "sponsorActions"
        static let hideShorts = "hideShorts"
        static let ambient = "ambient"
        static let accent = "accent"
        static let dislikes = "dislikes"
        static let skipInterval = "skipInterval"
    }

    private let defaults = UserDefaults.standard

    /// Highest video height to use; 0 means automatic.
    var quality: Int { didSet { defaults.set(quality, forKey: Key.quality) } }
    var allowAV1: Bool { didSet { defaults.set(allowAV1, forKey: Key.allowAV1) } }
    var backgroundPlayback: Bool { didSet { defaults.set(backgroundPlayback, forKey: Key.backgroundPlayback) } }
    var autoplay: Bool { didSet { defaults.set(autoplay, forKey: Key.autoplay) } }
    var resume: Bool { didSet { defaults.set(resume, forKey: Key.resume) } }
    var speed: Double { didSet { defaults.set(speed, forKey: Key.speed) } }
    var captions: Bool { didSet { defaults.set(captions, forKey: Key.captions) } }
    var captionLanguage: String { didSet { defaults.set(captionLanguage, forKey: Key.captionLanguage) } }
    var captionSize: Double { didSet { defaults.set(captionSize, forKey: Key.captionSize) } }
    var sponsorBlock: Bool { didSet { defaults.set(sponsorBlock, forKey: Key.sponsorBlock) } }
    var sponsorActions: [String: String] { didSet { defaults.set(sponsorActions, forKey: Key.sponsorActions) } }
    var hideShorts: Bool { didSet { defaults.set(hideShorts, forKey: Key.hideShorts) } }
    var ambient: Bool { didSet { defaults.set(ambient, forKey: Key.ambient) } }
    var accent: AccentChoice { didSet { defaults.set(accent.rawValue, forKey: Key.accent) } }
    var dislikes: Bool { didSet { defaults.set(dislikes, forKey: Key.dislikes) } }
    var pauseHistory: Bool { didSet { defaults.set(pauseHistory, forKey: Key.pauseHistory) } }
    var skipInterval: Double { didSet { defaults.set(skipInterval, forKey: Key.skipInterval) } }

    init() {
        defaults.register(defaults: [
            Key.quality: 0, Key.allowAV1: true, Key.backgroundPlayback: true, Key.autoplay: true,
            Key.resume: true, Key.speed: 1.0, Key.captions: false, Key.captionLanguage: "en",
            Key.captionSize: 1.0, Key.sponsorBlock: true, Key.hideShorts: false, Key.ambient: true,
            Key.accent: AccentChoice.raspberry.rawValue, Key.dislikes: true, Key.pauseHistory: false,
            Key.skipInterval: 10.0,
        ])
        quality = defaults.integer(forKey: Key.quality)
        allowAV1 = defaults.bool(forKey: Key.allowAV1)
        backgroundPlayback = defaults.bool(forKey: Key.backgroundPlayback)
        autoplay = defaults.bool(forKey: Key.autoplay)
        resume = defaults.bool(forKey: Key.resume)
        speed = defaults.double(forKey: Key.speed)
        captions = defaults.bool(forKey: Key.captions)
        captionLanguage = defaults.string(forKey: Key.captionLanguage) ?? "en"
        captionSize = defaults.double(forKey: Key.captionSize)
        sponsorBlock = defaults.bool(forKey: Key.sponsorBlock)
        sponsorActions = defaults.dictionary(forKey: Key.sponsorActions) as? [String: String] ?? [:]
        hideShorts = defaults.bool(forKey: Key.hideShorts)
        ambient = defaults.bool(forKey: Key.ambient)
        accent = AccentChoice(rawValue: defaults.string(forKey: Key.accent) ?? "") ?? .raspberry
        dislikes = defaults.bool(forKey: Key.dislikes)
        pauseHistory = defaults.bool(forKey: Key.pauseHistory)
        skipInterval = defaults.double(forKey: Key.skipInterval)
    }

    func action(for category: SponsorCategory) -> SponsorAction {
        if let raw = sponsorActions[category.rawValue], let action = SponsorAction(rawValue: raw) { return action }
        switch category {
        case .sponsor, .selfpromo, .interaction: return .skip
        case .intro, .outro, .preview, .filler: return .ask
        case .musicOfftopic: return .off
        }
    }

    func setAction(_ action: SponsorAction, for category: SponsorCategory) {
        sponsorActions[category.rawValue] = action.rawValue
    }
}

extension Color {
    /// The accent picked in Settings (Lumen's own, so it never falls back to system blue).
    static var lumenAccent: Color {
        (AccentChoice(rawValue: UserDefaults.standard.string(forKey: AppSettings.Key.accent) ?? "") ?? .raspberry).color
    }
}
