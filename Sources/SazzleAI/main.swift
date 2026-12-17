import Foundation
import NaturalLanguage

#if canImport(FoundationModels)
import FoundationModels
#endif

func emit(_ event: String, _ fields: [String: Any] = [:]) {
    var object = fields
    object["event"] = event
    guard JSONSerialization.isValidJSONObject(object),
          var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

struct Throttle {
    let interval: Duration
    var last = ContinuousClock.now - .seconds(1)

    mutating func ready() -> Bool {
        let now = ContinuousClock.now
        guard now - last >= interval else { return false }
        last = now
        return true
    }
}

struct Request: Decodable {
    var text: String
    var name: String?
    var kind: String?
    var pages: Int?
    var language: String?
    var notes: [String]?
    var summary: String?
    var question: String?
}

enum Failure: String, Error {
    case context, guardrail, refusal, language, assets, busy, empty, request, other
}

func sentences(of text: String) -> [String] {
    let tokenizer = NLTokenizer(unit: .sentence)
    tokenizer.string = text
    return tokenizer.tokens(for: text.startIndex..<text.endIndex)
        .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

func split(_ text: String, limit: Int) -> [String] {
    var pieces: [String] = []
    var current = ""
    var count = 0
    func add(_ part: String, _ length: Int, separator: String) {
        if count > 0 && count + length + 1 > limit {
            pieces.append(current)
            current = ""
            count = 0
        }
        current += count == 0 ? part : separator + part
        count += length + (count == 0 ? 0 : 1)
    }
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
        let paragraph = String(line)
        if paragraph.count <= limit {
            add(paragraph, paragraph.count, separator: "\n")
            continue
        }
        for sentence in sentences(of: paragraph) {
            var rest = Substring(sentence)
            while rest.count > limit {
                add(String(rest.prefix(limit)), limit, separator: " ")
                rest = rest.dropFirst(limit)
            }
            add(String(rest), rest.count, separator: " ")
        }
    }
    if count > 0 { pieces.append(current) }
    return pieces
}

func passages(_ text: String, limit: Int) -> [String] {
    var trail: [(level: Int, title: String)] = []
    var out: [String] = []
    var body: [String] = []
    var size = 0
    func flush() {
        guard !body.isEmpty else { return }
        let header = trail.map(\.title).joined(separator: " › ")
        out.append((header.isEmpty ? "" : header + "\n") + body.joined(separator: "\n"))
        body = []
        size = 0
    }
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
        let paragraph = String(line)
        if paragraph.hasPrefix("#") {
            flush()
            let level = paragraph.prefix(while: { $0 == "#" }).count
            trail.removeAll { $0.level >= level }
            trail.append((level, paragraph.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            continue
        }
        for piece in paragraph.count > limit ? split(paragraph, limit: limit) : [paragraph] {
            if size > 0 && size + piece.count > limit { flush() }
            body.append(piece)
            size += piece.count + 1
        }
    }
    flush()
    return out
}

struct Sentence {
    let text: String
    let paragraph: Int
    let opening: Bool
    let heading: Bool
    let words: [String]
}

func scored(_ text: String) -> (list: [Sentence], scores: [Double]) {
    var list: [Sentence] = []
    for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
        let paragraph = String(line)
        let words = { (s: String) in
            s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count >= 3 }.map(String.init)
        }
        if paragraph.hasPrefix("#") {
            list.append(Sentence(text: paragraph, paragraph: index, opening: true, heading: true, words: words(paragraph)))
            continue
        }
        for (position, sentence) in sentences(of: paragraph).enumerated() {
            list.append(Sentence(text: sentence, paragraph: index, opening: position == 0, heading: false, words: words(sentence)))
        }
    }
    guard !list.isEmpty else { return ([], []) }

    var frequency: [String: Int] = [:]
    var spread: [String: Int] = [:]
    for sentence in list {
        for word in sentence.words { frequency[word, default: 0] += 1 }
        for word in Set(sentence.words) { spread[word, default: 0] += 1 }
    }
    let total = Double(list.count)
    let scores: [Double] = list.map { sentence in
        let weight = sentence.words.reduce(0.0) { sum, word in
            sum + log(1 + Double(frequency[word] ?? 0)) * log(total / Double(spread[word] ?? 1))
        }
        var score = weight / Double(max(sentence.words.count, 6)).squareRoot()
        if sentence.heading { score *= 1.6 }
        if sentence.opening { score *= 1.15 }
        if sentence.text.contains(where: \.isNumber) { score *= 1.15 }
        return score
    }
    return (list, scores)
}

