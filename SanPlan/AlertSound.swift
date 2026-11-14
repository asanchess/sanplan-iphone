import Foundation

// Звук сигнала (конец отдыха, напоминания планов): чистая логика выбора, хранения и отката на системный тон.
// Экран выбора — AlertSoundPicker.swift, синхронизация — AlertSoundSettings.swift.
//
// Ограничения AlarmKit (форум Apple Developer, не документация): файл лежит в бандле приложения или в Library/Sounds,
// короче 30 секунд, играет один раз без повтора. Системный тон звонит, пока сигнал не остановят.

public enum AlertSoundChoice: Equatable, Sendable {
    /// Системный тон AlarmKit: звонит, пока не остановите.
    case system
    /// Наш тон из бандла: имя файла вместе с расширением.
    case builtin(String)
    /// Свой файл из Library/Sounds: имя файла вместе с расширением.
    case custom(String)

    public static let maxSeconds: Double = 30
    /// При импорте длиннее обрезается до этого.
    public static let importSeconds: Double = 29

    /// Значение в общих настройках: «system», «builtin:<файл>» или «custom:<файл>». Пустое и незнакомое — системный.
    public init(stored: String?) {
        guard let stored else { self = .system; return }
        if stored.hasPrefix("builtin:"), stored.count > 8 { self = .builtin(String(stored.dropFirst(8))) }
        else if stored.hasPrefix("custom:"), stored.count > 7 { self = .custom(String(stored.dropFirst(7))) }
        else { self = .system }
    }

    public var stored: String {
        switch self {
        case .system: return "system"
        case .builtin(let name): return "builtin:\(name)"
        case .custom(let name): return "custom:\(name)"
        }
    }

    /// Выбор, который можно проиграть сейчас: если файл пропал (другое устройство, удалён, не вошёл в сборку), остаётся системный тон.
    public func resolved(builtinExists: (String) -> Bool, customExists: (String) -> Bool) -> AlertSoundChoice {
        switch self {
        case .system: return .system
        case .builtin(let name): return builtinExists(name) ? self : .system
        case .custom(let name): return customExists(name) ? self : .system
        }
    }

    /// Имя файла для `AlertSound.named`; `nil` — системный тон.
    public var fileName: String? {
        switch self {
        case .system: return nil
        case .builtin(let name), .custom(let name): return name
        }
    }
}

/// Что делать с настройкой, когда она есть и на устройстве, и в аккаунте: побеждает более свежая.
public enum AlertSoundSync {
    public enum Action: Equatable {
        case none
        case apply(String)
        case push
    }

    /// `remoteStored == nil` — записи нет или в ней нет этого поля (например, её создал веб ради `restSound`).
    public static func decide(localStored: String, localAt: Int64, remoteStored: String?, remoteAt: Int64) -> Action {
        guard let remoteStored else { return localStored == "system" ? .none : .push }
        if localStored == remoteStored { return .none }
        return remoteAt > localAt ? .apply(remoteStored) : .push
    }
}

public enum AlertSoundImport {
    public enum Plan: Equatable {
        case copy
        case trim
    }

    public static let allowedExtensions: Set<String> = ["mp3", "m4a", "wav", "caf", "aac", "aif", "aiff"]

    public static func plan(duration: Double) -> Plan {
        duration > AlertSoundChoice.maxSeconds ? .trim : .copy
    }

    /// Имя копии в Library/Sounds. Обрезанный файл всегда m4a.
    public static func storedName(id: String, original: String, plan: Plan) -> String {
        let ext = plan == .trim ? "m4a" : (URL(fileURLWithPath: original).pathExtension.lowercased())
        return "custom-\(id).\(ext.isEmpty ? "m4a" : ext)"
    }

    public static func isSupported(_ fileName: String) -> Bool {
        allowedExtensions.contains(URL(fileURLWithPath: fileName).pathExtension.lowercased())
    }
}

public enum AlertSoundLibrary {
    /// Встроенные тоны — файлы с таким началом имени в корне бандла: `arna-tone-01-pulse.caf`.
    public static let builtinPrefix = "arna-tone-"
    public static let builtinExtensions: Set<String> = ["caf", "wav", "m4a", "mp3"]

    /// Имена встроенных тонов по порядку (из списка имён файлов бандла).
    public static func builtinNames(in fileNames: [String]) -> [String] {
        fileNames
            .filter { $0.hasPrefix(builtinPrefix) && builtinExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
            .sorted()
    }

    /// «arna-tone-02-morning-bell.caf» → «Morning bell»; без имени после номера — «Тон 2».
    public static func title(forBuiltin fileName: String) -> String {
        var body = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        body = String(body.dropFirst(builtinPrefix.count))
        var digits = ""
        while let first = body.first, first.isNumber { digits.append(first); body.removeFirst() }
        body = body.trimmingCharacters(in: CharacterSet(charactersIn: "-_ ")).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        guard let first = body.first else { return "Тон \(Int(digits) ?? 1)" }
        return first.uppercased() + body.dropFirst()
    }

    public static func builtinNames(bundle: Bundle = .main) -> [String] {
        let all = builtinExtensions.flatMap { bundle.paths(forResourcesOfType: $0, inDirectory: nil) }
        return builtinNames(in: all.map { ($0 as NSString).lastPathComponent })
    }

    public static func builtinURL(_ name: String, bundle: Bundle = .main) -> URL? {
        let url = URL(fileURLWithPath: name)
        return bundle.url(forResource: url.deletingPathExtension().lastPathComponent, withExtension: url.pathExtension)
    }

    /// Каталог, откуда AlarmKit берёт свои файлы: Library/Sounds контейнера.
    public static func customDirectory(fileManager: FileManager = .default) -> URL {
        let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    public static func customURL(_ name: String) -> URL { customDirectory().appendingPathComponent(name) }

    public static func choiceIsPlayable(_ choice: AlertSoundChoice) -> AlertSoundChoice {
        choice.resolved(
            builtinExists: { builtinURL($0) != nil },
            customExists: { FileManager.default.fileExists(atPath: customURL($0).path) }
        )
    }
}
