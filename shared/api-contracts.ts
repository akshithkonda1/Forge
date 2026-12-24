export type ISODate = string;
export type ISODateTime = string;

export type SourceProvider =
  | "apple-health"
  | "oura"
  | "whoop"
  | "garmin"
  | "strava"
  | "manual";

export type CoachingStyle = "push-hard" | "balanced" | "patient" | "data-driven";

/** Hobby Fit v1 — mentality speak + labeled hobbies. Not a diagnosis. */
export type HobbyFitSignal = "quiet" | "open" | "drained_social" | "restored";
export type HobbyKind = "creative" | "social" | "outdoor" | "solo" | "learning";
export type HobbyInterest = "low" | "medium" | "high";
export type HobbyPath = "open_gently" | "restore_quiet" | "keep_rhythm" | "explore";

export interface HobbyFitHobby {
  id: string;
  label: string;
  kind: HobbyKind;
  interest: HobbyInterest;
  lastEngagedAt?: ISODate | ISODateTime;
}

export interface HobbyLifestyleTime {
  engagedThisWeek: number;
  trend: "quieter" | "steady" | "fuller";
  /** Coach copy. Never a shaming score. */
  line: string;
}

export interface HobbyFit {
  speak: string;
  signal?: HobbyFitSignal;
  confidence?: number;
  hobbies: HobbyFitHobby[];
  path?: HobbyPath;
  lifestyleTime?: HobbyLifestyleTime;
}

export type AriaContextDomain =
  | "sleep_dreams"
  | "lifestyle_hobbies"
  | "people"
  | "goals"
  | "health_constraints"
  | "mood_mentality";

export type AriaContextEngagementKind =
  | "surfaced"
  | "replied"
  | "acted"
  | "corrected"
  | "ignored";

export interface AriaContextItemSignals {
  surfaced: number;
  replied: number;
  acted: number;
  corrected: number;
  ignored: number;
}

export interface AriaContextDomainStats extends AriaContextItemSignals {
  mentions: number;
}

export interface AriaContextTombstone {
  id: string;
  domain: AriaContextDomain;
  deletedAt: ISODateTime;
  fingerprint?: string;
  reachedServer?: boolean;
}

export type FitnessGoal =
  | "build-muscle"
  | "lose-fat"
  | "improve-endurance"
  | "general-fitness"
  | "athletic-performance";

export type ExperienceLevel = "beginner" | "intermediate" | "advanced" | "elite";

export type WorkoutType = "strength" | "cardio" | "hiit" | "yoga" | "mobility" | "sport-specific";

export type WorkoutIntensity = "low" | "moderate" | "high" | "max";

export interface ApiError {
  message: string;
  code?: string;
  details?: Record<string, unknown>;
}

export interface UserProfile {
  name: string;
  fitnessGoals: FitnessGoal[];
  experienceLevel: ExperienceLevel;
  preferredWorkouts: WorkoutType[];
  coachingStyle: CoachingStyle;
  connectedDevices: string[];
  weeklySchedule: number[];
  /** IANA zone, e.g. "America/Chicago". Used for "today" when a request
   *  carries no `X-Forge-Timezone` header. */
  timezone?: string;
}

export interface IntegrationConnection {
  provider: SourceProvider;
  displayName: string;
  status: "connected" | "needs-auth" | "syncing" | "error";
  lastSyncedAt?: ISODateTime;
  errorMessage?: string;
}

export interface ReadinessData {
  overall: number;
  sleepQuality: number;
  recoveryScore: number;
  stressLevel: number;
  energyBank: number;
  generatedAt: ISODateTime;
}

export interface DailyMetrics {
  date: ISODate;
  steps: number;
  activeCalories: number;
  hrv: number;
  restingHR: number;
  deepSleep: number;
  totalSleep: number;
  sources: SourceProvider[];
}

