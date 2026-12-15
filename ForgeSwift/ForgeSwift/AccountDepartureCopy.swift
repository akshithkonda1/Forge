import Foundation
import ForgeCore

/// The words on the leaving screens, in one place so tests can hold them to
/// the voice rules: a little goofy before the point of no return, plain at it,
/// never guilt, and never "export" (that makes it sound like Forge is taking
/// your data; this is an encrypted file, and it is yours).
enum AccountDepartureCopy {

    // MARK: Step 1: before you go

    static let stayTitle = "Leaving already?"
    static let stayBody = "No guilt trip, promise. But if Forge is just a bit much right now, quiet mode makes ARIA zip it and holds back the alerts. Everything stays exactly where it is, and you can flip it back whenever."
    static let stayButton = "Stay with Forge"
    static let quietModeButton = "Try quiet mode first"
    static let quietModeOn = "Quiet mode is on"
    static let quietModeNote = "Turn it off in Settings whenever you like."
    static let leaveButton = "Still leaving"

    static let factsTitle = "What deleting does"
    static let facts = [
        "It wipes everything Forge keeps on this iPhone: your plan, what ARIA has learned about you, your history.",
        "Anything already in Apple Health stays there. That’s Apple’s.",
        "If you save an encrypted file first, Forge can’t open it. Only your passphrase can. A copy also sits on this iPhone for 30 days, so you can undo the whole thing.",
        "If you skip the file, there’s nothing to undo it with.",
    ]

    // MARK: Step 2: how do you want to go

    static let chooseTitle = "How do you want to go?"
    static let saveFileTitle = "Save a file, then delete"
    static let saveFileBody = "One encrypted file with your plan, ARIA’s learnings and your health data. It’s yours, and Forge can’t open it. Keep it to come back later, or to take it to another app or a medical professional."
    static let noFileTitle = "Just delete"
    static let noFileBody = "No file, nothing kept. This can’t be undone."
    static let backButton = "Back"

    // MARK: Step 3: the encrypted file

    static let fileIntro = "Everything goes into one encrypted file that’s yours. Forge can’t open it. Only your passphrase can. It holds ARIA’s learnings and your health data up to your last day, plus a plain-language summary. Keep it for the day you come back, or take it to another app or a medical professional. Whoever you give it to needs the passphrase, so guard it like a house key."
    static let fileAfter = "Once it’s saved, Forge clears everything it keeps on this iPhone. A copy of the file stays here for 30 days, so you can undo this with Face ID and your passphrase."
    static let createFileButton = "Create encrypted file"
    static let saveFileButton = "Save encrypted file"
    static let savePDFButton = "Save a PDF too"
    static let pdfNote = "The PDF is a plain read of your health summary and what ARIA learned, locked with the same passphrase. It opens in any PDF reader, so it’s the easy one to show a doctor or another app. Forge makes it on this iPhone and never sees it."
    static let linkNote = "If you use the link, Forge holds only the scrambled copy, for up to 30 days, and deletes it when you download it. The link stops working once you confirm the download."
    static let noLinkNote = "Save the file from this iPhone. That save is the download."
    static let deleteAfterSavingButton = "I saved it. Delete my account"
    static let couldNotMakeFile = "Couldn’t make the encrypted file on this iPhone."
    static let notALeavingFile = "This file wasn’t made for leaving."

    /// Opens the person’s own Mail (or Notes, or Passwords) from the share
    /// sheet. Nothing goes through Forge’s servers, so Forge never sees the
    /// passphrase, and the file is never attached.
    static let emailButton = "Email the passphrase to myself"
    static let emailSubject = "Your Forge passphrase (we’re a little sad)"

    static func emailBody(passphrase: String) -> String {
        "You decided to leave, and we’re pretty bummed about it.\n\n"
            + "Here’s the passphrase for the encrypted file you saved:\n\n"
            + "\(passphrase)\n\n"
            + "Keep it somewhere other than the file itself, like keys and the car. "
            + "If you change your mind, the door’s open."
    }

    // MARK: The last question

    static let confirmTitle = "Delete your account?"
    static let keepButton = "Keep my account"
    static let quietInsteadButton = "Quiet mode instead"
    static let deleteButton = "Delete my account"
    static let missYou = "We’ll miss you a little. Okay, a lot. But it’s your call."

    static func confirmMessage(way: AccountDepartureWay, restorable: Bool) -> String {
        let wipe = "This wipes everything Forge keeps on this iPhone."
        switch way {
        case .noFile:
            return "\(wipe) There’s no file, so this can’t be undone. \(missYou)"
        case .saveFile where restorable:
            return "\(wipe) The encrypted file you just saved can bring it all back for 30 days. \(missYou)"
        case .saveFile:
            return "\(wipe) The encrypted file you saved has your data in it, but it can’t load back into Forge. \(missYou)"
        }
    }

    // MARK: When Forge can’t keep its own 30-day copy

    static let noCopyTitle = "Heads up: no 30-day copy"
    static let noCopyMessage = "Forge couldn’t keep its own copy of the file on this iPhone, so the one you saved is the only one. Guard it and its passphrase like a house key. Delete anyway?"
    static let deleteAnywayButton = "Delete anyway"

    // MARK: Face ID before restoring

    static let restoreReason = "Restore the copy Forge kept for you"
    static let restoreDeclined = "Face ID or your passcode didn’t go through, so nothing was restored."

    /// Everything a person reads on the leaving screens, for the voice tests.
    static var allText: [String] {
        var lines: [String] = []
        lines += [stayTitle, stayBody, stayButton, quietModeButton, quietModeOn, quietModeNote, leaveButton]
        lines += [factsTitle, chooseTitle, saveFileTitle, saveFileBody, noFileTitle, noFileBody, backButton]
        lines += [fileIntro, fileAfter, createFileButton, saveFileButton, linkNote, noLinkNote, savePDFButton, pdfNote]
        lines += [deleteAfterSavingButton, couldNotMakeFile, notALeavingFile, emailButton, emailSubject]
        lines += [emailBody(passphrase: "abcd-efgh"), confirmTitle, keepButton, quietInsteadButton]
        lines += [deleteButton, missYou, noCopyTitle, noCopyMessage, deleteAnywayButton]
        lines += [restoreReason, restoreDeclined]
        lines += facts
        lines.append(confirmMessage(way: .saveFile, restorable: true))
        lines.append(confirmMessage(way: .saveFile, restorable: false))
        lines.append(confirmMessage(way: .noFile, restorable: false))
        return lines
    }
}
