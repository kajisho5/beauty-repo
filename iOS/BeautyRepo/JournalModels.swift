import SwiftUI
import UIKit

struct BeautyProduct: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var brand = ""
    var shade = ""
    var category = "メイク"
    var barcode = ""
    var photo: String?
    var color = ""
    // One element for each unit. nil means unopened.
    var stock: [Date?] = [nil]
    var expiry: Date?
    var months = 0
    var low = 0
    var price = 0
    var wishlist = false
    var favorite = false
    var gifted = false
    var memo = ""
    var createdAt = Date()
    var finished = 0

    var quantity: Int { stock.count }
    var opened: Date? { stock.compactMap { $0 }.min() }
    var displayName: String { [name, shade].filter { !$0.isEmpty }.joined(separator: "　") }
    var bestBefore: Date? {
        guard !stock.isEmpty else { return nil }
        let period: Date? = months > 0 ? opened.flatMap {
            Calendar.current.date(byAdding: .month, value: months, to: $0)
        } : nil
        return [period, expiry].compactMap { $0 }.min()
    }
    var lowStock: Bool { !wishlist && low > 0 && quantity <= low }
    var expiring: Bool {
        guard let bestBefore, !wishlist else { return false }
        return bestBefore <= (Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date())
    }
}

struct BeautyReport: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var productIDs: [UUID] = []
    var date = Date()
    var deadline: Date?
    var body = ""
    var tags = ""
    var gifted = false
    var done = false
    var photo: String?
    var url = ""
    var memo = ""
}

struct BeautyLook: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var date = Date()
    var photo: String?
    var productIDs: [UUID] = []
    var memo = ""
    var favorite = false
    var kind = "メイク"
    var condition = ""
}

struct JournalData: Codable, Equatable {
    var products: [BeautyProduct] = []
    var reports: [BeautyReport] = []
    var looks: [BeautyLook] = []

    var referencedPhotos: Set<String> {
        var names = Set(products.compactMap(\.photo))
        names.formUnion(reports.compactMap(\.photo))
        names.formUnion(looks.compactMap(\.photo))
        return names
    }

    func products(for ids: [UUID]) -> [BeautyProduct] {
        ids.compactMap { id in products.first { $0.id == id } }
    }
}

@MainActor
final class BeautyStore: ObservableObject {
    @Published var error: String?
    @Published var data: JournalData {
        didSet {
            if !rollingBack && oldValue != data {
                do {
                    try write(data)
                } catch {
                    rollingBack = true
                    data = oldValue
                    rollingBack = false
                    self.error = "変更を保存できませんでした。空き容量と端末のロック状態を確認してください。"
                }
            }
        }
    }

    let folder: URL
    private let cache = NSCache<NSString, UIImage>()
    private var rollingBack = false
    private var canWrite = true
    private var file: URL { folder.appendingPathComponent("journal.json") }

    init(folder: URL? = nil) {
        self.folder = folder ?? URL.applicationSupportDirectory.appendingPathComponent("BeautyRepo", isDirectory: true)
        data = JournalData()
        cache.totalCostLimit = 48 * 1024 * 1024
        do {
            try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                data = try JSONDecoder().decode(JournalData.self, from: Data(contentsOf: file))
            }
        } catch {
            // Never replace an unreadable database with an empty one.
            canWrite = false
            self.error = "記録を読み込めませんでした。元のファイルを保護しています。端末のロックを解除してアプリを開き直してください。"
        }
    }

    private func write(_ value: JournalData) throws {
        guard canWrite else { throw CocoaError(.fileWriteNoPermission) }
        let encoded = try JSONEncoder().encode(value)
        try encoded.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func photoURL(_ name: String) -> URL? {
        guard name.hasSuffix(".jpg"), UUID(uuidString: String(name.dropLast(4))) != nil else { return nil }
        return folder.appendingPathComponent(name)
    }

    func photo(_ name: String?) -> UIImage? {
        guard let name, !name.isEmpty else { return nil }
        guard let url = photoURL(name) else {
            guard !name.contains("/"), !name.contains("..") else { return nil }
            return UIImage(named: name)
        }
        if let image = cache.object(forKey: name as NSString) { return image }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: name as NSString, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    // Non-destructive file-backed thumbnails keep large originals out of scrolling grids.
    func thumbnail(_ name: String?, maximum: Int = 768) -> UIImage? {
        guard let name, let url = photoURL(name) else { return photo(name) }
        let key = ("preview-\(maximum)-" + name) as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let image = MediaTools.decode(bytes, maximum: maximum) else { return nil }
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    @discardableResult
    func savePhoto(_ image: UIImage) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard canWrite, let url = photoURL(name), let bytes = image.jpegData(compressionQuality: 0.94) else {
            error = "写真を保存できませんでした。別の画像をお試しください。"
            return nil
        }
        do {
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch {
            self.error = "写真を保存できませんでした。空き容量を確認してください。"
            return nil
        }
    }

    func removePhoto(named name: String) {
        guard !data.referencedPhotos.contains(name), let url = photoURL(name) else { return }
        cache.removeObject(forKey: name as NSString)
        for size in [224,320,768,1600] {
            cache.removeObject(forKey: ("preview-\(size)-" + name) as NSString)
        }
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func commit(_ value: JournalData, removeDetached: Bool = false) -> Bool {
        guard canWrite else { error = "記録を読み込めないため保存を中止しました。"; return false }
        let detached = removeDetached ? data.referencedPhotos.subtracting(value.referencedPhotos) : []
        data = value
        guard data == value else { return false }
        for name in detached { removePhoto(named: name) }
        return true
    }
}