export interface Exercise {
  id: string;
  name: string;
  sets: number;
  reps: number | string;
  weight?: number;
  restSeconds: number;
  notes?: string;
}

export interface WorkoutPlan {
  id: string;
  date: ISODate;
  name: string;
  type: WorkoutType;
  duration: number;
  intensity: WorkoutIntensity;
  exercises: Exercise[];
  generatedBy: "system" | "coach" | "user";
}

export interface SleepData {
  date: ISODate;
  totalHours: number;
  deepMinutes: number;
  remMinutes: number;
  lightMinutes: number;
  awakeMinutes: number;
  score: number;
  sources: SourceProvider[];
}

export interface WorkoutHistory {
  id: string;
  date: ISODate;
  name: string;
  type: WorkoutType;
  duration: number;
  volume: number;
  intensity: WorkoutIntensity;
  source: SourceProvider;
}

export interface PersonalRecord {
  exercise: string;
  value: number;
  unit: string;
  date: ISODate;
}

export interface DataChartCard {
  type: "data-chart";
  data: {
    title: string;
    values: number[];
    labels?: string[];
    insight: string;
    color?: string;
  };
}

export interface WorkoutPlanCard {
  type: "workout-plan";
  data: WorkoutPlan;
}

export interface ProgressComparisonCard {
  type: "progress-comparison";
  data: {
    title: string;
    current: number;
    previous: number;
    unit: string;
    insight: string;
  };
}

export type RichCard = DataChartCard | WorkoutPlanCard | ProgressComparisonCard;

export interface ChatMessage {
  id: string;
  role: "trainer" | "user";
  content: string;
  timestamp: ISODateTime;
  richCard?: RichCard;
}

export interface DashboardTodayResponse {
  profile: UserProfile;
  readiness: ReadinessData;
  dailyMetrics: DailyMetrics;
  todayWorkout: WorkoutPlan | null;
  recentSleep: SleepData[];
  recentWorkouts: WorkoutHistory[];
  personalRecords: PersonalRecord[];
  connections: IntegrationConnection[];
}

export interface ProfileResponse {
  profile: UserProfile;
  connections: IntegrationConnection[];
}

export interface UpdateProfileRequest {
  profile: Partial<UserProfile>;
}

export interface SleepListResponse {
  sleep: SleepData[];
}

export interface WorkoutTodayResponse {
  workout: WorkoutPlan | null;
}

export interface WorkoutHistoryResponse {
  workouts: WorkoutHistory[];
  personalRecords: PersonalRecord[];
}

export interface ProgressSummaryResponse {
  periodDays: number;
  workoutsCompleted: number;
  newPersonalRecords: PersonalRecord[];
  recoveryConsistencyDelta: number;
  summary: string;
}

/** `GET /chat/threads/current?limit=50&before=<nextCursor>`. Newest page
 *  first; `messages` are oldest-to-newest within the page. Pass `nextCursor`
 *  as `before` for the page of older messages. `limit` is 1-200. */
export interface ChatThreadResponse {
  threadId: string;
  messages: ChatMessage[];
  nextCursor: string | null;
  hasMore: boolean;
}

export interface SendChatMessageRequest {
  content: string;
}

export interface SendChatMessageResponse {
  userMessage: ChatMessage;
  trainerMessage: ChatMessage;
}

export interface HealthMetricInput {
  source: SourceProvider;
  metricType:
    | "steps"
    | "active-calories"
    | "hrv"
    | "resting-heart-rate"
    | "heart-rate"
    | "sleep-stage"
    | "body-weight"
    | "distance";
  startedAt: ISODateTime;
  endedAt?: ISODateTime;
  value: number;
  unit: string;
  metadata?: Record<string, unknown>;
}

export interface HealthBatchRequest {
  metrics: HealthMetricInput[];
}

export interface HealthBatchResponse {
  accepted: number;
  rejected: number;
  errors: ApiError[];
}

