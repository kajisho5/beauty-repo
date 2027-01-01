import SwiftUI
import PhotosUI
import CoreImage
import CoreImage.CIFilterBuiltins

struct CollageView: View {
    @EnvironmentObject var flow: AppFlow
    @EnvironmentObject var store: BeautyStore
    @State private var count = 4
    @State private var cells: [UIImage?] = Array(repeating: nil,count:9)
    @State private var selected = 0
    @State private var gap = 10.0
    @State private var ratio = 0
    @State private var picks: [PhotosPickerItem] = []
    @State private var loaded = false
    @State private var message = ""
    @State private var zoom = Array(repeating: 1.0,count:9)
    @State private var offsets = Array(repeating: CGPoint.zero,count:9)
    @State private var dragOrigin: CGPoint?
    @State private var busy = false
    private var columns: Int { count == 9 ? 3 : 2 }
    private var aspect: CGFloat { ratio == 1 ? 0.8 : (ratio == 2 ? 16/9 : 1) }
    private var complete: Bool { !cells.prefix(count).contains(where: { $0 == nil }) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("レイアウト",selection:$count) {
                        Text("2枚").tag(2); Text("4枚").tag(4); Text("9枚").tag(9)
                    }.pickerStyle(.segmented)
                    preview.aspectRatio(aspect,contentMode:.fit)
                    HStack {
                        Text("枠を選んで、ドラッグで位置を調整").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("クリア") { cells[selected] = nil; zoom[selected] = 1; offsets[selected] = .zero }.disabled(cells[selected] == nil)
                    }.font(.footnote)
                    PhotosPicker(selection:$picks,maxSelectionCount:count,selectionBehavior:.ordered,matching:.images) {
                        Label(busy ? "読み込み中…" : "写真を選ぶ（最大\(count)枚）",systemImage:"photo.stack")
                            .frame(maxWidth:.infinity,minHeight:32)
                    }.buttonStyle(.borderedProminent).disabled(busy)
                    if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.red) }
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(store.data.looks.prefix(12)) { look in
                                if let image = store.thumbnail(look.photo, maximum: 224) {
                                    option(image, label: look.title, source: look.photo)
                                }
                            }
                            ForEach(0..<13,id:\.self) { i in
                                option(i < 4 ? DemoArt.photos[i] : DemoArt.products[i-4],label:"サンプル \(i+1)")
                            }
                        }
                    }
                    HStack { Text("拡大"); Slider(value:$zoom[selected],in:1...3); Text("\(Int(zoom[selected]*100))%").monospacedDigit() }
                    HStack { Text("余白"); Slider(value:$gap,in:0...40,step:1); Text("\(Int(gap))").monospacedDigit() }
                    Picker("画像の比率",selection:$ratio) {
                        Text("1:1").tag(0);Text("4:5").tag(1);Text("16:9").tag(2)
                    }.pickerStyle(.segmented)
                }.padding().font(.subheadline)
            }
            .navigationTitle("コラージュ").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { CloseFlow() }
                ToolbarItem(placement:.confirmationAction) {
                    Button("仕上げる") { flow.route = .finish(render()) }.disabled(!complete || busy)
                }
            }
            .onChange(of: count) { _, _ in selected = min(count-1,selected) }
            .task(id:picks) {
                guard !picks.isEmpty else { return }
                busy = true; message = ""
                defer { busy = false }
                let start = selected
                do {
                    var loaded: [UIImage] = []
                    for item in picks { loaded.append(try await MediaTools.load(item,maximum:1600)) }
                    guard !Task.isCancelled else { return }
                    for (i,img) in loaded.enumerated() { put(img, at:(start+i)%count) }
                } catch { message = "選択した写真を読み込めませんでした。" }
            }
        }
    }
    private func put(_ image: UIImage,at index: Int) {
        cells[index] = image; zoom[index] = 1; offsets[index] = .zero
        selected = cells.prefix(count).firstIndex(where:{ $0 == nil }) ?? ((index+1)%count)
    }
    private func option(_ image: UIImage, label: String, source: String? = nil) -> some View {
        Button {
            if let source {
                guard let cell = store.thumbnail(source, maximum: 1600) else {
                    message = "写真を開けませんでした。"; return
                }
                put(cell, at: selected)
            } else { put(image, at: selected) }
        } label: {
            PhotoTile(image:image,radius:9).frame(width:65,height:65)
        }.accessibilityLabel(label)
    }
    private func rect(_ i: Int,width: CGFloat) -> CGRect {
        let space = gap * width / 1800, rows = CGFloat(count / columns)
        let w = (width - space * CGFloat(columns-1)) / CGFloat(columns)
        let h = (width/aspect - space * (rows-1)) / rows
        return CGRect(x:CGFloat(i%columns)*(w+space),y:CGFloat(i/columns)*(h+space),width:w,height:h)
    }
    private var preview: some View {
        GeometryReader { g in
            ZStack(alignment:.topLeading) {
                Color.white
                ForEach(0..<count,id:\.self) { i in
                    let r = rect(i,width:g.size.width)
                    cell(i,rect:r).offset(x:r.minX,y:r.minY)
                }
            }
        }
    }
    private func cell(_ i: Int,rect: CGRect) -> some View {
        ZStack {
            if let image = cells[i] {
                let s = max(rect.width / image.size.width,rect.height / image.size.height)*zoom[i]
                let w = s * image.size.width, h = s * image.size.height
                Image(uiImage:image).resizable().frame(width:w,height:h)
                    .offset(x:offsets[i].x * (w-rect.width)/2, y:offsets[i].y * (h-rect.height)/2)
            } else {
                Ink.powder
                Image(systemName:"plus").foregroundStyle(.tint)
            }
        }
        .frame(width:rect.width,height:rect.height).clipped()
        .overlay { if selected == i { Rectangle().strokeBorder(.tint,lineWidth: 3) } }
        .contentShape(Rectangle()).onTapGesture { selected = i }
        .gesture(DragGesture(minimumDistance:6).onChanged { g in
            selected = i
            if dragOrigin == nil { dragOrigin = offsets[i] }
            let p = dragOrigin ?? .zero
            offsets[i] = CGPoint(x:min(1,max(-1,p.x+g.translation.width/rect.width*2)),
                                 y:min(1,max(-1,p.y+g.translation.height/rect.height*2)))
        }.onEnded { _ in dragOrigin = nil })
        .accessibilityLabel("写真 \(i + 1)").accessibilityAddTraits(.isButton).accessibilityAction { selected = i }
    }
    private func render() -> UIImage {
        let size = CGSize(width:1800,height:1800/aspect)
        return MediaTools.renderer(size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin:.zero,size:size))
            for i in 0..<count {
                if let image = cells[i] { MediaTools.fill(image,in:rect(i,width:size.width),zoom:zoom[i],offset:offsets[i]) }
            }
        }
    }
}

