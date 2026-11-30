import AppKit
import FocusMonitorCore

struct AppKitDisplayProvider: DisplayProviding {
    func currentDisplays() -> [DisplaySnapshot] {
        let screens = NSScreen.screens
        // AppKit lists the primary display first. NSScreen.main follows the key window.
        let mainScreen = screens.first

        return screens.map { screen in
            DisplaySnapshot(
                id: screen.movieModeScreenID,
                frame: screen.frame,
                isMain: screen == mainScreen
            )
        }
    }
}