// ---------------------------------------------------------------------------
// ARIA coaching contract (Phase 1). Versioned interface for POST /ai/chat.
// Keep in sync with services/aria_engine.py. Do not add top-level response
// fields without bumping ARIA_SCHEMA_VERSION.
//   v1.1 — all data domains + per-domain data permissions + restricted_domains.
// ---------------------------------------------------------------------------

export const ARIA_SCHEMA_VERSION = "1.1";

export type AriaResponseType =
  | "insight"
  | "recommendation"
  | "plan"
  | "summary"
  | "clarification";

/** Every data domain ARIA can reason over. Each is independently grantable via
 *  AriaDataPermissions. */
export type AriaDataDomain =
  | "sleep"
  | "readiness"
  | "activity"
  | "training"
  | "chronotype"
  | "body"
  | "nutrition"
  | "profile"
  | "progress"
  | "lifestyle"
  | "aging"
  | "clinical_data"
  | "vitals";

/** Living user model ARIA reasons over, spanning every data domain. Absent
 *  signals are `null`, never omitted, so `missingFields` stays honest. */
export interface AriaContext {
  timestamp: ISODateTime;
  sleep: {
    durationMinutes: number | null;
    efficiency: number | null; // 0–1
    remMinutes: number | null;
    deepMinutes: number | null;
    hrv: number | null; // SDNN ms, during sleep
    restingHR: number | null;
    nightsAvailable: number | null; // history depth, gates personal baseline (≥3)
  };
  readiness: {
    hrv7DayTrend: number | null; // % vs 30-day baseline
    hrv30DayBaseline: number | null;
    recoveryScore: number | null; // 0–100
    hrvDaysAvailable: number | null; // history depth, gates confidence
  };
  training: {
    lastWorkoutType: string | null;
    lastWorkoutName: string | null;
    lastWorkoutDurationMinutes: number | null;
    hoursSinceLastWorkout: number | null;
    weeklyLoadScore: number | null; // null if < 3 sessions
    /** How the week is owned: user-fixed days, or ARIA rotates. */
    schedulePlanningMode: "fixed" | "rotate" | null;
    /** Sunday=0 … Saturday=6. Empty / omitted → default walking week. */
    weeklySplit: Array<{
      weekday: number;
      primary: string;
      extra: string | null;
      exerciseCount: number;
    }> | null;
    /** 0=Sunday … 6=Saturday in the user's local calendar. */
    sun0Weekday: number | null;
  };
  activity: {
    steps3DayAvg: number | null;
    activeCalories3DayAvg: number | null;
  };
  chronotype: {
    typicalSleepOnset: string | null; // "23:30"
    typicalWakeTime: string | null; // "07:00"
    consistencyScore: number | null; // 0–1
  };
  body: {
    weightKg: number | null;
    weightTrendKg: number | null; // signed 30-day delta
    bodyFatPct: number | null;
    vo2Max: number | null;
  };
  nutrition: {
    caloriesIn3DayAvg: number | null;
    proteinG3DayAvg: number | null;
    hydrationMl3DayAvg: number | null;
    calorieTarget: number | null;
  };
  profile: {
    primaryGoal: FitnessGoal | null;
    experienceLevel: ExperienceLevel | null;
    coachingStyle: CoachingStyle | null;
    constraints: string[]; // injuries, time, equipment
    /** Own-words training style. Mindset and method only; never a branded preset. */
    adaptiveTrainingModel?: string | null;
  };
  progress: {
    workoutsCompleted30d: number | null;
    newPersonalRecords: number | null;
    trainingLoadTrend: "rising" | "steady" | "falling" | null;
    recoveryConsistencyDelta: number | null;
  };
  lifestyle: {
    tags: string[];
    recentPatterns: string[];
    goals: string[];
    /** Hobby Fit v1. Speak phrase only in prompts; enum stays structured. */
    hobbyFit?: HobbyFit;
    socialEnergy0to10?: number | null;
  };
  /** Calendar vs fused training/biological age. Lifestyle comparison only. */
  aging?: {
    chronologicalAgeYears: number | null;
    biologicalAgeYears: number | null;
    fitnessAgeYears: number | null;
    vascularAgeYears: number | null;
    autonomicAgeYears: number | null;
    deltaYears: number | null;
    confidence: number | null;
    sources: string[];
    state: "younger" | "matched" | "older" | null;
  };
  /** Respiratory/metabolic/BP vitals. Observational only — ARIA is instructed
   *  to never diagnose a condition from these readings. */
  vitals?: {
    respiratoryRate: number | null; // breaths/min
    oxygenSaturationPct: number | null; // 0–100
    bloodPressureSystolic: number | null; // mmHg
    bloodPressureDiastolic: number | null; // mmHg
    meanArterialPressure: number | null; // mmHg, derived
    bloodGlucoseMgDl: number | null;
    bodyTemperatureC: number | null;
  };
  /** Structured Health records only (Non PHI). Names, never notes. */
  clinicalData?: {
    allergies: string[];
    medications: string[];
    conditions: string[];
    immunizations: string[];
    labResults: string[];
    procedures: string[];
  };
  /** Federal pharmacy context ARIA can pull: Health/saved plus names
   *  mentioned this turn, each resolved to brand, generic, archetype, disease. */
  medicationLayer?: {
    onFile: Array<{
      id: string;
      name: string;
      generic: string;
      brand?: string | null;
      archetype: string;
      disease: string;
      source: string;
    }>;
    mentioned: Array<{
      id: string;
      name: string;
      generic: string;
      brand?: string | null;
      archetype: string;
      disease: string;
      source: string;
    }>;
    archetypes: string[];
    diseases: string[];
  };
  /** Token-efficient conversational memory. Recent turns arrive verbatim;
   *  everything older is compressed into `summary` anchors so long histories
   *  don't grow the prompt without bound. Optional for older clients. */
  conversation?: {
    recentTurns: Array<{ role: "user" | "trainer"; content: string }>;
    summary?: string | null;
    totalTurns: number;
  };
}

