import SwiftUI

enum BRDate {
    static func text(_ date: Date, _ format: String = "M月d日（E）") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = format
        return f.string(from: date)
    }

    static func deadline(_ date: Date) -> String {
        if Calendar.current.isDateInTomorrow(date) { return "明日 " + text(date,"H:mm") + " まで" }
        if Calendar.current.isDateInToday(date) { return "今日 " + text(date,"H:mm") + " まで" }
        return text(date, "M/d H:mm") + (date < Date() ? " 期限超過" : " まで")
    }
}

extension JournalData {
    var pending: [BeautyReport] {
        reports.filter { !$0.done && $0.deadline != nil }.sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
    }
}

struct TodayView: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @AppStorage("beauty.demo") private var demo = false
    @State private var calendarPicker = false

    private var isToday: Bool { Calendar.current.isDateInToday(flow.selectedDate) }
    private var recent: [BeautyLook] {
        store.data.looks.filter { isToday || Calendar.current.isDate($0.date, inSameDayAs: flow.selectedDate) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 15) {
                header
                calendar
                feature
                tools
                if !recent.isEmpty {
                    section(isToday ? "最近の記録" : "この日の記録", action: "すべて見る") { flow.page = .album }
                    HStack(spacing: 12) {
                        ForEach(recent.prefix(2)) { look in
                            LookCard(look: look)
                        }
                        if recent.count == 1 {
                            Button { flow.newLook() } label: {
                                VStack(spacing: 9) {
                                    Image(systemName: "plus.circle").font(.title)
                                    Text("記録を追加").font(.footnote.bold())
                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Ink.powder,in: RoundedRectangle(cornerRadius: 18))
                            }
                        }
                    }
                } else if !isToday {
                    Button { flow.newLook() } label: {
                        Label(BRDate.text(flow.selectedDate, "M月d日") + "の記録を追加", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 64).background(Ink.powder,in: RoundedRectangle(cornerRadius: 18))
                    }
                } else {
                    section("写真で試してみる", action: "サンプルを見る") { demo = true }
                    HStack(spacing: 12) {
                        PhotoAction(title: "メイクを試す", icon: "sparkles", image: DemoArt.photos[0]) { flow.route = .studio(DemoArt.photos[0]) }
                        PhotoAction(title: "リップを色比較", icon: "eyedropper", image: DemoArt.photos[1]) { flow.route = .swatch }
                    }
                }
                if !store.data.products.isEmpty {
                    section("マイコスメ", action: "すべて見る") { flow.page = .shelf }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(store.data.products.sorted { $0.favorite && !$1.favorite }.prefix(12)) { product in
                                Button { flow.route = .product(product) } label: {
                                    VStack(alignment: .leading) {
                                        PhotoTile(image: store.thumbnail(product.photo),radius: 12).frame(width: 92,height: 92)
                                        Text(product.name).font(.caption).lineLimit(1).frame(width: 92,alignment: .leading)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                section("写真と動画の編集", action: "すべて見る") { flow.route = .add }
                HStack(spacing: 9) {
                    mini("コラージュ", icon: "square.grid.3x3", destination: .collage)
                    mini("動画を編集", icon: "film", destination: .movie)
                    mini("レポを書く", icon: "square.and.pencil", destination: .report(BeautyReport()))
                }
                if !demo && store.data.products.isEmpty {
                    Button { flow.route = .settings } label: {
                        Label("以前のバックアップを読み込む", systemImage: "arrow.down.doc")
                            .font(.footnote.weight(.medium)).padding(.vertical, 10)
                    }
                }
            }
            .padding(.horizontal, 19).padding(.top, 8).padding(.bottom, 24)
        }.background(Color.white)
            .foregroundStyle(Ink.primary)
            .sheet(isPresented: $calendarPicker) {
                VStack {
                    DatePicker("表示する日",selection: $flow.selectedDate,displayedComponents: .date)
                        .datePickerStyle(.graphical).environment(\.locale,Locale(identifier: "ja_JP"))
                    Button("この日を見る") { calendarPicker = false }.buttonStyle(.borderedProminent)
                }.padding().presentationDetents([.medium,.large])
            }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Beauty Repo").font(.custom("Baskerville-BoldItalic", size: 35, relativeTo: .title))
                .tracking(-1.5).lineLimit(1).minimumScaleFactor(0.68)
            Spacer(minLength: 2)
            Button { flow.route = .camera } label: { Image(systemName: "camera").frame(width: 44,height: 44) }
                .accessibilityLabel("カメラを開く")
            Button { flow.route = .due } label: {
                Image(systemName: "bell").overlay(alignment: .topTrailing) {
                    if !store.data.pending.isEmpty { Circle().fill(.tint).frame(width:8,height:8).offset(x: 2, y: -1) }
                }.frame(width: 44,height: 44)
            }.accessibilityLabel("期限と在庫のお知らせ")
            Button { flow.route = .settings } label: {
                Image("Compact").resizable().scaledToFill().frame(width: 36,height: 36)
                    .clipShape(Circle()).overlay { Circle().strokeBorder(Ink.rose.opacity(0.2)) }
                    .frame(width: 44,height: 44)
            }.accessibilityLabel("マイページ")
        }.font(.system(size: 20)).buttonStyle(.plain)
    }

    private func shift(_ days: Int) {
        flow.selectedDate = Calendar.current.date(byAdding: .day,value: days,to: flow.selectedDate) ?? Date()
    }
    private var calendar: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button { calendarPicker = true } label: {
                    HStack(spacing: 6) {
                        Text(BRDate.text(flow.selectedDate)).font(Ink.heading(20))
                        Image(systemName:"chevron.down").font(.caption)
                    }.foregroundStyle(Ink.primary).lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer()
                Button { shift(-7) } label: { Image(systemName:"chevron.left").frame(width: 40,height:38) }.accessibilityLabel("前の週")
                Button("今日") { flow.selectedDate = Date() }.font(.footnote.bold()).frame(minWidth: 42)
                Button { shift(7) } label: { Image(systemName:"chevron.right").frame(width:40,height:38) }.accessibilityLabel("次の週")
            }.font(.subheadline)
            HStack(spacing: 0) {
                let day = Calendar.current.component(.weekday,from: flow.selectedDate)
                ForEach(0..<7,id: \.self) { i in
                    let date = Calendar.current.date(byAdding: .day,value: i - (day + 5) % 7,to: flow.selectedDate) ?? Date()
                    DayCell(day: date, active: Calendar.current.isDate(date,inSameDayAs: flow.selectedDate),
                            hasLook: store.data.looks.contains { Calendar.current.isDate($0.date,inSameDayAs: date) }) {
                        flow.selectedDate = date
                    }
                }
            }
        }
    }
    private var feature: some View {
        let report = store.data.pending.first
        return Button {
            if let report { flow.route = .report(report) } else { flow.route = .choose }
        } label: {
            VStack(alignment: .leading,spacing: 10) {
                Text(report?.deadline.map { BRDate.deadline($0) } ?? "BEAUTY JOURNAL")
                    .font(.caption.bold()).tracking(report == nil ? 1.5 : 0.2).foregroundStyle(Ink.rose)
                Text(report.map { $0.title.isEmpty ? "レポの下書き" : $0.title } ?? "今日のメイクを\n私のノートに。")
                    .font(Ink.heading(24)).lineLimit(2).minimumScaleFactor(0.68)
                    .multilineTextAlignment(.leading).lineSpacing(1).foregroundStyle(Ink.primary)
                HStack(spacing: 8) {
                    Text(report == nil ? "写真で始める" : "レポを確認")
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }.font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.horizontal,17).frame(minHeight: 39).background(.tint,in: Capsule())
            }
            .frame(maxWidth: .infinity,alignment: .leading)
            .padding(.leading,21).padding(.trailing,110).padding(.vertical,18)
            .frame(minHeight: 179)
            .background {
                GeometryReader { proxy in
                    Image(uiImage: DemoArt.hero).resizable().scaledToFill().frame(width: proxy.size.width,height: proxy.size.height).clipped()
                }
            }
            .background(Ink.powder).clipShape(RoundedRectangle(cornerRadius: 23,style: .continuous))
        }.buttonStyle(.plain)
    }
    private var tools: some View {
        HStack(spacing: 0) {
            shortcut("撮影", "camera", .camera, main: true)
            shortcut("写真編集","photo.on.rectangle.angled",.choose)
            shortcut("商品検索","barcode.viewfinder",.scan)
            shortcut("色を比べる","eyedropper.halffull",.swatch)
        }.padding(.vertical, 3)
    }
    private func shortcut(_ name: String,_ icon: String,_ route: Destination, main: Bool = false) -> some View {
        Button { flow.route = route } label: {
            VStack(spacing: 7) {
                Image(systemName:icon).font(.system(size: 22,weight: .medium))
                    .foregroundStyle(main ? Color.white : Ink.rose)
                    .frame(width: 50,height:50)
                    .background(main ? Ink.rose : Ink.powder,in: RoundedRectangle(cornerRadius: 17))
                Text(name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.78).foregroundStyle(Ink.primary)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
    private func section(_ title: String,action: String,tap: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(Ink.heading(19))
            Spacer()
            Button(action + "  〉",action: tap).font(.caption.weight(.medium)).foregroundStyle(.tint)
        }.padding(.top,4)
    }
    private func mini(_ label: String,icon: String,destination: Destination) -> some View {
        Button { flow.route = destination } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title3).foregroundStyle(.tint)
                Text(label).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity,minHeight: 80).background(Ink.powder,in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain)
    }
}

