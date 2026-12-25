import AppKit
import Foundation

/// macOS privacy — Full Disk Access stops repeated per-folder "Allow" prompts during scans.
enum Permissions {
    private static let suppressFDAReminderKey = "suppressFullDiskAccessReminder"

    /// Only Full Disk Access can list this folder, and trying never shows a prompt.
    /// (`isReadableFile` checks file modes only, so it cannot see the grant.)
    static func hasFullDiskAccess() -> Bool {
        let probe = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC"
        return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil
    }

    static var shouldRemindForFullDiskAccess: Bool {
        !UserDefaults.standard.bool(forKey: suppressFDAReminderKey) && !hasFullDiskAccess()
    }

    static func suppressFullDiskAccessReminder() {
        UserDefaults.standard.set(true, forKey: suppressFDAReminderKey)
    }

    static func openFullDiskAccessSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
    }
}