/** Per-domain grants. Accepts a `{domain: boolean}` map, an `{allow|deny: []}`
 *  object, or an allow-list array. Omitted ⇒ allow-all (opt-out). Denied
 *  domains are redacted before ARIA reasons, and reported in restricted_domains. */
export type AriaDataPermissions =
  | Partial<Record<AriaDataDomain, boolean>>
  | { allow?: AriaDataDomain[]; deny?: AriaDataDomain[] }
  | AriaDataDomain[];

export interface AriaInsightCard {
  metric: string;
  current_value: string;
  vs_baseline: string;
  interpretation: string;
  priority: "high" | "medium" | "low";
}

export interface AriaRecommendationCard {
  action: string;
  rationale: string;
  timing: string;
  expected_effect: string;
}

export interface AriaSummaryCard {
  period_days: number;
  headline: string;
  win: string;
  risk: string;
  recommendation: string;
}

export interface AriaClarificationCard {
  question: string;
  why: string;
}

export type AriaCard =
  | AriaInsightCard
  | AriaRecommendationCard
  | AriaSummaryCard
  | AriaClarificationCard
  | null;

export interface AriaChatRequest {
  user_id: string;
  message: string;
  voice_mode?: boolean;
  /** Preferred: full structured context. */
  context?: AriaContext;
  /** Which domains ARIA may use this turn. Omitted ⇒ all allowed. */
  permissions?: AriaDataPermissions;
  /** Legacy fallback the engine still accepts (flat metric bag). */
  recent_metrics?: Record<string, number>;
  /** Typed sidecar from POST /ingest/url. Untrusted page data, not biometrics. */
  ariaFeed?: WebIngestAriaFeed;
}

/** Versioned response envelope. The first seven fields are canonical (schema
 *  v1.1); the remainder is the compatibility layer for the deployed chat UI. */
