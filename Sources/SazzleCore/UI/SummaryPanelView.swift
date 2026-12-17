import AppKit
import SwiftUI

public struct SummaryPanelView: View {
    @ObservedObject public var vm: OrbViewModel
    @State private var questionDraft: String = ""
    @State private var checkedActions: Set<String> = []
    @State private var copiedFlash = false

    public init(vm: OrbViewModel) {
        self.vm = vm
    }

    private var engine: AISummaryEngine { vm.summaryEngine }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Label("AI Summary", systemImage: "sparkles")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                if let job = engine.activeJob, job.summary != nil {
                    Button(copiedFlash ? "Copied" : "Copy") {
                        let md = engine.markdown(for: job)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(md, forType: .string)
                        copiedFlash = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedFlash = false }
                    }
                    .controlSize(.small)

                    Button("Save .md") {
                        if let path = engine.saveMarkdown(for: job.id) {
                            vm.historyStore.record([path])
                            vm.onRefreshMenu?()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Button("Close") {
                    engine.stop()
                    vm.closeSidePanel()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if engine.jobs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(engine.jobs) { job in
                            Button(job.name) { engine.activeJobId = job.id }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .tint(engine.activeJob?.id == job.id ? .accentColor : .secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
                Divider()
            }

            if let job = engine.activeJob {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // File Metadata Banner
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(job.name).font(.system(size: 13, weight: .semibold))
                                HStack(spacing: 6) {
                                    if let kind = job.kind { Text(kind) }
                                    if let p = job.pages { Text("· \(p) pages") }
                                    if let sec = job.seconds { Text(String(format: "· %.1fs", sec)) }
                                }
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if job.busy {
                                ProgressView().controlSize(.small)
                                Text(job.statusText).font(.system(size: 11)).foregroundStyle(.secondary)
                            } else if job.summary != nil {
                                let targetLang = (job.outputLanguage == "en" && job.documentLanguage != nil && job.documentLanguage != "en")
                                    ? (job.documentLanguage ?? "auto")
                                    : "en"
                                Button(targetLang == "en" ? "Translate to English" : "Original Language") {
                                    engine.redo(jobId: job.id, language: targetLang)
                                }
                                .controlSize(.mini)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))

                        if let err = job.error {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(err).foregroundStyle(.red).font(.system(size: 12))
                                Button("Retry") { engine.redo(jobId: job.id, language: "auto") }
                                    .controlSize(.small)
                            }
                        }

                        if job.summary == nil && !job.peekSentences.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("FIRST LOOK")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                ForEach(job.peekSentences, id: \.self) { sent in
                                    Text("• \(sent)").font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let s = job.summary {
                            if let type = s.type {
                                Text(type.uppercased())
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            if let title = s.title {
                                Text(title).font(.system(size: 16, weight: .bold))
                            }
                            if let tldr = s.tldr {
                                Text(tldr).font(.system(size: 13))
                            }

                            if let points = s.points, !points.isEmpty {
                                sectionTitle("KEY POINTS")
                                ForEach(points, id: \.self) { pt in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•").foregroundStyle(Color.accentColor)
                                        Text(pt).font(.system(size: 12.5))
                                    }
                                }
                            }

                            if let facts = s.facts, !facts.isEmpty {
                                sectionTitle("KEY FIGURES")
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 8)], spacing: 8) {
                                    ForEach(facts) { fact in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(fact.label).font(.system(size: 10)).foregroundStyle(.secondary)
                                            Text(fact.value).font(.system(size: 12, weight: .semibold))
                                        }
                                        .padding(8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                                    }
                                }
                            }

                            if let actions = s.actions, !actions.isEmpty {
                                sectionTitle("TO DO")
                                ForEach(actions, id: \.self) { act in
                                    let done = checkedActions.contains(act)
                                    Button {
                                        if done { checkedActions.remove(act) } else { checkedActions.insert(act) }
                                    } label: {
                                        HStack(alignment: .top, spacing: 6) {
                                            Image(systemName: done ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(done ? Color.accentColor : .secondary)
                                            Text(act)
                                                .font(.system(size: 12.5))
                                                .strikethrough(done)
                                                .foregroundStyle(done ? .secondary : .primary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if let kw = s.keywords, !kw.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(kw, id: \.self) { word in
                                        Text(word)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                }
                            }

                            if let questions = s.questions, !questions.isEmpty && !job.busy {
                                sectionTitle("ASK ABOUT THIS")
                                ForEach(questions, id: \.self) { q in
                                    Button("✦ \(q)") {
                                        engine.ask(jobId: job.id, question: q)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            if !job.qa.isEmpty {
                                sectionTitle("ANSWERS")
                                ForEach(job.qa) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.question).font(.system(size: 12, weight: .semibold))
                                        Text(item.answer.isEmpty ? "Thinking…" : item.answer)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                                }
                            }
                        }

                        if let savedPath = job.savedPath {
                            Text("Saved to \(URL(fileURLWithPath: savedPath).lastPathComponent)")
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(14)
                }

                if !job.busy && job.summary != nil {
                    Divider()
                    HStack(spacing: 8) {
                        TextField("Ask a question about this document…", text: $questionDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { submitQuestion(jobId: job.id) }
                        Button("Ask") { submitQuestion(jobId: job.id) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(questionDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(10)
                }
            } else {
                Text("Drop any document, scan, or recording onto AI ✦ to summarize it on-device.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SazzlePalette.obsidianBg.opacity(0.92))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SazzlePalette.blushBorder, lineWidth: 1))
        .preferredColorScheme(.dark)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }

    private func submitQuestion(jobId: String) {
        let q = questionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        questionDraft = ""
        engine.ask(jobId: jobId, question: q)
    }
}
