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

        // Every text of the interface has an English one, with the same values in it.
        let table = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))!
        var texts = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "Sources/TrackCrate"), includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            texts.formUnion(keys(in: Array(try String(contentsOf: file, encoding: .utf8))))
        }
        precondition(texts.count > 500 && texts.contains("我的曲库") && texts.contains("已下载 $1 首到「$2」"))
        for key in texts.sorted() where key.contains(/\p{Han}/) {
            let english = table.localizedString(forKey: key, value: "", table: nil)
            precondition(!english.isEmpty, "no English for \(key)")
            let known = Set(key.matches(of: /\$\d/).map { String($0.output) })
            precondition(english.matches(of: /\$\d/).allSatisfy { known.contains(String($0.output)) }, "\(key): \(english)")
        }
        print("PASS: \(texts.count) texts in both languages")

        let assets = Bundle.main.urls(forResourcesWithExtension: "svg", subdirectory: "Icons") ?? []
        precondition(assets.count == CrateIcon.allCases.count)
        for icon in CrateIcon.allCases {
            precondition(icon.template?.isTemplate == true && icon.template?.isValid == true, icon.rawValue)
        }
        print("PASS: \(assets.count) bundled templates resolve and render")
    }

    /// What `L` looks up, as it is written in a source file. Values become $1, $2 and so on, and may hold texts of their own.
    static func keys(in text: [Character]) -> [String] {
        var found = [String](), i = 0
        /// Reads the string that starts at `i`, and leaves `i` behind it.
        func string() -> String {
            var key = "", values = 0
            i += 1
            while i < text.count, text[i] != "\"" {
                guard text[i] == "\\" else { key.append(text[i]); i += 1; continue }
                i += 1
                guard text[i] == "(" else { key.append(text[i] == "n" ? "\n" : text[i]); i += 1; continue }
                values += 1
                key += "$\(values)"
                var depth = 0
                repeat {
                    if text[i] == "\"" { code(); continue }
                    if text[i] == "(" { depth += 1 } else if text[i] == ")" { depth -= 1 }
                    i += 1
                } while depth > 0
            }
            i += 1
            return key
        }
        func code() {
            let marked = i > 1 && text[i - 1] == "(" && text[i - 2] == "L" && (i < 3 || !(text[i - 3].isLetter || text[i - 3].isNumber))
            let key = string()
            if marked { found.append(key) }
        }
        while i < text.count {
            if text[i] == "/", i + 1 < text.count, text[i + 1] == "/" {
                while i < text.count, text[i] != "\n" { i += 1 }
            } else if text[i] == "#", i + 1 < text.count, text[i + 1] == "\"" {
                i += 2
                while text[i] != "\"" || text[i + 1] != "#" { i += 1 }
                i += 2
            } else if text[i] == "\"", i + 2 < text.count, text[i + 1] == "\"", text[i + 2] == "\"" {
                i += 3
                while text[i] != "\"" || text[i + 1] != "\"" || text[i + 2] != "\"" { i += 1 }
                i += 3
            } else if text[i] == "\"" { code() } else { i += 1 }
        }
        return found
    }
}