export interface AriaResponseEnvelope {
  schema_version: typeof ARIA_SCHEMA_VERSION;
  response_type: AriaResponseType;
  confidence: number; // 0.0–1.0, calibrated
  confidence_reason: string; // why confidence is this level (required < 0.5)
  prose_summary: string; // 1–3 sentences, mandatory voice-mode fallback
  card: AriaCard;
  restricted_domains: AriaDataDomain[]; // domains the user turned off this turn
  // --- compatibility layer ---
  message: string; // chat-bubble text (may be richer than prose_summary)
  suggested_actions: string[];
  model: string; // model the live path would route to
  context_updates?: { relationship_level: number };
  memory_reference?: string | null;
  missing_fields?: string[];
  /** Present when the request included ariaFeed. Null when dropped (denied domain, unsafe text, or a safety lock). */
  sharedPage?: WebIngestAriaFeed | null;
}

// ---------------------------------------------------------------------------
// Biometrics substrate (POST /ai/observe). Classify raw samples from any
// source onto canonical types, fuse with stored metrics, model the body over
// time + in real time, and project onto AriaContext. Mirrors
// services/biometrics/*. Statistical/physiological estimators implement a
// pluggable interface a trained model can later replace.
// ---------------------------------------------------------------------------

export type BiometricSystem =
  | "cardiovascular"
  | "autonomic"
  | "respiratory"
  | "metabolic"
  | "activity"
  | "sleep"
  | "body"
  | "nutrition";

/** One raw reading. Any of the identifier fields may carry the metric name
 *  (our contract type, an Apple Health identifier, or a third-party label);
 *  the server resolves it to a canonical MetricType. */
export interface HealthSample {
  metric?: string;
  metricType?: string;
  type?: string;
  identifier?: string;
  name?: string;
  value: number;
  unit?: string;
  timestamp?: ISODateTime;
  startedAt?: ISODateTime;
  source?: string;
  stage?: string; // for sleep-stage samples: "deep" | "rem" | "light" | "awake"
}

export interface ObserveRequest {
  user_id: string;
  samples?: HealthSample[];
  include_stored?: boolean; // default true — fuse with metrics already in the app
  age_years?: number;       // chronological age — aging fusion + HR-reserve / VO2max
  sex_female?: boolean;     // optional sex for age-normed VO2
  permissions?: AriaDataPermissions;
  message?: string;         // when set, also returns an aria_response in one round-trip
  voice_mode?: boolean;
}

export interface BiometricEstimate {
  name: string;
  value: number | null;
  state: string;
  confidence: number;
  method: string; // "robust_baseline" | "formula:map" | "fusion:recovery" | "model:<id>"
  detail: string;
}

export interface MetricStateDTO {
  metric: string;
  latest: number | null;
  baseline: number | null;
  n: number;
  state: string; // normal | elevated | depressed | anomalous | rising | falling
  confidence: number;
  detail: string;
}

export interface SystemStateDTO {
  system: BiometricSystem;
  status: string; // nominal | attention | strained | balanced | recovered
  summary: string;
  confidence: number;
  metrics: Record<string, MetricStateDTO>;
  derived: Record<string, BiometricEstimate>;
}

export interface BodySnapshot {
  generated_at: ISODateTime;
  confidence: number;
  observation_count: number;
  sources: string[];
  systems: Record<string, SystemStateDTO>;
  derived: Record<string, BiometricEstimate>; // recovery, mean_arterial_pressure, vo2_max_est, ...
  anomalies: { metric: string; value: number | null; detail: string }[];
}

export interface ObserveResponse {
  classification: {
    accepted: number;
    rejected: number;
    rejects: { reason: string; raw: unknown }[];
  };
  snapshot: BodySnapshot;
  aria_context: AriaContext & { missing_fields: string[] };
  restricted_domains: AriaDataDomain[];
  aria_response?: AriaResponseEnvelope; // present only when `message` was supplied
  daily_story: DailyStory | null;
}

