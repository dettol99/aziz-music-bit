// First-run onboarding flow covering app highlights.

import BitChordCore
import SwiftUI

/// First-run welcome screen shown only on initial app installation.
struct OnboardingScreen: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OnboardingScreen.doneKey) private var done = false

    static let doneKey = "onboarding_done"

    var body: some View {
        VStack(spacing: 0) {
            welcomePage
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 28)
        }
        .background(backdrop)
        .interactiveDismissDisabled()
    }

    // MARK: - Pages

    private var welcomePage: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 20)
            Image("bch-logo")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 92, height: 62)
                .foregroundStyle(.white)
                .padding(26)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.36, blue: 0.45),
                            Color(red: 0.98, green: 0.14, blue: 0.23),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 34, style: .continuous)
                )
                .shadow(color: .red.opacity(0.35), radius: 24, y: 10)
                .accessibilityHidden(true)

            Text("Millions of songs, played properly")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 16) {
                featureRow(
                    "dot.radiowaves.left.and.right",
                    "Dolby Atmos & Hi-Res Lossless",
                    "Apple Spatial Audio and lossless playback tuned for your headphones."
                )
                featureRow(
                    "shuffle",
                    "Automix that DJs",
                    "Echo outs, loop rolls, and cuts on the beat — not just a basic crossfade."
                )
                featureRow(
                    "quote.bubble",
                    "Lyrics in time, word by word",
                    "Word-synced and translated lyrics aligned to the audio you are hearing."
                )
            }
            .padding(.top, 6)

            Spacer(minLength: 12)
            primaryButton("Get Started") { finish() }
        }
    }

    // MARK: - Components

    private func featureRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(MonochromeCapsuleButtonStyle(horizontalPadding: 20, verticalPadding: 12))
    }

    private var backdrop: some View {
        ZStack {
            Color(.systemBackground)
            RadialGradient(
                colors: [Color.red.opacity(0.18), .clear],
                center: .top,
                startRadius: 10,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }

    private func finish() {
        done = true
        dismiss()
    }
}
