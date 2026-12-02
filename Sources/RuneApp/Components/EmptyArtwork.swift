import SwiftUI

/// Paper still lifes for places with nothing in them yet. Drawn from the app's own washes and lines,
/// so they sit as quietly as the page does in light and dark.
struct EmptyArtwork: View {
    enum Subject: Equatable {
        case prompts
        case pinned
        case folder
        case tag
        case search
        case skills
        case skillMode(SkillTone)
    }

    let subject: Subject

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSettled = false

    var body: some View {
        drawing
            .frame(width: 180, height: 128)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.78).delay(0.05)) {
                    isSettled = true
                }
            }
            .accessibilityHidden(true)
    }

    private var isOpen: Bool { isSettled || reduceMotion }

    @ViewBuilder
    private var drawing: some View {
        switch subject {
        case .prompts:
            ZStack {
                back
                front {
                    PaperLines(widths: [1, 0.6, 0.8, 0.4])
                } corner: {
                    RuneMarkIcon(size: 20).foregroundStyle(RuneColors.ink4.opacity(0.55))
                }
            }
        case .pinned:
            ZStack {
                back
                front {
                    PaperLines(widths: [0.72, 0.9, 0.5])
                } corner: {
                    Image(systemName: "star.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(RuneColors.ink4.opacity(0.5))
                }
            }
        case .tag:
            ZStack {
                back
                front {
                    PaperLines(widths: [1, 0.7, 0.85])
                } corner: {
                    Image(systemName: "number")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4.opacity(0.55))
                }
            }
        case .folder:
            folder
        case .search:
            search
        case .skills:
            skills
        case .skillMode(let tone):
            SkillSwitchCard(tone: tone)
                .rotationEffect(.degrees(isOpen ? -2 : 0))
                .offset(y: isOpen ? 0 : 6)
        }
    }

    // MARK: - Sheets

    private var back: some View {
        PaperSheet {
            PaperLines(widths: [1, 0.8, 0.9, 0.5])
        }
        .rotationEffect(.degrees(isOpen ? -5 : 0))
        .offset(x: isOpen ? -25 : 0, y: isOpen ? 4 : 2)
    }

    private func front<Lines: View, Corner: View>(
        @ViewBuilder lines: () -> Lines,
        @ViewBuilder corner: () -> Corner
    ) -> some View {
        let lines = lines()
        let corner = corner()
        return PaperSheet {
            lines
        }
        .overlay(alignment: .bottomTrailing) {
            corner.padding(12)
        }
        .rotationEffect(.degrees(isOpen ? 4 : 0))
        .offset(x: isOpen ? 21 : 0, y: isOpen ? -3 : 0)
    }

    private var folder: some View {
        ZStack(alignment: .bottom) {
            FolderShape()
                .fill(RuneColors.rail)
                .overlay(FolderShape().stroke(RuneColors.line, lineWidth: 1))
                .frame(width: 132, height: 96)

            PaperSheet(width: 96, height: 84) {
                PaperLines(widths: [1, 0.6, 0.8])
            }
            .rotationEffect(.degrees(isOpen ? 2.5 : 0))
            .offset(x: 4, y: isOpen ? -26 : -6)

            UnevenRoundedRectangle(
                topLeadingRadius: 8, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: 8,
                style: .continuous
            )
            .fill(RuneColors.raised)
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 8, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: 8,
                    style: .continuous
                )
                .strokeBorder(RuneColors.line, lineWidth: 1)
            )
            .paperShadow()
            .frame(width: 132, height: 62)
        }
        .padding(.bottom, 8)
    }

    private var search: some View {
        ZStack {
            back
            front {
                PaperLines(widths: [0.5, 0.7, 0.35], isFaint: true)
            } corner: {
                EmptyView()
            }
            Circle()
                .fill(RuneColors.paper.opacity(0.55))
                .overlay(Circle().strokeBorder(RuneColors.ink4.opacity(0.75), lineWidth: 3.5))
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottomTrailing) {
                    Capsule()
                        .fill(RuneColors.ink4.opacity(0.75))
                        .frame(width: 20, height: 4.5)
                        .rotationEffect(.degrees(45))
                        .offset(x: 12, y: 8)
                }
                .offset(x: isOpen ? 40 : 18, y: 22)
        }
    }

    private var skills: some View {
        ZStack {
            SkillSwitchCard(tone: .off)
                .scaleEffect(0.9)
                .rotationEffect(.degrees(isOpen ? -4 : 0))
                .offset(y: isOpen ? -28 : 0)
                .opacity(0.8)
            SkillSwitchCard(tone: .on)
                .rotationEffect(.degrees(isOpen ? 2 : 0))
                .offset(y: isOpen ? 20 : 0)
        }
    }
}

// MARK: - Pieces

private struct PaperSheet<Content: View>: View {
    var width: CGFloat = 92
    var height: CGFloat = 114
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        content()
            .padding(13)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(shape.fill(RuneColors.raised).overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1)))
            .compositingGroup()
            .paperShadow()
    }
}

private struct PaperLines: View {
    let widths: [CGFloat]
    var isFaint: Bool = false

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                    Capsule()
                        .fill(isFaint ? RuneColors.wash : RuneColors.active)
                        .frame(width: proxy.size.width * width, height: 7)
                }
            }
        }
    }
}

/// A skill reduced to its essentials: what it is, and whether it is on.
private struct SkillSwitchCard: View {
    let tone: SkillTone

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        HStack(spacing: 11) {
            SkillTile(tone: tone, size: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(RuneColors.active).frame(width: 44, height: 7)
                Capsule().fill(RuneColors.wash).frame(width: 28, height: 7)
            }
            Spacer(minLength: 0)
            Capsule()
                .fill(trackColor)
                .frame(width: 26, height: 16)
                .overlay(alignment: tone == .off ? .leading : (tone == .on ? .trailing : .center)) {
                    Circle()
                        .fill(RuneColors.paper)
                        .padding(2)
                        .frame(width: 16, height: 16)
                }
        }
        .padding(.horizontal, 13)
        .frame(width: 164, height: 58)
        .background(shape.fill(RuneColors.raised).overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1)))
        .compositingGroup()
        .paperShadow()
    }

    private var trackColor: Color {
        switch tone {
        case .on: return RuneColors.statusOn.opacity(0.75)
        case .limited: return RuneColors.statusLimited.opacity(0.65)
        case .off: return RuneColors.lineStrong
        }
    }
}

private struct FolderShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 10
        let tab = CGSize(width: rect.width * 0.4, height: 13)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - radius))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + tab.width - 8, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tab.width + 8, y: rect.minY + tab.height),
            control: CGPoint(x: rect.minX + tab.width, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY + tab.height))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + tab.height + radius),
            control: CGPoint(x: rect.maxX, y: rect.minY + tab.height)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private extension View {
    func paperShadow() -> some View {
        self
            .shadow(color: .black.opacity(0.05), radius: 1.5, x: 0, y: 1)
            .shadow(color: .black.opacity(0.07), radius: 9, x: 0, y: 5)
    }
}