struct DayCell: View {
    let day: Date
    let active: Bool
    let hasLook: Bool
    var tap: () -> Void
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 3) {
                Text(BRDate.text(day,"E")).font(.caption2)
                Text(BRDate.text(day,"d")).font(.system(.body,design:.serif))
                    .foregroundStyle(active ? .white : Ink.primary)
                    .frame(width:32,height:32)
                    .background { if active { Circle().fill(.tint) } }
                    .overlay(alignment:.bottom) { if hasLook { Circle().fill(active ? Color.white : Ink.rose).frame(width:4,height:4).offset(y:-3) } }
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain).accessibilityLabel(BRDate.text(day)+(hasLook ? "、記録あり" : ""))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PhotoAction: View {
    let title: String
    let icon: String
    let image: UIImage?
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            PhotoTile(image: image,radius: 18).aspectRatio(1, contentMode: .fit)
                .overlay {
                    if image != nil {
                        LinearGradient(colors:[.clear,Color.black.opacity(0.52)],startPoint: .center,endPoint: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Label(title,systemImage: icon).font(.footnote.bold()).foregroundStyle(image == nil ? Ink.primary : .white)
                        .lineLimit(2).minimumScaleFactor(0.78).padding(12)
                }
        }.buttonStyle(.plain)
    }
}

