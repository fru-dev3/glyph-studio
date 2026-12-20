import Foundation
import GlyphCapture
import GlyphVault
import Network

/// The iPhone's way in: Glyph Bot on the iPhone chats through this Mac over Tailscale, and only
/// through a Mac that is running Studio. A small HTTP server on port 7073 that answers only callers
/// with a Tailscale address (100.64.0.0/10) or this Mac itself; the traffic is inside Tailscale's
/// WireGuard tunnel. It runs only on your vault (the demo vault stays on the Mac) and only once turned
/// on in Settings, unless a test sets STUDIO_PHONE_PORT.
///
///   GET  /health                       {ok, vault, name}
///   GET  /agents                       [{id, name, last, time, needsYou, color, symbol, shape, members, pinned}]
///   POST /pin    {id}                  {pinned}   one pin list, the Mac's
///   POST /rename {agent, thread, title} {ok}     names a chat (the engine's thread-title)
///   GET  /thread?agent=<id>[&id=<t>]   [{role, text, reads, saves, kind}]   that thread (else the newest), last 40 turns
///   GET  /threads?agent=<id>           [{id, at, title}]                    every thread, newest first
///   POST /chat   {agent, text, thread?: "new" | id, sources?}  NDJSON: reads, step*, delta*, done {text, saves, kind, thread} | error
///   POST /save   {agent, text, device?, place?, lat?, lon?}  the engine's receipt {id, kind, text, domain, where, file}
///   POST /undo   {id}                  {ok}
///   GET  /profile?agent=<id>           {soul: {excerpt, text}, memory: {excerpt, text}}  the agent's ideal state and memory, readable
@MainActor
final class PhoneLink {
    static let shared = PhoneLink()
    static let defaultPort: UInt16 = 7073
    private var listener: NWListener?
    private(set) var port: UInt16 = PhoneLink.defaultPort
    private(set) var problem: String?
    var running: Bool { listener != nil }

    static var wanted: Bool {
        if Engine.env["STUDIO_PHONE_PORT"] != nil { return true }
        guard !Vault.isDemo else { return false }
        let s = try? String(contentsOf: StudioPaths.support.appending(path: "phone-link.txt"), encoding: .utf8)
        return s?.trimmingCharacters(in: .whitespacesAndNewlines) == "1" // off until you turn it on (Settings > iPhone)
    }

    static func set(on: Bool) {
        try? FileManager.default.createDirectory(at: StudioPaths.support, withIntermediateDirectories: true)
        try? (on ? "1" : "0").write(to: StudioPaths.support.appending(path: "phone-link.txt"), atomically: true, encoding: .utf8)
        Task { @MainActor in shared.sync() }
    }

    /// Starts or stops to match the setting.
    func sync() {
        if Self.wanted { start() } else { stop() }
    }

    func start() {
        guard listener == nil else { return }
        port = Engine.env["STUDIO_PHONE_PORT"].flatMap(UInt16.init) ?? Self.defaultPort
        do {
            // Bound to this Mac's Tailscale address, so the home network can't even connect; a test binds loopback.
            let params = NWParameters.tcp
            guard let host = Engine.env["STUDIO_PHONE_PORT"] != nil ? "127.0.0.1" : Self.tailscaleAddress() else {
                problem = "Tailscale isn't connected on this Mac."
                return
            }
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
            let l = try NWListener(using: params)
            l.newConnectionHandler = { c in Task { @MainActor in PhoneLink.accept(c) } }
            l.stateUpdateHandler = { s in
                Task { @MainActor in
                    if case .failed(let e) = s { PhoneLink.shared.problem = "The iPhone link stopped: \(e.localizedDescription)"; PhoneLink.shared.stop() }
                    if case .ready = s { print("phone link ready \(PhoneLink.shared.port)"); fflush(stdout) }
                }
            }
            l.start(queue: .main)
            listener = l
            problem = nil
        } catch { problem = "The iPhone link didn't start: \(error.localizedDescription)" }
    }

    func stop() { listener?.cancel(); listener = nil }

