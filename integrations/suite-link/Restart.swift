import CoreServices
import Foundation

package enum RestartPrompt {
    /// Blocking: call off the main thread. A timeout, Return, Escape or
    /// missing response cancels. No credential, force-quit option or restart
    /// command in the profile. True when the prompt ran, whatever the answer.
    package static func confirm() -> Bool {
        var response: CFOptionFlags = 0
        let error = CFUserNotificationDisplayAlert(45, CFOptionFlags(kCFUserNotificationCautionAlertLevel),
            nil, nil, nil, "Restart this Mac?" as CFString,
            "Save your work first. Restarting ends local terminal jobs." as CFString,
            "Cancel" as CFString, "Restart" as CFString, nil, &response)
        guard error == 0, response == CFOptionFlags(kCFUserNotificationAlternateResponse) else {
            return error == 0
        }
        let recipient = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let request = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAERestart), targetDescriptor: recipient,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        return (try? request.sendEvent(options: [.noReply, .neverInteract], timeout: 3)) != nil
    }
}
