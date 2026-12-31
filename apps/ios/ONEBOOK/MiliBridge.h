#ifndef MILI_BRIDGE_H
#define MILI_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 创建引擎池（dir 为存放 GGUF 权重的目录）；失败返回 NULL
void *mili_pool_new(const char *dir);

/// 合成一段文本：成功返回 0 并写出 WAV 缓冲区（需 mili_free_buffer 释放）；失败返回非 0
int32_t mili_pool_speak(void *pool, const char *voice, const char *text, float speed,
                        uint8_t **out_ptr, size_t *out_len);

void mili_free_buffer(uint8_t *ptr, size_t len);

void mili_pool_free(void *pool);

#ifdef __cplusplus
}
#endif

#endif
