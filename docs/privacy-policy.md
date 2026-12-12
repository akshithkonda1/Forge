# Forge privacy policy

**Effective 10 December 2026.** This is the public policy for the Forge iPhone, Watch, and widget apps (`com.forge.ForgeSwift`). Forge is a lifestyle coach. It is not a medical device and it does not diagnose, treat, or prescribe.

## Health stays on this iPhone

Health data always stays on device, never goes to a server.

The one exception is a 30-day context-file link you choose to make before deleting your data. That file is encrypted on this iPhone first, and the key never reaches Forge, so Forge's servers hold only a copy they cannot read. See Context file below.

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

Using Forge on this iPhone does not require an account. Profile, medicine, people, and session data live on the phone. Deleting local data erases everything Forge keeps on this iPhone: profile, health, cycle and training logs, medicine, people, ARIA's chat, memory, living profile and settings, scheduled reminders, and sign-in. Only the downloaded ARIA voice, which holds no personal data, stays. A local account has no remote chart for Forge to erase.

If you sign in, Forge keeps the account email and user id to operate that account. That is the email and user id listed in the privacy manifest. They are linked to you and used for app functionality, not for tracking.

Chat, habits, meals, and notes you type stay on this iPhone. If you turn on cloud coaching, the model receives computed facts only: sleep band, readiness band, gym, and whether a safety rule changed the plan. Never raw samples. Never condition names.

## Context file

Before you delete local data, you can save a context file: one file with everything Forge kept, including a plain-language summary that another AI model can read. It contains health information. Saving it is your choice; Forge never makes one on its own.

- **Password.** You can password-protect the file. Then only Forge, with that password, can open it. Forge can't recover a lost password.
- **Files.** You choose where it goes through Apple's Files picker: iCloud Drive, On My iPhone, or another provider such as Google Drive or Dropbox if you've installed and signed in to its app. Forge has no access to those services.
- **On this iPhone.** A copy stays on this iPhone for 30 days so you can import it after the erase. It is excluded from backups and removed automatically after 30 days. You can delete it sooner in Settings → Context file.
- **30-day link.** If you're signed in, you can also make a link. The file is encrypted on this iPhone before it is uploaded, and the key is part of the link itself, so Forge's servers store only an encrypted copy they cannot read. The link and the encrypted copy are deleted after 30 days. Anyone with the full link can open the file, so share it only with yourself.

Importing a context file replaces everything Forge keeps on this iPhone with the file's contents. Context files never include sign-in credentials.

## Children

Forge requires you to be 13 or older.

## Changes

The current text of this policy is this file. Settings opens this page.
