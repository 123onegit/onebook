pub mod engine;
pub mod ffi;
pub mod frontend;
pub mod wav;

pub use engine::{
    ChibiEngine, EngineError, ErrorCode, Layer1Span, SynthesisOutput, SynthesisParams, TimingSpan,
};
pub use ffi::{
    ChibiTtsHandle, chibi_tts_create, chibi_tts_create_mandarin, chibi_tts_destroy,
    chibi_tts_free_buffer, chibi_tts_free_string, chibi_tts_last_error, chibi_tts_sample_rate,
    chibi_tts_synthesize_layer1_wav, chibi_tts_synthesize_layer1_with_timestamps,
    chibi_tts_synthesize_mandarin_wav, chibi_tts_synthesize_mandarin_with_timestamps,
    chibi_tts_synthesize_wav, chibi_tts_synthesize_wav_with_timestamps, chibi_tts_voices_csv,
};
