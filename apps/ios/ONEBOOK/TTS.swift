import Foundation
import AVFoundation
import CryptoKit
import Security

// MARK: - 音色表

struct TTSVoice: Identifiable, Hashable {
    var id: String
    var name: String
    var group: String
    var speed: String = "0.9"
}

enum TTSVoices {
    static let edgeDefault = "晓晓 温柔"
    static let sibichiDefault = "麻豆 温柔"
    static let miliDefault = "苏晴 温柔"

    /// 内置 mili 端侧离线音色（id 为 GGUF 音色名；模型随包内置，正文不出端、断网可用）
    static let mili: [TTSVoice] = [
        TTSVoice(id: "suqing", name: "苏晴 温柔", group: "女声"),
        TTSVoice(id: "linxi", name: "林溪 知性", group: "女声"),
        TTSVoice(id: "luchuan", name: "陆川 沉稳", group: "男声"),
    ]

    static let edge: [TTSVoice] = [
        TTSVoice(id: "zh-CN-XiaoxiaoNeural", name: "晓晓 温柔", group: "女声"),
        TTSVoice(id: "zh-CN-XiaoyiNeural", name: "晓伊 活泼", group: "女声"),
        TTSVoice(id: "zh-CN-XiaochenNeural", name: "晓辰 自然", group: "女声"),
        TTSVoice(id: "zh-CN-XiaohanNeural", name: "晓涵 知性", group: "女声"),
        TTSVoice(id: "zh-CN-XiaomoNeural", name: "晓墨 温暖", group: "女声"),
        TTSVoice(id: "zh-CN-XiaoqiuNeural", name: "晓秋 成熟", group: "女声"),
        TTSVoice(id: "zh-CN-XiaoruiNeural", name: "晓睿 知性", group: "女声"),
        TTSVoice(id: "zh-CN-XiaoxuanNeural", name: "晓萱 清新", group: "女声"),
        TTSVoice(id: "zh-CN-XiaomengNeural", name: "晓梦 梦幻", group: "女声"),
        TTSVoice(id: "zh-CN-XiaoyanNeural", name: "晓颜 柔美", group: "女声"),
        TTSVoice(id: "zh-CN-YunxiNeural", name: "云希 阳光", group: "男声"),
        TTSVoice(id: "zh-CN-YunyangNeural", name: "云扬 播报", group: "男声"),
        TTSVoice(id: "zh-CN-YunjianNeural", name: "云健 稳重", group: "男声"),
        TTSVoice(id: "zh-CN-YunhaoNeural", name: "云皓 豪迈", group: "男声"),
        TTSVoice(id: "zh-CN-YunxiaNeural", name: "云夏 热情", group: "男声"),
        TTSVoice(id: "zh-CN-YunyeNeural", name: "云野 野性", group: "男声"),
        TTSVoice(id: "zh-CN-YunzeNeural", name: "云泽 深沉", group: "男声"),
        TTSVoice(id: "zh-CN-YunfengNeural", name: "云枫 磁性", group: "男声"),
        TTSVoice(id: "zh-CN-liaoning-XiaobeiNeural", name: "晓北 东北话", group: "方言"),
        TTSVoice(id: "zh-CN-shaanxi-XiaoniNeural", name: "晓妮 陕西话", group: "方言"),
        TTSVoice(id: "zh-HK-HiuGaaiNeural", name: "曉佳 粤语", group: "方言"),
        TTSVoice(id: "zh-HK-WanLungNeural", name: "雲龍 粤语", group: "方言"),
        TTSVoice(id: "zh-TW-HsiaoChenNeural", name: "曉臻 台湾腔", group: "方言"),
        TTSVoice(id: "zh-TW-YunJheNeural", name: "雲哲 台湾腔", group: "方言"),
    ]

