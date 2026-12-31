use std::cell::RefCell;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::ptr;

use crate::engine::{
    ChibiEngine, EngineError, ErrorCode, Layer1Span, SynthesisOutput, SynthesisParams,
};

pub struct ChibiTtsHandle {
    engine: ChibiEngine,
}

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
}

fn sanitize_cstring(msg: &str) -> CString {
    let clean = msg.replace('\0', " ");
    CString::new(clean).unwrap_or_else(|_| CString::new("error").unwrap())
}

fn clear_error(err_out: *mut *mut c_char) {
    LAST_ERROR.with(|slot| *slot.borrow_mut() = None);
    if !err_out.is_null() {
        unsafe {
            *err_out = ptr::null_mut();
        }
    }
}

fn record_error(msg: &str, err_out: *mut *mut c_char) {
    let cstr = sanitize_cstring(msg);
    if !err_out.is_null() {
        unsafe {
            *err_out = cstr.clone().into_raw();
        }
    }
    LAST_ERROR.with(|slot| *slot.borrow_mut() = Some(cstr));
}

fn read_required_str<'a>(ptr: *const c_char, name: &str) -> Result<&'a str, EngineError> {
    if ptr.is_null() {
        return Err(EngineError::invalid_arg(format!("{name} must not be null")));
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| EngineError::invalid_arg(format!("{name} must be valid UTF-8")))
}

fn read_optional_str<'a>(ptr: *const c_char, name: &str) -> Result<Option<&'a str>, EngineError> {
    if ptr.is_null() {
        return Ok(None);
    }
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| EngineError::invalid_arg(format!("{name} must be valid UTF-8")))?;
    if s.is_empty() { Ok(None) } else { Ok(Some(s)) }
}

fn write_wav_out(
    wav: Vec<u8>,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
) -> Result<(), EngineError> {
    if out_buf.is_null() || out_len.is_null() {
        return Err(EngineError::invalid_arg(
            "out_buf and out_len must not be null",
        ));
    }
    let mut boxed = wav.into_boxed_slice();
    let len = boxed.len();
    let ptr = boxed.as_mut_ptr();
    std::mem::forget(boxed);
    unsafe {
        *out_buf = ptr;
        *out_len = len;
    }
    Ok(())
}

fn write_wav_and_timings_out(
    out: SynthesisOutput,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    out_timings_json: *mut *mut c_char,
) -> Result<(), EngineError> {
    if out_buf.is_null() || out_len.is_null() || out_timings_json.is_null() {
        return Err(EngineError::invalid_arg(
            "out_buf, out_len, and out_timings_json must not be null",
        ));
    }
    let json = serde_json::to_string(&out.timings)
        .map_err(|e| EngineError::synthesis(format!("failed to serialize timings JSON: {e}")))?;
    let json_cstr = sanitize_cstring(&json);
    let mut boxed = out.wav.into_boxed_slice();
    let len = boxed.len();
    let ptr = boxed.as_mut_ptr();
    std::mem::forget(boxed);
    unsafe {
        *out_buf = ptr;
        *out_len = len;
        *out_timings_json = json_cstr.into_raw();
    }
    Ok(())
}

/// Create a new Chibi TTS engine handle from GGUF + dictionary file paths.
///
/// `yomi_gguf_path` may be null for layer-1-only synthesis (e.g. `zh-l1-1`).
/// `words_tsv_path` and `err_out` may be null.
/// Returns null on failure and writes a newly allocated error string to `*err_out` (if non-null)
/// as well as the thread-local last error.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_create(
    tts_gguf_path: *const c_char,
    yomi_gguf_path: *const c_char,
    words_tsv_path: *const c_char,
    err_out: *mut *mut c_char,
) -> *mut ChibiTtsHandle {
    clear_error(err_out);
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<ChibiEngine, EngineError> {
        let tts_path = read_required_str(tts_gguf_path, "tts_gguf_path")?;
        let yomi_path = read_optional_str(yomi_gguf_path, "yomi_gguf_path")?;
        let words_path = read_optional_str(words_tsv_path, "words_tsv_path")?;
        ChibiEngine::from_paths_optional(
            Path::new(tts_path),
            yomi_path.map(Path::new),
            words_path.map(Path::new),
        )
    }));

    match result {
        Ok(Ok(engine)) => Box::into_raw(Box::new(ChibiTtsHandle { engine })),
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            ptr::null_mut()
        }
        Err(_) => {
            record_error("internal panic in chibi_tts_create", err_out);
            ptr::null_mut()
        }
    }
}

