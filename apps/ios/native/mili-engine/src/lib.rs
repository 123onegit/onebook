//! ONEBOOK 端侧离线朗读引擎（mili-tts）。
//!
//! 封装 `chibi_tts_ffi::ChibiEngine` 的普通话路径：按音色懒加载对应的 GGUF 音色模型，
//! 共享同一个 `mili-yomi-zh` 多音字/停顿模型；文本先经 zh_frontend 规范化与注音，再合成 24 kHz WAV。

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use chibi_tts_ffi::{ChibiEngine, SynthesisParams};

pub mod capi;

/// 内置音色（对应打包的 mili-tts-zh-<id>-q8_0.gguf）。
pub const VOICES: [(&str, &str); 3] = [
    ("suqing", "苏晴·女声"),
    ("linxi", "林溪·女声"),
    ("luchuan", "陆川·男声"),
];

const YOMI_FILE: &str = "mili-yomi-zh-q8_0.gguf";

/// 同时驻留的音色引擎上限（每个约几十 MB，超出按最久未用淘汰）。
/// 桌面端内存宽裕，三个音色全部常驻，切换音色零等待；Android 端在 JNI 初始化前可设小（见 `set_cache_limit`）。
static MAX_ENGINES: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(3);

pub fn set_cache_limit(n: usize) {
    MAX_ENGINES.store(n.max(1), std::sync::atomic::Ordering::Relaxed);
}

pub struct Pool {
    dir: PathBuf,
    use_yomi: bool,
    engines: HashMap<String, ChibiEngine>,
    lru: Vec<String>,
}

impl Pool {
    pub fn new(dir: impl AsRef<Path>) -> Self {
        Pool {
            dir: dir.as_ref().to_path_buf(),
            use_yomi: true,
            engines: HashMap::new(),
            lru: Vec::new(),
        }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn voice_file(&self, voice: &str) -> Option<PathBuf> {
        let id = normalize_voice(voice)?;
        Some(self.dir.join(format!("mili-tts-zh-{id}-q8_0.gguf")))
    }

    pub fn yomi_file(&self) -> PathBuf {
        self.dir.join(YOMI_FILE)
    }

    /// 检查所需模型文件是否齐全，返回缺失文件列表。
    pub fn missing_files(&self) -> Vec<String> {
        let mut missing = Vec::new();
        for (id, _) in VOICES {
            let p = self.dir.join(format!("mili-tts-zh-{id}-q8_0.gguf"));
            if !p.is_file() {
                missing.push(p.display().to_string());
            }
        }
        let y = self.yomi_file();
        if !y.is_file() {
            missing.push(y.display().to_string());
        }
        missing
    }

    /// 合成一段文本，返回 44 字节头的 PCM16 单声道 WAV。
    pub fn speak(&mut self, voice: &str, text: &str, speed: f32, pitch: f32, seed: u32) -> Result<Vec<u8>, String> {
        let id = normalize_voice(voice).ok_or_else(|| format!("未知音色: {voice}"))?;
        let text = text.trim();
        if text.is_empty() {
            return Err("文本为空".into());
        }
        if !self.engines.contains_key(id) {
            self.load(id)?;
        }
        let engine = self.engines.get(id).expect("engine loaded");
        engine
            .synthesize_mandarin_wav(
                text,
                SynthesisParams {
                    voice: None,
                    speed: speed.clamp(0.5, 2.5),
                    pitch_shift: pitch,
                    seed,
                },
            )
            .map_err(|e| e.message)
    }

    fn load(&mut self, id: &str) -> Result<(), String> {
        let tts = self
            .voice_file(id)
            .ok_or_else(|| format!("未知音色: {id}"))?;
        if !tts.is_file() {
            return Err(format!("音色模型缺失: {}", tts.display()));
        }
        let yomi_path = self.yomi_file();
        let yomi = if self.use_yomi && yomi_path.is_file() {
            Some(yomi_path.as_path())
        } else {
            None
        };
        let engine = ChibiEngine::from_mandarin_paths(&tts, yomi).map_err(|e| e.message)?;
        let limit = MAX_ENGINES.load(std::sync::atomic::Ordering::Relaxed);
        while self.engines.len() >= limit {
            if let Some(oldest) = self.lru.first().cloned() {
                self.lru.remove(0);
                self.engines.remove(&oldest);
            } else {
                break;
            }
        }
        self.engines.insert(id.to_string(), engine);
        self.lru.retain(|v| v != id);
        self.lru.push(id.to_string());
        Ok(())
    }
}

/// 音色名归一化：接受内置 id 或中文别名，返回内置 id。
pub fn normalize_voice(voice: &str) -> Option<&'static str> {
    let v = voice.trim().to_ascii_lowercase();
    if v.is_empty() {
        return Some("suqing");
    }
    for (id, _) in VOICES {
        if v == id {
            return Some(id);
        }
    }
    match v.as_str() {
        "苏晴" | "qing" | "female" => Some("suqing"),
        "林溪" | "xi" => Some("linxi"),
        "陆川" | "chuan" | "male" => Some("luchuan"),
        _ => None,
    }
}