    /// This Mac's IPv4 address on the tailnet (100.64.0.0/10), from its network interfaces.
    nonisolated static func tailscaleAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if allowed(ip), ip != "127.0.0.1" { return ip }
        }
        return nil
    }

    // MARK: who may call

    /// Tailscale's CGNAT range or this Mac. Everything else is closed without an answer.
    nonisolated static func allowed(_ host: String) -> Bool {
        let h = host.split(separator: "%").first.map(String.init) ?? host
        if h == "127.0.0.1" || h == "::1" { return true }
        let v4 = h.hasPrefix("::ffff:") ? String(h.dropFirst(7)) : h
        let p = v4.split(separator: ".").compactMap { Int($0) }
        if p.count == 4 { return p[0] == 100 && (64...127).contains(p[1]) }
        return h.lowercased().hasPrefix("fd7a:115c:a1e0:") // Tailscale's IPv6 range
    }

    private static func accept(_ c: NWConnection) {
        guard case .hostPort(let host, _) = c.endpoint, allowed("\(host)") else { c.cancel(); return }
        c.start(queue: .main)
        Request.read(c) { req in
            guard let req else { c.cancel(); return }
            Task { @MainActor in await route(req, c) }
        }
    }

    // MARK: routes

    /// Validates an agent or thread slug against path traversal and CLI flag injection.
    nonisolated static func safeSlug(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 96, !s.hasPrefix("-"), !s.contains(".."), !s.contains("/"), !s.contains("\\"), !s.contains("\0") else { return false }
        return s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == "." }
    }

    nonisolated static func safeAgentID(_ s: String) -> Bool {
        if s.hasPrefix("mission/") { return safeSlug(String(s.dropFirst(8))) }
        return safeSlug(s)
    }

    /// Blocks DNS rebinding and browser CSRF without breaking native iPhone/Mac clients:
    /// native apps send no `Origin` header, send a numeric/local `Host` header, and send JSON.
    nonisolated static func validHeaders(_ headers: [String: String], method: String) -> Bool {
        if headers["origin"] != nil { return false }
        if let sfs = headers["sec-fetch-site"]?.lowercased(), sfs == "cross-site" { return false }
        if let hostRaw = headers["host"] {
            let hostOnly: String
            if hostRaw.hasPrefix("["), let end = hostRaw.firstIndex(of: "]") {
                hostOnly = String(hostRaw[hostRaw.index(after: hostRaw.startIndex)..<end])
            } else {
                hostOnly = hostRaw.split(separator: ":").first.map(String.init) ?? ""
            }
            let low = hostOnly.lowercased()
            let okHost = low == "localhost" || low.hasSuffix(".local") || low.hasSuffix(".ts.net") || allowed(low)
            if !okHost { return false }
        }
        if method == "POST", let ct = headers["content-type"]?.lowercased(), !ct.contains("application/json") {
            return false
        }
        return true
    }

    private static func route(_ r: Request, _ c: NWConnection) async {
        guard validHeaders(r.headers, method: r.method) else {
            return send(c, status: 403, json: ["error": "forbidden"])
        }
        let model = AppModel.shared
        switch (r.method, r.path) {
        case ("GET", "/health"):
            send(c, json: ["ok": true, "vault": Vault.mode.rawValue, "name": "Glyph Bot"])
        case ("GET", "/agents"):
            if model.team.isEmpty { await model.refresh() }
            let asks = TeamState.shared.asks
            // Agents, then teams (as the Mac's rail has them): before this the phone's Teams section only
            // ever filled from its test stub, since the list carried no team at all (found 2026-11-27).
            let rows: [[String: Any]] = (model.team + model.teams.compactMap { model.teammate($0.id) }).map { t in
                ["id": t.id, "name": t.name, "last": t.last, "time": t.time,
                 "needsYou": t.id == AppModel.chiefID ? !asks.isEmpty : asks.contains { $0.domain == t.id },
                 "color": String(format: "%06X", t.look.color), "symbol": t.look.glyph,
                 "shape": t.look.shape.rawValue, "members": model.team(t.id)?.members ?? [], "pinned": model.pinned.contains(t.id),
                 // A team's Instructions and goal, for the phone's editor (Shared/Instructions.swift).
                 "notes": model.team(t.id)?.notes ?? "", "outcome": model.team(t.id)?.outcome ?? "", "target": model.team(t.id)?.target ?? ""]
            }
            send(c, json: rows)
        case ("GET", "/thread"):
            let agent = r.query["agent"] ?? AppModel.chiefID
            guard safeAgentID(agent) else { return send(c, status: 400, json: ["error": "bad agent"]) }
            if let tid = r.query["id"], !safeSlug(tid) { return send(c, status: 400, json: ["error": "bad thread"]) }
            send(c, json: thread(agent, id: r.query["id"]))
        case ("GET", "/threads"):
            // Every conversation with this agent, newest first, to reopen one or start another.
            let agent = r.query["agent"] ?? AppModel.chiefID
            guard safeAgentID(agent) else { return send(c, status: 400, json: ["error": "bad agent"]) }
            let iso = ISO8601DateFormatter()
            send(c, json: Threads.all(agent).map { ["id": $0.id, "at": iso.string(from: $0.at), "title": $0.title] })
        case ("POST", "/chat"):
            await chat(r, c)
        case ("GET", "/profile"):
            let agent = r.query["agent"] ?? AppModel.chiefID
            guard safeAgentID(agent) else { return send(c, status: 400, json: ["error": "bad agent"]) }
            send(c, json: profile(agent))
        case ("GET", "/crm/names"):
            // The register's tags, in the shape the hub answers this path with, so the phone's
            // GlyphTags reads either. Tags only: people and places are Glyph CRM's to serve.
            // A register that cannot be read answers with none, never with the last one read.
            let rows: [[String: Any]] = !GlyphTags.shared.readVault(Vault.root) ? [] : GlyphTags.all.map { t in
                ["name": t.name, "kind": "tag", "aliases": t.aliases, "apps": t.apps,
                 "covers": t.covers ?? NSNull(), "color": t.hex ?? NSNull()]
            }
            send(c, json: rows)
        case ("GET", "/file"):
            // Only files attached through Studio, for the phone's thumbnails.
            guard let rel = r.query["path"], Attachments.isAttachment(rel),
                  let data = try? Data(contentsOf: Vault.root.appending(path: rel)) else { return send(c, status: 404, json: ["error": "not found"]) }
            head(c, status: 200, type: Attachments.isImage(rel) ? "image/\((rel as NSString).pathExtension.lowercased())" : "application/octet-stream", length: data.count)
            c.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        case ("POST", "/save"):
            guard let agent = r.body["agent"] as? String, safeAgentID(agent), let text = (r.body["text"] as? String)?.nonEmpty else { return send(c, status: 400, json: ["error": "agent and text"]) }
            do {
                // Where and on what the phone said it: its own device and place, never this Mac's.
                let device = (r.body["device"] as? String)?.nonEmpty ?? "iPhone"
                let at = Where(r.body)
                let t = try await Turn.save(text, agent: agent, said: Turn.saidAt(device: device, at: at), surface: "phone")
                send(c, json: ["id": t.id, "kind": t.kind, "text": t.text, "domain": t.domain, "where": t.where, "file": t.file ?? ""])
            } catch { send(c, status: 500, json: ["error": error.localizedDescription]) }
        case ("POST", "/pin"):
            // Pins are one list, the Mac's: pinning on the phone pins on the Mac too.
            guard let id = r.body["id"] as? String else { return send(c, status: 400, json: ["error": "id"]) }
            model.togglePin(id); send(c, json: ["pinned": model.pinned.contains(id)])
        case ("POST", "/shape"):
            // A face's shape, picked on the phone: the Mac's choice too, one list.
            guard let id = r.body["id"] as? String, let shape = (r.body["shape"] as? String).flatMap(Look.Shape.init(rawValue:))
            else { return send(c, status: 400, json: ["error": "id and shape"]) }
            model.setShape(shape, for: id); send(c, json: ["shape": shape.rawValue])
        case ("POST", "/instructions"):
            // A team's Instructions, written on the phone: its notes, as the Mac's editor saves them.
            guard let id = r.body["id"] as? String, let t = model.team(id), let notes = r.body["notes"] as? String
            else { return send(c, status: 400, json: ["error": "a team id and notes"]) }
            do {
                _ = try await Engine.run(["projects", "set", t.slug, "--notes", notes, "--json"])
                model.teams = await Teams.load()
                send(c, json: ["notes": model.team(id)?.notes ?? ""])
            } catch { send(c, status: 500, json: ["error": error.localizedDescription]) }
        case ("POST", "/rename"):
            guard let agent = r.body["agent"] as? String, safeAgentID(agent),
                  let id = r.body["thread"] as? String, safeSlug(id),
                  let title = (r.body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
            else { return send(c, status: 400, json: ["error": "agent, thread, title"]) }
            do { _ = try await Engine.run(["thread-title", "--", agent, id, "--text", title, "--json"]); send(c, json: ["ok": true]) }
            catch { send(c, status: 500, json: ["error": error.localizedDescription]) }
        case ("POST", "/undo"):
            guard let id = r.body["id"] as? String, safeSlug(id) else { return send(c, status: 400, json: ["error": "id"]) }
            do { try await Turn.undo(Turn.Told(id: id, kind: "", text: "", domain: "", where: "")); send(c, json: ["ok": true]) }
            catch { send(c, status: 500, json: ["error": error.localizedDescription]) }
        default:
            send(c, status: 404, json: ["error": "not found"])
        }
    }

    /// One thread: the one named by `id`, else the newest (the one the next message continues).
    static func thread(_ agent: String, id: String? = nil) -> [[String: Any]] {
        guard let file = id.flatMap({ Threads.file(agent, id: $0) }) ?? Threads.newest(agent), let text = Vault.read(file) else { return [] }
        var pending: [SourceExcerpt] = []
        return Threads.turns(text).suffix(40).map { t in
            if t.role == "user" {
                let (said, reads) = Turn.split(t.text)
                pending = reads
                return ["role": "user", "text": said, "attachments": Turn.attachments(in: t.text)]
            }
            let (reply, saves) = Turn.saves(in: t.text)
            defer { pending = [] }
            return ["role": "assistant", "text": reply, "reads": pending.map(excerpt), "saves": saves, "kind": Turn.kind(reply, saves: saves)]
        }
    }

    /// An agent's Soul (its ideal state: purpose, trade-offs, what to avoid) and Memory (memory/memory.md),
    /// each as readable text and a one-line excerpt, for the phone's profile cards.
    static func profile(_ agent: String) -> [String: Any] {
        func card(_ rel: String) -> [String: String] {
            let text = readable(Vault.read(Vault.domain(agent).appending(path: rel)) ?? "")
            return ["excerpt": Preview.first(in: text) ?? "", "text": text]
        }
        return ["soul": card("ideal-state.md"), "memory": card("memory/memory.md")]
    }

    /// A vault note as a person reads it: no frontmatter, no title line, no notes the system wrote for
    /// itself ("_Consolidated 2026-07-04. Prior state..._"), no em dashes.
    static func readable(_ raw: String) -> String {
        var lines = Markdown.body(raw).components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[i].hasPrefix("# ") { lines.remove(at: i) }
        lines.removeAll { l in
            let t = l.trimmingCharacters(in: .whitespaces), lower = t.lowercased()
            let note = t.hasPrefix("_") || t.hasPrefix("*") && !t.hasPrefix("* ") || t.hasPrefix("> _")
            return note && Preview.housekeeping.contains { lower.contains($0) }
        }
        return Preview.undash(lines.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func excerpt(_ e: SourceExcerpt) -> [String: Any] {
        ["n": e.n, "source": e.source.rawValue, "title": e.title, "path": e.path, "text": String(e.text.prefix(600))]
    }

    /// One chat turn for the phone, streamed back as it happens.
    private static func chat(_ r: Request, _ c: NWConnection) async {
        guard let agent = (r.body["agent"] as? String)?.nonEmpty, safeAgentID(agent), let text = (r.body["text"] as? String)?.nonEmpty else {
            return send(c, status: 400, json: ["error": "agent and text"])
        }
        let chosen = (r.body["sources"] as? [String]).map { Set($0.compactMap(SourceID.init(rawValue:))) } ?? Sources.relevant(text, agent: agent)
        let reads = Sources.excerpts(for: text, agent: agent, using: chosen)
        // Files from the phone: [{"name": "...", "data": "<base64>"}], saved in the vault first.
        var attached: [String] = []
        for f in (r.body["files"] as? [[String: Any]]) ?? [] {
            guard let name = f["name"] as? String, let b64 = f["data"] as? String, let data = Data(base64Encoded: b64) else { continue }
            if let saved = try? Attachments.save(data, name: name, agent: agent) { attached.append(saved.path) }
        }
        head(c, status: 200, type: "application/x-ndjson")
        if !attached.isEmpty { line(c, ["type": "attached", "paths": attached]) }
        line(c, ["type": "reads", "reads": reads.map(excerpt)])
        var args = ["chat", "--domain", agent, "--json"] + ChatModel.args
        // "thread": "new" starts a conversation; an id carries on that one; nothing carries on the newest.
        switch r.body["thread"] as? String {
        case "new": break
        case let id? where Threads.file(agent, id: id) != nil: args += ["--session", id]
        default: if let file = Threads.newest(agent) { args += ["--session", file.deletingPathExtension().lastPathComponent] }
        }
        // A goal intake carries its guide on every turn of that chat, from the phone too.
        let continued = args.firstIndex(of: "--session").flatMap { args.indices.contains($0 + 1) ? Threads.file(agent, id: args[$0 + 1]) : nil }
        let opened = continued.flatMap { Vault.read($0) }.flatMap { Threads.turns($0).first { $0.role == "user" } }.map { Turn.split($0.text).text }
        // The team's Instructions and the reply style go with every turn, as on the Mac.
        let intakeGuide = [GoalIntake.isIntake(opened ?? text) ? GoalIntake.guide : nil, Teams.guide(AppModel.shared.team(agent)), ChatScreen.replyStyle]
            .compactMap { $0 }.joined(separator: "\n\n")
        // A team's members, and anyone the phone named with @, read along, as on the Mac.
        let text0 = (r.body["text"] as? String) ?? ""
        var with = await MainActor.run { AppModel.shared.team(agent)?.members ?? [] }
        for id in await MainActor.run(body: { Mentions.ids(in: text0, from: AppModel.shared.mentionable) }) where !with.contains(id) { with.append(id) }
        for d in with where d != agent { args += ["--ref-domain", d] }
        // A heartbeat while the engine is quiet, so the phone knows the Mac is on it (a turn can wait
        // minutes, e.g. on a macOS permission prompt; on 2026-10-28 one waited 37 minutes on "access
        // files in your Documents folder" and the phone gave up). The turn goes on if the phone leaves.
        var last = Date.now
        let started = Date.now
        let beat = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, Date.now.timeIntervalSince(last) >= 9 else { continue }
                line(c, ["type": "working", "seconds": Int(Date.now.timeIntervalSince(started)), "hint": Turn.slowHint(Date.now.timeIntervalSince(last))])
            }
        }
        let o = await ChatSession.consume(Engine.lines(args, stdin: Data(Turn.message(text, excerpts: reads, attachments: attached, guide: intakeGuide).utf8)),
                                          step: { s in last = .now; line(c, ["type": "step", "text": s]) },
                                          partial: { p in last = .now; line(c, ["type": "delta", "text": Turn.saves(in: p).text]) })
        beat.cancel()
        if let f = o.failure { line(c, ["type": "error", "error": f]) } else {
            let (reply, saves) = Turn.saves(in: o.reply)
            line(c, ["type": "done", "text": reply, "saves": saves, "kind": Turn.kind(reply, saves: saves), "thread": o.thread ?? ""])
        }
        c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: HTTP, as little as works

    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: [String: Any]

        static func read(_ c: NWConnection, buffer: Data = Data(), done: @escaping @Sendable (Request?) -> Void) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, end, error in
                var buf = buffer
                if let data { buf.append(data) }
                guard buf.count < 30_000_000 else { return done(nil) } // a 20 MB file, base64
                if let r = parse(buf) { return done(r) }
                if end || error != nil { return done(nil) }
                read(c, buffer: buf, done: done)
            }
        }

        /// Nil until the headers and the whole body are in.
        static func parse(_ data: Data) -> Request? {
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            let head = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let first = head.first?.split(separator: " ").map(String.init) ?? []
            guard first.count >= 2 else { return nil }
            var headers: [String: String] = [:]
            for line in head.dropFirst() {
                if let idx = line.firstIndex(of: ":") {
                    let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty { headers[k] = v }
                }
            }
            let length: Int
            if let rawLen = headers["content-length"] {
                guard let parsed = Int(rawLen), parsed >= 0, parsed < 30_000_000 else { return nil }
                length = parsed
            } else {
                length = 0
            }
            let body = data[split.upperBound...]
            guard body.count >= length else { return nil }
            let comps = URLComponents(string: first[1])
            let query = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            let obj = length > 0 ? (try? JSONSerialization.jsonObject(with: body.prefix(length))) as? [String: Any] : nil
            return Request(method: first[0], path: comps?.path ?? first[1], query: query, headers: headers, body: obj ?? [:])
        }
    }

    private static func head(_ c: NWConnection, status: Int, type: String, length: Int? = nil) {
        var h = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nCache-Control: no-store\r\nConnection: close\r\n"
        if let length { h += "Content-Length: \(length)\r\n" }
        c.send(content: Data((h + "\r\n").utf8), completion: .contentProcessed { _ in })
    }

    private static func line(_ c: NWConnection, _ obj: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        d.append(0x0A)
        c.send(content: d, completion: .contentProcessed { _ in })
    }

    private static func send(_ c: NWConnection, status: Int = 200, json: Any) {
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        head(c, status: status, type: "application/json", length: body.count)
        c.send(content: body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}
