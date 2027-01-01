import Foundation
import UIKit
import ImageIO

/// BRJ1 = magic, big-endian UInt32 manifest length, UTF-8 JSON and raw image bytes.
/// No URL or filename from the archive is used to locate or save a photo.
@MainActor
enum LegacyBackup {
    enum Failure: LocalizedError {
        case invalid, photo, storage
        var errorDescription: String? {
            switch self {
            case .invalid: return "旧版のバックアップを読み込めません。ファイルの内容を確認してください。"
            case .photo: return "この端末で開けない画像が含まれています。"
            case .storage: return "写真を保存できませんでした。空き容量をご確認ください。"
            }
        }
    }

    private enum Picture: Hashable, Decodable {
        case sample(Int)
        case upload(Int)

        private struct Reference: Decodable { let photo: Int }

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let id = try? value.decode(Int.self) {
                guard (0...12).contains(id) else { throw Failure.invalid }
                self = .sample(id)
            } else {
                self = .upload(try value.decode(Reference.self).photo)
            }
        }
    }

    private struct Item: Decodable {
        let id, cat, done: Int
        let name: String
        let brand, shade, color, code, expiry, note, url: String?
        let wish: Bool
        let stock: [String]
        let sources: [String]?
        let img: Picture?
        let months, low, price: Int?
    }

    private struct Record: Decodable {
        let title, day, memo: String
        let type: Int
        let ids: [Int]
        let star, arm: Bool?
        let pic: Picture?
        let cells: [Picture?]?
        let skin, feeling: String?
        let conditions: [String]?
        let marks: [Mark]?
    }

    private struct Mark: Decodable {
        let x, y: Double
        let num: String
    }

    private struct Report: Decodable {
        let id: Int
        let title, body, date, tags, url: String
        let tasks: [Bool]
        let brand, brief, channel: String?
    }

    private struct Manifest: Decodable {
        let created: String
        let sizes: [Int]
        let items: [Item]
        let records: [Record]
        let reports: [Report]
    }

    private static func parseImage(_ bytes: Data) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png", "org.webmproject.webp", "public.webp", "com.compuserve.gif",
               "public.heic", "public.heif", "public.avif", "com.microsoft.bmp"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...65535).contains(width), (1...65535).contains(height),
              width * height <= 160_000_000 else { throw Failure.photo }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Failure.photo }
        return UIImage(cgImage: image)
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let result = DateFormatter()
        result.locale = Locale(identifier: "en_US_POSIX")
        result.calendar = Calendar(identifier: .gregorian)
        result.timeZone = .current
        result.dateFormat = pattern
        result.isLenient = false
        return result
    }

    static func decode(_ bytes: Data, store: BeautyStore) throws -> JournalData {
        guard bytes.count >= 8, bytes.prefix(4).elementsEqual("BRJ1".utf8) else { throw Failure.invalid }
        let length = bytes.dropFirst(4).prefix(4).reduce(0) { $0 * 256 + Int($1) }
        guard length > 0, length <= 24 * 1024 * 1024, length <= bytes.count - 8 else { throw Failure.invalid }
        let metadata = bytes.startIndex + 8
        var offset = metadata + length
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: bytes[metadata..<offset]),
              manifest.sizes.count <= 100_000, manifest.items.count <= 100_000,
              manifest.records.count <= 100_000, manifest.reports.count <= 100_000 else {
            throw Failure.invalid
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let created = iso.date(from: manifest.created) ?? ISO8601DateFormatter().date(from: manifest.created)
        else { throw Failure.invalid }
        var ranges: [Range<Int>] = []
        for length in manifest.sizes {
            guard length > 0, length <= bytes.endIndex - offset else { throw Failure.invalid }
            ranges.append(offset..<(offset + length))
            offset += length
        }
        guard offset == bytes.endIndex else { throw Failure.invalid }

        let day = formatter("yyyy-MM-dd")
        let due = formatter("yyyy-MM-dd'T'HH:mm")
        func date(_ text: String?, _ format: DateFormatter) throws -> Date? {
            guard let text, !text.isEmpty else { return nil }
            guard let parsed = format.date(from: text), format.string(from: parsed) == text else { throw Failure.invalid }
            return parsed
        }

        var names = [Picture: String]()
        var accepted = false
        defer {
            if !accepted {
                for name in names.values { store.removePhoto(named: name) }
            }
        }

        @MainActor func photo(_ reference: Picture?) throws -> String? {
            guard let reference else { return nil }
            if let name = names[reference] { return name }
            let name: String = try autoreleasepool {
                let image: UIImage
                switch reference {
                case .sample(let sample):
                    if sample < 9 {
                        guard DemoArt.products.indices.contains(sample) else { throw Failure.photo }
                        image = DemoArt.products[sample]
                    } else {
                        guard DemoArt.photos.indices.contains(sample - 9) else { throw Failure.photo }
                        image = DemoArt.photos[sample - 9]
                    }
                case .upload(let index):
                    guard ranges.indices.contains(index) else { throw Failure.invalid }
                    image = try parseImage(bytes.subdata(in: ranges[index]))
                }
                guard let result = store.savePhoto(image) else { throw Failure.storage }
                return result
            }
            names[reference] = name
            return name
        }

        var data = JournalData()
        let categories = ["メイク", "スキンケア", "グッズ", "ネイル"]
        for (index, item) in manifest.items.enumerated() {
            guard item.id == index, (1...4).contains(item.cat), item.done >= 0, item.done <= 9_007_199_254_740_991,
                  item.stock.count <= 100_000, (0...120).contains(item.months ?? 0),
                  (0...99).contains(item.low ?? 0), (0...1_000_000_000).contains(item.price ?? 0)
            else { throw Failure.invalid }
            var product = BeautyProduct(name: item.name, brand: item.brand ?? "", shade: item.shade ?? "")
            product.category = categories[item.cat - 1]
            product.barcode = item.code ?? ""
            product.photo = try photo(item.img)
            product.color = item.color ?? ""
            product.stock = try item.stock.map { try date($0, day) }
            product.expiry = try date(item.expiry, day)
            product.months = item.months ?? 0
            product.low = item.low ?? 0
            product.price = item.price ?? 0
            product.wishlist = item.wish
            product.gifted = item.sources?.contains("提供品") == true
            product.memo = [item.note, item.url].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            product.createdAt = created
            product.finished = item.done
            data.products.append(product)
        }

        for record in manifest.records {
            guard let recorded = try date(record.day, day), (1...2).contains(record.type),
                  record.ids.count <= 100_000, (record.cells?.count ?? 0) <= 9,
                  (record.conditions?.count ?? 0) <= 10 else { throw Failure.invalid }
            let linked = try record.ids.map { index -> UUID in
                guard data.products.indices.contains(index) else { throw Failure.invalid }
                return data.products[index].id
            }
            let kind = record.arm == true ? "色見本" : (record.type == 2 ? "スキンケア" : "メイク")
            let conditions = [record.skin, record.feeling].compactMap { $0 } + (record.conditions ?? [])
            var memo = record.memo
            if let marks = record.marks, !marks.isEmpty {
                guard marks.allSatisfy({ (0...100).contains($0.x) && (0...100).contains($0.y) && $0.num.count <= 8 })
                else { throw Failure.invalid }
                if !memo.isEmpty { memo += "\n" }
                memo += "色見本 " + marks.map(\.num).joined(separator: "、")
            }
            let main = try photo(record.pic)
            var pictures = [String]()
            if let main { pictures.append(main) }
            for cell in record.cells ?? [] {
                if let name = try photo(cell), !pictures.contains(name) { pictures.append(name) }
            }
            let title = record.title.isEmpty ? kind : record.title
            // Keep all distinct collage originals as editable entries, without duplicating image files.
            for i in 0..<max(1, pictures.count) {
                let name = i == 0 ? title : title + "（\(i + 1)）"
                let image: String? = pictures.isEmpty ? nil : pictures[i]
                data.looks.append(BeautyLook(title: name, date: recorded, photo: image,
                                             productIDs: linked, memo: memo, favorite: record.star ?? false,
                                             kind: kind, condition: conditions.joined(separator: "・")))
            }
        }

        for entry in manifest.reports {
            guard data.products.indices.contains(entry.id), entry.tasks.count == 3 else { throw Failure.invalid }
            let item = data.products[entry.id]
            let labels = ["準備", "投稿", "報告"]
            let steps = labels.indices.map { (entry.tasks[$0] ? "✓ " : "○ ") + labels[$0] }.joined(separator: "　")
            let details = [entry.brand, entry.channel, entry.brief, steps].compactMap { $0 }.filter { !$0.isEmpty }
            let sponsored = item.gifted || entry.body.contains("【提供】") || entry.tags.contains("#PR")
            data.reports.append(BeautyReport(title: entry.title, productIDs: [item.id], date: created,
                                             deadline: try date(entry.date, due),
                                             body: entry.body, tags: entry.tags, gifted: sponsored,
                                             done: entry.tasks.allSatisfy { $0 }, url: entry.url,
                                             memo: details.joined(separator: "\n")))
        }
        for index in ranges.indices where names[.upload(index)] == nil { throw Failure.invalid }
        accepted = true
        return data
    }
}

