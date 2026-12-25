import Foundation

/// English unless the user picks Chinese in the menu; the system language is not consulted.
public enum Language: String, CaseIterable {
    case english = "en"
    case chinese = "zh"

    public static var current: Language {
        get { UserDefaults.standard.string(forKey: "language").flatMap(Language.init) ?? .english }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "language") }
    }

    public var name: String { self == .english ? "English" : "中文" }
}

/// Both wordings sit side by side in the code, so neither can be forgotten.
public func text(_ english: String, _ chinese: String) -> String {
    Language.current == .english ? english : chinese
}
