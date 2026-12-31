#ifndef CHIBI_TTS_FFI_H
#define CHIBI_TTS_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ChibiTtsHandle ChibiTtsHandle;

/* Error codes returned by synthesis functions. */
enum {
    CHIBI_TTS_OK = 0,
    CHIBI_TTS_ERR_INVALID_ARG = 1,
    CHIBI_TTS_ERR_IO_OR_MODEL = 2,
    CHIBI_TTS_ERR_SYNTHESIS = 3,
    CHIBI_TTS_ERR_PANIC = 4
};

/* yomi_gguf_path may be NULL for layer-1-only mode (e.g. zh-l1-1). */
ChibiTtsHandle* chibi_tts_create(
    const char* tts_gguf_path,
    const char* yomi_gguf_path,
    const char* words_tsv_path,
    char** err_out
);

/* Create a Mandarin engine (requires a zh-l1-1 TTS GGUF).
 * mili_yomi_zh_gguf_path may be NULL for rule-only Mandarin frontend. */
ChibiTtsHandle* chibi_tts_create_mandarin(
    const char* tts_gguf_path,
    const char* mili_yomi_zh_gguf_path,
    char** err_out
);

int32_t chibi_tts_synthesize_wav(
    const ChibiTtsHandle* handle,
    const char* text_utf8,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** err_out
);

int32_t chibi_tts_synthesize_mandarin_wav(
    const ChibiTtsHandle* handle,
    const char* text_utf8,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** err_out
);

/* Caller frees *out_buf with chibi_tts_free_buffer and *out_timings_json with chibi_tts_free_string. */
int32_t chibi_tts_synthesize_mandarin_with_timestamps(
    const ChibiTtsHandle* handle,
    const char* text_utf8,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** out_timings_json,
    char** err_out
);

int32_t chibi_tts_synthesize_layer1_wav(
    const ChibiTtsHandle* handle,
    const char* symbols_csv_utf8,
    const uint8_t* pitch_ptr,
    size_t symbol_count,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** err_out
);

/* Caller frees *out_buf with chibi_tts_free_buffer and *out_timings_json with chibi_tts_free_string. */
int32_t chibi_tts_synthesize_wav_with_timestamps(
    const ChibiTtsHandle* handle,
    const char* text_utf8,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** out_timings_json,
    char** err_out
);

/* symbols_json_utf8 is a JSON array of symbol_count strings; spans_json_utf8 may be NULL or empty.
 * Caller frees *out_buf with chibi_tts_free_buffer and *out_timings_json with chibi_tts_free_string. */
int32_t chibi_tts_synthesize_layer1_with_timestamps(
    const ChibiTtsHandle* handle,
    const char* symbols_json_utf8,
    const uint8_t* pitch_ptr,
    size_t symbol_count,
    const char* spans_json_utf8,
    const char* voice_utf8,
    float speed,
    float pitch_shift,
    uint32_t seed,
    uint8_t** out_buf,
    size_t* out_len,
    char** out_timings_json,
    char** err_out
);

int32_t chibi_tts_sample_rate(const ChibiTtsHandle* handle);

char* chibi_tts_voices_csv(const ChibiTtsHandle* handle);

void chibi_tts_free_buffer(uint8_t* buf, size_t len);

void chibi_tts_free_string(char* ptr);

void chibi_tts_destroy(ChibiTtsHandle* handle);

const char* chibi_tts_last_error(void);

#ifdef __cplusplus
}
#endif

#endif /* CHIBI_TTS_FFI_H */
