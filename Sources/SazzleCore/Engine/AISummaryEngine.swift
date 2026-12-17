import Foundation

@MainActor
public final class AISummaryEngine: ObservableObject {
    @Published public var isAvailable: Bool = false
    @Published public var unavailableReason: String?
    @Published public var jobs: [SummaryDocumentJob] = []
    @Published public var activeJobId: String?

    private var activeProcess: Process?

    public var activeJob: SummaryDocumentJob? {
        jobs.first(where: { $0.id == activeJobId }) ?? jobs.first
    }

    public init() {
        checkAvailability()
    }

    private func helperExecutable() -> URL? {
        let bundleMacOS = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("sazzle-ai")
        if let bundleMacOS, FileManager.default.isExecutableFile(atPath: bundleMacOS.path) {
            return bundleMacOS
        }
        // Development fallback beside binary
        let sibling = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("sazzle-ai")
        if FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        return nil
    }

    public func checkAvailability() {
        guard let helper = helperExecutable() else {
            isAvailable = false
            unavailableReason = "helperMissing"
            return
        }
        Task.detached {
            let proc = Process()
            proc.executableURL = helper
            proc.arguments = ["status"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let avail = (obj["available"] as? Bool) ?? false
                    let reason = obj["reason"] as? String
                    await MainActor.run {
                        self.isAvailable = avail
                        self.unavailableReason = reason
                    }
                    return
                }
            } catch {}
            await MainActor.run {
                self.isAvailable = false
                self.unavailableReason = "unsupported"
            }
        }
    }

    public func startJob(for url: URL, targetLanguage: String = "auto") {
        let path = url.path
        let initialJob = SummaryDocumentJob(
            id: path,
            name: url.lastPathComponent,
            kind: nil,
            pages: nil,
            rawText: "",
            statusText: "Reading file…",
            busy: true
        )
        upsertJob(initialJob)
        activeJobId = path

        Task { @MainActor [weak self] in
            let extracted = await Task.detached { OfficeDataEngine.extractReadableText(from: url) }.value
            guard let self else { return }
            var job = self.jobs.first(where: { $0.id == path }) ?? initialJob
            job.kind = extracted.kind
            job.pages = extracted.pages
            job.rawText = extracted.text
            if extracted.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                job.busy = false
                job.error = "No readable text found in \"\(url.lastPathComponent)\""
                self.upsertJob(job)
                return
            }
            job.statusText = "Summarizing…"
            self.upsertJob(job)
            self.runHelper(jobId: path, language: targetLanguage, question: nil, translateSummaryJSON: nil)
        }
    }

    public func redo(jobId: String, language: String) {
        guard var job = jobs.first(where: { $0.id == jobId }) else { return }
        if let summary = job.summary, let sData = try? JSONEncoder().encode(summary), let sStr = String(data: sData, encoding: .utf8) {
            job.busy = true
            job.error = nil
            job.statusText = "Translating summary…"
            upsertJob(job)
            runHelper(jobId: jobId, language: language, question: nil, translateSummaryJSON: sStr)
        } else {
            job.busy = true
            job.error = nil
            job.statusText = "Summarizing…"
            upsertJob(job)
            runHelper(jobId: jobId, language: language, question: nil, translateSummaryJSON: nil)
        }
    }

    public func ask(jobId: String, question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, var job = jobs.first(where: { $0.id == jobId }) else { return }
        job.qa.append(SummaryQAItem(question: q, answer: "", finished: false))
        upsertJob(job)
        let summaryStr: String? = job.summary.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        runHelper(jobId: jobId, language: job.outputLanguage ?? "auto", question: q, translateSummaryJSON: summaryStr)
    }

    public func markdown(for job: SummaryDocumentJob) -> String {
        guard let s = job.summary else { return "" }
        var lines: [String] = []
        if let title = s.title { lines.append("# \(title)") }
        if let type = s.type { lines.append("*\(type)*") }
        if let tldr = s.tldr { lines.append("\n\(tldr)") }
        if let pts = s.points, !pts.isEmpty {
            lines.append("\n## Key Points\n" + pts.map { "- \($0)" }.joined(separator: "\n"))
        }
        if let facts = s.facts, !facts.isEmpty {
            lines.append("\n## Key Figures\n" + facts.map { "- **\($0.label):** \($0.value)" }.joined(separator: "\n"))
        }
        if let actions = s.actions, !actions.isEmpty {
            lines.append("\n## To Do\n" + actions.map { "- [ ] \($0)" }.joined(separator: "\n"))
        }
        if let kw = s.keywords, !kw.isEmpty {
            lines.append("\n**Topics:** " + kw.joined(separator: ", "))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func saveMarkdown(for jobId: String) -> String? {
        guard var job = jobs.first(where: { $0.id == jobId }) else { return nil }
        let md = markdown(for: job)
        guard !md.isEmpty else { return nil }
        let inputURL = URL(fileURLWithPath: job.id)
        let outURL = OutputPath.uniqueFile(for: inputURL, outDir: nil, suffix: "summary", ext: "md")
        do {
            try md.write(to: outURL, atomically: true, encoding: .utf8)
            job.savedPath = outURL.path
            upsertJob(job)
            return outURL.path
        } catch {
            return nil
        }
    }

    public func stop() {
        activeProcess?.terminate()
        activeProcess = nil
    }

    private func upsertJob(_ job: SummaryDocumentJob) {
        if let idx = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[idx] = job
        } else {
            jobs.insert(job, at: 0)
        }
    }

    private func runHelper(jobId: String, language: String, question: String?, translateSummaryJSON: String?) {
        guard let helper = helperExecutable(), let job = jobs.first(where: { $0.id == jobId }) else { return }

        var payload: [String: Any] = [
            "text": job.rawText,
            "name": job.name,
            "language": language,
        ]
        if let kind = job.kind { payload["kind"] = kind }
        if let pages = job.pages { payload["pages"] = pages }
        if !job.notes.isEmpty { payload["notes"] = job.notes }
        if let question { payload["question"] = question }
        if let translateSummaryJSON { payload["summary"] = translateSummaryJSON }

        guard let reqData = try? JSONSerialization.data(withJSONObject: payload) else { return }

        Task.detached { [weak self] in
            guard let self else { return }
            let proc = Process()
            proc.executableURL = helper
            proc.arguments = ["summarize"]
            let inPipe = Pipe()
            let outPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = Pipe()

            await MainActor.run {
                self.activeProcess?.terminate()
                self.activeProcess = proc
            }

            do {
                try proc.run()
                try? inPipe.fileHandleForWriting.write(contentsOf: reqData)
                try? inPipe.fileHandleForWriting.close()

                for try await line in outPipe.fileHandleForReading.bytes.lines {
                    guard let lineData = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                          let event = obj["event"] as? String else { continue }
                    await self.handleEvent(jobId: jobId, event: event, obj: obj)
                }
                proc.waitUntilExit()
            } catch {
                await MainActor.run {
                    guard var j = self.jobs.first(where: { $0.id == jobId }) else { return }
                    j.busy = false
                    j.error = error.localizedDescription
                    self.upsertJob(j)
                }
            }
        }
    }

    private func handleEvent(jobId: String, event: String, obj: [String: Any]) {
        guard var job = jobs.first(where: { $0.id == jobId }) else { return }
        switch event {
        case "language":
            job.documentLanguage = obj["document"] as? String
            job.outputLanguage = obj["output"] as? String
        case "peek":
            job.peekSentences = obj["sentences"] as? [String] ?? []
        case "plan":
            let parts = obj["parts"] as? Int ?? 1
            job.statusText = parts > 1 ? "Reading in \(parts) parts…" : "Reading document…"
        case "part":
            let p = obj["part"] as? Int ?? 1
            let total = obj["parts"] as? Int ?? 1
            job.statusText = "Reading part \(p) of \(total)…"
        case "compose":
            job.statusText = "Writing summary…"
        case "summary":
            if let dataObj = obj["data"], let json = try? JSONSerialization.data(withJSONObject: dataObj),
               let content = try? JSONDecoder().decode(SummaryContent.self, from: json) {
                job.summary = content
            }
        case "done":
            if let dataObj = obj["data"], let json = try? JSONSerialization.data(withJSONObject: dataObj),
               let content = try? JSONDecoder().decode(SummaryContent.self, from: json) {
                job.summary = content
            }
            job.notes = obj["notes"] as? [String] ?? job.notes
            job.seconds = obj["seconds"] as? Double
            job.busy = false
            job.statusText = "Done"
        case "answer":
            if !job.qa.isEmpty {
                job.qa[job.qa.count - 1].answer = obj["text"] as? String ?? ""
            }
        case "answered":
            if !job.qa.isEmpty {
                job.qa[job.qa.count - 1].answer = obj["text"] as? String ?? ""
                job.qa[job.qa.count - 1].finished = true
            }
        case "error":
            job.busy = false
            job.error = obj["message"] as? String ?? "Summary failed"
        default:
            break
        }
        upsertJob(job)
    }
}
