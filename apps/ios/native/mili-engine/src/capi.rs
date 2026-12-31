//! 跨平台 C ABI（iOS 静态库等）：供 Swift 通过桥接头直接调用。
use std::ffi::{c_char, CStr};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::sync::Mutex;

use crate::Pool;

/// 创建引擎池；`dir` 为存放 GGUF 权重（mili-tts-zh-*-q8_0.gguf 与 mili-yomi-zh-q8_0.gguf）的目录。
/// 失败返回 null。
#[no_mangle]
pub extern "C" fn mili_pool_new(dir: *const c_char) -> *mut Mutex<Pool> {
    if dir.is_null() {
        return ptr::null_mut();
    }
    let Ok(text) = unsafe { CStr::from_ptr(dir) }.to_str() else {
        return ptr::null_mut();
    };
    if text.trim().is_empty() {
        return ptr::null_mut();
    }
    Box::into_raw(Box::new(Mutex::new(Pool::new(text))))
}

/// 合成一段文本。成功返回 0，并把 WAV 字节写到 `*out_ptr` / `*out_len`（需用 `mili_free_buffer` 释放）；
/// 失败返回非 0（参数错误 2，合成失败 1）。
#[no_mangle]
pub unsafe extern "C" fn mili_pool_speak(
    pool: *mut Mutex<Pool>,
    voice: *const c_char,
    text: *const c_char,
    speed: f32,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if out_ptr.is_null() || out_len.is_null() {
        return 2;
    }
    *out_ptr = ptr::null_mut();
    *out_len = 0;
    if pool.is_null() || voice.is_null() || text.is_null() {
        return 2;
    }
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<Vec<u8>, String> {
        let voice = CStr::from_ptr(voice).to_str().map_err(|_| "音色名编码无效".to_string())?;
        let text = CStr::from_ptr(text).to_str().map_err(|_| "文本编码无效".to_string())?;
        let pool = &*pool;
        let mut guard = pool.lock().map_err(|_| "引擎状态异常".to_string())?;
        guard.speak(voice, text, speed, 0.0, 0)
    }));
    match result {
        Ok(Ok(wav)) => {
            let mut boxed = wav.into_boxed_slice();
            let len = boxed.len();
            let p = boxed.as_mut_ptr();
            std::mem::forget(boxed);
            *out_ptr = p;
            *out_len = len;
            0
        }
        _ => 1,
    }
}

#[no_mangle]
pub unsafe extern "C" fn mili_free_buffer(ptr: *mut u8, len: usize) {
    if !ptr.is_null() && len > 0 {
        let slice = std::slice::from_raw_parts_mut(ptr, len);
        drop(Box::from_raw(slice as *mut [u8]));
    }
}

#[no_mangle]
pub unsafe extern "C" fn mili_pool_free(pool: *mut Mutex<Pool>) {
    if !pool.is_null() {
        drop(Box::from_raw(pool));
    }
}
