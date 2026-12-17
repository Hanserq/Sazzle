import AppKit
import SazzleCore

@main
struct SazzleMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = SazzleAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