struct ColorMark: Identifiable {
    let id = UUID()
    var point: CGPoint
    var color: UIColor
    var name: String
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green:&g, blue:&b, alpha:&a)
        return String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))
    }
}

struct SwatchView: View {
    @EnvironmentObject var flow: AppFlow
    @State private var image = DemoArt.photos[1]
    @State private var selection: PhotosPickerItem?
    @State private var marks: [ColorMark] = []
    @State private var alert = ""
    @State private var inserted = false
    @State private var labels = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        PhotosPicker(selection:$selection,matching:.images) {
                            Label("腕の写真を選ぶ",systemImage:"photo")
                        }
                        Spacer()
                        Button("やり直す") { marks = [] }.disabled(marks.isEmpty)
                    }.font(.subheadline.bold())
                    board
                    Text("写真の色をタップすると、最大12色まで比較できます。数値は撮影時の光によって変わります。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !alert.isEmpty { Text(alert).foregroundStyle(.red) }
                    if !marks.isEmpty {
                        Toggle("書き出す画像に色名を表示",isOn:$labels).font(.subheadline)
                        ForEach($marks) { $mark in
                            HStack(spacing: 12) {
                                Circle().fill(Color(uiColor:mark.color)).frame(width: 38,height: 38)
                                TextField("色名・品番",text:$mark.name).textFieldStyle(.roundedBorder)
                                Button(mark.hex) { UIPasteboard.general.string = mark.hex }.font(.caption.monospaced())
                                Menu {
                                    Button("この色でコスメを登録") { flow.route = .product(BeautyProduct(shade:mark.name,color:mark.hex)) }
                                    Button("取り消す",role:.destructive) { marks.removeAll { $0.id == mark.id } }
                                } label: { Image(systemName:"ellipsis.circle").frame(width: 32,height:38) }
                            }
                        }
                    }
                }.padding(19)
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle("色を比べる").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { CloseFlow() }
                ToolbarItem(placement:.confirmationAction) {
                    Button("仕上げる") { flow.route = .finish(export()) }.disabled(marks.isEmpty)
                }
            }
            .task(id:selection) {
                if let selection {
                    do { image = try await MediaTools.load(selection); marks = []; alert = "" }
                    catch { alert = "画像を開けませんでした。" }
                } else if !inserted {
                    inserted = true
                    for p in [CGPoint(x:0.50,y:0.18),CGPoint(x:0.44,y:0.35),CGPoint(x:0.36,y:0.54),CGPoint(x:0.28,y:0.73)] { add(p) }
                }
            }
        }
    }
    private var board: some View {
        Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:410)
            .overlay {
                GeometryReader { g in
                    ZStack(alignment:.topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { p in
                            add(CGPoint(x:p.x/g.size.width,y:p.y/g.size.height))
                        }
                        ForEach(Array(marks.enumerated()), id:\.element.id) { i,entry in
                            Text("\(i+1)").font(.caption.bold()).frame(width:28,height:28)
                                .foregroundStyle(.white).background(Color(uiColor:entry.color),in:Circle())
                                .overlay { Circle().stroke(.white,lineWidth:2) }.shadow(radius:3)
                                .position(x:entry.point.x*g.size.width,y:entry.point.y*g.size.height)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 18))
    }
    private func add(_ p: CGPoint) {
        guard marks.count < 12, let photo = image.cgImage else { return }
        let size = CGSize(width:photo.width,height:photo.height)
        let rect = CGRect(x:p.x*size.width-3,y:p.y*size.height-3,width:7,height:7)
        guard let square = photo.cropping(to:rect.intersection(CGRect(origin:.zero,size:size))) else { return }
        var bytes = [UInt8](repeating:0,count:4)
        let ok = bytes.withUnsafeMutableBytes { output -> Bool in
            guard let ctx = CGContext(data:output.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(square,in:CGRect(x:0,y:0,width:1,height:1)); return true
        }
        guard ok else { return }
        let color = UIColor(red:CGFloat(bytes[0])/255,green:CGFloat(bytes[1])/255,blue:CGFloat(bytes[2])/255,alpha:1)
        marks.append(ColorMark(point:p,color:color,name:String(format:"%02d",marks.count+1)))
    }
    private func export() -> UIImage {
        let width: CGFloat = 1440, height = min(2800,width*image.size.height/image.size.width)
        let size = CGSize(width:width,height:height + (labels ? 118 * CGFloat(marks.count) + 44 : 0))
        return MediaTools.renderer(size).image { ctx in
            UIColor.white.setFill();ctx.fill(CGRect(origin:.zero,size:size))
            image.draw(in:CGRect(x:0,y:0,width:width,height:height))
            for (i,m) in marks.enumerated() {
                let p = CGPoint(x:m.point.x*width,y:m.point.y*height)
                let circle = UIBezierPath(ovalIn:CGRect(x:p.x-38,y:p.y-38,width:76,height:76))
                m.color.setFill();circle.fill();UIColor.white.setStroke();circle.lineWidth = 6;circle.stroke()
                let n = String(i+1) as NSString
                let props: [NSAttributedString.Key:Any] = [.font:UIFont.boldSystemFont(ofSize:36),.foregroundColor:UIColor.white]
                let sz = n.size(withAttributes:props)
                n.draw(at:CGPoint(x:p.x-sz.width/2,y:p.y-sz.height/2),withAttributes:props)
                if labels {
                    let y = height + 40 + CGFloat(i)*118
                    m.color.setFill()
                    UIBezierPath(roundedRect:CGRect(x:54,y:y,width:150,height:80),cornerRadius:28).fill()
                    ("\(i+1)    \(m.name)" as NSString).draw(in:CGRect(x:248,y:y+7,width:875,height:65),
                        withAttributes:[.font:UIFont.systemFont(ofSize:46,weight:.medium),.foregroundColor:UIColor.darkGray])
                    (m.hex as NSString).draw(at:CGPoint(x:1130,y:y+12),withAttributes:[.font:UIFont.monospacedSystemFont(ofSize:43,weight:.regular),.foregroundColor:UIColor.darkGray])
                }
            }
        }
    }
}
