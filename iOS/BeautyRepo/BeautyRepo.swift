import SwiftUI
import UIKit
import PhotosUI

enum Ink {
    static let primary = Color(red: 0.20, green: 0.115, blue: 0.145)
    static let rose = Color(red: 0.66, green: 0.235, blue: 0.348)
    static let powder = Color(red: 0.985, green: 0.943, blue: 0.95)
    static let subtle = Color(red: 0.45, green: 0.365, blue: 0.39)
    static let accents = [rose, Color(red:0.46,green:0.33,blue:0.63), Color(red:0.18,green:0.38,blue:0.58),
                          Color(red:0.17,green:0.42,blue:0.36), Color(red:0.63,green:0.32,blue:0.19),
                          Color(red:0.31,green:0.26,blue:0.28)]
    static let names = ["ローズ", "ライラック", "アイスブルー", "ミント", "アプリコット", "モカ"]
    static func heading(_ size: CGFloat) -> Font { .custom("HiraMinProN-W6", size: size, relativeTo: .headline) }
}

enum Page: Int, CaseIterable {
    case today, shelf, album, reports
    var label: String { ["今日","持ちもの","アルバム","レポ"][rawValue] }
    var symbol: String { ["calendar","bag","photo.on.rectangle","list.clipboard"][rawValue] }
}

enum Destination {
    case add, camera, scan, settings, choose, collage, swatch, movie, due
    case studio(UIImage, unsaved: Bool = false), finish(UIImage), look(BeautyLook, UIImage?), product(BeautyProduct)
    case report(BeautyReport), wish
}

@MainActor
final class AppFlow: ObservableObject {
    @Published var page: Page = .today
    @Published var route: Destination?
    @Published var selectedDate = Date()
    func openScanner() { route = .scan }
    func newLook(_ image: UIImage? = nil) {
        var entry = BeautyLook()
        entry.date = selectedDate
        route = .look(entry, image)
    }
}

@main
struct BeautyRepoApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var flow = AppFlow()
    @StateObject private var personal = BeautyStore()
    @StateObject private var sample = BeautyStore(folder: URL.applicationSupportDirectory.appendingPathComponent("BeautyRepoDemo", isDirectory: true))
    @AppStorage("beauty.demo") private var demo = false
    @AppStorage("beauty.tint") private var tint = 0
    @AppStorage("beauty.notify") private var notify = false
    @State private var started = false
    private var store: BeautyStore { demo ? sample : personal }
    var body: some Scene {
        WindowGroup {
            ShellView()
                .id(demo)
                .environmentObject(store)
                .environmentObject(flow)
                .tint(Ink.accents.indices.contains(tint) ? Ink.accents[tint] : Ink.rose)
                .preferredColorScheme(.light)
                .task(id: notify ? personal.data.reports : []) {
                    await DueNotifications.refresh(personal.data.reports, enabled: notify)
                }
                .task(id: demo) {
                    if demo && !FileManager.default.fileExists(atPath: sample.folder.appendingPathComponent("journal.json").path) {
                        DemoArt.populate(sample)
                    }
                    #if DEBUG
                    if !started {
                        started = true
                        SimulatorChecks.launch(flow: flow)
                    }
                    #endif
                }
        }
    }
}

