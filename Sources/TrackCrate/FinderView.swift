import SwiftUI
import AppKit
import Vision
import UniformTypeIdentifiers

struct FinderView: View {
    @ObservedObject var finder: FinderSession
    @ObservedObject var library: TrackCollection
    @ObservedObject var model: Downloader
    @State private var review = false
    @State private var errorText = ""
    @State private var reading = false
    @State private var readTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("智能找歌").font(.system(size: 20, weight: .semibold))
                Spacer()
                if finder.submitted || finder.matchingID != nil || finder.input != SongClues() {
                    Button("重新开始") {
                        readTask?.cancel()
                        reading = false
                        finder.prepare("")
                        focused = true
                    }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            if !finder.submitted {
                form
            } else {
                results
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 22).padding(.vertical, 18)
        .onAppear { focused = !finder.submitted }
        .onDisappear { readTask?.cancel(); reading = false }
        .alert("未完成操作", isPresented: Binding(get: { !errorText.isEmpty }, set: { if !$0 { errorText = "" } })) {
            Button("好") { errorText = "" }
        } message: { Text(errorText) }
        .sheet(isPresented: $review) {
            AgentReview(finder: finder, library: library, model: model)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("找歌目标", selection: $finder.input.intent) {
                ForEach(FindIntent.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if finder.input.intent == .similar {
                        ReferencePicker(finder: finder, library: library)
                    }
                    TextField(questionHint, text: $finder.input.question, axis: .vertical)
                        .focused($focused).lineLimit(2...4).font(.system(size: 15))
                        .textFieldStyle(.plain).padding(12)
                        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
                        .onChange(of: finder.input.question) { old, value in
                            guard old.isEmpty, value.count >= 12, finder.input.intent != .memory,
                                  finder.input.address.isEmpty, let source = Discovery.from(value),
                                  VideoSource(source) != nil else { return }
                            let pasted = SongClues(value)
                            finder.input.address = pasted.address
                            if finder.input.position.isEmpty { finder.input.position = pasted.position }
                            finder.input.question = pasted.question
                            if !pasted.evidence.isEmpty {
                                finder.input.evidence = [finder.input.evidence, pasted.evidence].filter { !$0.isEmpty }.joined(separator: "\n")
                            }
                        }
                    if finder.input.intent != .memory {
                        HStack(spacing: 10) {
                            TextField("来源链接或 BV 号（可选）", text: $finder.input.address).panelField()
                            if finder.input.intent != .playlist {
                                TextField("分:秒", text: $finder.input.position)
                                    .monospacedDigit().panelField().frame(width: 84)
                                    .help("原视频中的时间点，例如 03:42 或 01:03:42")
                            }
                        }
                        if finder.input.videoSource != nil {
                            SourcePreview(finder: finder, reading: reading)
                        }
                        HStack {
                            Text(finder.input.intent == .playlist ? "带时间点的歌单" : "补充线索").font(.headline)
                            Spacer()
                            Button(action: readImage) {
                                Label(reading ? "正在识别…" : "从截图识别", systemImage: "text.viewfinder")
                            }
                            .disabled(reading)
                        }
                        TextField("粘贴歌单、评论或画面文字…", text: $finder.input.evidence, axis: .vertical)
                            .lineLimit(3...7).textFieldStyle(.plain).padding(10)
                            .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 10))
                        if let cue = finder.input.activeCue {
                            Label(cue.caption, systemImage: "clock.badge.checkmark")
                                .font(.callout).foregroundStyle(.tint).lineLimit(2)
                        }
                        if let warning = finder.input.timeWarning {
                            Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                        }
                        if finder.input.intent == .playlist {
                            Text("每行一个时间点和曲名，先查曲库，再查 Apple 目录。每批最多核对 8 首。")
                                .foregroundStyle(.secondary).font(.callout)
                        } else {
                            HStack {
                                Text("目录关键词").font(.callout).foregroundStyle(.secondary)
                                TextField(finder.input.seeds.isEmpty ? (finder.input.defaultTerm.isEmpty ? "可留空，先整理线索" : finder.input.defaultTerm) : "留空时查参考艺人的其他作品", text: $finder.input.keywords)
                                    .panelField()
                            }
                        }
                    } else {
                        Label("只在曲库里找。可以输入项目名、画面描述或备注。", systemImage: "internaldrive")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(2)
            }
        }
        .disabled(finder.busy)
        .frame(maxHeight: .infinity)
        .modifier(FinderFooter(finder: finder, library: library, reading: reading))
    }