/** ARIA's daily story: a short narrative plus a handful of actionable
 *  insights, fused from whatever domains this turn already has (readiness /
 *  aging / activity / sleep today — a connected vendor source, e.g. via
 *  Terra, slots in later since aging fusion already accepts vendor ages by
 *  source name). Rotates every 18-24h on a rolling window, not a calendar-day
 *  reset; unchanged between calls until the backend decides a new one is
 *  due. Mirrors services/daily_story.py. */
export interface DailyStory {
  generated_at: ISODateTime;
  narrative: string;
  insights: DailyStoryInsight[];
  sources: string[]; // e.g. ["apple-health"], later also vendor names
}

export interface DailyStoryInsight {
  text: string;
  domain: string; // "aging" | "readiness" | "activity" | "sleep"
  evidence: string;
}

// ---------------------------------------------------------------------------
// Web ingestion (POST /ingest/url; future POST /v1/ingest/url). Issue #365.
// Server-side HTTPS fetch + readable-text / schema.org JSON-LD extract.
// Output is a typed sidecar for ARIA — never a biometric or clinical row.
// Keep in sync with services/web_ingest.py and routes/ingest.py.
// ---------------------------------------------------------------------------

export type WebIngestKind =
  | "recipe"
  | "exercise-plan"
  | "how-to"
  | "article"
  | "generic";

export interface IngestUrlRequest {
  url: string;
  /** When true, persist a sanitized short-term memory note if Rowan allows. */
  persistMemory?: boolean;
}

export interface RecipeExtract {
  kind: "recipe";
  name: string;
  description?: string | null;
  ingredients: string[];
  instructions: string[];
  prepTime?: string | null;
  cookTime?: string | null;
  totalTime?: string | null;
  recipeYield?: string | null;
  nutrition?: Record<string, string> | null;
}

export interface ExercisePlanExtract {
  kind: "exercise-plan";
  name: string;
  description?: string | null;
  activityDuration?: string | null;
  exerciseType?: string | null;
  intensity?: string | null;
  workPattern?: string | null;
  additionalVariable?: string | null;
}

export interface HowToStep {
  name?: string;
  text: string;
}

export interface HowToExtract {
  kind: "how-to";
  name: string;
  description?: string | null;
  steps: HowToStep[];
  totalTime?: string | null;
  supply: string[];
  tool: string[];
}

export interface ArticleExtract {
  kind: "article";
  headline: string;
  description?: string | null;
  author?: string | null;
  text: string;
}

export interface GenericExtract {
  kind: "generic";
  title: string;
  text: string;
}

export type WebIngestExtract =
  | RecipeExtract
  | ExercisePlanExtract
  | HowToExtract
  | ArticleExtract
  | GenericExtract;

export interface WebIngestAriaFeed {
  domain: AriaDataDomain;
  summary: string;
  facts: string[];
  /** Required. Callers must not fold this into measured AriaContext fields. */
  untrusted: true;
  sourceUrl: string;
}

export interface WebIngestMemoryCandidate {
  text: string;
  category: string;
  folder: string;
  persisted: boolean;
}

export interface IngestUrlResponse {
  url: string;
  finalUrl: string;
  title: string;
  kind: WebIngestKind;
  extract: WebIngestExtract;
  readableText: string;
  schemaTypes: string[];
  ariaFeed: WebIngestAriaFeed;
  memoryCandidate: WebIngestMemoryCandidate;
}

// ---------------------------------------------------------------------------
// Request conventions shared by every client.
// ---------------------------------------------------------------------------

/** The user's IANA time zone. The server uses it to decide what "today" is. */
export const TIMEZONE_HEADER = "X-Forge-Timezone";
/** Signed minutes east of UTC. Sent alongside the zone name as a fallback. */
export const UTC_OFFSET_HEADER = "X-Forge-UTC-Offset-Minutes";
/** Present on every response. Quote it when reporting a failed request. */
export const REQUEST_ID_HEADER = "x-request-id";

