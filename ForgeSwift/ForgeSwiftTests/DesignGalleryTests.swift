import SwiftUI
import XCTest
@testable import ForgeSwift
import ForgeCore

/// Renders the shared design-system components to PNG so a design change can
/// be reviewed as pictures, before and after, without a device.
///
/// Off unless `FORGE_GALLERY_DIR` is set (CI sets it through
/// `TEST_RUNNER_FORGE_GALLERY_DIR`). Each sheet is written as a full-size PNG
/// to that folder. With `FORGE_GALLERY_LOG=1` a small copy is also printed
/// as base64 between markers, for reviewers who can read the job log but not
/// the artifact.
@MainActor
final class DesignGalleryTests: XCTestCase {
    private static let width: CGFloat = 393 // iPhone 16/17 points

    private var outputDir: URL? {
        guard let path = ProcessInfo.processInfo.environment["FORGE_GALLERY_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    func testRenderDesignGallery() async throws {
        guard let dir = outputDir else {
            throw XCTSkip("FORGE_GALLERY_DIR not set")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sheets: [(String, AnyView)] = [
            ("01-palette", AnyView(GalleryPalette())),
            ("02-type", AnyView(GalleryType())),
            ("03-cards", AnyView(GalleryCards())),
            ("04-controls", AnyView(GalleryControls())),
            ("05-rings", AnyView(GalleryRings())),
            ("06-states", AnyView(GalleryStates())),
        ]
        var written = 0
        for (name, sheet) in sheets {
            let framed = sheet
                .padding(20)
                .frame(width: Self.width, alignment: .topLeading)
                // Ideal height, so text wraps instead of truncating to fit.
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.background)
                .environment(\.colorScheme, .dark)
            guard let full = await render(framed, scale: 3) else {
                XCTFail("Rendering returned nothing for \(name)")
                continue
            }
            try full.write(to: dir.appendingPathComponent("\(name).png"))
            written += 1
            if ProcessInfo.processInfo.environment["FORGE_GALLERY_LOG"] == "1",
               let small = await render(framed, scale: 1) {
                print("FORGE_GALLERY_BEGIN \(name)")
                print(small.base64EncodedString())
                print("FORGE_GALLERY_END \(name)")
            }
        }
        XCTAssertEqual(written, sheets.count)
    }

    /// Hosts the view in a real window so onAppear, layout and state run
    /// as on device (ImageRenderer skips onAppear, so rings drew empty).
    private func render(_ view: some View, scale: CGFloat) async -> Data? {
        let host = UIHostingController(rootView: view)
        // No safe-area inset: the sheet is not a screen. Without this the
        // window added a status-bar band on top and cropped the bottom.
        host.safeAreaRegions = []
        let fitted = host.sizeThatFits(in: CGSize(width: Self.width, height: CGFloat.greatestFiniteMagnitude))
        let size = CGSize(width: Self.width, height: max(1, ceil(fitted.height)))
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: scene)
        } else {
            // Hosted unit tests always have a scene; fail rather than use
            // the deprecated init(frame:).
            return nil
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.backgroundColor = .clear
        host.view.layoutIfNeeded()
        // Let onAppear and any entrance animation settle.
        try? await Task.sleep(for: .milliseconds(900))
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image.pngData()
    }
}

// MARK: - Sheets

private struct GalleryTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(ForgeType.bodyMedium)
            .foregroundStyle(Color.textTertiary)
    }
}

private struct GalleryPalette: View {
    private let swatches: [(String, Color)] = [
        ("background", ForgePalette.background), ("surface", ForgePalette.surface), ("surfaceElevated", ForgePalette.surfaceElevated),
        ("ember", ForgePalette.ember), ("emberLight", ForgePalette.emberLight), ("steel", ForgePalette.steel), ("steelLight", ForgePalette.steelLight),
        ("aurora", ForgePalette.aurora), ("indigo", ForgePalette.indigo), ("teal", ForgePalette.teal), ("amber", ForgePalette.amber),
        ("vitality", ForgePalette.vitality), ("alert", ForgePalette.alert), ("plate", ForgePalette.plate),
        ("textPrimary", ForgePalette.textPrimary), ("textSecondary", ForgePalette.textSecondary), ("textTertiary", ForgePalette.textTertiary),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GalleryTitle(text: "Palette")
            ForEach(swatches, id: \.0) { name, color in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(color)
                        .frame(width: 56, height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
                    Text(name).font(HomeType.body).foregroundStyle(Color.textSecondary)
                }
            }
        }
    }
}

