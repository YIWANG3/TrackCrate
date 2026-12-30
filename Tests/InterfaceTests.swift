import Foundation
import AppKit
import Observation

@main enum InterfaceTests {
    @MainActor static func main() throws {
        let language = InterfaceLanguage.shared
        let old = language.choice
        defer { language.choice = old }
        language.choice = .chinese
        precondition(L("我的曲库") == "我的曲库")
        let changed = DispatchSemaphore(value: 0)
        withObservationTracking {
            _ = L("搜索")
        } onChange: { changed.signal() }
        language.choice = .english
        precondition(changed.wait(timeout: .now() + 1) == .success)
        precondition(L("我的曲库") == "My Library")
        precondition(InterfaceLanguage.shared.text("歌名") == "Title")
        let title = "Demo $2 · 100% 歌名"
        precondition(L("已下载 \(1) 首到「\(title)」") == "Downloaded 1 song to “\(title)”")
        precondition(L("已记进「\(title)」\(2) 首，还没下载") == "Saved 2 songs to “\(title)” without downloading")
        language.choice = .chinese
        precondition(L("已记进「\(title)」\(2) 首，还没下载") == "已记进「\(title)」2 首，还没下载")
        print("PASS: live language switching, counts, reordered values and original titles")

        let assets = Bundle.main.urls(forResourcesWithExtension: "svg", subdirectory: "Icons") ?? []
        precondition(assets.count == CrateIcon.allCases.count)
        for icon in CrateIcon.allCases {
            precondition(icon.template?.isTemplate == true && icon.template?.isValid == true, icon.rawValue)
        }
        print("PASS: \(assets.count) bundled templates resolve and render")
    }
}