export interface ApiErrorBody {
  message: string;
  code?: string;
  /** Only on 500s: the id the server logged the failure under. */
  requestId?: string;
}

// ---------------------------------------------------------------------------
// Account: export and deletion.
// ---------------------------------------------------------------------------

export interface AccountExportItem {
  /** What the row is: "profile", "workout", "sleep", "chat", "aria.vault", ... */
  kind: string;
  key: string;
  data: Record<string, unknown>;
}

/** `GET /me/export?limit=200&cursor=<nextCursor>`. Health samples are not
 *  included: they never leave the phone. */
export interface AccountExportResponse {
  exportedAt: ISODateTime;
  items: AccountExportItem[];
  nextCursor: string | null;
  hasMore: boolean;
}

/** `DELETE /me`. Safe to repeat. A 502 with code `account_delete_incomplete`
 *  means the data is gone but a later step failed: call it again. */
export interface AccountDeleteResponse {
  deleted: true;
  items: number;
  uploads: { status: "deleted" | "skipped"; deleted: number };
  identity: "deleted" | "skipped";
}

// ---------------------------------------------------------------------------
// Streaming chat. `POST /ai/chat/stream` takes the `/ai/chat` request body and
// answers with `text/event-stream`. The text is the finished, checked reply,
// sentence by sentence; it is never the model's raw token stream.
// ---------------------------------------------------------------------------

export type AriaChatStreamEvent =
  | { event: "start"; data: Record<string, never> }
  | { event: "delta"; data: { index: number; text: string } }
  /** `data` is the complete `/ai/chat` response object. */
  | { event: "done"; data: Record<string, unknown> }
  | { event: "error"; data: ApiErrorBody & { status: number } };

// ---------------------------------------------------------------------------
// Offline mode. Before the person loses signal, `POST /ai/offline-pack` plans
// every day of the window. Offline, the phone checks each day's rules in
// order and takes the first match (a rule with `when: null` always matches and
// is always last). The phone's own readings never leave it. Afterwards
// `POST /ai/offline-recap` reports which rule ran each day, as rule ids only.
// Reference evaluator: backend/infra/lambda/aria_core/offline_pack.py
// `pick_rule`. Shared cases: shared/offline-pack-cases.json.
// ---------------------------------------------------------------------------

export interface OfflinePackRequest {
  /** ISO dates, the person's own calendar. At most 14 days, starting within 60. */
  start: string;
  end: string;
  /** Optional, one short line ("camping at Yosemite"). */
  reason?: string;
  weeklySplit?: Array<{ weekday: number; primary: string; extra?: string | null; exerciseCount?: number }>;
  experience?: string;
}

export type OfflineRuleId = "planned" | "short_sleep" | "low_readiness";

export interface OfflinePackRule {
  id: OfflineRuleId;
  when: { metric: "sleepHours" | "readinessScore"; op: "lt"; value: number } | null;
  step: string;
  stance: "protect" | "proceed" | "rest";
}

export interface OfflinePackDay {
  date: string;
  /** 0 = Sunday. */
  weekday: number;
  isRest: boolean;
  session: Record<string, unknown>;
  rules: OfflinePackRule[];
}

export interface OfflinePack {
  version: 1;
  generatedAt: string;
  window: { start: string; end: string; reason: string | null; days: number };
  days: OfflinePackDay[];
  safety: "on-device";
  /** Whether the reason was kept as a short-term memory (Remember me on). */
  remembered: boolean;
}

export interface OfflineRecapRequest {
  start: string;
  end: string;
  reason?: string;
  /** The rule the phone picked, one per day it ran. */
  followed: OfflineRuleId[];
  localTurns?: number;
}