/// Create a new Mandarin Chibi TTS engine handle from a `zh-l1-1` TTS GGUF and optional
/// `mili-yomi-zh` neural polyphone/prosody GGUF.
///
/// `mili_yomi_zh_gguf_path` may be null or empty for rule-only Mandarin frontend mode.
/// `err_out` may be null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_create_mandarin(
    tts_gguf_path: *const c_char,
    mili_yomi_zh_gguf_path: *const c_char,
    err_out: *mut *mut c_char,
) -> *mut ChibiTtsHandle {
    clear_error(err_out);
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<ChibiEngine, EngineError> {
        let tts_path = read_required_str(tts_gguf_path, "tts_gguf_path")?;
        let yomi_zh_path = read_optional_str(mili_yomi_zh_gguf_path, "mili_yomi_zh_gguf_path")?;
        ChibiEngine::from_mandarin_paths(Path::new(tts_path), yomi_zh_path.map(Path::new))
    }));

    match result {
        Ok(Ok(engine)) => Box::into_raw(Box::new(ChibiTtsHandle { engine })),
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            ptr::null_mut()
        }
        Err(_) => {
            record_error("internal panic in chibi_tts_create_mandarin", err_out);
            ptr::null_mut()
        }
    }
}

/// Synthesize UTF-8 Japanese text to a 44-byte RIFF PCM_16 mono WAV buffer.
///
/// Returns 0 on success, or a non-zero error code on failure.
/// On success, caller owns `*out_buf` (`*out_len` bytes) and must free it with `chibi_tts_free_buffer`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_wav(
    handle: *const ChibiTtsHandle,
    text_utf8: *const c_char,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf and out_len must not be null",
            ));
        }
        let text = read_required_str(text_utf8, "text_utf8")?;
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let wav = engine.synthesize_wav(
            text,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_out(wav, out_buf, out_len)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error("internal panic in chibi_tts_synthesize_wav", err_out);
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Synthesize pre-tokenized layer-1 (`ja-l1-1`) symbols and pitch marks to a PCM_16 mono WAV buffer.
///
/// `symbols_csv_utf8` is a comma-separated list of `symbol_count` symbols starting with `<bos>` and ending with `<eos>`.
/// `pitch_ptr` points to `symbol_count` bytes with values in `0..=3`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_layer1_wav(
    handle: *const ChibiTtsHandle,
    symbols_csv_utf8: *const c_char,
    pitch_ptr: *const u8,
    symbol_count: usize,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf and out_len must not be null",
            ));
        }
        if symbol_count == 0 {
            return Err(EngineError::invalid_arg("symbol_count must be > 0"));
        }
        if pitch_ptr.is_null() {
            return Err(EngineError::invalid_arg("pitch_ptr must not be null"));
        }
        let symbols_csv = read_required_str(symbols_csv_utf8, "symbols_csv_utf8")?;
        let symbols: Vec<String> = symbols_csv.split(',').map(|s| s.trim().to_string()).collect();
        if symbols.len() != symbol_count {
            return Err(EngineError::invalid_arg(format!(
                "symbols_csv has {} symbols, expected symbol_count={symbol_count}",
                symbols.len()
            )));
        }
        let pitch = unsafe { std::slice::from_raw_parts(pitch_ptr, symbol_count) };
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let wav = engine.synthesize_layer1_wav(
            &symbols,
            pitch,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_out(wav, out_buf, out_len)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error("internal panic in chibi_tts_synthesize_layer1_wav", err_out);
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Synthesize UTF-8 Japanese text to a 44-byte RIFF PCM_16 mono WAV buffer and a JSON array of
/// frame-accurate UTF-16 timing spans.
///
/// Returns 0 on success, or a non-zero error code on failure.
/// On success, caller owns `*out_buf` (freed with `chibi_tts_free_buffer`) and `*out_timings_json`
/// (freed with `chibi_tts_free_string`).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_wav_with_timestamps(
    handle: *const ChibiTtsHandle,
    text_utf8: *const c_char,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    out_timings_json: *mut *mut c_char,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }
    if !out_timings_json.is_null() {
        unsafe { *out_timings_json = ptr::null_mut() };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() || out_timings_json.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf, out_len, and out_timings_json must not be null",
            ));
        }
        let text = read_required_str(text_utf8, "text_utf8")?;
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let out = engine.synthesize_with_timestamps(
            text,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_and_timings_out(out, out_buf, out_len, out_timings_json)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error(
                "internal panic in chibi_tts_synthesize_wav_with_timestamps",
                err_out,
            );
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Synthesize UTF-8 Mandarin text to a 44-byte RIFF PCM_16 mono WAV buffer.
///
/// Returns 0 on success, or a non-zero error code on failure.
/// On success, caller owns `*out_buf` (`*out_len` bytes) and must free it with `chibi_tts_free_buffer`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_mandarin_wav(
    handle: *const ChibiTtsHandle,
    text_utf8: *const c_char,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf and out_len must not be null",
            ));
        }
        let text = read_required_str(text_utf8, "text_utf8")?;
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let wav = engine.synthesize_mandarin_wav(
            text,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_out(wav, out_buf, out_len)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error("internal panic in chibi_tts_synthesize_mandarin_wav", err_out);
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Synthesize UTF-8 Mandarin text to a 44-byte RIFF PCM_16 mono WAV buffer and a JSON array of
/// frame-accurate UTF-16 timing spans.
///
/// Returns 0 on success, or a non-zero error code on failure.
/// On success, caller owns `*out_buf` (freed with `chibi_tts_free_buffer`) and `*out_timings_json`
/// (freed with `chibi_tts_free_string`).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_mandarin_with_timestamps(
    handle: *const ChibiTtsHandle,
    text_utf8: *const c_char,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    out_timings_json: *mut *mut c_char,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }
    if !out_timings_json.is_null() {
        unsafe { *out_timings_json = ptr::null_mut() };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() || out_timings_json.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf, out_len, and out_timings_json must not be null",
            ));
        }
        let text = read_required_str(text_utf8, "text_utf8")?;
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let out = engine.synthesize_mandarin_with_timestamps(
            text,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_and_timings_out(out, out_buf, out_len, out_timings_json)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error(
                "internal panic in chibi_tts_synthesize_mandarin_with_timestamps",
                err_out,
            );
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Synthesize pre-tokenized layer-1 (`ja-l1-1`, `zh-l1-1`, etc.) symbols and pitch marks to a WAV
/// buffer and a JSON array of frame-accurate UTF-16 timing spans for caller-supplied `Layer1Span`s.
///
/// `symbols_json_utf8` is a JSON array of `symbol_count` strings (so symbols such as `,` are
/// unambiguous). `spans_json_utf8` may be null or empty.
/// On success, caller owns `*out_buf` (freed with `chibi_tts_free_buffer`) and `*out_timings_json`
/// (freed with `chibi_tts_free_string`).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_synthesize_layer1_with_timestamps(
    handle: *const ChibiTtsHandle,
    symbols_json_utf8: *const c_char,
    pitch_ptr: *const u8,
    symbol_count: usize,
    spans_json_utf8: *const c_char,
    voice_utf8: *const c_char,
    speed: f32,
    pitch_shift: f32,
    seed: u32,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
    out_timings_json: *mut *mut c_char,
    err_out: *mut *mut c_char,
) -> i32 {
    clear_error(err_out);
    if !out_buf.is_null() {
        unsafe { *out_buf = ptr::null_mut() };
    }
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }
    if !out_timings_json.is_null() {
        unsafe { *out_timings_json = ptr::null_mut() };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), EngineError> {
        if handle.is_null() {
            return Err(EngineError::invalid_arg("handle must not be null"));
        }
        if out_buf.is_null() || out_len.is_null() || out_timings_json.is_null() {
            return Err(EngineError::invalid_arg(
                "out_buf, out_len, and out_timings_json must not be null",
            ));
        }
        if symbol_count == 0 {
            return Err(EngineError::invalid_arg("symbol_count must be > 0"));
        }
        if pitch_ptr.is_null() {
            return Err(EngineError::invalid_arg("pitch_ptr must not be null"));
        }
        let symbols_json = read_required_str(symbols_json_utf8, "symbols_json_utf8")?;
        let symbols: Vec<String> = serde_json::from_str(symbols_json).map_err(|e| {
            EngineError::invalid_arg(format!("symbols_json_utf8 must be a JSON string array: {e}"))
        })?;
        if symbols.len() != symbol_count {
            return Err(EngineError::invalid_arg(format!(
                "symbols_json_utf8 has {} symbols, expected symbol_count={symbol_count}",
                symbols.len()
            )));
        }
        let spans: Vec<Layer1Span> = match read_optional_str(spans_json_utf8, "spans_json_utf8")? {
            Some(raw) => serde_json::from_str(raw).map_err(|e| {
                EngineError::invalid_arg(format!("spans_json_utf8 must be a JSON span array: {e}"))
            })?,
            None => Vec::new(),
        };
        let pitch = unsafe { std::slice::from_raw_parts(pitch_ptr, symbol_count) };
        let voice = read_optional_str(voice_utf8, "voice_utf8")?;
        let engine = &unsafe { &*handle }.engine;
        let out = engine.synthesize_layer1_with_timestamps(
            &symbols,
            pitch,
            &spans,
            SynthesisParams {
                voice,
                speed,
                pitch_shift,
                seed,
            },
        )?;
        write_wav_and_timings_out(out, out_buf, out_len, out_timings_json)
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            record_error(&err.message, err_out);
            err.code as i32
        }
        Err(_) => {
            record_error(
                "internal panic in chibi_tts_synthesize_layer1_with_timestamps",
                err_out,
            );
            ErrorCode::InternalPanic as i32
        }
    }
}

