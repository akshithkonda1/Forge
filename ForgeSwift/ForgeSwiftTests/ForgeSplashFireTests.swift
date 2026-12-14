import XCTest
import ForgeCore
@testable import ForgeSwift
#if canImport(UIKit)
import UIKit
#endif

/// Locks the splash as a beat, not a wait, and the strike on the splash only.
final class ForgeSplashFireTests: XCTestCase {

    func testSplashHoldIsABeatNotAWait() {
        XCTAssertEqual(ForgeSplashTiming.hold, 3.15, accuracy: 0.001)
        XCTAssertEqual(ForgeSplashTiming.reduceMotionHold, 0.40, accuracy: 0.001)
        XCTAssertEqual(ForgeSplashTiming.fadeOut, 0.35, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(ForgeSplashTiming.hold, ForgeSplashTiming.brandFloor)
        XCTAssertLessThanOrEqual(ForgeSplashTiming.hold + ForgeSplashTiming.fadeOut, ForgeSplashTiming.freezeCeiling)
        XCTAssertLessThanOrEqual(ForgeSplashTiming.hold + ForgeSplashTiming.fadeOut, 3.60)
        XCTAssertLessThan(ForgeSplashTiming.reduceMotionHold, ForgeSplashTiming.hold)
        XCTAssertEqual(
            ForgeSplashTiming.pauseNanoseconds(reduceMotion: false),
            3_150_000_000
        )
        XCTAssertEqual(
            ForgeSplashTiming.pauseNanoseconds(reduceMotion: true),
            400_000_000
        )
        // Returning users get a short beat, never the full first-launch hold.
        XCTAssertEqual(ForgeSplashTiming.signedInHold, 0.90, accuracy: 0.001)
        XCTAssertLessThan(ForgeSplashTiming.signedInHold, ForgeSplashTiming.hold)
        XCTAssertGreaterThanOrEqual(ForgeSplashTiming.signedInHold, ForgeSplashTiming.brandFloor)
        XCTAssertGreaterThan(ForgeSplashTiming.signedInHold, ForgeSplashTiming.mountDelay)
        XCTAssertLessThanOrEqual(
            ForgeSplashTiming.signedInHold + ForgeSplashTiming.fadeOut,
            ForgeSplashTiming.freezeCeiling
        )
        XCTAssertLessThan(ForgeSplashTiming.mountDelay, ForgeSplashTiming.hold / 2)
        XCTAssertEqual(
            ForgeSplashTiming.hold + ForgeSplashTiming.fadeOut,
            3.50,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ForgeSplashTiming.pauseNanoseconds(reduceMotion: false, signedIn: true),
            900_000_000
        )
        XCTAssertEqual(
            ForgeSplashTiming.pauseNanoseconds(reduceMotion: true, signedIn: true),
            400_000_000
        )
        XCTAssertEqual(ForgeHaptics.strikeToken, "rigid")
        XCTAssertEqual(ForgeHaptic.press.token, "light")
        XCTAssertNotEqual(ForgeHaptics.strikeToken, ForgeHaptic.press.token)
    }

    /// Only Home sets the splash's readiness signal. Sign-in and onboarding
    /// must not wait for it, or every first launch runs to `freezeCeiling`.
    @MainActor
    func testSplashWaitsForHomeOnlyWhenHomeIsTheRoot() {
        XCTAssertTrue(ForgeSplashTiming.waitsForHomeAppear(root: .home))
        XCTAssertFalse(ForgeSplashTiming.waitsForHomeAppear(root: .authWelcome))
        XCTAssertFalse(ForgeSplashTiming.waitsForHomeAppear(root: .onboarding))
    }

    func testLaunchScreenMatchesSplashField() {
        // #09090B is the design-token background. The storyboard uses the
        // same sRGB components so the first frame does not step.
        XCTAssertEqual(ForgeSplashScreen.backdropHex, "09090B")
        XCTAssertEqual(ForgeSplashScreen.backdropHex, LaunchBrandField.backgroundHex)
        XCTAssertEqual(LaunchBrandField.backgroundHex, ForgeDesignTokens.ColorHex.background)
        XCTAssertEqual(ForgeSplashScreen.launchColorName, "LaunchBackground")
        XCTAssertEqual(ForgeSplashScreen.markAsset, LaunchBrandField.ariaMarkAsset)
    }

    /// LaunchScreen.storyboard, LaunchBrandField, and ForgeSplashScreen share
    /// one asset: ARIA's nest in its still pose. If the catalog lost it, the
    /// first SwiftUI frame would be a bare dark field, which the launch gate
    /// counts as blank.
    func testLaunchFieldShipsTheAriaNestExport() {
        XCTAssertEqual(LaunchBrandField.ariaMarkAsset, "LaunchAriaMark")
        XCTAssertEqual(ForgeSplashScreen.markAsset, "LaunchAriaMark")
        #if canImport(UIKit)
        let image = UIImage(
            named: LaunchBrandField.ariaMarkAsset,
            in: Bundle(for: AppStore.self),
            compatibleWith: nil
        )
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.size.width ?? 0, LaunchBrandField.markSide, accuracy: 0.5)
        XCTAssertEqual(image?.size.height ?? 0, LaunchBrandField.markSide, accuracy: 0.5)
        #endif
    }

