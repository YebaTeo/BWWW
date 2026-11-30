import SwiftUI

struct NgalantaiActivityView: View {
    let model: NgalantaiViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("Kembali ke beranda").accessibilityIdentifier("lesson.back")
                Spacer()
                if model.step == .balancing {
                    Button("Petunjuk", action: model.showHelp).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            switch model.step {
            case .awaitingLandscape:
                ActivityCardLayout(placement: .middle) {
                    ActivityCardPanel {
                        Image(systemName: "iphone.landscape").font(.title).accessibilityHidden(true)
                        ActivityCardHeading("Layar harus dalam mode lanskap.")
                        Text("Putar ponselmu untuk memulai. Jika layar tidak berputar, periksa kunci rotasi.")
                    }
                }
            case .balanceInstructions:
                ActivityCardLayout(placement: .middle) {
                    VStack(spacing: 24) {
                        NgalantaiTiltMotionGlyph()
                            .frame(height: 76)
                            .accessibilityHidden(true)

                        Text("Miringkan ponselmu ke kiri dan kanan untuk menjaga keseimbangan lantaian bambu.")
                            .font(.title3)
                            .foregroundStyle(AppTheme.cream)
                            .multilineTextAlignment(.center)
                            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                            .accessibilityIdentifier("ngalantai.motion.tutorial")
                    }
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("activity.navigation.card")

                    ActivityAcknowledgement(title: "Mulai menjaga keseimbangan", identifier: "ngalantai.balance.continue",
                                            action: model.beginBalance)
                        .padding(.top, 8)
                }
            case .balancing:
                ActivityCardLayout(placement: .bottom) {
                    ActivityCardPanel {
                        ProgressView(value: model.steadyTime, total: NgalantaiViewModel.requiredSteadyTime)
                            .tint(AppTheme.orange)
                            .accessibilityLabel("Waktu seimbang")
                        Text(abs(model.balance) < NgalantaiViewModel.balanceTolerance ? "Seimbang · tahan sebentar" : "Arahkan bambu ke tengah")
                    }
                    if model.usesTouch {
                        centerButton
                    } else {
                        Button("Gunakan sentuhan", action: model.useTouch)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("ngalantai.balance.touch")
                    }
                }
            case .balanceDemo:
                ActivityCardLayout(placement: .bottom) {
                    ActivityCardPanel {
                        Text("Demonstrasi keseimbangan")
                        ProgressView(value: model.steadyTime, total: NgalantaiViewModel.requiredSteadyTime).tint(AppTheme.orange)
                    }
                }
            case .awaitingPortrait:
                ActivityCardLayout(placement: .middle) {
                    ActivityCardPanel { Text("Tegakkan ponsel untuk melihat padi dijemur.") }
                }
            case .drying:
                ActivityCardLayout(placement: .middle) {
                    ActivityCardPanel {
                        ActivityCardHeading("Bagus!")
                        Text("Sekarang kita jemur pocong hingga kering.")
                    }
                    ActivityAcknowledgement(title: "Lihat hasil", identifier: "ngalantai.drying.continue",
                                            action: model.finishDrying)
                }
            case .complete:
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if model.step == .balanceInstructions {
                Color.black.opacity(0.24)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .disabled(model.isDemonstrating)
        .sensoryFeedback(.success, trigger: model.step) { previous, current in
            previous == .balancing && current == .awaitingPortrait
        }
    }

    private var centerButton: some View {
        Button("Ratakkan bambu", action: model.centerBalance)
            .frame(minHeight: 44)
            .accessibilityIdentifier("ngalantai.balance.center")
    }
}

/// Floating left-to-right tilting phone cue styled to match Ngaseuk's minimal motion tutorial.
private struct NgalantaiTiltMotionGlyph: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    var body: some View {
        if reduceMotion {
            ZStack {
                Image(systemName: "iphone.landscape")
                    .rotationEffect(.degrees(-14))
                    .offset(x: -16, y: 2)
                    .opacity(0.28)
                Image(systemName: "iphone.landscape")
                    .rotationEffect(.degrees(14))
                    .offset(x: 16, y: 2)
                    .opacity(0.28)
                Image(systemName: "iphone.landscape")
            }
            .font(.system(size: 56, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        } else {
            TimelineView(.animation) { timeline in
                let elapsed = timeline.date.timeIntervalSince(startDate)
                let angularVelocity = (2 * .pi) / 2.2
                let primary = sin(elapsed * angularVelocity)
                let nearTrail = sin((elapsed - 0.16) * angularVelocity)
                let farTrail = sin((elapsed - 0.32) * angularVelocity)

                ZStack {
                    phoneSilhouette(phase: farTrail)
                        .opacity(0.14)
                    phoneSilhouette(phase: nearTrail)
                        .opacity(0.30)
                    phoneSilhouette(phase: primary)
                }
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            }
        }
    }

    private func phoneSilhouette(phase: Double) -> some View {
        Image(systemName: "iphone.landscape")
            .rotationEffect(.degrees(phase * 16))
            .offset(x: phase * 18, y: abs(phase) * 2)
    }
}
