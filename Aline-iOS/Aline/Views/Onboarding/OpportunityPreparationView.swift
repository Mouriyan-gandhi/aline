import SwiftUI

/// Initial authenticated opportunity loading. The animation never determines completion.
struct OpportunityPreparationView: View {
    let state: OpportunityPreparation
    let retry: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var headingSize = 29.0
    @State private var animationStart = Date()

    var body: some View {
        GeometryReader { geometry in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Text("Aline")
                        .font(.system(size: 25, weight: .heavy))
                        .padding(.top, 28)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || state.error != nil || state.isReady)) { context in
                        artwork(elapsed: max(0, context.date.timeIntervalSince(animationStart)))
                    }
                    .frame(height: 284)
                    .padding(.top, 30)
                    .accessibilityHidden(true)
                    Text("Your next chapter\nis taking shape.")
                        .font(.system(size: headingSize, weight: .heavy))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 20)
                    Text("Gathering your best opportunities")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AlineTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)
                    PreparationProgressFooter(progress: state.progress, status: state.status)
                        .frame(maxWidth: 272)
                        .padding(.top, 28)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: state.progress)
                    if let message = state.error {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(AlineTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 20)
                        Button("Try Again", action: retry)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 14)
                            .background(AlineTheme.pillDark, in: Capsule())
                            .buttonStyle(.plain)
                            .padding(.top, 16)
                    }
                    Spacer(minLength: 32)
                    Text("A little preparation. A world of possibilities.")
                        .font(.caption)
                        .foregroundStyle(AlineTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 30)
                }
                .foregroundStyle(AlineTheme.inkPrimary)
                .padding(.horizontal, 24)
                .frame(maxWidth: 430)
                .frame(minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background {
            LinearGradient(colors: [AlineTheme.bgYellow, AlineTheme.bgPink, AlineTheme.bgBlue], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .onChange(of: state.cards) { _, _ in animationStart = Date() }
        .onChange(of: state.attempt) { _, _ in animationStart = Date() }
    }

    private func ease(_ value: Double) -> Double { 1 - pow(1 - min(1, max(0, value)), 3) }

    private func artwork(elapsed: Double) -> some View {
        ZStack {
            Circle().fill(.white.opacity(0.30)).frame(width: 250, height: 250)
            Circle().stroke(.white.opacity(0.48), lineWidth: 1).frame(width: 284, height: 284)
            RoundedRectangle(cornerRadius: 23)
                .fill(.white.opacity(0.46))
                .frame(width: 214, height: 138)
                .overlay(RoundedRectangle(cornerRadius: 23).stroke(.white.opacity(0.8), lineWidth: 1))
            if state.cards.isEmpty && !state.isReady {
                VStack(spacing: 13) {
                    Image(systemName: "sparkles").font(.system(size: 26, weight: .semibold))
                    Text("Finding relevant roles").font(.system(size: 13, weight: .medium))
                }.foregroundStyle(AlineTheme.inkSecondary)
            }
            ForEach(Array(state.cards.enumerated()), id: \.element.id) { index, card in
                let start = Double(index) * 1.55
                let cycle = elapsed.truncatingRemainder(dividingBy: max(7.0, Double(state.cards.count) * 1.55 + 1.7))
                let arrival = reduceMotion ? 1 : ease((cycle - start) / 1.25)
                let merge = reduceMotion ? 0 : ease((cycle - start - 1.1) / 0.6)
                let side = index.isMultiple(of: 2) ? -1.0 : 1.0
                jobCard(card, index: index)
                    .rotationEffect(.degrees(reduceMotion ? 0 : (1 - arrival) * side * 19))
                    .scaleEffect(reduceMotion ? 1 : 0.84 + arrival * 0.16 - merge * 0.055)
                    .offset(x: reduceMotion ? 0 : (1 - arrival) * side * 272,
                            y: reduceMotion ? 0 : (1 - arrival) * (index.isMultiple(of: 2) ? -85 : 85))
                    .opacity(state.isReady ? 0 : (reduceMotion ? (index == 0 ? 1 : 0) : min(1, max(0, (cycle - start) * 3)) * (1 - merge)))
            }
            if state.isReady {
                VStack(spacing: 13) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 27, weight: .semibold))
                        .frame(width: 51, height: 51)
                        .background(AlineTheme.cardYellow, in: RoundedRectangle(cornerRadius: 16))
                    Text("Your opportunities").font(.system(size: 20, weight: .bold))
                    Text("A new chapter, chosen for you.")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(AlineTheme.inkSecondary)
                    HStack(spacing: 6) {
                        ForEach(0..<4) { index in
                            Circle().fill(index == 3 ? AlineTheme.inkPrimary : AlineTheme.inkPrimary.opacity(0.13)).frame(width: 5, height: 5)
                        }
                    }
                }
                .padding(24)
                .frame(width: 244, height: 214)
                .background(.white, in: RoundedRectangle(cornerRadius: 26))
                .overlay(RoundedRectangle(cornerRadius: 26).stroke(.black.opacity(0.07), lineWidth: 1))
                .shadow(color: .black.opacity(0.045), radius: 18, y: 8)
                .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.92)))
            }
            Image(systemName: "sparkles").font(.system(size: 22, weight: .medium))
                .offset(x: 126, y: -112).opacity(0.55)
            Circle().fill(AlineTheme.cardMint).frame(width: 9, height: 9).offset(x: -139, y: 77)
            Circle().fill(AlineTheme.cardLavender).frame(width: 6, height: 6).offset(x: 136, y: 98)
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: state.isReady)
        .clipped()
    }

    private func jobCard(_ card: OpportunityPreparation.Card, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                CompanyLogoBadge(companyName: card.company, size: 36)
                Text(card.company).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(card.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            HStack(spacing: 6) {
                Capsule().fill(index.isMultiple(of: 2) ? AlineTheme.cardLavender : AlineTheme.cardSkyBlue).frame(width: 63, height: 14)
                Capsule().fill(AlineTheme.cardMint).frame(width: 44, height: 14)
            }
        }
        .padding(15).frame(width: 202, height: 126, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).stroke(.black.opacity(0.07), lineWidth: 1))
        .shadow(color: .black.opacity(0.055), radius: 13, y: 7)
    }
}

private struct PreparationProgressFooter: View, Animatable {
    var progress: Double
    let status: String
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(status)
                Spacer(minLength: 8)
                Text("\(Int((min(1, max(0, progress)) * 100).rounded(.down)))%")
                    .monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AlineTheme.inkSecondary)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(AlineTheme.inkPrimary.opacity(0.08))
                    Capsule().fill(AlineTheme.inkPrimary).frame(width: geometry.size.width * min(1, max(0, progress)))
                }
            }.frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}