    func testNotificationPromptWaitsForOnboarding() {
        XCTAssertEqual(ForgeNotificationScheduler.promptPolicy, "onboarding-after-sign-in")
        XCTAssertFalse(ForgeNotificationScheduler.syncPromptsWhenUndetermined)
        XCTAssertFalse(SleepAlarmScheduler.promptsWhenUndetermined)
    }

    func testImpactGlowStaysLocalized() {
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.maxLocalizedGlow, 0.28)
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.paintHz, 60)
    }

    func testStrikeLivesOnSplashNotWelcome() {
        XCTAssertEqual(ForgeStrikeGeometry.host, "splash")
        XCTAssertNotEqual(ForgeStrikeGeometry.host, "welcome")
        XCTAssertEqual(ForgeStrikeGeometry.duration, ForgeStrikeGeometry.splashDuration, accuracy: 0.001)
    }

    func testLogoLifeDoesNotRewriteRingPose() {
        XCTAssertEqual(AriaSigilLife.tickHz, 12, accuracy: 0.001)
        XCTAssertLessThanOrEqual(AriaSigilLife.tickHz, 12)
        XCTAssertEqual(AriaSigilLife.flicker(index: 1, time: 0.4, reduceMotion: true), 1, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilLife.wobble(index: 1, time: 0.4, reduceMotion: true), 0, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilLife.breathScale(time: 0.4, hero: true, reduceMotion: true), 1, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilLife.breathScale(time: 0.4, hero: false, reduceMotion: false), 1, accuracy: 0.0001)
        let f0 = AriaSigilLife.flicker(index: 0, time: 0.2, reduceMotion: false)
        let f1 = AriaSigilLife.flicker(index: 0, time: 1.0, reduceMotion: false)
        XCTAssertGreaterThan(abs(f0 - f1), 0.00001)
        XCTAssertGreaterThan(AriaSigilLife.breathScale(time: 0.4, hero: true, reduceMotion: false), 0.95)

        let poseA = AriaSigilGeometry.ellipse(index: 1, time: 0.4, state: .idle, reduceMotion: false)
        let poseB = AriaSigilGeometry.ellipse(index: 1, time: 0.4, state: .idle, reduceMotion: false)
        XCTAssertEqual(poseA.rotation, poseB.rotation, accuracy: 0.0001)
        XCTAssertEqual(poseA.opacity, poseB.opacity, accuracy: 0.0001)
    }

    func testContrastFlickerNeverDropsBelowCoveFloor() {
        for index in AriaSigilGeometry.contrastRingIndices {
            var t = 0.0
            while t < 4 {
                let painted = AriaSigilLife.paintedOpacity(index: index, time: t, reduceMotion: false)
                XCTAssertGreaterThanOrEqual(painted, AriaSigilGeometry.contrastFloor)
                t += 0.05
            }
        }
    }

    func testSplashFlameFlickerIsCapped() {
        XCTAssertEqual(ForgeStrikeGeometry.flameFlickerHz, 12, accuracy: 0.001)
        let a = ForgeStrikeGeometry.flameFlickerTime(0.04)
        let b = ForgeStrikeGeometry.flameFlickerTime(0.07)
        XCTAssertEqual(a, b, accuracy: 0.0001)
        XCTAssertGreaterThan(ForgeStrikeGeometry.flameFlickerTime(0.12), a)
    }

    func testSplashStrikeFinishesInsideTheHold() {
        XCTAssertEqual(ForgeStrikeGeometry.splashImpactTime, 0.777, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(ForgeStrikeGeometry.splashImpactTime, 0.74)
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.splashImpactTime, 0.82)
        XCTAssertLessThan(ForgeStrikeGeometry.splashImpactTime + 0.1, ForgeSplashTiming.hold)
        XCTAssertLessThanOrEqual(ForgeSplashTiming.hold + ForgeSplashTiming.fadeOut, ForgeSplashTiming.freezeCeiling)
        let sparks = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashImpactTime + 0.05,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        XCTAssertGreaterThan(sparks.impact, 0.08, "sparks still flying after impact")
        let reduced = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashImpactTime,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: true
        )
        XCTAssertLessThan(reduced.impact, 0.08, "Reduce Motion: static pose, no sparks")
        let windup = ForgeStrikeGeometry.pose(
            time: 0,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        let hit = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashImpactTime,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        let settled = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashDuration,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        XCTAssertGreaterThan(hit.impact, 0.9)
        XCTAssertLessThan(settled.hammerAngle, windup.hammerAngle)
        XCTAssertGreaterThan(settled.flameScale, windup.flameScale)
        XCTAssertEqual(settled.sparkTravel, 1, accuracy: 0.001)
        XCTAssertLessThan(settled.impact, 0.05)
    }

    func testStrikeAnticipatesThenHits() {
        let duration = ForgeStrikeGeometry.splashDuration
        let start = ForgeStrikeGeometry.pose(time: 0, duration: duration, reduceMotion: false)
        let gather = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.anticipationEnd * duration,
            duration: duration,
            reduceMotion: false
        )
        let hit = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.strikeImpactFraction * duration,
            duration: duration,
            reduceMotion: false
        )
        XCTAssertGreaterThan(gather.hammerAngle, start.hammerAngle, "anticipation pulls the hammer back")
        XCTAssertGreaterThan(hit.impact, start.impact)
        XCTAssertLessThan(hit.hammerAngle, start.hammerAngle)
        XCTAssertGreaterThan(hit.flameScale, start.flameScale)
    }

    func testReduceMotionFreezesTheStrike() {
        let settled = ForgeStrikeGeometry.pose(time: 0, duration: 1.85, reduceMotion: true)
        let later = ForgeStrikeGeometry.pose(time: 4, duration: 1.85, reduceMotion: true)
        XCTAssertEqual(settled.hammerAngle, later.hammerAngle, accuracy: 0.0001)
        XCTAssertEqual(settled.impact, later.impact, accuracy: 0.0001)
        XCTAssertEqual(settled.flameScale, later.flameScale, accuracy: 0.0001)
        XCTAssertEqual(settled.sparkTravel, later.sparkTravel, accuracy: 0.0001)
        let windup = ForgeStrikeGeometry.pose(time: 0, duration: 1.85, reduceMotion: false)
        XCTAssertGreaterThan(abs(settled.hammerAngle - windup.hammerAngle), 0.15)
    }

    func testStrikeAcceleratesThenRebounds() {
        let duration = ForgeStrikeGeometry.splashDuration
        func pose(_ time: Double) -> ForgeStrikePose {
            ForgeStrikeGeometry.pose(
                time: time,
                duration: duration,
                reduceMotion: false
            )
        }
        let windup = pose(0)
        let mid = pose(ForgeStrikeGeometry.splashImpactTime * 0.5)
        let hit = pose(ForgeStrikeGeometry.splashImpactTime)
        let bounce = pose(ForgeStrikeGeometry.splashImpactTime + 0.06)
        let linearMid = windup.hammerAngle + (hit.hammerAngle - windup.hammerAngle) * 0.5
        XCTAssertGreaterThan(mid.hammerAngle, linearMid, "quartic ease-in stays high at midpoint")
        XCTAssertGreaterThan(bounce.hammerAngle, hit.hammerAngle, "spring overshoot after impact")
        XCTAssertGreaterThanOrEqual(ForgeStrikeGeometry.splashImpactTime, 0.74)
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.splashImpactTime, 0.82)
        XCTAssertEqual(ForgeStrikeMotion.style, .accelerateRebound, "default ships Option A")
        XCTAssertTrue(ForgeStrikeMotion.allowsRebound)
        XCTAssertTrue(ForgeStrikeMotion.allowsImpactShake)
    }

    func testForgeAndRestLandsWithoutRebound() {
        let duration = ForgeStrikeGeometry.splashDuration
        func pose(_ time: Double) -> ForgeStrikePose {
            ForgeStrikeGeometry.pose(
                time: time,
                duration: duration,
                reduceMotion: false,
                style: .forgeAndRest
            )
        }
        let windup = pose(0)
        let mid = pose(ForgeStrikeGeometry.splashImpactTime * 0.5)
        let hit = pose(ForgeStrikeGeometry.splashImpactTime)
        let after = pose(ForgeStrikeGeometry.splashImpactTime + 0.06)
        let settled = pose(duration)
        let linearMid = windup.hammerAngle + (hit.hammerAngle - windup.hammerAngle) * 0.5
        XCTAssertGreaterThan(mid.hammerAngle, linearMid, "B still eases in, never linear")
        XCTAssertEqual(after.hammerAngle, hit.hammerAngle, accuracy: 0.001, "no rebound")
        XCTAssertEqual(settled.hammerAngle, hit.hammerAngle, accuracy: 0.001, "rests on the hearth")
        XCTAssertGreaterThan(settled.flameScale, windup.flameScale, "flame gathers, does not die")
        XCTAssertLessThan(settled.flameScale, 1.20, "rise, not a burst")
    }

    func testStrikeBudgetStaysLightweight() {
        XCTAssertFalse(ForgeStrikeBudget.usesBlur)
        XCTAssertFalse(ForgeStrikeBudget.usesShader)
        XCTAssertFalse(ForgeStrikeBudget.usesRaster)
        XCTAssertTrue(ForgeStrikeBudget.pausesAfterSequence)
        XCTAssertEqual(ForgeStrikeBudget.ghostTrails, 1)
        XCTAssertEqual(ForgeStrikeBudget.flameLayers, 3)
        XCTAssertLessThanOrEqual(ForgeStrikeBudget.maxPersistentDraws, 12)
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.paintHz, 60)
        XCTAssertGreaterThan(ForgeStrikeGeometry.impactSpikeWidth, 0.08)
        XCTAssertLessThanOrEqual(ForgeStrikeGeometry.maxLocalizedGlow, 0.28)
        let hit = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashImpactTime,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        XCTAssertLessThan(hit.stretch, 1, "squash on the strike")
        XCTAssertGreaterThan(hit.stretch, 0.80)
        let settled = ForgeStrikeGeometry.pose(
            time: ForgeStrikeGeometry.splashDuration,
            duration: ForgeStrikeGeometry.splashDuration,
            reduceMotion: false
        )
        XCTAssertEqual(settled.stretch, 1, accuracy: 0.02)
        let reduced = ForgeStrikeGeometry.pose(time: 0, duration: 1.85, reduceMotion: true)
        XCTAssertEqual(reduced.stretch, 1, accuracy: 0.001)
        XCTAssertLessThan(reduced.impact, 0.05)
    }

    func testSparksAreOneShotCanvasChips() {
        XCTAssertEqual(ForgeSparkBurst.kind, "canvas")
        XCTAssertEqual(ForgeSparkBurst.shape, "chip")
        XCTAssertNotEqual(ForgeSparkBurst.shape, "circle")
        XCTAssertGreaterThan(ForgeSparkBurst.gravity, 0)
        XCTAssertTrue(ForgeSparkBurst.oneShot)
        XCTAssertLessThanOrEqual(ForgeSparkBurst.maxLifetime, 0.6)
        XCTAssertEqual(ForgeSparkBurst.count, 10)
        XCTAssertEqual(ForgeSparkBurst.chips.count, ForgeSparkBurst.count)
        XCTAssertEqual(ForgeStrikeMotion.sparkBackend, "canvas")
        XCTAssertEqual(ForgeStrikeMotion.swingEasing, "anticipate+easeInQuart+spring")
        XCTAssertFalse(ForgeStrikeMotion.swingIsLinear)
    }
}