    static let sibichi: [TTSVoice] = [
        TTSVoice(id: "yukaimp", name: "俞师 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "jlshimp", name: "季师 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "wjianm_xsheng", name: "小江 精品", group: "男声", speed: "0.8"),
        TTSVoice(id: "tzruimp", name: "小睿 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "xizhefp", name: "行者 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "feyinfp", name: "风吟 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "xijunm", name: "小军 严肃", group: "男声", speed: "0.9"),
        TTSVoice(id: "xijunma", name: "小军 温和", group: "男声", speed: "0.9"),
        TTSVoice(id: "gdgm", name: "纲叔 沉稳", group: "男声", speed: "0.9"),
        TTSVoice(id: "yukaim_all", name: "老师 磁性", group: "男声", speed: "0.9"),
        TTSVoice(id: "zxcm", name: "星哥 幽默", group: "男声", speed: "0.9"),
        TTSVoice(id: "zxcmp", name: "星哥 风趣", group: "男声", speed: "0.9"),
        TTSVoice(id: "geyoump", name: "葛爷 淡定", group: "男声", speed: "0.9"),
        TTSVoice(id: "geyou", name: "葛爷 风趣", group: "男声", speed: "0.9"),
        TTSVoice(id: "qiumum_0gushi", name: "秋木 故事", group: "男声", speed: "0.9"),
        TTSVoice(id: "kaolam_diantai", name: "考拉 电台", group: "男声", speed: "1.0"),
        TTSVoice(id: "gdfanf_natong", name: "方方 标准", group: "男声", speed: "0.9"),
        TTSVoice(id: "cyangf", name: "初阳 标准", group: "男声", speed: "0.9"),
        TTSVoice(id: "cyangfp", name: "初阳 精品", group: "男声", speed: "0.9"),
        TTSVoice(id: "lucyfa", name: "小浩 标准", group: "男声", speed: "0.9"),
        TTSVoice(id: "tangtang_boyfp", name: "堂堂 童音", group: "童声 / 外语", speed: "0.9"),
        TTSVoice(id: "gdfanf_boy", name: "方方 男童", group: "童声 / 外语", speed: "0.8"),
        TTSVoice(id: "brettmp", name: "BRETT 英文", group: "童声 / 外语", speed: "0.9"),
        TTSVoice(id: "madoufp_wenrou", name: "麻豆 温柔", group: "女声", speed: "0.9"),
        TTSVoice(id: "aningfp", name: "安宁 精品", group: "女声", speed: "1.0"),
        TTSVoice(id: "jjingfp", name: "晶晶 知性", group: "女声", speed: "0.9"),
        TTSVoice(id: "jjingf", name: "晶晶 知性 2", group: "女声", speed: "0.9"),
        TTSVoice(id: "gqlanfp", name: "小兰 温柔", group: "女声", speed: "0.9"),
        TTSVoice(id: "gqlanf", name: "小兰 温柔 2", group: "女声", speed: "0.9"),
        TTSVoice(id: "xjingfp", name: "小静 甜美", group: "女声", speed: "0.9"),
        TTSVoice(id: "xjingf", name: "小静 飘逸", group: "女声", speed: "0.9"),
        TTSVoice(id: "xmguof", name: "婷婷 甜美", group: "女声", speed: "0.9"),
        TTSVoice(id: "xmamif", name: "小咪 甜美", group: "女声", speed: "0.9"),
        TTSVoice(id: "zhilingfp", name: "小玲 甜美", group: "女声", speed: "0.9"),
        TTSVoice(id: "zhilingfp_huankuai", name: "小玲 欢快", group: "女声", speed: "0.9"),
        TTSVoice(id: "luyaof", name: "瑶瑶 标准", group: "女声", speed: "0.9"),
        TTSVoice(id: "kaolaf", name: "考拉 清纯", group: "女声", speed: "0.9"),
        TTSVoice(id: "feyinf", name: "风吟 传统", group: "女声", speed: "0.8"),
        TTSVoice(id: "xiyaof", name: "小妖 传统", group: "女声", speed: "0.9"),
        TTSVoice(id: "xiyaof_qingxin", name: "小妖 清新", group: "女声", speed: "0.9"),
        TTSVoice(id: "hyanif", name: "小妮 邻家", group: "女声", speed: "0.9"),
        TTSVoice(id: "smjief", name: "小洁 清亮", group: "女声", speed: "0.9"),
        TTSVoice(id: "anonyf", name: "小佚 平和", group: "女声", speed: "0.9"),
        TTSVoice(id: "qianranf", name: "然然 可爱", group: "女声", speed: "0.9"),
        TTSVoice(id: "linbafp_qingxin", name: "零八 清新", group: "女声", speed: "0.9"),
        TTSVoice(id: "zzhuaf", name: "砖砖 故事", group: "女声", speed: "0.9"),
        TTSVoice(id: "juyinf_guigushi", name: "绝音 恐怖（慢速）", group: "女声", speed: "0.6"),
        TTSVoice(id: "lili1f_shangwu", name: "璃璃 商务", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "lili1f_yubo", name: "璃璃 娱报", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "lili1f_diantai", name: "璃璃 电台", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "juan1f", name: "小美 客服", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "xijiufp", name: "小九 客服", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "gdfanfp", name: "芳芳 客服", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "madoufp_yubo", name: "麻豆 娱播", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "yaayif", name: "阿姨 标准", group: "播报 / 客服", speed: "0.8"),
        TTSVoice(id: "lzliafp", name: "连连 可爱", group: "播报 / 客服", speed: "0.9"),
        TTSVoice(id: "zzherf", name: "株儿 传统", group: "传统 / 其他", speed: "0.9"),
        TTSVoice(id: "lanyuf", name: "蓝雨 传统", group: "传统 / 其他", speed: "0.9"),
        TTSVoice(id: "xbekef", name: "贝壳 传统", group: "传统 / 其他", speed: "0.9"),
        TTSVoice(id: "hchunf_ctn", name: "何春 粤语", group: "方言", speed: "0.9"),
        TTSVoice(id: "lunaif_ctn", name: "晓健 粤语", group: "方言", speed: "0.9"),
        TTSVoice(id: "yezi1f_csh", name: "叶子 上海话", group: "方言", speed: "0.9"),
        TTSVoice(id: "dayaof_csd", name: "大瑶 山东话", group: "方言", speed: "0.9"),
        TTSVoice(id: "wqingf_csn", name: "文卿 四川话", group: "方言", speed: "0.9"),
        TTSVoice(id: "ppangf_csn", name: "胖胖 四川话", group: "方言", speed: "0.9"),
        TTSVoice(id: "xizhuf_cyu", name: "木兰 河南话", group: "方言", speed: "0.9"),
        TTSVoice(id: "xjingf_cdb", name: "翠花 东北话", group: "方言", speed: "1.0"),
        TTSVoice(id: "qfyanf_cmn", name: "风颜 闽南话", group: "方言", speed: "0.9"),
    ]

    static func voices(engine: String) -> [TTSVoice] {
        if engine == "edge" { return edge }
        if engine == "sibichi" { return sibichi }
        if engine == "mili" { return mili }
        return []
    }

    static func defaultVoiceName(_ engine: String) -> String {
        if engine == "edge" { return edgeDefault }
        if engine == "mili" { return miliDefault }
        return sibichiDefault
    }

    static func voice(engine: String, name: String) -> TTSVoice? {
        let list = voices(engine: engine)
        let def = defaultVoiceName(engine)
        return list.first(where: { $0.name == name }) ?? list.first(where: { $0.name == def }) ?? list.first
    }

    static func engineName(_ id: String) -> String {
        switch id {
        case "edge": return "微软 Edge 朗读"
        case "sibichi": return "思必驰 AI 朗读"
        case "mili": return "mili 离线朗读"
        default: return "系统离线朗读"
        }
    }
}

// MARK: - 官网朗读中转签名

enum TTSAuth {
    static let appId = "onebook"
    static let appSecret = "ob-tts-7f3a9c2e5b1d4086a9e7c3f5d2b8401e"
    static let host = "https://onebookreader.click"

