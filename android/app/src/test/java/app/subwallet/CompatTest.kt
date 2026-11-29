package app.subwallet

import app.subwallet.core.Billing
import app.subwallet.core.BillingCycle
import app.subwallet.core.Hex
import app.subwallet.core.ServerConfig
import app.subwallet.core.SyncCrypto
import app.subwallet.core.SyncDTO
import app.subwallet.core.json
import app.subwallet.core.syncSignature
import app.subwallet.core.toDTO
import app.subwallet.core.toSub
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import java.time.LocalDate
import java.util.Base64

/** Checks that the Android app reads and writes exactly what the iOS app does. */
class CompatTest {
    private val key = "SW-ABCDE-FGHJK-MNPQR-STUVW-XYZ23"

    @Test fun keyDerivationMatchesCryptoKit() {
        val cfg = ServerConfig("http://x", "t", key)
        assertEquals("4fe273a3ff43ad2185701f2aa7b9aed3677e766813ab9ef5da96ca9a7976cb71", cfg.symmetricKey.joinToString("") { "%02x".format(it) })
        assertEquals("ec3f984c14751631fa163943ccd93a18", cfg.vault)
    }

    @Test fun opensWhatIOSWrote() {
        val cfg = ServerConfig("http://x", "t", key)
        val plain = SyncCrypto.open(Base64.getDecoder().decode(BLOB), cfg.symmetricKey)
        assertNotNull(plain)
        val f = json.decodeFromString(SyncDTO.serializer(), plain!!.decodeToString())
        assertEquals(1, f.subscriptions.size)
        val s = f.subscriptions[0].toSub()
        assertEquals("QQ音乐", s.name)
        assertEquals(BillingCycle.MONTH, s.cycle)
        assertEquals("E621E1F8-C36C-495A-93FC-0C247A3E6E5F", s.id)
        // round trip keeps the iOS date format (no fractional seconds)
        val back = s.toDTO()
        assertEquals("2026-11-28T08:20:00Z", back.updatedAt)
        assertEquals("2026-11-28T08:00:00Z", back.createdAt)
        assertEquals(syncSignature(f.subscriptions, f.deleted), syncSignature(listOf(back), f.deleted))
    }

    @Test fun sealRoundTrip() {
        val k = ServerConfig("http://x", "t", key).symmetricKey
        val sealed = SyncCrypto.seal("hello".toByteArray(), k)
        assertEquals(12 + 5 + 16, sealed.size)
        assertEquals("hello", SyncCrypto.open(sealed, k)!!.decodeToString())
        println("SEALED " + Base64.getEncoder().encodeToString(sealed))
    }

    @Test fun normalizesKeys() {
        assertEquals(key, ServerConfig.normalizeKey("sw abcde fghjk mnpqr stuvw xyz23"))
        assertEquals(key, ServerConfig.normalizeKey("ABCDEFGHJKMNPQRSTUVWXYZ23"))
        assertEquals(null, ServerConfig.normalizeKey("SW-ABC"))
    }

    @Test fun monthEndDatesDoNotDrift() {
        val a = LocalDate.of(2027, 1, 31)
        val dates = Billing.upcoming(a, BillingCycle.MONTH, 4, LocalDate.of(2027, 1, 1))
        assertEquals(listOf(LocalDate.of(2027, 1, 31), LocalDate.of(2027, 2, 28), LocalDate.of(2027, 3, 31), LocalDate.of(2027, 4, 30)), dates)
        assertEquals(LocalDate.of(2027, 2, 28), Billing.previous(a, BillingCycle.MONTH, LocalDate.of(2027, 3, 5)))
        assertEquals(LocalDate.of(2027, 3, 31), Billing.next(a, BillingCycle.MONTH, LocalDate.of(2027, 3, 1)))
    }

    @Test fun cardColorMatchesIOS() {
        // Soda Music's brand green darkens until white text is legible
        assertEquals("#1F1F21", Hex.cardColor("#000000"))
        println("qishui card " + Hex.cardColor("#34FF45"))
    }

    companion object {
        const val BLOB = "AK0xFoPiFlmSCRrxgGZp0faASi/qRLqY0R9jgZqO5pyu1CV6gKA7PP3IuxUoV8D78nAWls8pAIgUjpUqU366fPhJXlR1EcIgPIGxnkCTzqgIkEPF1FjQytQA4yT1fT233jllpQFzmTpOy+Eyo17f567nM8imiKojIozt/43Y7D2wL8XsmrFWUQ07GT7eexp9uUgpS41Kj3TXSQ17xE/4PkAy20EueiMLTUd0CiuzD2OIAgIpR7GPymVFlaB+g/yLrDA+uXtNy3o2Wh1dwQrEoLKyaWhlqmEbpssSMPrXzNtUf9NsVzq0S01KBUBZEG+B2dRwN3E58EWbFe7JCAgy56xcQWpSAUBvqPPRJ/QO+rtHOYjD7Rqw73Wl3VmunRdlC5Qe6LmmCG14Rk5UuXgXO+BL4ELtPt8ET2KfnkEcVSEns9Rix2EAd+7HZ6ONzHH5KhTViXxuCxpHOM4PYMCBWpGm9fLnUkSH9qbN99HDwRbMatwRjQEELAJ0xboehUJgQB603EAxXBVgbhkKy7lRe1fSfRVX0Hz/rzaQdCwDVhLO9ebWChTaeI3Eao/hspEyUAT09D3X0JSfOOOrQfYlKLn4m6eQBkjTKkHAXJmwK7gHVL/vYNMHHsqMUhQEVfLhv9Pwn6Q7sPxfseK4OxiIvLtso8JgOnFvINuyzXwwKam9uNeX+xSTyGBZMoe7rgmRS6RPJWdUkcSwX/S8K6nR2/6MUgxzY9dnDHw2l5YB1tI9xZ/+hol4478NzkzjeIQ4B0/eSGGud+v/HkJe4uOwwl1qoBTFH33+Pg6ztpNnXGdeWyb8ZmEth4z1XJuXxmG6cebdNKqoC1jnJ12w+dHGaJcxsQ3ifviJIIpViX8oYlNO9QG4FsY="
    }
}