#if DEBUG
extension LegacyBackup {
    /// Exercise the binary importer against a real JPEG without touching the user's notebook.
    static func simulatorCheck() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BeautyStore(folder: folder)
        guard let picture = DemoArt.photos.first?.jpegData(compressionQuality: 0.8) else { throw Failure.photo }
        func fixture(productIndex: Int) -> Data {
            let text = """
            {"created":"2026-01-15T12:00:00.000Z","sizes":[\(picture.count)],
             "items":[{"id":0,"name":"チーク","cat":1,"wish":false,"done":1,"img":0,
                       "sources":["提供品","購入"],"stock":["2026-01-10",""],"months":6}],
             "records":[{"ids":[0],"day":"2026-01-11","title":"試着","memo":"記録","star":true,
                        "pic":{"photo":0},"cells":[{"photo":0},null],"type":1}],
             "reports":[{"id":\(productIndex),"date":"2026-01-29T18:00","title":"感想","tags":"#PR",
                        "tasks":[true,true,false],"url":"","body":"使いやすい"}]}
            """
            var header = Data("BRJ1".utf8)
            var length = UInt32(text.utf8.count).bigEndian
            withUnsafeBytes(of: &length) { header.append(contentsOf: $0) }
            header.append(contentsOf: text.utf8)
            header.append(picture)
            return header
        }
        let valid = fixture(productIndex: 0)
        let journal = try decode(valid, store: store)
        guard let product = journal.products.first,
              product.quantity == 2, product.opened != nil, product.gifted,
              product.bestBefore != nil, journal.reports.first?.deadline != nil,
              journal.reports.first?.productIDs == [product.id],
              journal.looks.count == 1, journal.looks.first?.favorite == true,
              journal.looks.first?.productIDs == [product.id],
              store.photo(journal.looks.first?.photo) != nil, journal.referencedPhotos.count == 2,
              store.commit(journal) else { throw Failure.invalid }
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        for bad in [fixture(productIndex: 1), Data(valid.dropLast()), Data("BRJ1".utf8)] {
            do {
                _ = try decode(bad, store: store)
                throw Failure.storage
            } catch Failure.invalid { }
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        guard Set(before) == Set(after), store.data == journal else { throw Failure.storage }
    }
}
#endif