    static func signHeaders(method: String, target: String, body: Data) -> [String: String] {
        let ts = String(Int(Date().timeIntervalSince1970))
        var nonceBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &nonceBytes)
        let nonce = nonceBytes.map { String(format: "%02x", $0) }.joined()
        let bodyHash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        let canonical = [method.uppercased(), target, appId, ts, nonce, bodyHash].joined(separator: "\n")
        let key = SymmetricKey(data: Data(appSecret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
        let sign = mac.map { String(format: "%02x", $0) }.joined()
        return ["X-OB-App": appId, "X-OB-Ts": ts, "X-OB-Nonce": nonce, "X-OB-Sign": sign]
    }
}

// MARK: - 朗读播放器（全局单例）

@MainActor
final class TTSPlayer: ObservableObject {
    static let shared = TTSPlayer()

    @Published var isPlaying = false
    @Published var loading = false
    @Published var sentence = ""
    @Published var engineLabel = ""
    @Published var chapterLabel = ""
    @Published var isPaused = false

    var onNeedNextChapter: (() -> Void)? = nil

    private var chunks: [String] = []
    private var index = 0
    private var audio: AVAudioPlayer?
    private var synth: AVSpeechSynthesizer?
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var consecutiveFail = 0
    private var prefetched: [Int: Data] = [:]
    private var prefetching: Set<Int> = []

