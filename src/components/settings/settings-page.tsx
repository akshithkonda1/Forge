"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { motion, useReducedMotion, type Variants } from "framer-motion";
import {
  Dumbbell,
  Watch,
  Bell,
  Shield,
  CreditCard,
  HelpCircle,
  Info,
  LogOut,
  ChevronRight,
  Plus,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { useAppStore } from "@/stores/useAppStore";
import { useToast } from "@/stores/useToast";
import { Sheet } from "@/components/ui/sheet";
import { PageHeader } from "@/components/ui/card";
import { AriaCompanionControls } from "@/components/settings/aria-companion-controls";
import { AriaVoicePicker, defaultVoiceSelection } from "@/components/settings/aria-voice-picker";
import type { AriaVoiceSelection } from "@/lib/aria-voice";
import type { FitnessGoal, WorkoutType } from "@/types";
import {
  loadEgressLog,
  loadMemoryNotes,
  saveMemoryNotes,
  visiblePatterns,
  type EgressEvent,
  type MemoryNote,
} from "@/lib/on-device-privacy";

const fitnessGoalLabels: Record<FitnessGoal, string> = {
  "build-muscle": "Build Muscle",
  "lose-fat": "Lose Fat",
  "improve-endurance": "Improve Endurance",
  "general-fitness": "General Fitness",
  "athletic-performance": "Athletic Performance",
};

const workoutTypeLabels: Record<WorkoutType, string> = {
  strength: "Strength",
  cardio: "Cardio",
  hiit: "HIIT",
  yoga: "Yoga",
  mobility: "Mobility",
  "sport-specific": "Sport-Specific",
};

const experienceLevelLabels: Record<string, string> = {
  beginner: "Beginner",
  intermediate: "Intermediate",
  advanced: "Advanced",
  elite: "Elite",
};

const dayLabels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

// ---------- Animation Variants ----------

const containerVariants: Variants = {
  hidden: { opacity: 0 },
  visible: {
    opacity: 1,
    transition: {
      staggerChildren: 0.06,
      delayChildren: 0.1,
    },
  },
};

const itemVariants: Variants = {
  hidden: { opacity: 0, y: 12 },
  visible: {
    opacity: 1,
    y: 0,
    transition: { duration: 0.4, ease: [0.25, 0.46, 0.45, 0.94] as const },
  },
};

// ---------- Sub-components ----------

function SectionHeader({ children }: { children: React.ReactNode }) {
  return (
    <motion.h3
      variants={itemVariants}
      className="type-eyebrow mb-3 mt-6"
    >
      {children}
    </motion.h3>
  );
}

function SectionCard({ children }: { children: React.ReactNode }) {
  return (
    <motion.div
      variants={itemVariants}
      className="divide-y divide-border overflow-hidden rounded-2xl bg-surface"
    >
      {children}
    </motion.div>
  );
}

function SettingsRow({
  icon,
  iconColor,
  label,
  value,
  showChevron = false,
  rightElement,
  onClick,
}: {
  icon?: React.ReactNode;
  iconColor?: string;
  label: string;
  value?: React.ReactNode;
  showChevron?: boolean;
  rightElement?: React.ReactNode;
  onClick?: () => void;
}) {
  const className = cn(
    "flex min-h-[var(--tap-min)] w-full items-center justify-between px-4 py-3 text-left",
    onClick && "active:bg-surface-hover transition-colors"
  );
  const inner = (
    <>
      <div className="flex items-center gap-3">
        {icon && (
          <span className={cn("flex-shrink-0", iconColor || "text-text-secondary")} aria-hidden>
            {icon}
          </span>
        )}
        <span className="text-sm font-medium text-text-primary">{label}</span>
      </div>
      <div className="flex items-center gap-2">
        {value && (
          <span className="text-sm text-text-secondary">{value}</span>
        )}
        {rightElement}
        {showChevron && (
          <ChevronRight size={16} className="text-text-muted" aria-hidden />
        )}
      </div>
    </>
  );

  if (onClick) {
    return (
      <button type="button" onClick={onClick} className={className}>
        {inner}
      </button>
    );
  }

  return <div className={className}>{inner}</div>;
}

function ToggleSwitch({
  enabled,
  onToggle,
  label,
}: {
  enabled: boolean;
  onToggle: () => void;
  label: string;
}) {
  const reduceMotion = useReducedMotion();
  return (
    <button
      type="button"
      role="switch"
      aria-checked={enabled}
      aria-label={label}
      onClick={(e) => {
        e.stopPropagation();
        onToggle();
      }}
      className={cn(
        "relative inline-flex h-7 w-12 flex-shrink-0 items-center rounded-full",
        "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ember/50",
        enabled ? "bg-ember" : "bg-border-light"
      )}
    >
      <motion.span
        className="inline-block h-5 w-5 rounded-full bg-white shadow-md"
        animate={{ x: enabled ? 24 : 4 }}
        transition={
          reduceMotion ? { duration: 0 } : { type: "spring", stiffness: 500, damping: 30 }
        }
      />
    </button>
  );
}

function Pill({ children, variant = "default" }: { children: React.ReactNode; variant?: "default" | "ember" }) {
  return (
    <span
      className={cn(
        "inline-flex items-center rounded-full px-3 py-1 text-xs font-medium",
        variant === "ember"
          ? "bg-ember/15 text-ember"
          : "bg-surface-elevated text-text-secondary"
      )}
    >
      {children}
    </span>
  );
}

// ---------- Main Component ----------

const DEVICE_OPTIONS = [
  "Apple Watch",
  "Garmin",
  "Oura Ring",
  "Fitbit",
  "Samsung Galaxy Watch",
  "Whoop",
];

type SettingsSheet =
  | "name"
  | "devices"
  | "schedule"
  | "privacy"
  | "patterns"
  | "egress"
  | "memory"
  | "subscription"
  | "help"
  | "about"
  | "logout"
  | null;

export default function SettingsPage() {
  const router = useRouter();
  const { userProfile, updateProfile, notificationPrefs, setNotificationPref, resetSession } =
    useAppStore();
  const showToast = useToast((s) => s.show);
  const [sheet, setSheet] = useState<SettingsSheet>(null);
  const [draftName, setDraftName] = useState(userProfile.name);
  const [voiceSelection, setVoiceSelection] = useState<AriaVoiceSelection>(
    defaultVoiceSelection()
  );
  const [lastVoiceSpeak, setLastVoiceSpeak] = useState<Record<string, unknown> | null>(
    null
  );
  const [memoryNotes, setMemoryNotes] = useState<MemoryNote[]>(() => loadMemoryNotes());
  const [draftMemory, setDraftMemory] = useState("");
  const [egressLog] = useState<EgressEvent[]>(() => loadEgressLog());

  const handleToggle = (key: keyof typeof notificationPrefs) => {
    setNotificationPref(key, !notificationPrefs[key]);
  };

  // Derive initials from name
  const initials = userProfile.name
    .split(" ")
    .map((n) => n[0])
    .join("")
    .toUpperCase()
    .slice(0, 2);

  // Map weeklySchedule numbers to day labels
  const scheduleDays = userProfile.weeklySchedule
    .map((d) => dayLabels[d])
    .join(" / ");

  return (
    <motion.div
      className="px-4 pb-8 pt-4"
      variants={containerVariants}
      initial="hidden"
      animate="visible"
    >
      {/* Page Title */}
      <motion.div variants={itemVariants} className="mb-5">
        <PageHeader title="Settings" subtitle="Your profile, ARIA and preferences." />
      </motion.div>

      {/* ===== 1. Profile Section ===== */}
      <motion.div
        variants={itemVariants}
        className="flex flex-col items-center rounded-2xl bg-surface px-4 py-6"
      >
        {/* Avatar */}
        <div
          className="flex h-20 w-20 items-center justify-center rounded-full"
          style={{
            background: "linear-gradient(135deg, #FF4D00, #FF6B2B)",
          }}
        >
          <span className="type-page-title text-text-primary">{initials}</span>
        </div>

        {/* Name + Edit */}
        <div className="mt-4 flex items-center gap-2">
          <h2 className="type-title text-text-primary">
            {userProfile.name}
          </h2>
          <button
            type="button"
            onClick={() => {
              setDraftName(userProfile.name);
              setSheet("name");
            }}
            className="text-sm font-medium text-ember transition-colors hover:text-ember-light focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ember/50"
            aria-label="Edit name"
          >
            Edit
          </button>
        </div>

        {/* Experience level pill + member since */}
        <div className="mt-3 flex items-center gap-3">
          <Pill variant="ember">
            {experienceLevelLabels[userProfile.experienceLevel]}
          </Pill>
          <span className="text-xs text-text-tertiary">
            Member since Jan 2026
          </span>
        </div>
      </motion.div>

      {/* ===== 2. ARIA ===== */}
      <SectionHeader>ARIA</SectionHeader>
      <SectionCard>
        <AriaCompanionControls SettingsRow={SettingsRow} />
        <AriaVoicePicker
          SettingsRow={SettingsRow}
          selection={voiceSelection}
          lastSpeakBody={lastVoiceSpeak}
          onSelect={(next, speakBody) => {
            setVoiceSelection(next);
            setLastVoiceSpeak(speakBody);
          }}
        />
        <div className="px-4 py-3">
          <p className="mb-2 text-sm font-medium text-text-primary">
            Training Goals
          </p>
          <div className="flex flex-wrap gap-2">
            {userProfile.fitnessGoals.map((goal) => (
              <Pill key={goal} variant="ember">
                {fitnessGoalLabels[goal]}
              </Pill>
            ))}
          </div>
        </div>
      </SectionCard>

      {/* ===== 3. Connected Devices ===== */}
      <SectionHeader>Connected Devices</SectionHeader>
      <SectionCard>
        {userProfile.connectedDevices.map((device) => (
          <SettingsRow
            key={device}
            icon={<Watch size={18} />}
            iconColor="text-steel"
            label={device}
            value={
              <span className="inline-flex items-center gap-1.5 text-xs">
                <span className="inline-block h-2 w-2 rounded-full bg-success" />
                Connected
              </span>
            }
            showChevron
            onClick={() => setSheet("devices")}
          />
        ))}
        {/* Add Device */}
        <button
          type="button"
          onClick={() => setSheet("devices")}
          className="flex w-full items-center gap-3 px-4 py-3 transition-colors active:bg-surface-hover"
        >
          <span className="flex h-8 w-8 items-center justify-center rounded-full border border-dashed border-border-light">
            <Plus size={16} className="text-text-tertiary" />
          </span>
          <span className="text-sm font-medium text-ember">Add Device</span>
        </button>
      </SectionCard>

      {/* ===== 4. Workout Preferences ===== */}
      <SectionHeader>Workout Preferences</SectionHeader>
      <SectionCard>
        {/* Preferred workout types */}
        <div className="px-4 py-3">
          <p className="mb-2 text-sm font-medium text-text-primary">
            Preferred Types
          </p>
          <div className="flex flex-wrap gap-2">
            {userProfile.preferredWorkouts.map((type) => (
              <Pill key={type}>
                {workoutTypeLabels[type]}
              </Pill>
            ))}
          </div>
        </div>
        {/* Training schedule */}
        <SettingsRow
          icon={<Dumbbell size={18} />}
          iconColor="text-ember"
          label="Training Schedule"
          value={scheduleDays || "Not set"}
          showChevron
          onClick={() => setSheet("schedule")}
        />
        {/* Equipment */}
        <SettingsRow
          label="Equipment"
          value="Commercial Gym"
        />
      </SectionCard>

      {/* ===== 5. Notifications ===== */}
      <SectionHeader>Notifications</SectionHeader>
      <SectionCard>
        <SettingsRow
          icon={<Bell size={18} />}
          iconColor="text-ember"
          label="Workout Reminders"
          rightElement={
            <ToggleSwitch
              enabled={notificationPrefs.workoutReminders}
              label="Workout reminders"
              onToggle={() => handleToggle("workoutReminders")}
            />
          }
        />
        <SettingsRow
          icon={<Bell size={18} />}
          iconColor="text-steel"
          label="ARIA Insights"
          rightElement={
            <ToggleSwitch
              enabled={notificationPrefs.aiInsights}
              label="ARIA insights"
              onToggle={() => handleToggle("aiInsights")}
            />
          }
        />
        <SettingsRow
          icon={<Bell size={18} />}
          iconColor="text-success"
          label="Overnight alerts"
          rightElement={
            <ToggleSwitch
              enabled={notificationPrefs.recoveryAlerts}
              label="Overnight alerts"
              onToggle={() => handleToggle("recoveryAlerts")}
            />
          }
        />
        <SettingsRow
          icon={<Bell size={18} />}
          iconColor="text-text-secondary"
          label="Weekly Summary"
          rightElement={
            <ToggleSwitch
              enabled={notificationPrefs.weeklySummary}
              label="Weekly summary"
              onToggle={() => handleToggle("weeklySummary")}
            />
          }
        />
      </SectionCard>

      {/* ===== 6. More ===== */}
      <SectionHeader>More</SectionHeader>
      <SectionCard>
        <SettingsRow
          icon={<Shield size={18} />}
          iconColor="text-text-secondary"
          label="Your patterns"
          showChevron
          onClick={() => setSheet("patterns")}
        />
        <SettingsRow
          icon={<Shield size={18} />}
          iconColor="text-text-secondary"
          label="What left your phone today"
          showChevron
          onClick={() => setSheet("egress")}
        />
        <SettingsRow
          icon={<Shield size={18} />}
          iconColor="text-text-secondary"
          label="User Memory"
          showChevron
          onClick={() => setSheet("memory")}
        />
        <SettingsRow
          icon={<Shield size={18} />}
          iconColor="text-text-secondary"
          label="Data & Privacy"
          showChevron
          onClick={() => setSheet("privacy")}
        />
        <SettingsRow
          icon={<CreditCard size={18} />}
          iconColor="text-text-secondary"
          label="Subscription"
          showChevron
          onClick={() => setSheet("subscription")}
        />
        <SettingsRow
          icon={<HelpCircle size={18} />}
          iconColor="text-text-secondary"
          label="Help & Support"
          showChevron
          onClick={() => setSheet("help")}
        />
        <SettingsRow
          icon={<Info size={18} />}
          iconColor="text-text-secondary"
          label="About Forge"
          showChevron
          onClick={() => setSheet("about")}
        />
      </SectionCard>

      {/* Log Out */}
      <motion.div variants={itemVariants} className="mt-6">
        <button
          type="button"
          onClick={() => setSheet("logout")}
          className="flex w-full items-center justify-center gap-2 rounded-xl bg-surface px-4 py-3.5 transition-colors active:bg-surface-hover"
        >
          <LogOut size={18} className="text-danger" />
          <span className="text-sm font-semibold text-danger">Log Out</span>
        </button>
      </motion.div>

      {/* Bottom spacer */}
      <div className="h-4" />

      <Sheet
        open={sheet === "name"}
        onClose={() => setSheet(null)}
        title="Your name"
        footer={
          <button
            type="button"
            className="w-full rounded-xl bg-ember py-3 text-sm font-semibold text-text-primary"
            onClick={() => {
              const next = draftName.trim();
              if (!next) return;
              updateProfile({ name: next });
              setSheet(null);
              showToast("ARIA will use that name from here.");
            }}
          >
            Save
          </button>
        }
      >
        <label htmlFor="settings-name" className="sr-only">
          Your name
        </label>
        <input
          id="settings-name"
          value={draftName}
          onChange={(e) => setDraftName(e.target.value)}
          className="w-full rounded-xl border border-border bg-surface-elevated px-4 py-3 text-base text-text-primary outline-none focus:border-ember focus-visible:ring-2 focus-visible:ring-ember/40"
          placeholder="Name"
          autoFocus
        />
      </Sheet>

      <Sheet open={sheet === "devices"} onClose={() => setSheet(null)} title="Devices">
        <div className="flex flex-col gap-2">
          {DEVICE_OPTIONS.map((device) => {
            const on = userProfile.connectedDevices.includes(device);
            return (
              <button
                key={device}
                type="button"
                onClick={() => {
                  const next = on
                    ? userProfile.connectedDevices.filter((d) => d !== device)
                    : [...userProfile.connectedDevices, device];
                  updateProfile({ connectedDevices: next });
                }}
                className={cn(
                  "flex items-center justify-between rounded-xl border px-4 py-3 text-sm",
                  on ? "border-ember/50 bg-ember/10 text-ember" : "border-border text-text-secondary"
                )}
              >
                <span>{device}</span>
                <span className="text-xs">{on ? "Connected" : "Tap to add"}</span>
              </button>
            );
          })}
        </div>
      </Sheet>

      <Sheet open={sheet === "schedule"} onClose={() => setSheet(null)} title="Training schedule">
        <div className="grid grid-cols-7 gap-1.5">
          {dayLabels.map((day, index) => {
            const on = userProfile.weeklySchedule.includes(index);
            return (
              <button
                key={day}
                type="button"
                onClick={() => {
                  const next = on
                    ? userProfile.weeklySchedule.filter((d) => d !== index)
                    : [...userProfile.weeklySchedule, index].sort((a, b) => a - b);
                  updateProfile({ weeklySchedule: next });
                }}
                className={cn(
                  "rounded-lg py-3 text-xs font-semibold",
                  on ? "bg-ember text-text-primary" : "bg-surface-elevated text-text-tertiary"
                )}
              >
                {day}
              </button>
            );
          })}
        </div>
      </Sheet>

      <Sheet open={sheet === "patterns"} onClose={() => setSheet(null)} title="Your patterns">
        <div className="flex flex-col gap-3 text-sm leading-relaxed text-text-secondary">
          <p>
            Patterns stay on this device. A pattern only shows after five samples
            and 0.62 confidence. Confirm, correct, or expire here — remote models
            get <span className="font-mono text-xs">pattern:kind:slug</span>, never samples.
          </p>
          {visiblePatterns().length === 0 ? (
            <p className="rounded-xl bg-surface-elevated px-3 py-3 text-text-tertiary">
              None yet. Sleep, training, and calendar on this device have not
              crossed the bar.
            </p>
          ) : null}
        </div>
      </Sheet>

      <Sheet open={sheet === "egress"} onClose={() => setSheet(null)} title="What left your phone">
        <div className="flex flex-col gap-3 text-sm leading-relaxed text-text-secondary">
          <p>
            Health, patterns, and memory stay here. Models get computed bands and
            change flags only. Server voice stays off until you turn it on.
          </p>
          {egressLog.length === 0 ? (
            <p className="rounded-xl bg-surface-elevated px-3 py-3 text-text-tertiary">
              Nothing left this browser today unless you opened chat.
            </p>
          ) : (
            <ul className="flex flex-col gap-2">
              {egressLog.map((event) => (
                <li key={event.id} className="rounded-xl bg-surface-elevated px-3 py-2">
                  <p className="text-xs text-text-tertiary">{event.at}</p>
                  <p>{event.what}</p>
                </li>
              ))}
            </ul>
          )}
        </div>
      </Sheet>

      <Sheet open={sheet === "memory"} onClose={() => setSheet(null)} title="User Memory">
        <div className="flex flex-col gap-3">
          <p className="text-sm leading-relaxed text-text-secondary">
            Editable on this device. Nothing here is written to a server persona.
          </p>
          <div className="flex gap-2">
            <input
              type="text"
              value={draftMemory}
              onChange={(event) => setDraftMemory(event.target.value)}
              placeholder="Add a note ARIA can use"
              className="min-h-[var(--tap-min)] flex-1 rounded-xl bg-surface-elevated px-3 text-base text-text-primary"
            />
            <button
              type="button"
              className="rounded-xl bg-ember px-3 text-sm font-semibold text-text-primary"
              onClick={() => {
                const text = draftMemory.trim();
                if (!text) return;
                const next = [{ id: `m-${Date.now()}`, text }, ...memoryNotes];
                setMemoryNotes(next);
                saveMemoryNotes(next);
                setDraftMemory("");
              }}
            >
              Add
            </button>
          </div>
          {memoryNotes.length === 0 ? (
            <p className="text-sm text-text-tertiary">No notes yet.</p>
          ) : (
            <ul className="flex flex-col gap-2">
              {memoryNotes.map((note) => (
                <li
                  key={note.id}
                  className="flex items-start justify-between gap-2 rounded-xl bg-surface-elevated px-3 py-2"
                >
                  <p className="text-sm text-text-primary">{note.text}</p>
                  <button
                    type="button"
                    className="text-xs text-text-tertiary"
                    onClick={() => {
                      const next = memoryNotes.filter((row) => row.id !== note.id);
                      setMemoryNotes(next);
                      saveMemoryNotes(next);
                    }}
                  >
                    Delete
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
      </Sheet>

      <Sheet open={sheet === "privacy"} onClose={() => setSheet(null)} title="Data & Privacy">
        <div className="flex flex-col gap-3 text-sm leading-relaxed text-text-secondary">
          <p>
            Health data, patterns, and memory stay on this device where they can.
            Models get computed facts only — sleep band, readiness band, gym, and
            whether a safety rule changed the plan. Never samples. Never condition names.
          </p>
          <p>
            Forge does not sell health data and does not advertise on it. Server voice
            is off until you turn it on. Nothing left this browser today unless you
            opened chat.
          </p>
        </div>
      </Sheet>

      <Sheet open={sheet === "subscription"} onClose={() => setSheet(null)} title="Subscription">
        <p className="text-sm leading-relaxed text-text-secondary">
          You&apos;re on the Forge preview. Every page here stays available — billing
          isn&apos;t wired in this build.
        </p>
      </Sheet>

      <Sheet open={sheet === "help"} onClose={() => setSheet(null)} title="Help & Support">
        <p className="text-sm leading-relaxed text-text-secondary">
          Ask ARIA from the chat tab for training and sleep. For account issues,
          use the in-app chat or email support from the iOS client.
        </p>
      </Sheet>

      <Sheet open={sheet === "about"} onClose={() => setSheet(null)} title="About Forge">
        <p className="text-sm leading-relaxed text-text-secondary">
          Forge brings your health picture together. ARIA is your lifestyle coach
          for the life you already have.
        </p>
      </Sheet>

      <Sheet
        open={sheet === "logout"}
        onClose={() => setSheet(null)}
        title="Log out?"
        footer={
          <div className="flex gap-2">
            <button
              type="button"
              className="flex-1 rounded-xl bg-surface-elevated py-3 text-sm font-semibold text-text-secondary"
              onClick={() => setSheet(null)}
            >
              Stay
            </button>
            <button
              type="button"
              className="flex-1 rounded-xl bg-danger/90 py-3 text-sm font-semibold text-text-primary"
              onClick={() => {
                resetSession();
                setSheet(null);
                router.replace("/onboarding");
              }}
            >
              Log out
            </button>
          </div>
        }
      >
        <p className="text-sm leading-relaxed text-text-secondary">
          This returns you to onboarding. Your demo metrics stay on this device.
        </p>
      </Sheet>
    </motion.div>
  );
}
