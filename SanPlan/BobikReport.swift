import SwiftUI
import UIKit

/// Owner-only «не так»: a screenshot of the current screen goes to the owner's Telegram bot «Бобик».
/// Triggered by the 🐶 header button or by shaking the phone. App target only (uses UIApplication.shared).

extension Notification.Name {
    static let bobikShake = Notification.Name("SanPlan_BobikShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .bobikShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

/// What the sheet needs: the already taken screenshot (JPEG) and where it was taken.
struct BobikShot: Identifiable {
    let id = UUID()
    let jpeg: Data
    let screen: String
}

enum BobikCapture {
    /// Key window, taken before anything is presented; at most 900 px wide, JPEG 0.7.
    @MainActor
    static func jpeg() -> Data? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.compactMap({ $0.windows.first(where: { $0.isKeyWindow }) }).first
                ?? scenes.first?.windows.first else { return nil }
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let full = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        let scale = min(1, 900 / bounds.width)
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            full.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: 0.7)
    }
}

extension APIClient {
    /// POST /api/bobik/report; returns the Telegram chat link to open.
    func bobikReport(image: Data, screen: String) async throws -> URL {
        struct Body: Encodable {
            let image: String
            let screen: String
            let device: String
        }
        struct Reply: Decodable {
            let chat: String
        }
        let reply: Reply = try await post(
            path: "/api/bobik/report",
            body: Body(image: image.base64EncodedString(), screen: String(screen.prefix(120)), device: "iPhone"))
        guard let url = URL(string: reply.chat) else { throw APIError.invalidResponse }
        return url
    }
}

/// The round 🐶 header button, shown only to the owner.
struct BobikHeaderButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("🐶")
                .font(.system(size: 22))
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .background(DS.Colors.surface)
                .clipShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Сообщить Бобику, что не так")
    }
}

struct BobikReportSheet: View {
    let shot: BobikShot
    let client: APIClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var sending = false
    @State private var errorText: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            Text("Сообщить Бобику, что не так")
                .font(DS.Fonts.text(17, .heavy))
                .foregroundColor(DS.Colors.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
            Text(shot.screen)
                .font(DS.Fonts.text(14))
                .foregroundColor(DS.Colors.textSecondary)
            if let image = UIImage(data: shot.jpeg) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DS.Colors.edge, lineWidth: 1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Снимок экрана")
            } else {
                Spacer()
            }
            if let errorText {
                Text(errorText)
                    .font(DS.Fonts.text(14))
                    .foregroundColor(DS.Colors.destructive)
                    .multilineTextAlignment(.center)
            }
            if sending {
                ProgressView()
            }
            MoneyPrimaryButton("Отправить", isEnabled: !sending) { send() }
            Button("Отмена") { dismiss() }
                .font(DS.Fonts.text(17, .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(minHeight: DS.Metrics.minHitTarget)
                .disabled(sending)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(DS.Colors.canvas.ignoresSafeArea())
        .interactiveDismissDisabled(sending)
    }

    private func send() {
        guard !sending else { return }
        sending = true
        errorText = nil
        Task {
            do {
                let chat = try await client.bobikReport(image: shot.jpeg, screen: shot.screen)
                sending = false
                dismiss()
                openURL(chat)
            } catch {
                sending = false
                if case APIError.server(_, let message) = error, !message.isEmpty {
                    errorText = message
                } else {
                    errorText = "Не отправилось, попробуй ещё раз"
                }
            }
        }
    }
}
