package com.follow.clashx

import java.io.ByteArrayOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateDownloadTest {
    @Test
    fun `the staged APK must match the manifest digest when supplied`() {
        val apk = "abc".toByteArray()
        val sha256 = "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD"
        val staged = ByteArrayOutputStream()

        assertTrue(copyUpdateApk(apk.inputStream(), staged, sha256))
        assertArrayEquals(apk, staged.toByteArray())
        assertFalse(copyUpdateApk("tampered".byteInputStream(), ByteArrayOutputStream(), sha256))
        assertTrue(copyUpdateApk(apk.inputStream(), ByteArrayOutputStream(), null))
    }
}