    private var questionHint: String {
        switch finder.input.intent {
        case .identify: return "想找哪首歌？比如 03:42 开始的现场版"
        case .similar: return "想找相似的歌？描述参考曲目和希望保留的特点"
        case .memory: return "比如，上次用在雪山航拍里的那首曲子"
        case .playlist: return "版本偏好（可选），比如优先匹配原唱"
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(finder.input.intent.rawValue).font(.callout.weight(.semibold)).foregroundStyle(.tint)
                Text([finder.input.question, finder.input.term, finder.input.seeds.first?.display ?? "", finder.input.video?.label ?? ""].first { !$0.isEmpty } ?? "")
                    .lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button("修改线索") { finder.editClues() }.disabled(finder.busy)
            }
            if let cue = finder.input.activeCue, finder.input.intent == .identify {
                let origin = finder.input.manualCues.isEmpty ? finder.input.video?.label ?? "" : "手动歌单"
                Label(origin + " · " + cue.timelineLabel, systemImage: "clock").font(.callout).foregroundStyle(.tint).lineLimit(1)
            }
            if let warning = finder.input.timeWarning { helper(warning) }
            if finder.pages > 1 {
                HStack {
                    Text("第 \(finder.page + 1) / \(finder.pages) 批").monospacedDigit().font(.callout)
                    Spacer()
                    Button("上一批") { finder.collect(from: library.items, page: finder.page - 1) }
                        .disabled(finder.page == 0 || finder.busy)
                    Button("下一批") { finder.collect(from: library.items, page: finder.page + 1) }
                        .disabled(finder.page + 1 >= finder.pages || finder.busy)
                }
            }
            if !finder.notice.isEmpty { helper(finder.notice) }
            if finder.input.sourceOnly && finder.input.videoSource != nil {
                Button("读取视频线索") { finder.readVideo() }
            }
            if !finder.decision.question.isEmpty { helper(finder.decision.question) }
            if !finder.followUp.isEmpty {
                Label(finder.followUp, systemImage: "magnifyingglass").foregroundStyle(.secondary).font(.callout)
            }
            if !finder.decision.next.isEmpty && finder.followUp.isEmpty {
                HStack {
                    Text(finder.decision.next).lineLimit(2)
                    Spacer()
                    Button("继续查") { finder.collect(from: library.items, extra: finder.decision.next) }
                        .disabled(finder.busy)
                }
                .padding(10).background(trackAccent.opacity(0.09), in: .rect(cornerRadius: 10))
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(finder.orderedOptions) { option in
                        optionRow(option)
                        Divider().opacity(0.6)
                    }
                    if finder.otherCount > 0 {
                        Button {
                            finder.showOtherTitles.toggle()
                        } label: {
                            Label(finder.showOtherTitles ? "收起其他曲名" : "展开其他曲名（\(finder.otherCount)）",
                                  systemImage: finder.showOtherTitles ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.link).padding(.vertical, 12)
                    }
                }
            }
            if finder.busy {
                HStack { ProgressView().controlSize(.small); Text(finder.progress); Spacer(); Button("停止") { finder.cancel() } }
            } else {
                HStack(spacing: 8) {
                    if let source = finder.input.origin, finder.input.intent == .identify {
                        Button("先存线索") {
                            var item = Favorite.bookmark(source)
                            item.note = finder.input.evidence
                            do {
                                let id = try library.add([item])
                                library.select(id)
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                    Spacer()
                    if finder.allowAnalysis {
                        Button(finder.calls == 0 ? "交给 Agent 核对…" : "核对补查结果…") { review = true }
                            .buttonStyle(PanelButtonStyle(prominent: true))
                    } else {
                        Text(finder.calls == 0 ? "手动选择" : "已调用 \(finder.calls) 轮")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func helper(_ text: String) -> some View {
        Text(text).lineLimit(3).font(.callout).foregroundStyle(.secondary).help(text)
    }

    private func optionRow(_ option: FindingOption) -> some View {
        let chosen = finder.decision.reasons[option.id]
        let existing = finder.bookmarkIDs[option.id].flatMap { id in library.items.contains { $0.id == id } ? id : nil }
        let linking = finder.canLink(option)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if let cue = option.cue {
                    Text(cue.caption).font(.caption).foregroundStyle(.tint).lineLimit(1)
                }
                Text(option.track.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                Text(option.metadata.isEmpty ? (option.local ? "曲库" : "Apple Music") : option.metadata)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if !option.fit.explanation.isEmpty || !option.fit.warnings.isEmpty {
                    HStack(spacing: 8) {
                        if !option.fit.explanation.isEmpty { Text(option.fit.explanation).foregroundStyle(.secondary) }
                        if let warning = option.fit.warnings.first {
                            Text(warning).foregroundStyle(.orange)
                        }
                    }.font(.caption).lineLimit(2)
                }
                if let chosen {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(finder.input.intent == .identify || finder.input.intent == .playlist
                                 ? "Agent 建议 · 版本待核实" : "Agent 建议")
                                .font(.caption.weight(.medium)).foregroundStyle(.tint)
                            Text(chosen).foregroundStyle(.primary)
                        }
                    } icon: { Image(systemName: "sparkles").foregroundStyle(.tint) }
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if option.confirmed {
                    Text(option.local ? "已确认的来源" : "目录唯一同名结果").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let link = option.track.primaryURL {
                GhostIconButton(symbol: "arrow.up.right", help: "打开原链接", size: 13) {
                    NSWorkspace.shared.open(link)
                }
            }
            Button(existing != nil ? "查看" : linking ? "关联" : option.local ? "查看" : "记下") {
                do {
                    if let id = existing { library.select(id) }
                    else { try finder.save(option, to: library) }
                } catch { errorText = error.localizedDescription }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 11)
    }

    private func readImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "识别文字"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reading = true
        readTask = Task {
            do {
                let text = try await Task.detached {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                    request.recognitionLevel = .accurate
                    try VNImageRequestHandler(url: url).perform([request])
                    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                }.value
                guard !Task.isCancelled else { return }
                if text.isEmpty { errorText = "这张截图里没有读到文字。" }
                else { finder.input.evidence += (finder.input.evidence.isEmpty ? "" : "\n") + text }
            } catch { if !Task.isCancelled { errorText = error.localizedDescription } }
            reading = false
        }
    }
}

private struct SourcePreview: View {
    @ObservedObject var finder: FinderSession
    let reading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let video = finder.input.video {
                HStack {
                    Label(video.label, systemImage: "text.magnifyingglass").font(.callout.weight(.medium))
                    if !video.rows.isEmpty { Text("\(video.rows.count) 个时间点").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("移除") { finder.input.video = nil }.buttonStyle(.link).font(.caption)
                }
                if !video.title.isEmpty { Text(video.title).font(.callout).lineLimit(2).help(video.title) }
                if !video.song.isEmpty { Text(video.song).font(.callout).textSelection(.enabled) }
                if !video.rows.isEmpty {
                    if !finder.input.manualCues.isEmpty {
                        Text("优先采用手动输入的时间轴。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Menu("选择片段…") {
                                ForEach(Array(video.rows.enumerated()), id: \.offset) { _, row in
                                    Button(row) {
                                        if let time = Discovery.timestamp(row) {
                                            finder.input.intent = .identify
                                            finder.input.position = Discovery.clock(time)
                                        }
                                    }
                                }
                            }.fixedSize()
                            if finder.input.intent != .playlist {
                                Button("核对这份歌单") { finder.input.intent = .playlist }.buttonStyle(.link)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button { finder.readVideo() } label: { Label("读取视频线索", systemImage: "text.magnifyingglass") }
                        .disabled(reading)
                    Text("只读公开文字，不调用模型").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(finder.input.video == nil ? 0 : 10)
        .background(trackAccent.opacity(finder.input.video == nil ? 0 : 0.07), in: .rect(cornerRadius: 10))
    }
}

private struct ReferencePicker: View {
    @ObservedObject var finder: FinderSession
    @ObservedObject var library: TrackCollection

    var body: some View {
        let saved = library.items.compactMap(SavedReference.init)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    Button("曲库里最多的艺人（最多 3 位）") {
                        finder.input.references = SavedReference.frequentArtists(in: library.items)
                    }
                    Divider()
                    ForEach(Array(saved.prefix(16).enumerated()), id: \.offset) { _, ref in
                        Button(ref.display) { finder.input.references = [ref] }
                    }
                } label: {
                    Label("参考曲目", systemImage: "music.note")
                }.fixedSize().disabled(saved.isEmpty)
                Text(saved.isEmpty ? "曲库里有带艺人的曲目后可选" : "用艺人名查目录，跳过曲库里的同名曲")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(finder.input.seeds, id: \.self) { ref in
                HStack {
                    Text(ref.display).font(.callout).lineLimit(1)
                    Spacer()
                    CloseButton(help: "移除参考曲") {
                        finder.input.references.removeAll { $0 == ref }
                    }
                }
            }
        }
    }
}

private struct FinderFooter: ViewModifier {
    @ObservedObject var finder: FinderSession
    @ObservedObject var library: TrackCollection
    let reading: Bool

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            content
            if !finder.notice.isEmpty { Text(finder.notice).font(.callout).foregroundStyle(.orange) }
            HStack {
                if finder.busy {
                    ProgressView().controlSize(.small)
                    Text(finder.progress)
                    Spacer()
                    Button("停止") { finder.cancel() }
                } else {
                    Text(finder.input.intent == .memory ? "本地查询，不调用模型" : "只查曲库和 Apple 目录，暂不调用模型")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("查找候选") { finder.collect(from: library.items) }
                        .buttonStyle(PanelButtonStyle(prominent: true)).keyboardShortcut(.return, modifiers: .command)
                        .disabled(reading)
                }
            }
        }
    }
}

private struct AgentReview: View {
    @ObservedObject var finder: FinderSession
    let library: TrackCollection
    @ObservedObject var model: Downloader
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("确认发送给 Agent 的内容").font(.title3.bold())
            HStack {
                Picker("订阅", selection: $model.backend) {
                    if model.backend.isEmpty { Text("请选择").tag("") }
                    ForEach(model.tools.backends, id: \.self) { key in Text(labels[key] ?? key).tag(key) }
                }.disabled(model.testing || model.working || !finder.provider.isEmpty)
                .onChange(of: model.backend) { _, provider in
                    if !provider.isEmpty { model.test() }
                }
                Spacer()
                if model.testing { ProgressView().controlSize(.small) }
                else if !model.check.isEmpty { Text(model.check).foregroundStyle(.secondary) }
                Button("检查登录") { model.test() }.disabled(model.testing || model.backend.isEmpty)
            }
            if model.tools.backends.isEmpty || !model.checkError.isEmpty {
                Text(model.checkError.isEmpty ? "请安装 Codex 或 Claude Code 并登录订阅账号。" : model.checkError)
                    .foregroundStyle(.orange).font(.callout)
            }
            Text("使用本机订阅，没有 API 回退。请在服务商账户中核对额外付费设置。原链接、图片和本地文件不会发送。")
                .font(.callout).foregroundStyle(.secondary)
            if finder.candidates.contains(where: { $0.local }) {
                Toggle("包含下方曲库歌曲的备注", isOn: $finder.sendingNotes)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    let payload = finder.payload()
                    ForEach(["intent", "request", "videoPosition", "evidence", "keywords", "references"], id: \.self) { key in
                        if let text = payload[key] as? String, !text.isEmpty {
                            if key == "references" { Text("参考曲目").font(.caption).foregroundStyle(.secondary) }
                            Text((key == "videoPosition" ? "视频位置 · " : key == "keywords" ? "目录关键词 · " : "") + text)
                                .textSelection(.enabled)
                        }
                    }
                    ForEach(finder.candidates) { option in
                        let fields = option.publicFields
                        Toggle(isOn: Binding(get: { !finder.suppressed.contains(option.id) }, set: { include in
                            if include { finder.suppressed.remove(option.id) } else { finder.suppressed.insert(option.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                let length = fields["recordingDuration"].map { "完整曲长 " + $0 }
                                Text([option.id, fields["cue"], fields["title"], fields["version"], length].compactMap { $0 }.joined(separator: "  "))
                                if option.local && finder.sendingNotes {
                                    Text(SongClues.sanitized(option.track.note, limit: 150)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 220).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
            HStack {
                Button("修改线索") { finder.editClues(); dismiss() }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("发送并核对") {
                    finder.analyze(with: Engine(tools: model.tools, backend: model.backend, root: library.folder,
                                                config: model.settings.engineConfig, report: { _ in }))
                    dismiss()
                }
                .buttonStyle(PanelButtonStyle(prominent: true))
                .disabled(model.backend.isEmpty || model.testing || model.working || model.check.isEmpty || !model.checkError.isEmpty || !finder.allowAnalysis)
            }
        }.padding(22).frame(width: 500)
        .onAppear { if !model.backend.isEmpty { model.test() } }
    }
}