func condense(_ text: String, target: Int, windows: Int) -> String {
    let (list, scores) = scored(text)
    guard !list.isEmpty else { return "" }
    let lengths = list.map { $0.text.count + 1 }
    let all = lengths.reduce(0, +)
    let stretch = max(1, all / max(windows, 1))
    let share = max(1, target / max(windows, 1))
    var keep = [Bool](repeating: false, count: list.count)
    var start = 0
    while start < list.count {
        var end = start
        var size = 0
        while end < list.count && (size < stretch || end == start) {
            size += lengths[end]
            end += 1
        }
        var used = 0
        for index in (start..<end).sorted(by: { scores[$0] > scores[$1] }) where used + lengths[index] <= share || used == 0 {
            keep[index] = true
            used += lengths[index]
        }
        start = end
    }
    var out = ""
    var paragraph = -1
    for (index, sentence) in list.enumerated() where keep[index] {
        if paragraph >= 0 { out += sentence.paragraph == paragraph ? " " : "\n" }
        out += sentence.text
        paragraph = sentence.paragraph
    }
    return out
}

func plain(_ sentence: String) -> String {
    var text = sentence
    text = text.replacingOccurrences(of: #"^\s*(?:[-*+•>]|\d+[.)])\s+"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"(?<![\w*])\*([^*\s][^*]*)\*"#, with: "$1", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespaces)
}

func peek(_ text: String, count: Int) -> [String] {
    let (list, scores) = scored(String(text.prefix(60_000)))
    let readable = list.indices.filter { index in
        let sentence = list[index]
        let words = sentence.text.split(separator: " ")
        let shouting = words.filter { $0.count > 1 && $0.allSatisfy { !$0.isLowercase } && $0.contains(where: \.isLetter) }
        return !sentence.heading
            && (40...280).contains(sentence.text.count)
            && sentence.words.count >= 6
            && plain(sentence.text).first.map { !$0.isLowercase && !$0.isPunctuation } == true
            && sentence.text.last.map { ".!…。！\"”".contains($0) } == true
            && shouting.count * 4 < words.count
            && !sentence.text.contains("_") && !sentence.text.contains("|")
            && sentence.text.filter({ !$0.isLetter && !$0.isWhitespace }).count * 5 < sentence.text.count
            && sentence.text.filter({ $0 == "(" }).count == sentence.text.filter({ $0 == ")" }).count
    }
    guard readable.count > count else { return readable.map { plain(list[$0].text) } }
    let weight = { (index: Int) in scores[index] * (1.6 - Double(index) / Double(list.count)) }
    var picked: [Int] = []
    for index in readable.sorted(by: { weight($0) > weight($1) }) where picked.count < count {
        if picked.allSatisfy({ abs($0 - index) > 2 }) { picked.append(index) }
    }
    return picked.sorted().map { plain(list[$0].text) }
}

func dominantLanguage(of text: String) -> String? {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(String(text.prefix(20_000)))
    return recognizer.dominantLanguage?.rawValue
}

func languageName(_ code: String) -> String {
    Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? "English"
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
func unavailableReason() -> String? {
    switch SystemLanguageModel.default.availability {
    case .available: return nil
    case .unavailable(let reason):
        switch reason {
        case .deviceNotEligible: return "deviceNotEligible"
        case .appleIntelligenceNotEnabled: return "appleIntelligenceNotEnabled"
        case .modelNotReady: return "modelNotReady"
        @unknown default: return "unavailable"
        }
    }
}

@available(macOS 26.0, *)
func classify(_ error: Error) -> Failure {
    if let failure = error as? Failure { return failure }
    let name = Mirror(reflecting: error).children.first?.label ?? String(describing: error)
    switch name.prefix(while: { $0 != "(" }) {
    case "contextSizeExceeded", "exceededContextWindowSize": return .context
    case "guardrailViolation": return .guardrail
    case "refusal": return .refusal
    case "unsupportedLanguageOrLocale": return .language
    case "assetsUnavailable": return .assets
    case "rateLimited", "concurrentRequests": return .busy
    default: return .other
    }
}

@available(macOS 26.0, *)
enum Budget {
    static let single = 2_300
    static let part = 2_900
    static let parts = 8
}

@available(macOS 26.0, *)
final class Summarizer {
    let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    let request: Request
    var language: String
    let documentLanguage: String?

    init(_ request: Request) {
        self.request = request
        documentLanguage = dominantLanguage(of: request.text)
        let wanted = request.language ?? "auto"
        language = wanted == "auto" ? (documentLanguage ?? "en") : wanted
    }

    var meta: String {
        var parts = ["File: \"\(request.name ?? "Document")\""]
        if let kind = request.kind { parts.append(kind) }
        if let pages = request.pages, pages > 1 { parts.append("\(pages) pages") }
        return parts.joined(separator: " · ")
    }

    func run() async throws {
        let started = ContinuousClock.now
        emit("language", ["document": documentLanguage ?? NSNull(), "output": language])

        if let question = request.question?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
            try await answer(question)
            return
        }
        if let json = request.summary, let data = json.data(using: .utf8),
           let summary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            emit("compose")
            let translated = try await translate(summary)
            emit("done", ["data": translated, "notes": request.notes ?? [], "language": language, "seconds": elapsed(since: started)])
            return
        }

        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.empty }

        var notes = request.notes ?? []
        var source = text
        var fromNotes = !notes.isEmpty
        if !fromNotes {
            let preview = peek(text, count: 3)
            if !preview.isEmpty { emit("peek", ["sentences": preview]) }
            let perToken = text.count <= Int(Double(Budget.single) * 1.2) ? 1.2 : await charactersPerToken(text)
            let tokens = Int(Double(text.count) / perToken)
            if tokens > Budget.single {
                notes = try await readInParts(text, tokens: tokens, perToken: perToken)
                fromNotes = true
            } else {
                emit("plan", ["parts": 1, "tokens": tokens])
            }
        }
        if fromNotes {
            source = try await fitNotes(notes)
        }
        emit("compose")
        let summary = try await compose(source, fromNotes: fromNotes)
        emit("done", ["data": summary, "notes": notes, "language": language, "seconds": elapsed(since: started)])
    }

    func elapsed(since start: ContinuousClock.Instant) -> Double {
        let time = ContinuousClock.now - start
        return Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
    }

    func charactersPerToken(_ text: String) async -> Double {
        if #available(macOS 26.4, *) {
            let size = 3_000
            let count = text.count
            let starts = count <= size * 3 ? [0] : [0, count / 2 - size / 2, count - size]
            var characters = 0
            var tokens = 0
            for offset in starts {
                let from = text.index(text.startIndex, offsetBy: offset)
                let sample = String(text[from...].prefix(size))
                if let n = try? await model.tokenCount(for: sample), n > 0 {
                    characters += sample.count
                    tokens += n
                }
            }
            if tokens > 0 { return max(1.2, Double(characters) / Double(tokens)) }
        }
        return 2.8
    }

    func readInParts(_ text: String, tokens: Int, perToken: Double) async throws -> [String] {
        var body = text
        let limit = Int(Double(Budget.part) * perToken * 0.92)
        var kept = 1.0
        if tokens > Budget.part * Budget.parts {
            body = condense(text, target: limit * Budget.parts * 9 / 10, windows: Budget.parts)
            kept = Double(body.count) / Double(text.count)
        }
        let parts = split(body, limit: limit)
        emit("plan", ["parts": parts.count, "tokens": tokens, "kept": kept])
        var notes: [String] = []
        for (index, part) in parts.enumerated() {
            emit("part", ["part": index + 1, "parts": parts.count])
            if let note = try await takeNotes(part, part: index + 1, of: parts.count), !note.isEmpty {
                notes.append(note)
            }
        }
        if notes.isEmpty { throw Failure.guardrail }
        return notes
    }

    func notesInstructions() -> String {
        """
        You are reading one part of a longer document and taking notes for a summary of the \
        whole document. Write 3 to 5 bullet points, each starting with "- " and under 25 words, \
        with the most important information in this part: main ideas, decisions, problems, \
        findings, names, amounts, dates and deadlines. Plain text without formatting. Use only \
        what the text says. No introduction, no closing remarks. Write the notes in \(languageName(language)).
        """
    }

    func takeNotes(_ text: String, part: Int, of parts: Int) async throws -> String? {
        let session = LanguageModelSession(model: model, instructions: notesInstructions())
        let label = parts > 0 ? "Part \(part) of \(parts)" : "Notes on part \(part)"
        let prompt = "\(meta)\n\(label):\n\n\(text)\n\n\(languageReminder.replacingOccurrences(of: "every field", with: "the notes"))"
        var throttle = Throttle(interval: .milliseconds(120))
        var written = ""
        do {
            let stream = session.streamResponse(to: prompt, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 260))
            for try await snapshot in stream {
                written = snapshot.content
                if throttle.ready() { emit("notes", ["part": part, "text": written]) }
            }
        } catch {
            switch classify(error) {
            case .context where text.count > 400:
                let half = split(text, limit: text.count / 2 + 1)
                var joined: [String] = []
                for piece in half {
                    if let note = try await takeNotes(piece, part: part, of: parts) { joined.append(note) }
                }
                return joined.joined(separator: "\n")
            case .guardrail, .refusal:
                emit("skipped", ["part": part])
                return nil
            case .language where language != "en":
                language = "en"
                emit("language", ["document": documentLanguage ?? NSNull(), "output": language, "fallback": true])
                return try await takeNotes(text, part: part, of: parts)
            default:
                throw error
            }
        }
        let note = written.trimmingCharacters(in: .whitespacesAndNewlines)
        emit("notes", ["part": part, "text": note, "final": true])
        return note
    }

    func fitNotes(_ notes: [String]) async throws -> String {
        var current = notes
        for _ in 0..<3 {
            let joined = current.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
            let perToken = await charactersPerToken(joined)
            if Double(joined.count) / perToken <= Double(Budget.single) { return joined }
            let limit = Int(Double(Budget.part) * perToken * 0.92)
            var merged: [String] = []
            for group in split(current.joined(separator: "\n"), limit: limit) {
                if let note = try await takeNotes(group, part: merged.count + 1, of: 0) { merged.append(note) }
            }
            if merged.isEmpty || merged.count >= current.count { break }
            current = merged
        }
        let perPart = max(200, Int(Double(Budget.single) * 2.8) / max(current.count, 1))
        return current.enumerated().map { "Part \($0.offset + 1):\n\($0.element.prefix(perPart))" }.joined(separator: "\n\n")
    }

    func composeInstructions() -> String {
        """
        You are the summary assistant of Sazzle, a file app. Tell the reader what this document \
        is about and what matters in it using only information from the document; never invent \
        names, numbers or facts. Be specific and write short, plain sentences in \(languageName(language)).
        """
    }

    func schema() throws -> GenerationSchema {
        let text = DynamicGenerationSchema(type: String.self)
        let list = { (min: Int, max: Int) in DynamicGenerationSchema(arrayOf: text, minimumElements: min, maximumElements: max) }
        let fact = DynamicGenerationSchema(name: "Fact", properties: [
            .init(name: "label", description: "What the value is, 1 to 4 words", schema: text),
            .init(name: "value", description: "Exact value: amount, number, date, deadline or name", schema: text),
        ])
        let summary = DynamicGenerationSchema(name: "Summary", properties: [
            .init(name: "type", description: "Document kind in 1 to 3 words", schema: text),
            .init(name: "title", description: "Specific headline under 9 words", schema: text),
            .init(name: "tldr", description: "One or two sentences with the main conclusion", schema: text),
            .init(name: "points", description: "Key points, 8 to 22 words each", schema: list(1, 6)),
            .init(name: "facts", description: "Important figures, dates, deadlines", schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(referenceTo: "Fact"), minimumElements: 0, maximumElements: 6)),
            .init(name: "actions", description: "Tasks or next steps with who/when if given", schema: list(0, 5)),
            .init(name: "keywords", description: "3 to 5 topic keywords", schema: list(2, 5)),
            .init(name: "questions", description: "Up to 3 follow-up questions the document answers", schema: list(0, 3)),
        ])
        return try GenerationSchema(root: summary, dependencies: [fact])
    }

    var languageReminder: String {
        let target = languageName(language)
        if let original = documentLanguage, original != language {
            return "Write every field in \(target), translating from \(languageName(original)); do not answer in \(languageName(original))."
        }
        return "Write every field in \(target)."
    }

    func compose(_ source: String, fromNotes: Bool) async throws -> [String: Any] {
        let prompt = fromNotes
            ? "\(meta)\n\nNotes taken while reading the document:\n\n\(source)\n\n\(languageReminder)"
            : "\(meta)\n\nDocument:\n\n\(source)\n\n\(languageReminder)"
        do {
            return try await composeGuided(prompt)
        } catch {
            switch classify(error) {
            case .guardrail, .refusal, .other:
                return try await composePlain(prompt)
            case .language where language != "en":
                language = "en"
                emit("language", ["document": documentLanguage ?? NSNull(), "output": language, "fallback": true])
                return try await compose(source, fromNotes: fromNotes)
            default:
                throw error
            }
        }
    }

    func translate(_ summary: [String: Any]) async throws -> [String: Any] {
        let from = documentLanguage.map(languageName) ?? "its language"
        let to = languageName(language)
        let instructions = """
        Translate document summaries from \(from) into \(to). Keep names, numbers, amounts and dates intact.
        """
        let prompt = "Summary to translate into \(to):\n\n\(readable(summary))\n\nNow write this summary in \(to)."
        do {
            return try await composeGuided(prompt, instructions: instructions)
        } catch {
            switch classify(error) {
            case .guardrail, .refusal, .other: return try await composePlain(prompt, instructions: instructions)
            default: throw error
            }
        }
    }

    func readable(_ summary: [String: Any]) -> String {
        var lines: [String] = []
        let text = { (key: String) in (summary[key] as? String)?.trimmingCharacters(in: .whitespaces) ?? "" }
        let list = { (key: String) in (summary[key] as? [Any])?.compactMap { $0 as? String } ?? [] }
        for (label, key) in [("Type", "type"), ("Title", "title"), ("Summary", "tldr")] where !text(key).isEmpty {
            lines.append("\(label): \(text(key))")
        }
        let facts = (summary["facts"] as? [[String: Any]] ?? []).map { "- \($0["label"] as? String ?? ""): \($0["value"] as? String ?? "")" }
        for (label, items) in [("Key points", list("points").map { "- \($0)" }), ("Figures", facts), ("To do", list("actions").map { "- \($0)" })] where !items.isEmpty {
            lines.append("\(label):\n" + items.joined(separator: "\n"))
        }
        if !list("keywords").isEmpty { lines.append("Keywords: " + list("keywords").joined(separator: ", ")) }
        if !list("questions").isEmpty { lines.append("Questions:\n" + list("questions").map { "- \($0)" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    func answer(_ question: String) async throws {
        let text = request.text
        let perToken = await charactersPerToken(text)
        var overview = ""
        if let json = request.summary, let data = json.data(using: .utf8),
           let summary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            overview = readable(summary)
        }
        let room = Int(Double(Budget.single) * perToken) - overview.count
        var excerpts: [String]
        if text.count <= room {
            excerpts = [text]
        } else {
            let pieces = passages(text, limit: 900)
            var picked: [Int] = []
            var used = 0
            for index in rank(pieces, by: question) where used + pieces[index].count <= room {
                picked.append(index)
                used += pieces[index].count + 8
            }
            excerpts = picked.map { pieces[$0] }
        }
        if !overview.isEmpty { excerpts.insert("Overview:\n\(overview)", at: 0) }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(question)
        if let (asked, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence > 0.6 {
            language = asked.rawValue
        }
        let instructions = """
        Answer questions about a document using only the excerpts given, in 1 to 4 short sentences \
        with concrete details. If the excerpts do not say, state that briefly. Answer in \(languageName(language)).
        """
        let session = LanguageModelSession(model: model, instructions: instructions)
        let prompt = "Question: \(question)\n\nExcerpts from \"\(request.name ?? "the document")\":\n\n"
            + excerpts.joined(separator: "\n\n---\n\n")
            + "\n\nQuestion again: \(question)\nAnswer in \(languageName(language))."
        var throttle = Throttle(interval: .milliseconds(60))
        var written = ""
        let stream = session.streamResponse(to: prompt, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 300))
        for try await snapshot in stream {
            written = snapshot.content
            if throttle.ready() { emit("answer", ["text": written]) }
        }
        emit("answered", ["text": written.trimmingCharacters(in: .whitespacesAndNewlines), "language": language])
    }

    func rank(_ pieces: [String], by question: String) -> [Int] {
        let words = { (s: String) in
            s.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "," })
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,")) }
                .filter { $0.count >= 3 || $0.contains(where: \.isNumber) }
                .map { String($0.prefix(6)) }
        }
        let asked = Set(words(question))
        let terms = pieces.map(words)
        let average = Double(terms.map(\.count).reduce(0, +)) / Double(max(pieces.count, 1))
        var spread: [String: Int] = [:]
        for piece in terms {
            for word in Set(piece) where asked.contains(word) { spread[word, default: 0] += 1 }
        }
        let scores = terms.map { piece -> Double in
            var counts: [String: Int] = [:]
            for word in piece where asked.contains(word) { counts[word, default: 0] += 1 }
            return counts.reduce(0.0) { sum, entry in
                var idf = log(1 + (Double(pieces.count) - Double(spread[entry.key] ?? 0) + 0.5) / (Double(spread[entry.key] ?? 0) + 0.5))
                if entry.key.contains(where: \.isNumber) { idf *= 2 }
                let tf = Double(entry.value)
                return sum + idf * tf * 2.2 / (tf + 1.2 * (0.25 + 0.75 * Double(piece.count) / max(average, 1)))
            }
        }
        return pieces.indices.sorted { scores[$0] > scores[$1] }
    }

    func composeGuided(_ prompt: String, instructions: String? = nil) async throws -> [String: Any] {
        let session = LanguageModelSession(model: model, instructions: instructions ?? composeInstructions())
        let stream = session.streamResponse(to: prompt, schema: try schema(), options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 900))
        var throttle = Throttle(interval: .milliseconds(60))
        var latest: [String: Any] = [:]
        for try await snapshot in stream {
            guard let data = snapshot.rawContent.jsonString.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { continue }
            latest = object
            if throttle.ready() { emit("summary", ["data": object]) }
        }
        return latest
    }

    func composePlain(_ prompt: String, instructions base: String? = nil) async throws -> [String: Any] {
        let instructions = (base ?? composeInstructions()) + """
         Answer in exactly this format:
        TYPE: document kind
        TITLE: short headline
        TLDR: one or two sentences
        POINTS:
        - key point
        FACTS:
        - label: value
        ACTIONS:
        - task
        KEYWORDS: keyword, keyword
        """
        let session = LanguageModelSession(model: model, instructions: instructions)
        let stream = session.streamResponse(to: prompt, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 900))
        var throttle = Throttle(interval: .milliseconds(60))
        var written = ""
        for try await snapshot in stream {
            written = snapshot.content
            if throttle.ready() { emit("summary", ["data": parseTemplate(written)]) }
        }
        return parseTemplate(written)
    }
}
#endif

