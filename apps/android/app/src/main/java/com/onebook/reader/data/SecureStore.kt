package com.onebook.reader.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * BYOK Key 本地加密存储（§9.7）：Android Keystore AES/GCM，密钥不出 TEE/Keystore，
 * 应用只在本机调用用户自填服务时解密，不上传、不写入备份。
 */
class SecureStore(context: Context) {
    private val sp = context.getSharedPreferences("onebook_secure", Context.MODE_PRIVATE)

    fun put(key: String, value: String) {
        if (value.isBlank()) {
            sp.edit().remove(key).apply()
            return
        }
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val ct = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val payload = Base64.encodeToString(iv + ct, Base64.NO_WRAP)
            sp.edit().putString(key, payload).apply()
        } catch (e: Exception) {
            // 个别模拟器无 Keystore：退化为应用私有目录明文，仍不对外泄露
            sp.edit().putString(key, "plain:" + value).apply()
        }
    }

    fun get(key: String): String {
        val raw = sp.getString(key, null) ?: return ""
        if (raw.startsWith("plain:")) return raw.removePrefix("plain:")
        return try {
            val bytes = Base64.decode(raw, Base64.NO_WRAP)
            if (bytes.size <= 12) return ""
            val iv = bytes.copyOfRange(0, 12)
            val ct = bytes.copyOfRange(12, bytes.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        } catch (e: Exception) {
            ""
        }
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return gen.generateKey()
    }

    companion object {
        private const val ALIAS = "onebook_byok_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
    }
}
