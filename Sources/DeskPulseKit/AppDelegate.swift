import AppKit

@MainActor
package final class AppDelegate: NSObject, NSApplicationDelegate {
    private var widget: Widget?

    package func applicationDidFinishLaunching(_ notification: Notification) {
        let widget = Widget()
        self.widget = widget
        widget.start()
        if CommandLine.arguments.contains("--connect-grok") { widget.connectGrok() }
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--import-grok"), args.indices.contains(index + 1) {
            widget.importGrokImage(URL(fileURLWithPath: args[index + 1]))
        }
        if args.contains("--choose-grok") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { widget.chooseGrokWindow() }
        }
    }

    package func applicationDidChangeScreenParameters(_ notification: Notification) {
        widget?.restorePosition()
    }
}
