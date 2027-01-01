import Foundation
import UIKit
import WebKit

/// An export belongs to a single web view. Each chunk must match the preceding
/// byte count. Neither file paths nor URLs can be supplied by JavaScript.
private final class LocalExport {
    enum Failure: Error { case invalid }
    let id = UUID().uuidString
    let url: URL
    private let directory: URL
    private let handle: FileHandle
    private let size: Int
    private var written = 0

    // The app's temporary directory is excluded from iCloud backup. Clear any
    // orphan left by a previous crash once, never on opening another window.
    private static let root: URL = {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeautyRepoShares", isDirectory: true)
        try? FileManager.default.removeItem(at: base)
        return base
    }()

    static func prepare() {
        _ = root
    }

    init(name: String, bytes: Int) throws {
        guard name.utf8.count <= 100,
              name.range(of: #"\ABeautyRepo(?:-[A-Za-z0-9-]+)?\.(png|mp4|webm|ics|beautyrepo)\z"#,
                         options: .regularExpression) != nil else { throw Failure.invalid }
        let cap: Int
        switch (name as NSString).pathExtension {
        case "ics": cap = 1
        case "png": cap = 20
        case "beautyrepo": cap = 512
        default: cap = 256
        }
        guard bytes > 0, bytes <= cap * 1024 * 1024 else { throw Failure.invalid }
        size = bytes
        let folder = Self.root.appendingPathComponent(id, isDirectory: true)
        let file = folder.appendingPathComponent(name)
        directory = folder
        url = file
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            guard FileManager.default.createFile(
                atPath: file.path, contents: nil,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { throw Failure.invalid }
            handle = try FileHandle(forWritingTo: file)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func matches(_ bytes: Data) -> Bool {
        switch url.pathExtension {
        case "png": return bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10])
        case "mp4": return bytes.dropFirst(4).starts(with: "ftyp".utf8)
        case "webm": return bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3])
        case "ics": return bytes.starts(with: "BEGIN:VCALENDAR".utf8)
        case "beautyrepo": return bytes.starts(with: "BRJ1".utf8)
        default: return false
        }
    }

    func append(_ encoded: String, offset: Int) throws {
        guard written == offset,
              encoded.utf8.count <= 524_288,
              let bytes = Data(base64Encoded: encoded),
              !bytes.isEmpty, bytes.count <= size - written,
              written != 0 || matches(bytes) else { throw Failure.invalid }
        try handle.write(contentsOf: bytes)
        written += bytes.count
    }

    func finish() throws {
        guard written == size else { throw Failure.invalid }
        try handle.close()
    }

    func erase() {
        try? handle.close()
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { erase() }
}

@MainActor
final class DeviceActions: NSObject, WKScriptMessageHandlerWithReply {
    private var transfer: LocalExport?
    private var sharing = false
    private var timeout: Timer?

    static func install(in controller: WKUserContentController) {
        LocalExport.prepare()
        guard let url = Bundle.main.url(forResource: "DeviceBridge", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("DeviceBridge.js is missing from the application bundle")
            return
        }
        controller.addScriptMessageHandler(DeviceActions(), contentWorld: .page, name: "deviceActions")
        controller.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart,
                                               forMainFrameOnly: true))
    }

    private func discard() {
        timeout?.invalidate()
        timeout = nil
        transfer = nil
    }

    private func armTimeout() {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.sharing == false { self?.discard() }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard message.name == "deviceActions", message.frameInfo.isMainFrame,
              let view = message.webView, JournalBrowser.isLocal(view.url),
              let request = message.body as? [String: Any], let action = request["action"] as? String
        else { return replyHandler(nil, "この画面では操作できません。") }

        if action == "copy" {
            guard let value = request["text"] as? String, value.utf8.count <= 256 * 1024 else {
                return replyHandler(nil, "コピーできる文字数を超えています。")
            }
            UIPasteboard.general.string = value
            return replyHandler(true, nil)
        }

        guard !sharing else { return replyHandler(nil, "共有が終わるまでお待ちください。") }
        do {
            if action == "start" {
                guard let name = request["name"] as? String, let bytes = request["size"] as? Int else {
                    throw LocalExport.Failure.invalid
                }
                discard()
                let file = try LocalExport(name: name, bytes: bytes)
                transfer = file
                armTimeout()
                return replyHandler(file.id, nil)
            }
            guard let file = transfer, request["id"] as? String == file.id else {
                return replyHandler(nil, "もう一度保存してください。")
            }
            switch action {
            case "abort":
                discard()
                replyHandler(true, nil)
            case "append":
                guard let chunk = request["chunk"] as? String,
                      let offset = request["offset"] as? Int else { throw LocalExport.Failure.invalid }
                try file.append(chunk, offset: offset)
                armTimeout()
                replyHandler(true, nil)
            case "share":
                try file.finish()
                guard let presenter = view.window?.rootViewController,
                      presenter.presentedViewController == nil, !presenter.isBeingDismissed else {
                    throw LocalExport.Failure.invalid
                }
                let sheet = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
                if let popover = sheet.popoverPresentationController {
                    popover.sourceView = view
                    popover.sourceRect = CGRect(x: view.bounds.midX, y: max(0, view.bounds.maxY - 48),
                                                width: 1, height: 1)
                    popover.permittedArrowDirections = .any
                }
                sharing = true
                // Keep the protected file alive even if WebKit tears down mid-share.
                sheet.completionWithItemsHandler = { [weak self, file] _, completed, _, error in
                    let failed = error != nil
                    Task { @MainActor in
                        file.erase()
                        self?.sharing = false
                        self?.discard()
                        if failed { replyHandler(nil, "共有できませんでした。") }
                        else { replyHandler(completed, nil) }
                    }
                }
                presenter.present(sheet, animated: true)
            default:
                throw LocalExport.Failure.invalid
            }
        } catch {
            discard()
            replyHandler(nil, "ファイルの形式と空き容量を確認し、もう一度お試しください。")
        }
    }
}