func parseTemplate(_ text: String) -> [String: Any] {
    var single: [String: String] = [:]
    var lists: [String: [String]] = ["points": [], "facts": [], "actions": []]
    var section = ""
    let labels = ["TYPE": "type", "TITLE": "title", "TLDR": "tldr", "TL;DR": "tldr", "POINTS": "points",
                  "FACTS": "facts", "ACTIONS": "actions", "KEYWORDS": "keywords"]
    for raw in text.split(separator: "\n") {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if let colon = line.firstIndex(of: ":"),
           let key = labels[line[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "*# ")).uppercased()] {
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            section = key
            if key == "keywords" {
                lists["keywords"] = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else if lists[key] == nil, !value.isEmpty {
                single[key] = value
            }
            continue
        }
        guard line.hasPrefix("-") || line.hasPrefix("•") || line.hasPrefix("*") else { continue }
        let item = line.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !item.isEmpty, lists[section] != nil, section != "keywords" else { continue }
        lists[section]?.append(item)
    }
    var out: [String: Any] = single
    for (key, items) in lists where !items.isEmpty || key == "actions" {
        if key == "facts" {
            out[key] = items.map { item -> [String: String] in
                guard let colon = item.firstIndex(of: ":") else { return ["label": "", "value": item] }
                return ["label": item[..<colon].trimmingCharacters(in: .whitespaces),
                        "value": item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces)]
            }
        } else {
            out[key] = items
        }
    }
    return out
}