    var isActive: Bool { isPlaying || loading }

    func start(text: String, chapterTitle: String) {
        stopInternal(clear: true)
        chapterLabel = chapterTitle
        chunks = TTSPlayer.splitText(text)
        index = 0
        consecutiveFail = 0
        if chunks.isEmpty {
            AppModel.shared.showToast("本章没有可朗读的内容")
            return
        }
        playFrom(0)
    }

    func toggle() {
        if isPaused { resume() } else if isPlaying { pause() }
    }

    func pause() {
        if isPaused { return }
        isPaused = true
        audio?.pause()
        synth?.pauseSpeaking(at: .immediate)
    }

    func resume() {
        if !isPaused { return }
        isPaused = false
        if let a = audio {
            a.play()
        } else if let s = synth {
            s.continueSpeaking()
        } else {
            playFrom(index)
        }
    }

    func stop() {
        stopInternal(clear: true)
        isPlaying = false
        sentence = ""
        chapterLabel = ""
        engineLabel = ""
        onNeedNextChapter = nil
    }

    // MARK: 内部

    private func playFrom(_ i: Int) {
        guard i >= 0 && i < chunks.count else { finishChapter(); return }
        index = i
        sentence = chunks[i]
        loading = true
        isPlaying = true
        isPaused = false
        let engine = AppModel.shared.settings.ttsEngine
        engineLabel = TTSVoices.engineName(engine)
        if engine == "system" {
            loading = false
            speakSystem(chunks[i])
            return
        }
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            let data = await self.fetchChunk(i, engine: engine)
            if Task.isCancelled { return }
            guard self.index == i else { return }
            self.loading = false
            if let data = data, let player = try? AVAudioPlayer(data: data) {
                self.consecutiveFail = 0
                self.audio = player
                if let s = self.synth { s.stopSpeaking(at: .immediate) }
                self.synth = nil
                self.configureSession()
                player.enableRate = true
                player.rate = Float(clampValue(AppModel.shared.settings.ttsRate, 0.5, 2.0))
                player.prepareToPlay()
                player.play()
                if self.isPaused { player.pause() }
                self.startTimerIfNeeded()
                self.prefetch(i + 1, engine: engine)
            } else {
                self.consecutiveFail += 1
                if self.consecutiveFail >= 3 {
                    AppModel.shared.showToast("在线朗读暂不可用，已改用系统朗读")
                    self.speakSystem(self.chunks[i])
                } else {
                    self.playFrom(i + 1)
                }
            }
        }
    }

