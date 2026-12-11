# Forge privacy policy

**Effective 29 November 2026.** This is the public policy for the Forge iPhone, Watch, and widget apps (`com.forge.ForgeSwift`). Forge is a lifestyle coach. It is not a medical device and it does not diagnose, treat, or prescribe.

## Health stays on this iPhone

Health data always stays on device, never goes to a server.

Apple Health, workouts, sleep, cycle details, and clinical records that Forge reads stay on the device. Forge does not upload them to Forge servers. Forge does not sell health data, does not advertise on it, and does not use it for tracking. There is no ad SDK. The privacy manifest sets tracking to false.

## What the app can read

Forge asks before it reads any of this, and only for coaching:

- **Health and fitness.** Sleep, workouts, and the samples you allow in Apple Health.
- **Clinical records**, if you allow them. Names and dates only: allergies, medications, conditions, immunizations, labs, procedures, and clinical vitals. Not notes. Not insurance. Nothing leaves this iPhone.
- **Cycle.** Kept on this iPhone. If you share a cycle digest, it goes through your iCloud (CloudKit), not through Forge servers. A remote notification can wake the app for that share. The notification carries no health payload.
- **Medicine you type in.** Off until you turn sharing on. After that, ARIA can see medicine names you saved or typed. Never a dose. Never a diagnosis.
- **Calendar.** Busy windows, so training can fit your day. Event titles stay on this iPhone.
- **Contacts.** The system picker only. Forge does not ask for contact access. Only a person you tap comes back.
- **Microphone and speech.** Speech recognition stays on this iPhone. Server voice stays off until you turn it on.
- **Camera.** Medicine labels and barcodes, on this iPhone.
- **Location when in use.** Meal places, when you use that feature.

## Account, chat, and optional cloud coaching

Using Forge on this iPhone does not require an account. Profile, medicine, people, and session data live on the phone. Deleting local data erases those and signs you out. A local account has no remote chart for Forge to erase.

If you sign in, Forge keeps the account email and user id to operate that account. That is the email and user id listed in the privacy manifest. They are linked to you and used for app functionality, not for tracking.

Chat, habits, meals, and notes you type stay on this iPhone. If you turn on cloud coaching, the model receives computed facts only: sleep band, readiness band, gym, and whether a safety rule changed the plan. Never raw samples. Never condition names. Bedroom photos and workout form photos stay on this iPhone.

## Children

Forge requires you to be 13 or older.

## Changes

The current text of this policy is this file. Settings opens it on the iPhone. The public page is the same text.