private struct GalleryType: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GalleryTitle(text: "Type")
            Text("Good morning").font(HomeType.greeting).foregroundStyle(Color.textPrimary)
            Text("82").font(HomeType.heroScore).foregroundStyle(Color.textPrimary)
            Text("Upper body strength").font(HomeType.sessionTitle).foregroundStyle(Color.textPrimary)
            Text("Readiness is up 6 from yesterday").font(HomeType.status).foregroundStyle(Color.textPrimary)
            Text("Seven hours, ten minutes asleep. Deep sleep ran long.").font(HomeType.body).foregroundStyle(Color.textSecondary)
            Text("7,412 steps").font(HomeType.metric).foregroundStyle(Color.textPrimary)
            Text("UPDATED 7:02").font(HomeType.label).foregroundStyle(Color.textTertiary)
            Text("Micro caption").font(HomeType.micro).foregroundStyle(Color.textTertiary)
        }
    }
}

private struct GalleryCards: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            GalleryTitle(text: "Cards")
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("TODAY", meta: "3 of 5")
                Text("Upper body strength").font(HomeType.sessionTitle).foregroundStyle(Color.textPrimary)
                Text("45 min · 6 exercises").font(HomeType.body).foregroundStyle(Color.textSecondary)
                HStack(spacing: ForgeLayout.tileGap) {
                    ForEach(["Sleep 7h 10m", "HRV 62 ms", "RHR 54"], id: \.self) { metric in
                        Text(metric)
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .forgeWell()
                    }
                }
            }
            .forgeContentCard()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForgeCardHeader("WAKE SOUND")
                HStack(spacing: ForgeLayout.rowGap) {
                    ForgeIconWell(systemImage: "sunrise.fill", tint: .steel)
                    Text("Gentle Rise").font(HomeType.status).foregroundStyle(Color.textPrimary)
                    Spacer()
                    Image(systemName: "checkmark").foregroundStyle(Color.steel)
                }
            }
            .forgeContentCard()
        }
    }
}

private struct GalleryControls: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            GalleryTitle(text: "Controls")
            ForgePrimaryButton(title: "Start workout", icon: "play.fill") {}
            ForgePrimaryButton(title: "Continue", variant: .paper) {}
            ForgeSecondaryButton(title: "Log a meal", icon: "fork.knife") {}
            ForgePrimaryButton(title: "Saving", isLoading: true) {}
            HStack(spacing: ForgeLayout.chipGap) {
                ForgeChip(label: "Strength")
                ForgeChip(label: "Selected", selected: true)
                ForgeChip(label: "Steel", energy: .steel)
            }
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconButton(systemImage: "gearshape", accessibilityLabel: "Settings") {}
                ForgeIconWell(systemImage: "heart.fill", tint: .ember)
                ForgeIconWell(systemImage: "moon.zzz.fill", tint: ForgePalette.indigo)
            }
        }
    }
}

private struct GalleryRings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            GalleryTitle(text: "Progress rings")
            HStack(spacing: 16) {
                ForEach([12, 58, 91], id: \.self) { value in
                    ForgeProgressRing(
                        progress: value,
                        energy: ForgeProgressChrome.energy(for: value),
                        size: 96,
                        animate: false
                    ) {
                        Text("\(value)").font(HomeType.metric).foregroundStyle(Color.textPrimary)
                    }
                }
            }
        }
    }
}

private struct GalleryStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            GalleryTitle(text: "Empty, loading, error")
            ForgeEmptyStateCard(
                icon: "figure.run",
                title: "No workouts yet",
                message: "Your first session shows up here.",
                cta: "Plan one"
            ) {}
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeEmptyNote(title: "Nothing logged", message: "Meals you log today appear here.")
                ForgeSkeletonWell(message: "Reading today's sleep")
            }
            .forgeContentCard()
            ForgeErrorState(retry: {})
        }
    }
}
