package local.deyli.app

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

/** The same shared vectors the Node (test/protocol.test.js) and Swift (ProtocolTests.swift) tests use. */
class ProtocolTest {
    private val vectors: JSONObject by lazy {
        val file = listOf("../../protocol/vectors.json", "../protocol/vectors.json", "protocol/vectors.json").map(::File).first { it.exists() }
        JSONObject(file.readText())
    }

    @Test fun chunkSizeMatchesVectors() = assertEquals(vectors.getLong("chunkSize"), DeyliProtocol.CHUNK_SIZE)

    @Test fun commitmentsAndCodesMatchVectors() {
        val cases = vectors.getJSONArray("code")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            assertEquals(c.getString("commitment"), DeyliProtocol.commitment(c.getString("senderSecret")))
            assertEquals(c.getString("code"), DeyliProtocol.comparisonCode(c.getString("senderSecret"), c.getString("receiverSecret"), c.getString("senderFingerprint"), c.getString("receiverFingerprint")))
            val proof = DeyliProtocol.qrProof(c.getString("senderSecret"), c.getString("receiverSecret"), c.getString("senderFingerprint"), c.getString("receiverFingerprint"))
            assertEquals(c.getString("qrProof"), proof)
            assertEquals("0123456789abcdef" to proof, DeyliProtocol.parseQrPayload(DeyliProtocol.qrPayload("0123456789abcdef", proof)))
        }
    }

    @Test fun qrPayloadsAreParsedStrictly() {
        val proof = "a".repeat(64)
        assertEquals("0123456789abcdef" to proof, DeyliProtocol.parseQrPayload("  fileer-verify:1:0123456789ABCDEF:${proof.uppercase()}\n"))
        assertEquals(null, DeyliProtocol.parseQrPayload("hello"))
        assertEquals(null, DeyliProtocol.parseQrPayload("fileer-verify:2:0123456789abcdef:$proof"))
        assertEquals(null, DeyliProtocol.parseQrPayload("fileer-verify:1:0123456789abcdef:${proof.drop(1)}"))
        assertEquals(null, DeyliProtocol.parseQrPayload("fileer-verify:1:short:$proof"))
    }

    @Test fun codeChangesWhenAFingerprintChanges() {
        val c = vectors.getJSONArray("code").getJSONObject(0)
        val base = DeyliProtocol.comparisonCode(c.getString("senderSecret"), c.getString("receiverSecret"), c.getString("senderFingerprint"), c.getString("receiverFingerprint"))
        val other = DeyliProtocol.comparisonCode(c.getString("senderSecret"), c.getString("receiverSecret"), "c".repeat(64), c.getString("receiverFingerprint"))
        assertNotEquals(base, other)
    }

    @Test fun offeredPathsAreSanitised() {
        val cases = vectors.getJSONArray("paths")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val expected = c.getJSONArray("segments").let { a -> List(a.length()) { a.getString(it) } }
            assertEquals("input ${c.getString("input")}", expected, DeyliProtocol.safeSegments(c.getString("input")))
        }
    }

    @Test fun chunkRangesCoverTheFile() {
        for (size in listOf(0L, 1L, DeyliProtocol.CHUNK_SIZE - 1, DeyliProtocol.CHUNK_SIZE, DeyliProtocol.CHUNK_SIZE * 3 + 5)) {
            var total = 0L
            for (i in 0 until DeyliProtocol.chunkCount(size)) total += DeyliProtocol.chunkLength(size, i)
            assertEquals(size, total)
        }
    }

    @Test fun senderWaitFollowsTheReceiversCodeTimer() {
        assertEquals(600_000L, DeyliProtocol.answerWait(null)) // older receiver
        assertEquals(Long.MAX_VALUE, DeyliProtocol.answerWait(0)) // no timer
        assertEquals(150_000L, DeyliProtocol.answerWait(120_000))
        assertEquals(930_000L, DeyliProtocol.answerWait(900_000))
        assertEquals(930_000L, DeyliProtocol.answerWait(Long.MAX_VALUE)) // capped at the longest choice
        assertEquals(600_000L, DeyliProtocol.answerWait(-1))
    }

    @Test fun platformsAreNormalised() {
        assertEquals("windows", DeyliProtocol.normalizePlatform("win32"))
        assertEquals("macos", DeyliProtocol.normalizePlatform("darwin"))
        assertEquals("android", DeyliProtocol.normalizePlatform("Android"))
        assertEquals("", DeyliProtocol.normalizePlatform(null))
    }
}