struct ShellView: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @Environment(\.scenePhase) private var phase
    @AppStorage("beauty.demo") private var demo = false

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Group {
                switch flow.page {
                case .today: TodayView()
                case .shelf: ShelfScreen()
                case .album: AlbumView()
                case .reports: ReportsScreen()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if demo {
                        Button {
                            flow.page = .today
                            demo = false
                        } label: {
                            Text("サンプル表示中　•　マイノートに戻る")
                                .font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 39)
                                .contentShape(Rectangle())
                        }
                        .background(Ink.powder)
                    }
                    navigation
                }
            }
        }
        .overlay { if phase != .active { PrivacyCover() } }
        .fullScreenCover(isPresented: Binding(get: { flow.route != nil }, set: { if !$0 { flow.route = nil } })) {
            Router()
                .overlay { if phase == .background { PrivacyCover() } }
                .alert("保存の確認", isPresented: errorPresented) { Button("閉じる") {} } message: { Text(store.error ?? "") }
        }
        .alert("ノートの確認", isPresented: Binding(get: { store.error != nil && flow.route == nil }, set: { if !$0 { store.error = nil } })) {
            Button("閉じる") {}
        } message: { Text(store.error ?? "") }
    }
    private var errorPresented: Binding<Bool> {
        Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
    }
    private var navigation: some View {
        HStack(spacing: 0) {
            tab(.today)
            tab(.shelf)
            Button { flow.route = .add } label: {
                Image(systemName: "plus").font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white).frame(width: 52, height: 52)
                    .background(.tint, in: Circle()).shadow(color: Ink.rose.opacity(0.22),radius: 6, y: 3)
            }.accessibilityLabel("撮影・新しい記録").frame(maxWidth: .infinity)
            tab(.album)
            tab(.reports)
        }
        .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
        .background(.ultraThinMaterial).overlay(alignment: .top) { Divider() }
    }
    private func tab(_ page: Page) -> some View {
        Button { flow.page = page } label: {
            VStack(spacing: 4) {
                Image(systemName: page.symbol).font(.system(size: 21))
                Text(page.label).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .foregroundStyle(page == flow.page ? Ink.rose : Ink.subtle)
        .accessibilityAddTraits(page == flow.page ? .isSelected : [])
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Image("Compact").resizable().frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Router: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @ViewBuilder var body: some View {
        switch flow.route {
        case .none: Color.white
        case .settings: ProfileView()
        case .add: AddView()
        case .due: DeadlinesView()
        case .choose: PhotoSource()
        case .camera: CameraScreen { flow.route = .studio($0, unsaved: true) }
        case .scan: BarcodeScreen { code in
            let item = store.data.products.first(where: { ProductJAN.key($0.barcode) == ProductJAN.key(code) }) ?? BeautyProduct(barcode: code)
            flow.route = .product(item)
        }
        case .studio(let image, let unsaved): PhotoStudio(image: image, unsaved: unsaved) { flow.route = .finish($0) }
        case .finish(let image): OutputView(image: image)
        case .look(let item, let image): LookEditor(look: item, image: image)
        case .product(let item): ProductEditor(product: item)
        case .report(let report): ReportEditor(report: report)
        case .wish: ShelfScreen(initialWishlist: true)
        case .collage: CollageView()
        case .swatch: SwatchView()
        case .movie: MovieView()
        }
    }
}

struct CloseFlow: View {
    @EnvironmentObject private var flow: AppFlow
    var body: some View {
        Button { flow.route = nil } label: { Image(systemName: "xmark").fontWeight(.medium) }
            .accessibilityLabel("閉じる")
    }
}

struct PhotoTile: View {
    var image: UIImage?
    var radius: CGFloat = 16
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Ink.powder
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "camera.macro").font(.largeTitle).foregroundStyle(.tint)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

enum DemoArt {
    static let hero = read("hero")
    static let photos = tiles("photos", side: 2)
    static let products = tiles("products", side: 3)
    static func read(_ name: String) -> UIImage {
        guard let path = Bundle.main.path(forResource: name, ofType: "webp"),
              let image = UIImage(contentsOfFile: path) else { return UIImage() }
        return image
    }
    static func tiles(_ name: String, side: Int) -> [UIImage] {
        let source = read(name)
        let width = Int(source.size.width) / side
        return (0..<(side * side)).map { index in
            let rect = CGRect(x: index % side * width + 3, y: index / side * width + 3, width: width - 6, height: width - 6)
            if let cropped = source.cgImage?.cropping(to: rect) { return UIImage(cgImage: cropped) }
            return source
        }
    }
    @MainActor static func populate(_ store: BeautyStore) {
        let names = ["ペタルチーク","メルティリップ","アイカラーパレット","花露セラム","シルククリーム","エアリーマスカラ","グロウグロス","チークブラシ","ネイルカラー"]
        let brands = ["FLEUR","LUNÉ","LUNÉ","Rosée","Rosée","LUNÉ","FLEUR","FLEUR","LUNÉ"]
        let colors = ["#CB827D","#B44355","#BB8A89","#ECC3C6","#EBCAC1","#663E36","#EEA0A4","#805347","#EC7E66"]
        let shades = ["02 花霞","03 ローズヴェール","15 ローズクォーツ","30 mL","50 g","01 ブラウン","01 さくら","S","05 アプリコット"]
        var products: [BeautyProduct] = []
        let today = Date()
        for index in names.indices {
            var item = BeautyProduct(name: names[index], brand: brands[index], shade: shades[index])
            item.photo = store.savePhoto(self.products[index])
            item.color = colors[index]
            item.category = [3,4].contains(index) ? "スキンケア" : (index == 7 ? "グッズ" : (index == 8 ? "ネイル" : "メイク"))
            item.wishlist = [5,8].contains(index)
            item.stock = item.wishlist ? [] : [today.addingTimeInterval(-86400 * 22)]
            if index == 3 { item.gifted = true; item.months = 6; item.price = 3850 }
            products.append(item)
        }
        let titles = ["ローズメイク", "新作リップ4色の比較", "夜の保湿ケア", "目元にきらめきを"]
        let links = [[0,1,2],[1,6],[3,4],[2,5]]
        var looks: [BeautyLook] = []
        for index in titles.indices {
            let ids = links[index].map { products[$0].id }
            looks.append(BeautyLook(title: titles[index], date: today.addingTimeInterval(-86400 * Double(index + 1)),
                                 photo: store.savePhoto(photos[index]), productIDs: ids))
        }
        let due = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: today.addingTimeInterval(86400))
        let report = BeautyReport(title: "花露セラム", productIDs: [products[3].id], deadline: due,
                                  body: "夜のお手入れに使いました。クリームと重ねやすい使い心地でした。", tags: "#PR #花露セラム", gifted: true)
        store.data = JournalData(products: products, reports: [report], looks: looks)
    }
}
