# Simulators

Forge is developed against **iOS 27** (Xcode 27) and the paired **watchOS 27**
simulator. The Xcode deployment target is **iOS 26.0 / watchOS 26.0**, so a
phone on iOS 26 can install the app. iOS 27-only calls stay behind
availability checks.

CI uses the `xcode-27` GitHub-hosted image and still builds a generic
iOS / watchOS Simulator destination so it does not need a booted device.
Locally:

```bash
xcrun simctl list runtimes
# pick iPhone + iOS 27 (and a paired Apple Watch on watchOS 27)
```

Do not lower the bar to an older Health / MapKit / CloudKit surface just to
make an old simulator happy.

## Reset / erase (do not hang on `simctl`)

`xcrun simctl` can block forever when CoreSimulatorService is wedged. Do **not**
run a bare `simctl erase` from a shell you need back. Use:

```bash
# Erase the iOS 27 iPhone Forge develops against (or pass a UDID)
./ForgeSwift/Scripts/reset-simulator.sh
./ForgeSwift/Scripts/reset-simulator.sh 29B53C96-6BE3-4A79-991C-C652E44650FD

# If every simctl command hangs:
./ForgeSwift/Scripts/reset-simulator.sh --unwedge
```

The helper times out, shuts the device down, and retries after killing
`com.apple.CoreSimulator.CoreSimulatorService`. After erase, boot the iPhone
in Xcode and ⌘R **ForgeSwift**. Connect Apple Health once — Test-Ready then
writes the Health pack.

Xcode **Run post-action** (`launch-watch-companion.sh`) uses the same timeouts
so a wedged simctl cannot freeze ⌘R.

## DeviceHub (Xcode 27)

Xcode 27 replaces `Simulator.app` with **DeviceHub**
(`Xcode*.app/Contents/Applications/DeviceHub.app`). A DeviceHub `SIGABRT` is
an Apple host crash, not Forge — quit it and relaunch from the same toolchain
you build with:

```bash
killall DeviceHub DevicesTrampoline 2>/dev/null || true
xcode-select -p   # must point at the Xcode you open
```

Prefer scheme **ForgeSwift** + one iPhone destination for day-to-day runs.
Use **ForgeCompanion** only when you need Watch auto-launch. Keep a single
active `xcode-select` path so stable Simulator.app and beta DeviceHub do not
fight.

Phone-only **ForgeSwift** on Simulator does not activate `WCSession`. Activating
unpaired logs `pairingIDs no longer match` / `WCSession is not paired`. Pair a
Watch under the iPhone in DeviceHub and ⌘R **ForgeCompanion** when you need
the wrist.

### DeviceKitError 4002 ("Live device view took longer than expected to connect")

Same DeviceHub host layer, a different symptom: DeviceKit times out (60s)
trying to bring up the live display for a specific device — `DeviceState`
stuck at `connectingDisplays`, `FramebufferProviderStates: ["none"]`. Try in
order:

```bash
# 1. Reboot just that device/simulator (id from the error's DeviceIdentifier)
xcrun simctl shutdown <DEVICE-ID>
xcrun simctl boot <DEVICE-ID>

# 2. Still stuck: reset the host layer (same as the SIGABRT above)
killall DeviceHub DevicesTrampoline 2>/dev/null || true
xcode-select -p

# 3. Still stuck: erase that simulator (wipes its simulated data, not your code)
xcrun simctl erase <DEVICE-ID>
```

On a physical device, skip the `simctl` steps: unlock it, confirm the
cable/Wi-Fi connection, and re-accept "Trust This Computer" — Apple's own
`NSLocalizedRecoverySuggestion` on this error says exactly that.

### Tell: other apps crash too, not just Forge

If a *stock* app — Calendar (`MobileCal`), Reminders, Settings — also dies on
the same simulator, that confirms the host layer, not Forge: look for
`EXC_CRASH (SIGKILL)` / termination reason `FRONTBOARD` / code `0x8BADF00D`
("process-launch watchdog transgression") in Console, with the crashed
process's `Coalition` naming the same `SimDevice.<DEVICE-ID>` you've been
fighting. A trace stuck in `_UIApplicationConfigurationLoader` waiting on an
XPC call to `BoardServices` means that device's OS services are wedged
before any app code runs — it is not something app code can catch or work
around. Skip straight past step 1 above:

```bash
xcrun simctl erase <DEVICE-ID>
```

Still unstable after erase → stop fighting this device; pick or create a
different simulator. Still unstable on a *fresh* simulator → this is
DeviceHub/BoardServices host-daemon state, which `killall` does not always
fully clear — restart the Mac.

Still unstable on a different device, or right after a reboot → it is not
that device. Run the read-only host check first, then see "Stock apps die at
launch on every device" below:

```bash
scripts/sim-preflight.sh
```

## Apple Calendar (MobileCal) `0x8BADF00D`

`com.apple.mobilecal` is **Apple Calendar** in the simulator, not Forge.
A process-launch watchdog (`FRONTBOARD` / `0x8BADF00D`, 30 seconds,
Background) means Calendar.app was launched and dyld did not finish in
time — usually after a year of EventKit writes on a loaded host (Low
Power Mode, DeviceHub live view, 90%+ CPU). The stack is entirely
`dyld_sim`; MobileCal never reached app code.

Test-Ready **does not write EventKit on Simulator**. The same
`FakeCalendarPack` year is generated in memory on launch and turned
into **lifestyle assets** ARIA can sort: weddings, trips, flights,
lifestyle events. Structured fields (kind, when, bucket) go to ARIA;
titles and places stay on-device. Connect Calendar in onboarding is
the same step without launching Apple Calendar. A physical phone
classifies EventKit the same way. Real Calendar ingest (Test-Ready
off) still reads EventKit.

