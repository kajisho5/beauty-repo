import SwiftUI

@main
struct BeautyRepoApp: App {
    var body: some Scene {
        WindowGroup {
            JournalView()
                .tint(Color(red: 0.64, green: 0.20, blue: 0.34))
                .preferredColorScheme(.light)
        }
    }
}

enum PageState {
    case loading, ready, failed
}

struct JournalView: View {
    @Environment(\.scenePhase) private var phase
    @State private var state = PageState.loading
    @State private var showPrivacy = false
    @State private var attempt = UUID()

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            JournalBrowser(state: $state, showPrivacy: $showPrivacy)
                .id(attempt)
                .privacySensitive()
            if state == .failed {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.clockwise.circle")
                        .font(.system(size: 40)).foregroundStyle(.tint)
                    Text("ノートを表示できませんでした").font(.headline)
                    Text("再度開くと、保存していない変更は失われます。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("ノートを開き直す") {
                        state = .loading
                        attempt = UUID()
                    }.buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white)
            }
            // Avoid leaving a portrait in the app switcher snapshot.
            if state == .loading || phase != .active {
                VStack(spacing: 18) {
                    Image("Compact").resizable().scaledToFit().frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Beauty Repo").font(.system(size: 30, weight: .medium, design: .serif)).italic()
                    if state == .loading { ProgressView().accessibilityLabel("ノートを開いています") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.ignoresSafeArea())
            }
        }
        .sheet(isPresented: $showPrivacy) { PrivacySheet() }
    }
}
