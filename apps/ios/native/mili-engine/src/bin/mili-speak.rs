//! mili-speak：ONEBOOK 桌面端（Electron 主进程）调用的常驻朗读子进程。
//!
//! 用法一（常驻，推荐）：`mili-speak --dir <模型目录> [--preload suqing]`，
//! 之后在 stdin 逐行写 JSON 请求，在 stdout 读取响应：
//!   请求：{"id":"1","voice":"suqing","text":"...","speed":1.0,"pitch":0.0,"seed":0}
//!   响应：一行 JSON 头 `{"id":"1","ok":true,"len":N}`，紧跟 N 字节 WAV；
//!         失败时 `{"id":"1","ok":false,"error":"..."}`，无负载。
//!
//! 用法二（一次性，便于自测）：
//!   `mili-speak --dir <模型目录> --voice suqing --speed 1.0 --text "你好" --out hello.wav`

use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;

use mili_engine::Pool;
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct Request {
    #[serde(default)]
    id: String,
    #[serde(default)]
    voice: String,
    text: String,
    #[serde(default = "one")]
    speed: f32,
    #[serde(default)]
    pitch: f32,
    #[serde(default)]
    seed: u32,
}

fn one() -> f32 {
    1.0
}

#[derive(Serialize)]
struct Response<'a> {
    id: &'a str,
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    len: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    voices: Option<Vec<VoiceInfo>>,
}

#[derive(Serialize)]
struct VoiceInfo {
    id: &'static str,
    name: &'static str,
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut dir: Option<PathBuf> = None;
    let mut voice = String::from("suqing");
    let mut speed: f32 = 1.0;
    let mut pitch: f32 = 0.0;
    let mut text: Option<String> = None;
    let mut text_file: Option<PathBuf> = None;
    let mut out: Option<PathBuf> = None;
    let mut preload: Option<String> = None;
    let mut list = false;

    let mut i = 0;
    while i < args.len() {
        let a = args[i].as_str();
        let next = |i: &mut usize| -> String {
            *i += 1;
            args.get(*i).cloned().unwrap_or_default()
        };
        match a {
            "--dir" => dir = Some(PathBuf::from(next(&mut i))),
            "--voice" => voice = next(&mut i),
            "--speed" => speed = next(&mut i).parse().unwrap_or(1.0),
            "--pitch" => pitch = next(&mut i).parse().unwrap_or(0.0),
            "--text" => text = Some(next(&mut i)),
            "--text-file" => text_file = Some(PathBuf::from(next(&mut i))),
            "--out" => out = Some(PathBuf::from(next(&mut i))),
            "--preload" => preload = Some(next(&mut i)),
            "--list" => list = true,
            _ => {}
        }
        i += 1;
    }

    let dir = match dir.or_else(default_dir) {
        Some(d) => d,
        None => {
            eprintln!("mili-speak: 未指定模型目录（--dir）");
            std::process::exit(2);
        }
    };
    let mut pool = Pool::new(dir);

    if list {
        let voices: Vec<VoiceInfo> = mili_engine::VOICES
            .iter()
            .map(|(id, name)| VoiceInfo { id, name })
            .collect();
        println!("{}", serde_json::to_string(&voices).unwrap_or_default());
        return;
    }

    // 一次性模式
    if let Some(out_path) = out {
        let body = match (text, text_file) {
            (Some(t), _) => t,
            (None, Some(f)) => std::fs::read_to_string(f).unwrap_or_default(),
            _ => String::new(),
        };
        match pool.speak(&voice, &body, speed, pitch, 0) {
            Ok(wav) => {
                if let Err(e) = std::fs::write(&out_path, &wav) {
                    eprintln!("写入失败: {e}");
                    std::process::exit(1);
                }
                println!("{}", wav.len());
            }
            Err(e) => {
                eprintln!("合成失败: {e}");
                std::process::exit(1);
            }
        }
        return;
    }

    // 常驻模式：预热指定音色（默认首个内置音色），让第一句就快
    if let Some(v) = preload {
        let _ = pool.speak(&v, "你好。", 1.0, 0.0, 0);
    }

    let stdin = std::io::stdin();
    let mut reader = BufReader::new(stdin.lock());
    let stdout = std::io::stdout();
    let mut writer = stdout.lock();
    // 就绪信号，父进程据此确认子进程可用
    let _ = writeln!(
        writer,
        "{}",
        serde_json::json!({"ready": true, "voices": mili_engine::VOICES.iter().map(|(id, _)| *id).collect::<Vec<_>>()})
    );
    let _ = writer.flush();

    let mut raw = Vec::new();
    loop {
        raw.clear();
        match reader.read_until(b'\n', &mut raw) {
            Ok(0) => break,
            Ok(_) => {}
            Err(_) => break,
        }
        let line = String::from_utf8_lossy(&raw);
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let req: Request = match serde_json::from_str(trimmed) {
            Ok(r) => r,
            Err(e) => {
                let resp = Response {
                    id: "",
                    ok: false,
                    len: None,
                    error: Some(format!("请求格式错误: {e}")),
                    voices: None,
                };
                let _ = writeln!(writer, "{}", serde_json::to_string(&resp).unwrap_or_default());
                let _ = writer.flush();
                continue;
            }
        };
        match pool.speak(&req.voice, &req.text, req.speed, req.pitch, req.seed) {
            Ok(wav) => {
                let resp = Response {
                    id: &req.id,
                    ok: true,
                    len: Some(wav.len()),
                    error: None,
                    voices: None,
                };
                let _ = writeln!(writer, "{}", serde_json::to_string(&resp).unwrap_or_default());
                let _ = writer.write_all(&wav);
                let _ = writer.flush();
            }
            Err(e) => {
                let resp = Response {
                    id: &req.id,
                    ok: false,
                    len: None,
                    error: Some(e),
                    voices: None,
                };
                let _ = writeln!(writer, "{}", serde_json::to_string(&resp).unwrap_or_default());
                let _ = writer.flush();
            }
        }
    }
}

/// 未显式指定时，按可执行文件旁的 `mili` 目录或 `models` 目录查找。
fn default_dir() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let base = exe.parent()?.to_path_buf();
    for cand in [base.join("mili"), base.join("models"), base.clone()] {
        if cand.join("mili-yomi-zh-q8_0.gguf").is_file() {
            return Some(cand);
        }
    }
    None
}

#[allow(dead_code)]
fn read_all_stdin() -> Vec<u8> {
    let mut buf = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut buf);
    buf
}
