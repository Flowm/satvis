import Foundation
import SatvisRender
import SwiftUI

/// What the app asks of the system where an iPhone, a Mac and an Apple TV answer it apart.
enum Platform {
    /// The device's model, "iPhone18,1" or "Mac16,7": `utsname` names only the
    /// processor on a Mac.
    static var modelIdentifier: String {
        #if os(macOS)
            var size = 0
            sysctlbyname("hw.model", nil, &size, nil, 0)
            var model = [CChar](repeating: 0, count: size)
            sysctlbyname("hw.model", &model, &size, nil, 0)
            return String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #else
            var system = utsname()
            uname(&system)
            return withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }

    /// "iPhone", "iPad", "Apple TV" or "Mac".
    static var deviceKind: String {
        #if os(macOS)
            "Mac"
        #else
            UIDevice.current.model
        #endif
    }

    /// Whether the sky view can be aimed by pointing the device, with its camera's
    /// picture behind it: a Mac has no motion sensor, and its camera faces the user;
    /// an Apple TV has neither.
    static var aimsByDevice: Bool {
        #if os(iOS)
            true
        #else
            false
        #endif
    }

    /// The web app's `DeviceDetect.hasTouch`: true on an iPad with a trackpad too.
    static var hasTouch: Bool {
        #if os(iOS)
            true
        #else
            false
        #endif
    }

    /// Whether a model's close-up can be turned by hand, and so has a view to reset.
    static var turnsModels: Bool {
        #if os(tvOS)
            false
        #else
            true
        #endif
    }

    /// The app where the user allows notifications and location.
    static var settingsApp: String {
        #if os(macOS)
            "System Settings"
        #else
            "Settings"
        #endif
    }

    /// The system's version, "26.1".
    static var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)" : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// The screen the globe is on: its pixels and pixels a point.
    static var screen: (pixels: CGSize, scale: CGFloat)? {
        #if os(macOS)
            (GlobeRenderer.window?.screen ?? NSScreen.main).map { screen in
                let scale = screen.backingScaleFactor
                return (CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale), scale)
            }
        #else
            (UIApplication.shared.connectedScenes.first as? UIWindowScene).map { scene in
                (scene.screen.nativeBounds.size, scene.screen.nativeScale)
            }
        #endif
    }

    /// The app's icon as the home screen or the Dock shows it.
    static var appIcon: Image? {
        #if os(macOS)
            Image(nsImage: NSApplication.shared.applicationIconImage)
        #else
            // The flattened icon Xcode writes for the home screen.
            UIImage(named: "AppIcon60x60").map(Image.init(uiImage:))
        #endif
    }

    /// Each time the system runs short of memory: UIKit's memory warning, or a
    /// Mac's memory pressure, which has no such notification.
    static func memoryWarnings() -> AsyncStream<Void> {
        AsyncStream { continuation in
            #if !os(macOS)
                let watching = Task {
                    for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                        continuation.yield()
                    }
                }
                continuation.onTermination = { _ in watching.cancel() }
            #else
                let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
                source.setEventHandler { continuation.yield() }
                continuation.onTermination = { _ in source.cancel() }
                source.activate()
            #endif
        }
    }

    // An Apple TV has no clipboard and nobody to share with.
    #if !os(tvOS)
        /// Puts `text` on the clipboard.
        static func copy(_ text: String) {
            #if os(iOS)
                UIPasteboard.general.string = text
            #else
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            #endif
        }

        /// The system's share sheet with the link itself, not an item provider's promise
        /// of it: on a Mac the share menu under `rect`, in the window clicked in; else
        /// over whatever is presented, on iPad a popover pointing at `rect`, in that
        /// sheet's coordinates: SwiftUI's global space inside a sheet starts at the
        /// sheet's corner, not the window's, where the popover pointed at first.
        static func share(_ url: URL, from rect: CGRect) {
            #if os(macOS)
                guard let view = (NSApplication.shared.currentEvent?.window ?? NSApplication.shared.keyWindow)?.contentView else {
                    return
                }
                let target = view.isFlipped ? rect : CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
                NSSharingServicePicker(items: [url]).show(relativeTo: target, of: view, preferredEdge: .minY)
            #else
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
                guard var top = scene?.keyWindow?.rootViewController else {
                    return
                }
                while let presented = top.presentedViewController, !presented.isBeingDismissed {
                    top = presented
                }
                let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let popover = sheet.popoverPresentationController {
                    popover.sourceView = top.view
                    popover.sourceRect = rect
                }
                top.present(sheet, animated: true)
            #endif
        }
    #endif
}

extension Image {
    /// The picture encoded in `data`, a JPEG or PNG; nil where it does not decode.
    init?(encoded data: Data) {
        #if os(macOS)
            guard let image = NSImage(data: data) else {
                return nil
            }
            self.init(nsImage: image)
        #else
            guard let image = UIImage(data: data) else {
                return nil
            }
            self.init(uiImage: image)
        #endif
    }
}

extension View {
    /// Digits and a sign on an iPhone's keyboard; a Mac's has them all.
    func signedNumberKeyboard() -> some View {
        #if os(macOS)
            self
        #else
            keyboardType(.numbersAndPunctuation)
        #endif
    }

    /// The web app's `title`: `help` on a Mac, not on iOS, where it is only a VoiceOver hint.
    func tooltip(_ text: some StringProtocol) -> some View {
        #if os(macOS)
            help(text)
        #else
            self
        #endif
    }

    /// Typed as it is, with no capital letter put first; a Mac puts none.
    func noAutocapitalization() -> some View {
        #if os(macOS)
            self
        #else
            textInputAutocapitalization(.never)
        #endif
    }
}

extension UserDefaults {
    /// Where the app keeps its settings: the standard ones, or on the UI tests' catalog some
    /// of their own (`TestCatalog`).
    nonisolated static var app: UserDefaults {
        #if DEBUG
            TestCatalog.defaults ?? .standard
        #else
            .standard
        #endif
    }
}
