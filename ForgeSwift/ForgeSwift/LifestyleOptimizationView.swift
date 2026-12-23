import SwiftUI
import UIKit
import HealthKit
import ForgeCore

struct AIOptimizationContent: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var vm: LifestyleViewModel
    @ObservedObject var locationLogger: LocationMealLogger
    @State private var showsMoreInsights = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expandTransition: AnyTransition {
        reduceMotion
            ? AnyTransition.opacity
            : AnyTransition.opacity.combined(with: .scale(scale: 0.97, anchor: .top))
    }

    var body: some View {
        // Your life, broken down, then tomorrow; the numbers and tools behind
        // the breakdown wait behind one disclosure.
        LazyVStack(spacing: ForgeLayout.sectionGap) {
            LifeBreakdownCard(vm: vm)
            ReadinessForecastCard(compact: true)
            moreInsightsLink
            if showsMoreInsights {
                moreInsights
            }
        }
    }

    private var moreInsightsLink: some View {
        ForgeTextLink(title: "The numbers behind it", accent: .vitality, expanded: showsMoreInsights) {
            if reduceMotion {
                showsMoreInsights.toggle()
            } else {
                withForgeMotion(ForgeMotion.smooth) { showsMoreInsights.toggle() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Deeper analysis waits behind the disclosure; every card stays reachable.
    private var moreInsights: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            if let stats = vm.healthStats {
                LiveHealthDashboard(stats: stats, trends: vm.weeklyTrends)
            }
            if !vm.aiWorkouts.isEmpty {
                AIWorkoutSuggestionsCard(workouts: vm.aiWorkouts)
            }
            LocationQuickLogCard(locationLogger: locationLogger, vm: vm)
            AILifeAnalysisCard(metrics: vm.metrics, today: .current(vm: vm, store: store), analysis: vm.aiLifeAnalysis, isLive: vm.aiInsightsLive)
            AIRecommendationsCard(recommendations: vm.recommendations, store: store)
            OptimizationGoalsCard(vm: vm)

            if let stats = vm.healthStats {
                RecoveryMetricsCard(stats: stats, trends: vm.weeklyTrends)
            }
        }
        .transition(expandTransition)
    }
}

struct LocationQuickLogCard: View {
    @ObservedObject var locationLogger: LocationMealLogger
    @ObservedObject var vm: LifestyleViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Quick Location Log") {
                if locationLogger.isDetectingLocation {
                    ProgressView().controlSize(.mini)
                        .accessibilityLabel("Finding nearby restaurants")
                }
            }

            Text("Detect nearby restaurants and log meals in one tap. Location stays on this iPhone.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()

            ForgeSecondaryButton(
                title: locationLogger.isDetectingLocation ? "Detecting location..." : "Detect Current Location & Log Meal",
                icon: "location.circle.fill",
                accent: .ember,
                isLoading: locationLogger.isDetectingLocation
            ) {
                Task { await locationLogger.detectCurrentLocationAndLog() }
            }

            if let error = locationLogger.errorMessage {
                Text(error)
                    .font(HomeType.body)
                    .foregroundStyle(Color.danger)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .amber)
    }
}

struct LocationMealConfirmationSheet: View {
    let venue: String
    let items: [MenuItem]
    let onLog: (MenuItem) -> Void
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Text("Select what you ate. Macros write to Apple Health.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()

                    if items.isEmpty {
                        ForgeEmptyNote(
                            title: "No menu items found",
                            message: "Try Eating out to browse and log a meal.",
                            systemImage: "fork.knife",
                            tint: .amber
                        )
                        .forgeWell()
                    }

                    ForEach(items) { item in
                        itemRow(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .forgeScreenBackground(accent: .amber)
            .navigationTitle(venue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", action: onDismiss)
                }
            }
        }
    }

    private func itemRow(_ item: MenuItem) -> some View {
        Button {
            ForgeHaptics.play(.press)
            onLog(item)
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeListRow(
                    icon: "fork.knife",
                    iconColor: .amber,
                    title: item.name,
                    subtitle: "\(item.calories) cal · \(item.protein)g protein"
                )
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: FDS.Icon.xl, weight: .semibold))
                    .foregroundStyle(Color.ember)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(item.calories) cal, \(item.protein)g protein")
        .accessibilityHint("Logs this meal")
    }
}

