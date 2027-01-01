#if DEBUG
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

@MainActor
enum SimulatorChecks {
    static func launch(flow: AppFlow) {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        guard let pos = args.firstIndex(of: "-NativeTest"), pos + 1 < args.count else { return }
        let mode = args[pos+1]
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            switch mode {
            case "shelf": flow.page = .shelf
            case "report": flow.page = .reports
            case "album": flow.page = .album
            case "swatch": flow.route = .swatch
            case "studio": flow.route = .studio(DemoArt.photos[0])
            case "collage": flow.route = .collage
            case "scan": flow.route = .scan
            case "diagnostics": await check()
            default: break
            }
        }
        #endif
    }

    static func check() async {
        let out = URL.documentsDirectory.appendingPathComponent("check.txt")
        func log(_ text: String) {
            let old = (try? String(contentsOf:out,encoding:.utf8)) ?? ""
            try? (old+text+"\n").write(to:out,atomically:true,encoding:.utf8)
        }
        do {
            let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = BeautyStore(folder:dir)
            DemoArt.populate(store)
            let persisted = BeautyStore(folder: dir)
            guard persisted.data.looks.count == 4, persisted.data.products.count == 9,
                  persisted.data.reports.first?.deadline != nil,
                  persisted.data.looks.first?.productIDs.count == 3,
                  persisted.photo(persisted.data.looks.first?.photo) != nil,
                  DemoArt.hero.size.width > 200 else { log("Journal/image failure");return }
            log("Saved and reopened products, looks, reports, images and product links")
            guard ProductJAN.valid("4901234567894"), !ProductJAN.valid("4901234567890") else {
                log("JAN validation failure"); return
            }
            log("JAN check digit passed")
            let bytes = try JSONEncoder().encode(persisted.data)
            guard try JSONDecoder().decode(JournalData.self,from:bytes) == persisted.data else {
                log("Journal round trip failed"); return
            }
            try LegacyBackup.simulatorCheck()
            log("Legacy import and failed restore rollback passed")
            let archive = try await NotebookArchive.encode(store.data, folder: store.folder)
            let copy = BeautyStore(folder:dir.appendingPathComponent("restore"))
            let restored = try await NotebookArchive.unpack(archive,store:copy)
            guard copy.commit(restored), restored.looks.map(\.id) == persisted.data.looks.map(\.id),
                  restored.referencedPhotos.count == persisted.data.referencedPhotos.count,
                  copy.photo(restored.looks.first?.photo) != nil else {
                log("Native archive restore failed");return
            }
            log("Native archive restore passed")
            let session = StudioSession(image:DemoArt.photos[0])
            let faces = await session.prepare()
            let calibrated = await session.usedCalibration
            log("Portraits: \(faces), alignment: " + (calibrated ? "bundled reference points" : "Vision"))
            guard faces == 1 else { log("Portrait alignment failed");return }
            // Check color placement independently of Vision against the known practice asset.
            let neutral = CIImage(color: CIColor(red:0.5,green:0.5,blue:0.5))
                .cropped(to: CGRect(x:0,y:0,width:621,height:621))
            var shadow = StudioSettings()
            shadow.makeup[1] = StudioPigment(rgb:0x4835EB,amount:100)
            let painted = StudioFace.practice.render(neutral, settings:shadow)
            func blue(_ x: Int, _ y: Int) -> Int {
                var pixel = [UInt8](repeating:0,count:4)
                StudioRender.context.render(painted, toBitmap:&pixel, rowBytes:4,
                    bounds:CGRect(x:x,y:621-y,width:1,height:1), format:.RGBA8, colorSpace:CGColorSpaceCreateDeviceRGB())
                return Int(pixel[2]) - Int(pixel[0])
            }
            let left = blue(211,162), right = blue(421,107), bridge = blue(357,215)
            log("Shadow test left=\(left) right=\(right) bridge=\(bridge)")
            let placementOK = left > 12 && right > 12 && abs(bridge) < 6
            var settings = StudioSettings()
            settings.applyLook(0)
            settings.skin[0] = 35
            settings.filter = 15
            let code = StudioFinish.encode(settings)
            guard let decoded = StudioFinish.decode(code), decoded == settings,
                  StudioFinish.decode("BR2.bad") == nil else {
                log("Shared finish failure");return
            }
            var shifted = settings
            shifted.makeup[0].x = 26
            shifted.cropX = 0.15
            guard StudioFinish.encode(shifted) == code else { log("Position stripping failed");return }
            log("Shared finish round trip and position stripping passed")
            guard let edited = await session.render(settings,full: true), let jpg = edited.jpegData(compressionQuality:0.94) else {
                log("Rendering failure");return
            }
            try jpg.write(to:URL.documentsDirectory.appendingPathComponent("edited.jpg"))
            guard placementOK else { log("Eye shadow placement failed");return }
            guard StudioRender.filterNames.count >= 96, StudioPalette.shades.count == 10 else { log("Palette failure");return }
            for index in StudioRender.filterNames.indices {
                if await session.thumbnail(index) == nil { log("Failed filter \(index)");return }
            }
            log("OK: \(StudioRender.filterNames.count-1) filters, \(StudioPalette.shades.flatMap { $0 }.count) makeup shades")
        } catch { log("Failed: \(error.localizedDescription)") }
    }
}
#endif
