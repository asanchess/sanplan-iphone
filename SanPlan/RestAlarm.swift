import Foundation
import Combine
import SwiftUI
import AlarmKit
import ActivityKit

public protocol RestAlarmProtocol: AnyObject, Sendable {
    var authorizationState: AlarmManager.AuthorizationState { get }
    func requestAuthorization() async throws
    func schedule(at date: Date, exerciseName: String) async throws
    func cancel() async throws
}

public final class LiveRestAlarmService: RestAlarmProtocol, @unchecked Sendable {
    public static let sharedRestAlarmId = UUID(uuidString: "7B6D7A94-984F-4C82-9B7E-708B48B22360")!
    /// A name that starts with this is the end of a timed set, not of a rest.
    public static let timeUpPrefix = "Время вышло: "

    public init() {}

    public var authorizationState: AlarmManager.AuthorizationState {
        AlarmManager.shared.authorizationState
    }

    public func requestAuthorization() async throws {
        _ = try await AlarmManager.shared.requestAuthorization()
    }

    public func schedule(at date: Date, exerciseName: String) async throws {
        let isTimeUp = exerciseName.hasPrefix(Self.timeUpPrefix)
        let alertPresentation = AlarmPresentation.Alert(
            title: isTimeUp ? LocalizedStringResource("\(exerciseName)") : LocalizedStringResource("Отдых завершён: \(exerciseName)"),
            stopButton: AlarmButton(text: "Остановить", textColor: .white, systemImageName: "stop.circle"),
            secondaryButton: AlarmButton(text: "Открыть", textColor: .white, systemImageName: "figure.strengthtraining.traditional"),
            secondaryButtonBehavior: .custom
        )
        let metadata = SanPlanAlarmMetadata(
            planId: "sanplan-workout-rest",
            title: isTimeUp ? exerciseName : "Отдых: \(exerciseName)",
            targetDate: date,
            offsetMinutes: 0
        )
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alertPresentation),
            metadata: metadata,
            tintColor: DS.Colors.workout
        )
        let configuration = AlarmManager.AlarmConfiguration<SanPlanAlarmMetadata>.alarm(
            schedule: .fixed(date),
            attributes: attributes,
            secondaryIntent: OpenWorkoutIntent(),
            sound: await Self.alarmSound()
        )
        _ = try await AlarmManager.shared.schedule(id: Self.sharedRestAlarmId, configuration: configuration)
    }

    /// Выбранный в настройках звук; если файла нет, остаётся системный тон (он звонит, пока сигнал не остановят).
    /// Наш тон и свой файл нарастают плавно, системный тон так не умеет.
    private static func alarmSound() async -> AlertConfiguration.AlertSound {
        guard let name = AlertSoundSettings.restAlarmSoundName() else { return .default }
        return .named(await AlertSoundImporter.rising(name) ?? name)
    }

    public func cancel() async throws {
        try AlarmManager.shared.cancel(id: Self.sharedRestAlarmId)
    }
}

@MainActor
public final class RestAlarmCoordinator: ObservableObject {
    @Published public private(set) var isAuthorized: Bool = false
    @Published public private(set) var scheduledDate: Date? = nil
    @Published public private(set) var warningMessage: String? = nil

    /// The warning the person closed: it does not come back with every rest, only at the next launch.
    private var closedWarning: String?

    private let service: RestAlarmProtocol

    public init(service: RestAlarmProtocol = LiveRestAlarmService()) {
        self.service = service
        checkAuthorization()
    }

    public func closeWarning() {
        closedWarning = warningMessage
        warningMessage = nil
    }

    private func warn(_ text: String) {
        warningMessage = text == closedWarning ? nil : text
    }

    public func checkAuthorization() {
        isAuthorized = (service.authorizationState == .authorized)
    }

    public func requestAuthorization() async {
        do {
            try await service.requestAuthorization()
            checkAuthorization()
            if !isAuthorized {
                warn("В доступе к AlarmKit отказано. При заблокированном телефоне сигнал не прозвучит.")
            } else {
                warningMessage = nil
            }
        } catch {
            warn("Ошибка авторизации сигналов: \(error.localizedDescription)")
        }
    }

    public func schedule(at date: Date, exerciseName: String) async {
        // First rest of a fresh install: ask here, in context, instead of warning about a choice never offered.
        if service.authorizationState == .notDetermined {
            await requestAuthorization()
        }
        checkAuthorization()
        if !isAuthorized {
            warn("Нет разрешения на будильники: при заблокированном телефоне сигнал отдыха не прозвучит.")
            scheduledDate = nil
            return
        }
        do {
            // The id is fixed, so an earlier rest alarm must go before the new one is set.
            try? await service.cancel()
            try await service.schedule(at: date, exerciseName: exerciseName)
            scheduledDate = date
            if isAuthorized {
                warningMessage = nil
            }
        } catch {
            scheduledDate = nil
            warn("Не удалось запланировать сигнал AlarmKit: \(error.localizedDescription). При блокировке экрана сигнал может не прозвучать.")
        }
    }

    public func cancel() async {
        scheduledDate = nil
        do {
            try await service.cancel()
        } catch {
            // Cancel failure should not block workout operations
        }
    }
}