// ---------------------------------------------------------------------------
// Every route the backend serves. The server's own table is
// backend/infra/lambda/route_table.py; backend/tests/test_route_table.py fails
// when this list and that table disagree, in either direction.
// ---------------------------------------------------------------------------

export type ApiRouteAuth = "jwt" | "public";

export interface ApiRoute {
  method: "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
  /** `{name}` marks a path parameter. */
  path: string;
  auth: ApiRouteAuth;
}

export const API_ROUTES: readonly ApiRoute[] = [
  { method: "GET", path: "/health", auth: "public" },
  { method: "GET", path: "/devices/catalog", auth: "public" },
  { method: "POST", path: "/devices/catalog/seen", auth: "jwt" },
  { method: "GET", path: "/me", auth: "jwt" },
  { method: "PUT", path: "/me/profile", auth: "jwt" },
  { method: "GET", path: "/me/export", auth: "jwt" },
  { method: "DELETE", path: "/me", auth: "jwt" },
  { method: "GET", path: "/dashboard/today", auth: "jwt" },
  { method: "GET", path: "/sleep", auth: "jwt" },
  { method: "GET", path: "/workouts/today", auth: "jwt" },
  { method: "GET", path: "/workouts/history", auth: "jwt" },
  { method: "GET", path: "/progress/summary", auth: "jwt" },
  { method: "GET", path: "/chat/threads/current", auth: "jwt" },
  { method: "POST", path: "/sleep/sessions", auth: "jwt" },
  { method: "POST", path: "/workouts/logs", auth: "jwt" },
  { method: "POST", path: "/health/batch", auth: "jwt" },
  { method: "POST", path: "/integrations/open-wearables/webhook", auth: "public" },
  { method: "POST", path: "/integrations/{provider}/sync", auth: "jwt" },
  { method: "POST", path: "/cycle/report-upload", auth: "jwt" },
  { method: "POST", path: "/cycle/predict", auth: "jwt" },
  { method: "POST", path: "/account/export", auth: "jwt" },
  { method: "POST", path: "/account/export/consume", auth: "jwt" },
  { method: "POST", path: "/chat/threads/current/messages", auth: "jwt" },
  { method: "POST", path: "/ai/router", auth: "jwt" },
  { method: "POST", path: "/ai/archetype", auth: "jwt" },
  { method: "POST", path: "/ai/chat", auth: "jwt" },
  { method: "POST", path: "/ai/chat/stream", auth: "jwt" },
  { method: "GET", path: "/ai/voice", auth: "jwt" },
  { method: "PUT", path: "/ai/voice", auth: "jwt" },
  { method: "POST", path: "/ai/weekly-review", auth: "jwt" },
  { method: "POST", path: "/ai/observe", auth: "jwt" },
  { method: "POST", path: "/ai/feedback/reaction", auth: "jwt" },
  { method: "POST", path: "/ai/feedback/plan-outcome", auth: "jwt" },
  { method: "POST", path: "/ai/offline-pack", auth: "jwt" },
  { method: "POST", path: "/ai/offline-recap", auth: "jwt" },
  { method: "POST", path: "/intelligence/today", auth: "jwt" },
  { method: "POST", path: "/intelligence/workout-cue", auth: "jwt" },
  { method: "POST", path: "/intelligence/orchestrate", auth: "jwt" },
  { method: "POST", path: "/sleep/environment-check", auth: "jwt" },
  { method: "POST", path: "/workouts/form-check", auth: "jwt" },
  { method: "POST", path: "/ingest/url", auth: "jwt" },
  { method: "POST", path: "/v1/ingest/url", auth: "jwt" },
  { method: "POST", path: "/coach/messages", auth: "jwt" },
  { method: "POST", path: "/coach/workout-plan", auth: "jwt" },
  { method: "POST", path: "/coach/sleep-insight", auth: "jwt" },
  { method: "POST", path: "/coach/progress-review", auth: "jwt" },
  { method: "POST", path: "/watch/aria/suggest", auth: "jwt" },
];