struct LookCard: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    let look: BeautyLook
    var body: some View {
        PhotoAction(title:look.title,icon:look.favorite ? "heart.fill" : "bookmark",image:store.thumbnail(look.photo)) {
            flow.route = .look(look, nil)
        }
        .overlay(alignment:.topLeading) {
            Text(BRDate.text(look.date,"M.d")).font(.caption.bold()).foregroundStyle(.white)
                .padding(.vertical,5).padding(.horizontal,8).background(.black.opacity(0.36),in:Capsule()).padding(9)
                .allowsHitTesting(false)
        }
        .contextMenu {
            if let image = store.photo(look.photo) {
                Button("写真を編集", systemImage:"slider.horizontal.3") { flow.route = .studio(image) }
                ShareLink(item:Image(uiImage:image),preview:SharePreview(look.title,image:Image(uiImage:image)))
            }
            Button(look.favorite ? "お気に入りから外す" : "お気に入りに追加",systemImage:"heart") {
                if let i = store.data.looks.firstIndex(where: { $0.id == look.id }) { store.data.looks[i].favorite.toggle() }
            }
        }
    }
}

struct DeadlinesView: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    var body: some View {
        NavigationStack {
            List {
                Section("これからのレポ") {
                    if store.data.pending.isEmpty { Text("期限のあるレポはありません").foregroundStyle(.secondary) }
                    ForEach(store.data.pending) { item in
                        Button { flow.route = .report(item) } label: {
                            VStack(alignment: .leading) {
                                Text(item.title).foregroundStyle(.primary)
                                if let due = item.deadline { Text(BRDate.deadline(due)).font(.footnote) }
                            }
                        }
                    }
                }
                Section("使用期限・ストック") {
                    let items = store.data.products.filter { $0.lowStock || $0.expiring }
                    if items.isEmpty { Text("確認が必要なコスメはありません").foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        Button { flow.route = .product(item) } label: {
                            HStack {
                                Text(item.name)
                                Spacer()
                                if item.lowStock { Text("残り\(item.quantity)点").font(.caption) }
                                if item.expiring, let date = item.bestBefore { Text(BRDate.text(date,"M月d日まで")).font(.caption) }
                            }
                        }
                    }
                }
            }.navigationTitle("お知らせ").toolbar { ToolbarItem(placement:.cancellationAction) { CloseFlow() } }
        }
    }
}