    private func fetchChunk(_ i: Int, engine: String) async -> Data? {
        if let d = prefetched[i] {
            prefetched[i] = nil
            return d
        }
        guard i >= 0 && i < chunks.count else { return nil }
        let text = chunks[i]
        let settings = AppModel.shared.settings
        let voice = TTSVoices.voice(engine: engine, name: settings.ttsVoice)
        if engine == "edge" {
            let vid = voice?.id ?? "zh-CN-XiaoxiaoNeural"
            let target = "/tts?voice=" + HTTP.encode(vid) + "&text=" + HTTP.encode(text)
            guard let u = URL(string: TTSAuth.host + target) else { return nil }
            var req = URLRequest(url: u)
            req.timeoutInterval = 12
            for (k, v) in TTSAuth.signHeaders(method: "GET", target: target, body: Data()) {
                req.setValue(v, forHTTPHeaderField: k)
            }
            do {
                let (data, resp) = try await HTTP.session.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 400 else { return nil }
                return data
            } catch { return nil }
        }
        if engine == "sibichi" {
            let vid = voice?.id ?? "madoufp_wenrou"
            let sp = voice?.speed ?? "0.9"
            let urlStr = "https://dds.dui.ai/runtime/v1/synthesize?voiceId=" + HTTP.encode(vid) + "&text=" + HTTP.encode(text) + "&speed=" + sp + "&volume=100&audioType=wav"
            guard let u = URL(string: urlStr) else { return nil }
            var req = URLRequest(url: u)
            req.timeoutInterval = 12
            do {
                let (data, resp) = try await HTTP.session.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 400 else { return nil }
                return data
            } catch { return nil }
        }
        // 内置 mili 端侧离线合成：不经过网络，正文不出端
        if engine == "mili" {
            let vid = voice?.id ?? "suqing"
            return await MiliEngine.shared.synthesize(voiceId: vid, text: text)
        }
        return nil
    }

    private func prefetch(_ i: Int, engine: String) {
        guard i >= 0 && i < chunks.count, prefetched[i] == nil, !prefetching.contains(i) else { return }
        prefetching.insert(i)
        Task { [weak self] in
            guard let self = self else { return }
            let d = await self.fetchChunk(i, engine: engine)
            self.prefetching.remove(i)
            if let d = d { self.prefetched[i] = d }
        }
    }

    private func speakSystem(_ text: String) {
        configureSession()
        if let a = audio { a.stop() }
        audio = nil
        let s = synth ?? AVSpeechSynthesizer()
        synth = s
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        let rate = Float(clampValue(AppModel.shared.settings.ttsRate, 0.5, 2.0))
        u.rate = clampValue(Float(AVSpeechUtteranceDefaultSpeechRate) * rate, 0.1, 1.0)
        s.speak(u)
        startTimerIfNeeded()
    }

    private func configureSession() {
        #if os(iOS) || os(tvOS) || os(visionOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        #endif
        // macOS 不需要也不存在 AVAudioSession
    }

    private func startTimerIfNeeded() {
        if timer != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        if isPaused { return }
        if let a = audio {
            if !a.isPlaying { finishedCurrent() }
            return
        }
        if let s = synth {
            if !s.isSpeaking && !s.isPaused { finishedCurrent() }
        }
    }

    private func finishedCurrent() {
        audio = nil
        if let s = synth { s.stopSpeaking(at: .immediate) }
        synth = nil
        let next = index + 1
        if next < chunks.count {
            playFrom(next)
        } else {
            finishChapter()
        }
    }

    private func finishChapter() {
        let cb = onNeedNextChapter
        let auto = AppModel.shared.settings.ttsAutoNext
        stopInternal(clear: true)
        isPlaying = false
        sentence = ""
        if auto, let cb = cb {
            cb()
        }
    }

    private func stopInternal(clear: Bool) {
        task?.cancel()
        task = nil
        audio?.stop()
        audio = nil
        synth?.stopSpeaking(at: .immediate)
        synth = nil
        stopTimer()
        loading = false
        isPaused = false
        if clear {
            chunks = []
            index = 0
            prefetched = [:]
            prefetching = []
            consecutiveFail = 0
        }
    }

    /// 按标点切成适合 TTS 的句子
    static func splitText(_ text: String) -> [String] {
        var out: [String] = []
        var buf = ""
        let enders: Set<Character> = ["。", "！", "？", "；", "…", "!", "?", ";", "\n"]
        for ch in text {
            if ch == "\n" {
                let t = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
                buf = ""
                continue
            }
            buf.append(ch)
            if enders.contains(ch) {
                let t = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 2 { out.append(t); buf = "" }
            } else if buf.count >= 120 {
                let t = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t); buf = "" }
            }
        }
        let t = buf.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { out.append(t) }
        return out
    }
}
