import Foundation
import Sparkle

/// Keeps the app up to date by itself. It looks for a new release when it starts and every few
/// hours, downloads it, and swaps itself for it once the window is closed. A build made on your
/// own Mac names no feed to look at, so it stays the build you made.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
  private var controller: SPUStandardUpdaterController?
  private let isInUse: () -> Bool

  init(waitsWhile isInUse: @escaping () -> Bool) {
    self.isInUse = isInUse
    super.init()
    guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
    controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    controller?.updater.checkForUpdatesInBackground()
  }

  var isOn: Bool { controller != nil }

  func check() { controller?.checkForUpdates(nil) }

  /// Sparkle would wait for the app to quit, which a menu-bar app hardly ever does.
  func updater(
    _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
    immediateInstallationBlock install: @escaping () -> Void
  ) -> Bool {
    Task {
      while isInUse() { try? await Task.sleep(for: .seconds(2)) }
      install()
    }
    return true
  }
}
