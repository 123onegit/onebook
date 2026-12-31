import Foundation

/// mili 端侧离线朗读（内置）：把随包的 GGUF 权重首次使用时释放到 Application Support/mili，
/// 再调用 Rust 原生引擎（libmili_engine.a）合成 24 kHz WAV。正文不出端、断网可用。
final class MiliEngine {
    static let shared = MiliEngine()

    private let queue = DispatchQueue(label: "onebook.mili.tts", qos: .userInitiated)
    private var pool: UnsafeMutableRawPointer?

    private let fileNames = [
        "mili-yomi-zh-q8_0.gguf",
        "mili-tts-zh-suqing-q8_0.gguf",
        "mili-tts-zh-linxi-q8_0.gguf",
        "mili-tts-zh-luchuan-q8_0.gguf",
    ]

    private init() {}

    /// 异步合成一句（串行后台队列执行，不阻塞主线程）；失败返回 nil
    func synthesize(voiceId: String, text: String) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            queue.async {
                cont.resume(returning: self.speakLocked(voiceId: voiceId, text: text))
            }
        }
    }

    // MARK: 内部（只在 queue 上调用）

    private func speakLocked(voiceId: String, text: String) -> Data? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        guard let p = ensurePoolLocked() else { return nil }
        var outPtr: UnsafeMutablePointer<UInt8>? = nil
        var outLen: Int = 0
        let vid = voiceId.isEmpty ? "suqing" : voiceId
        let rc: Int32 = vid.withCString { v in
            t.withCString { c in
                mili_pool_speak(p, v, c, 1.0, &outPtr, &outLen)
            }
        }
        guard rc == 0, let ptr = outPtr, outLen > 512 else {
            if let ptr = outPtr { mili_free_buffer(ptr, outLen) }
            return nil
        }
        let data = Data(bytes: ptr, count: outLen)
        mili_free_buffer(ptr, outLen)
        return data
    }

    private func ensurePoolLocked() -> UnsafeMutableRawPointer? {
        if let p = pool { return p }
        guard let dir = modelsDir() else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let marker = dir.appendingPathComponent(".v" + bundleVersion())
            let complete = fileNames.allSatisfy { name in
                let attrs = try? fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
                let size = (attrs?[FileAttributeKey.size] as? NSNumber)?.int64Value ?? 0
                return size > 0
            }
            if !complete || !fm.fileExists(atPath: marker.path) {
                for name in fileNames {
                    guard let src = bundledURL(name) else { return nil }
                    let dst = dir.appendingPathComponent(name)
                    if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                    try fm.copyItem(at: src, to: dst)
                }
                try? "ok".write(to: marker, atomically: true, encoding: .utf8)
            }
        } catch {
            return nil
        }
        let p = mili_pool_new(dir.path)
        pool = p
        return p
    }

    private func bundledURL(_ name: String) -> URL? {
        let ns = name as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        if let u = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "mili") { return u }
        return Bundle.main.url(forResource: base, withExtension: ext)
    }

    private func modelsDir() -> URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("ONEBOOK/mili", isDirectory: true)
    }

    private func bundleVersion() -> String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "0"
        let b = info?["CFBundleVersion"] as? String ?? "0"
        return "\(v)-\(b)"
    }
}