## Stock apps die at launch on every device

Seen together on one host (`macOS 27.3`, build `26C5035r`, Low Power Mode on),
across two different `SimDevice` IDs and after a reboot:

- Calendar (`MobileCal`): `0x8BADF00D` *process-launch* watchdog, every frame
  in `dyld_sim` (`GenericTrie::recursiveVisit` / `forEachBindTarget`), 129 s of
  process CPU (58 s system) against 10 s of app CPU.
- Health: `0x8BADF00D` *scene-create* watchdog, 0.71 s of **wall clock** with
  0.57 s of app CPU, main thread in `+[PFCloudKitMetadataModel initialize]`,
  kernel triage `VM - Waiting on busy page was interrupted`.
- PosterBoard: `SIGSEGV` (next section).

Every report also ends with `dyld_process_snapshot_get_shared_cache failed`,
and the loaded-image list shows each system framework as its own file under
`/Volumes/VOLUME/…` rather than from one cache. The reading that fits all of
it: the simulator runtime is being read slowly from its mounted volume with
nothing warm, so the first launch of any Apple app can miss a short watchdog.
That is a host/runtime condition, not Forge: none of these processes run
Forge code. The cause of the slowness is **not confirmed**; the usual
suspects, in the order to rule them out:

1. Low Power Mode on, or the Mac low on free disk or memory
   (`scripts/sim-preflight.sh` reports all three).
2. Too many booted simulators: `xcrun simctl shutdown all`.
3. A runtime that does not match the host macOS build (the preflight prints
   both builds; on a beta macOS, use the Xcode and runtime released for it).
4. A missing or stale shared cache. Check `xcrun simctl runtime --help` for a
   shared-cache update subcommand on your Xcode, or delete and reinstall the
   runtime in Xcode ▸ Settings ▸ Components.

Erasing one device does not help here, because the device is not the problem.
If it persists on a matching Xcode and runtime, file a Feedback Assistant
report with the crash logs attached.

## PosterBoard `SIGSEGV` (wallpaper / Lock Screen service)

`com.apple.PosterBoard` is Apple's wallpaper and Lock Screen service in
the simulator, not Forge. Forge has no poster, wallpaper or
`PosterKit` code, so nothing in this repo can cause or catch it.

Signature in the crash report:

- `EXC_BAD_ACCESS (SIGSEGV)` / `KERN_INVALID_ADDRESS` at a garbage,
  non-canonical address, `Triggered by Thread` on the queue
  `PBFPosterDescriptorStoreCoordinator-accessQueue_…`.
- Crashed frame `objc_retain_x8` inside
  `+[PFPosterPath _temporaryDirectoryURLWithBasenamePrefix:error:]`
  (`PosterFoundation`), reached from
  `-[PBFPosterModelStoreCoordinator addNewVersionWithContents:error:]`.
  PosterBoard retained an object that was already freed or never
  initialised — a bug inside Apple's framework.
- Other threads parked in synchronous XPC calls
  (`-[PRUpdatingService updateDescriptors:sessionInfo:completion:]`) to
  poster extensions such as `PridePoster`, `PhotosUIPrivate.Photos…` and
  `MercuryPoster`.
- `Coalition` names the same `SimDevice.<DEVICE-ID>` as other stock-app
  crashes (for example the MobileCal `0x8BADF00D` above).

Treat it as the same wedged-device symptom as "Tell: other apps crash
too", usually on a beta host OS or after the simulator has been up a
long time. Reset in this order and stop when it clears:

```bash
xcrun simctl shutdown all
xcrun simctl erase <DEVICE-ID>
xcrun simctl runtime dyld_shared_cache update --all   # check `xcrun simctl runtime --help` first
```

Still crashing on a freshly created simulator → restart the Mac, and
confirm the Xcode and simulator runtime match the host macOS build. If
it persists on matching versions, file a Feedback Assistant report with
the crash log attached; there is nothing to fix on the Forge side.

## Fast, reliable Forge launch

Home must paint before any Test-Ready rewrite. On Simulator:

1. Apply the Health pack **in memory** so ARIA has numbers on first frame.
2. Skip EventKit entirely (see MobileCal above).
3. Coalesce the duplicate `refreshDailyData` from `AppStore` init and
   Home `.task`.
4. Wait `simulatorBackgroundIngestDelaySeconds` (2.5s) after Home is
   loaded, **then** write the Health pack into HealthKit and run 30-day
   queries. Pull-to-refresh still forces a fetch.

Do not dump a year of calendar events or a HealthKit rewrite onto a
booting DeviceHub. That is what made Forge feel stuck and what killed
Calendar.app.

## Simulator microphone (Mac)

The iOS Simulator can route input from the Mac microphone. That is a **host
I/O setting**, not an in-app switch — Forge cannot force it on a device, and
a fake “use Mac mic” toggle would not change Simulator routing.

To talk to ARIA in Simulator:

1. Simulator menu: **I/O → Audio Input → Mac microphone** (wording varies by
   Xcode).
2. Mac **System Settings → Privacy & Security → Microphone** must allow
   Xcode / Simulator.
3. The app still asks on first use via `NSMicrophoneUsageDescription` and
   `SpeechManager`.

Welcome-chime motion and sound are verified on a Mac Simulator the same way.
This cloud environment has no iOS Simulator.