@main
struct SazzleAI {
    static func main() async {
        let cmd = CommandLine.arguments.dropFirst().first
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch cmd {
            case "status":
                if let reason = unavailableReason() {
                    emit("status", ["available": false, "reason": reason])
                } else {
                    emit("status", ["available": true])
                }
                return
            case "warm":
                guard unavailableReason() == nil else { return }
                let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
                if #available(macOS 26.4, *) {
                    _ = try? await model.tokenCount(for: "sazzle")
                } else {
                    LanguageModelSession(model: model).prewarm()
                    try? await Task.sleep(for: .seconds(4))
                }
                emit("warm")
                return
            case "summarize":
                let input = FileHandle.standardInput.readDataToEndOfFile()
                guard let request = try? JSONDecoder().decode(Request.self, from: input) else {
                    emit("error", ["code": Failure.request.rawValue, "message": "The request could not be read"])
                    return
                }
                if let reason = unavailableReason() {
                    emit("error", ["code": reason, "message": "Apple Intelligence is not available (\(reason))"])
                    return
                }
                do {
                    try await Summarizer(request).run()
                } catch {
                    emit("error", ["code": classify(error).rawValue, "message": String(describing: error)])
                }
                return
            default:
                FileHandle.standardError.write(Data("usage: sazzle-ai status | warm | summarize\n".utf8))
                exit(2)
            }
        }
        #endif
        switch cmd {
        case "status":
            emit("status", ["available": false, "reason": "unsupported"])
        case "summarize":
            let input = FileHandle.standardInput.readDataToEndOfFile()
            if let request = try? JSONDecoder().decode(Request.self, from: input) {
                let preview = peek(request.text, count: 3)
                if !preview.isEmpty { emit("peek", ["sentences": preview]) }
            }
            emit("error", ["code": "unsupported", "message": "Apple Intelligence requires macOS 26+ on Apple Silicon"])
        default:
            emit("status", ["available": false, "reason": "unsupported"])
        }
    }
}