/// Return the loaded TTS model's sample rate in Hz (e.g. 24000), or 0 on invalid handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_sample_rate(handle: *const ChibiTtsHandle) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if handle.is_null() {
            record_error("handle must not be null", ptr::null_mut());
            return 0;
        }
        unsafe { &*handle }.engine.sample_rate() as i32
    }));
    result.unwrap_or(0)
}

/// Return comma-separated available voice names as a newly allocated UTF-8 C string.
/// Caller must free the returned string with `chibi_tts_free_string`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_voices_csv(handle: *const ChibiTtsHandle) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if handle.is_null() {
            record_error("handle must not be null", ptr::null_mut());
            return ptr::null_mut();
        }
        let csv = unsafe { &*handle }.engine.voices_csv();
        sanitize_cstring(&csv).into_raw()
    }));
    result.unwrap_or(ptr::null_mut())
}

/// Free a WAV buffer returned by `chibi_tts_synthesize_wav` or `chibi_tts_synthesize_layer1_wav`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_free_buffer(buf: *mut u8, len: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !buf.is_null() && len > 0 {
            unsafe {
                let slice_ptr = ptr::slice_from_raw_parts_mut(buf, len);
                drop(Box::from_raw(slice_ptr));
            }
        }
    }));
}

/// Free a C string allocated by this library (`err_out` or `chibi_tts_voices_csv`).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_free_string(ptr: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            unsafe {
                drop(CString::from_raw(ptr));
            }
        }
    }));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_destroy(handle: *mut ChibiTtsHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !handle.is_null() {
            unsafe {
                drop(Box::from_raw(handle));
            }
        }
    }));
}