/// Android JNI 入口（类 `com.yueduqi.reader.tts.MiliNative`）。
#[cfg(target_os = "android")]
mod android {
    use super::*;
    use jni::objects::{JClass, JString};
    use jni::sys::{jboolean, jbyteArray, jfloat, jint, jstring, JNI_FALSE, JNI_TRUE};
    use jni::JNIEnv;
    use std::sync::{Mutex, OnceLock};

    static POOL: OnceLock<Mutex<Option<Pool>>> = OnceLock::new();
    static LAST_ERROR: OnceLock<Mutex<String>> = OnceLock::new();

    fn pool() -> &'static Mutex<Option<Pool>> {
        POOL.get_or_init(|| Mutex::new(None))
    }

    fn last_error() -> &'static Mutex<String> {
        LAST_ERROR.get_or_init(|| Mutex::new(String::new()))
    }

    fn set_error(msg: impl Into<String>) {
        if let Ok(mut e) = last_error().lock() {
            *e = msg.into();
        }
    }

    fn jstr(env: &mut JNIEnv, s: &JString) -> Option<String> {
        env.get_string(s).ok().map(|v| v.into())
    }

    #[no_mangle]
    pub extern "system" fn Java_com_yueduqi_reader_tts_MiliNative_nativeInit(
        mut env: JNIEnv,
        _class: JClass,
        dir: JString,
    ) -> jboolean {
        let Some(dir) = jstr(&mut env, &dir) else {
            set_error("目录参数无效");
            return JNI_FALSE;
        };
        let mut p = Pool::new(&dir);
        let missing = p.missing_files();
        if !missing.is_empty() {
            set_error(format!("模型文件缺失: {}", missing.join(", ")));
            return JNI_FALSE;
        }
        // 规则前端在未指定音色时也可用；这里不预加载模型，首次朗读时再载入。
        p.use_yomi = true;
        // 手机端内存有限：最多常驻 2 个音色引擎（约 80–110 MB），切换时按最久未用淘汰
        super::set_cache_limit(2);
        match pool().lock() {
            Ok(mut g) => {
                *g = Some(p);
                set_error("");
                JNI_TRUE
            }
            Err(_) => {
                set_error("引擎状态异常");
                JNI_FALSE
            }
        }
    }

    /// 返回 WAV 字节；失败返回 null，可通过 nativeLastError 取原因。
    #[no_mangle]
    pub extern "system" fn Java_com_yueduqi_reader_tts_MiliNative_nativeSpeak(
        mut env: JNIEnv,
        _class: JClass,
        voice: JString,
        text: JString,
        speed: jfloat,
    ) -> jbyteArray {
        let (Some(voice), Some(text)) = (jstr(&mut env, &voice), jstr(&mut env, &text)) else {
            set_error("参数无效");
            return std::ptr::null_mut();
        };
        let result = {
            let mut guard = match pool().lock() {
                Ok(g) => g,
                Err(_) => {
                    set_error("引擎状态异常");
                    return std::ptr::null_mut();
                }
            };
            match guard.as_mut() {
                Some(p) => p.speak(&voice, &text, speed, 0.0, 0),
                None => Err("引擎未初始化".into()),
            }
        };
        match result {
            Ok(wav) => {
                set_error("");
                let Ok(arr) = env.new_byte_array(wav.len() as i32) else {
                    set_error("分配返回数组失败");
                    return std::ptr::null_mut();
                };
                let signed: Vec<i8> = wav.iter().map(|&b| b as i8).collect();
                if env.set_byte_array_region(&arr, 0, &signed).is_err() {
                    set_error("写入返回数组失败");
                    return std::ptr::null_mut();
                }
                arr.into_raw()
            }
            Err(e) => {
                set_error(e);
                std::ptr::null_mut()
            }
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_com_yueduqi_reader_tts_MiliNative_nativeRelease(_env: JNIEnv, _class: JClass) {
        if let Ok(mut g) = pool().lock() {
            *g = None;
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_com_yueduqi_reader_tts_MiliNative_nativeLastError(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        let msg = last_error().lock().map(|e| e.clone()).unwrap_or_default();
        match env.new_string(msg) {
            Ok(s) => s.into_raw(),
            Err(_) => std::ptr::null_mut(),
        }
    }

    /// 引擎就绪状态检查（0 未初始化，1 就绪）。
    #[no_mangle]
    pub extern "system" fn Java_com_yueduqi_reader_tts_MiliNative_nativeReady(
        _env: JNIEnv,
        _class: JClass,
    ) -> jint {
        match pool().lock() {
            Ok(g) if g.is_some() => 1,
            _ => 0,
        }
    }
}
