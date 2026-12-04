package local.deyli.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONObject
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import java.util.UUID
import javax.security.auth.x500.X500Principal

/**
 * Device identity: a stable random id, a P-256 key in the Android Keystore (never leaves the device) with a
 * self-signed certificate, and a random two-word name and emoji the user can change. Fingerprint = SHA-256 of the DER.
 */
class DeviceIdentity(
    val id: String,
    var name: String,
    var emoji: String,
    val certificate: X509Certificate,
    val privateKey: PrivateKey,
) {
    val fingerprint: String = DeyliProtocol.certFingerprint(certificate.encoded)

    companion object {
        private const val ALIAS = "deyli-identity"

        fun load(context: Context): DeviceIdentity {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val meta = Store.readJson(context, "identity.json")
            // The id and the key belong together: a new key with an old id would look like an impostor to paired devices.
            if (!store.containsAlias(ALIAS) || meta == null) {
                if (store.containsAlias(ALIAS)) store.deleteEntry(ALIAS)
                generateKey()
                val (name, emoji) = DeyliProtocol.randomName()
                Store.writeJson(context, "identity.json", JSONObject().put("id", UUID.randomUUID().toString()).put("name", name).put("emoji", emoji).put("createdAt", System.currentTimeMillis()))
            }
            val saved = Store.readJson(context, "identity.json")!!
            val certificate = store.getCertificate(ALIAS) as X509Certificate
            val key = store.getKey(ALIAS, null) as PrivateKey
            return DeviceIdentity(saved.getString("id"), saved.getString("name"), saved.getString("emoji"), certificate, key)
        }

        private fun generateKey() {
            val now = System.currentTimeMillis()
            val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                // TLS signs with SHA-256 (TLS 1.3 ecdsa_secp256r1_sha256); NONE lets the TLS stack hash for itself.
                .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                .setCertificateSubject(X500Principal("CN=deyli"))
                .setCertificateSerialNumber(BigInteger(63, SecureRandom()).add(BigInteger.ONE))
                .setCertificateNotBefore(Date(now - 86_400_000L))
                .setCertificateNotAfter(Date(now + 20L * 365 * 86_400_000L))
                .build()
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply { initialize(spec) }.generateKeyPair()
        }
    }

    fun save(context: Context) {
        val saved = Store.readJson(context, "identity.json") ?: JSONObject()
        Store.writeJson(context, "identity.json", saved.put("id", id).put("name", name).put("emoji", emoji))
    }
}