/// Return the thread-local error message from the last failed call on this thread, or null.
/// Pointer remains valid until the next `chibi_tts_*` call on the same thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn chibi_tts_last_error() -> *const c_char {
    LAST_ERROR.with(|slot| match slot.borrow().as_ref() {
        Some(cstr) => cstr.as_ptr(),
        None => ptr::null(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn null_arguments_return_errors_and_populate_last_error() {
        unsafe {
            let mut err: *mut c_char = ptr::null_mut();
            let handle = chibi_tts_create(ptr::null(), ptr::null(), ptr::null(), &mut err);
            assert!(handle.is_null());
            assert!(!err.is_null());
            let err_str = CStr::from_ptr(err).to_str().unwrap();
            assert!(err_str.contains("tts_gguf_path"));
            let last = chibi_tts_last_error();
            assert!(!last.is_null());
            assert_eq!(CStr::from_ptr(last).to_str().unwrap(), err_str);
            chibi_tts_free_string(err);

            assert_eq!(chibi_tts_sample_rate(ptr::null()), 0);
            assert!(chibi_tts_voices_csv(ptr::null()).is_null());

            let mut buf: *mut u8 = ptr::null_mut();
            let mut len: usize = 0;
            let text = CString::new("こんにちは").unwrap();
            let rc = chibi_tts_synthesize_wav(
                ptr::null(),
                text.as_ptr(),
                ptr::null(),
                1.0,
                0.0,
                0,
                &mut buf,
                &mut len,
                &mut err,
            );
            assert_eq!(rc, ErrorCode::InvalidArgument as i32);
            assert!(buf.is_null());
            assert_eq!(len, 0);
            assert!(!err.is_null());
            chibi_tts_free_string(err);

            chibi_tts_free_buffer(ptr::null_mut(), 0);
            chibi_tts_free_string(ptr::null_mut());
            chibi_tts_destroy(ptr::null_mut());

            let mut timings: *mut c_char = ptr::null_mut();
            let rc_ts = chibi_tts_synthesize_wav_with_timestamps(
                ptr::null(),
                text.as_ptr(),
                ptr::null(),
                1.0,
                0.0,
                0,
                &mut buf,
                &mut len,
                &mut timings,
                &mut err,
            );
            assert_eq!(rc_ts, ErrorCode::InvalidArgument as i32);
            assert!(buf.is_null());
            assert_eq!(len, 0);
            assert!(timings.is_null());
            assert!(!err.is_null());
            chibi_tts_free_string(err);

            let syms_json = CString::new(r#"["<bos>","a","<eos>"]"#).unwrap();
            let pitch = [0u8, 1, 0];
            let rc_l1 = chibi_tts_synthesize_layer1_with_timestamps(
                ptr::null(),
                syms_json.as_ptr(),
                pitch.as_ptr(),
                pitch.len(),
                ptr::null(),
                ptr::null(),
                1.0,
                0.0,
                0,
                &mut buf,
                &mut len,
                &mut timings,
                &mut err,
            );
            assert_eq!(rc_l1, ErrorCode::InvalidArgument as i32);
            assert!(buf.is_null());
            assert_eq!(len, 0);
            assert!(timings.is_null());
            assert!(!err.is_null());
            chibi_tts_free_string(err);

            let zh_handle = chibi_tts_create_mandarin(ptr::null(), ptr::null(), &mut err);
            assert!(zh_handle.is_null());
            assert!(!err.is_null());
            assert!(CStr::from_ptr(err).to_str().unwrap().contains("tts_gguf_path"));
            chibi_tts_free_string(err);

            let zh_text = CString::new("你好世界").unwrap();
            let rc_zh_wav = chibi_tts_synthesize_mandarin_wav(
                ptr::null(),
                zh_text.as_ptr(),
                ptr::null(),
                1.0,
                0.0,
                0,
                &mut buf,
                &mut len,
                &mut err,
            );
            assert_eq!(rc_zh_wav, ErrorCode::InvalidArgument as i32);
            assert!(buf.is_null());
            assert_eq!(len, 0);
            assert!(!err.is_null());
            chibi_tts_free_string(err);

            let rc_zh_ts = chibi_tts_synthesize_mandarin_with_timestamps(
                ptr::null(),
                zh_text.as_ptr(),
                ptr::null(),
                1.0,
                0.0,
                0,
                &mut buf,
                &mut len,
                &mut timings,
                &mut err,
            );
            assert_eq!(rc_zh_ts, ErrorCode::InvalidArgument as i32);
            assert!(buf.is_null());
            assert_eq!(len, 0);
            assert!(timings.is_null());
            assert!(!err.is_null());
            chibi_tts_free_string(err);
        }
    }
}
