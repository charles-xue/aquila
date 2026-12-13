package ai.vuilabs.luna.community.net

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class CommunityProtocolTest {
    @Test
    fun endpointValidatorAllowsLocalLoopbackAndEmulatorHostAndRemoteHttps() {
        assertEquals("http://localhost:8088", CommunityEndpointValidator.validate("http://localhost:8088/").toString())
        assertEquals("http://127.0.0.1:8088", CommunityEndpointValidator.validate("http://127.0.0.1:8088").toString())
        assertEquals("http://10.0.2.2:8088", CommunityEndpointValidator.validate("http://10.0.2.2:8088").toString())
        assertEquals("https://translate.example.com", CommunityEndpointValidator.validate("https://translate.example.com").toString())
    }

    @Test
    fun endpointValidatorRejectsRemoteHttpAndUserInfoAndQuery() {
        val withUserInfo = "https://" + "demoUser" + ":" + "demoPass" + "@translate.example.com"
        assertThrows(CommunityException.InvalidAddress::class.java) {
            CommunityEndpointValidator.validate("http://translate.example.com")
        }
        assertThrows(CommunityException.InvalidAddress::class.java) {
            CommunityEndpointValidator.validate(withUserInfo)
        }
        assertThrows(CommunityException.InvalidAddress::class.java) {
            CommunityEndpointValidator.validate("https://translate.example.com?token=1")
        }
        assertThrows(CommunityException.InvalidAddress::class.java) {
            CommunityEndpointValidator.validate("ftp://localhost:8088")
        }
    }

    @Test
    fun webSocketUrlMatchesScheme() {
        val local = CommunityEndpointValidator.validate("http://10.0.2.2:8088")
        assertEquals("ws://10.0.2.2:8088/ws/translate", CommunityEndpointValidator.webSocketUrl(local))

        val remote = CommunityEndpointValidator.validate("https://translate.example.com/luna")
        assertEquals("wss://translate.example.com/luna/ws/translate", CommunityEndpointValidator.webSocketUrl(remote))
    }

    @Test
    fun parsesConfigAndSelectsPreferredProviderAndLanguages() {
        val raw = """
            {
              "community": true,
              "eventSchemaVersion": 1,
              "defaultProvider": "openai",
              "providers": [
                {"id": "demo", "ready": true},
                {"id": "openai", "ready": true},
                {"id": "luna", "ready": false}
              ],
              "consumerSourceLanguages": ["zh", "en"],
              "consumerTargetLanguages": ["zh", "en", "ja"]
            }
        """.trimIndent()
        @Suppress("UNCHECKED_CAST")
        val map = MiniJson.parse(raw) as Map<String, Any?>
        val config = CommunityApiClient.parseWorkspaceConfig(map)
        assertTrue(config.community)
        assertEquals("openai", config.preferredProviderId())
        assertEquals("OpenAI Realtime", config.providers[1].label)
        assertEquals("zh" to "en", config.initialLanguagePair())
    }

    @Test
    fun captionStateAppliesTranscriptAudioAndFinishEvents() {
        var state = CaptionState()
        state = state.apply(StreamEvent(type = "source_update", text = "你好")).first
        state = state.apply(StreamEvent(type = "translation_delta", text = "Hello")).first
        state = state.apply(StreamEvent(type = "translation_delta", text = " world")).first
        assertEquals("你好", state.original)
        assertEquals("Hello world", state.translation)

        val pcm = byteArrayOf(1, 2, 3, 4)
        val b64 = Base64.getEncoder().encodeToString(pcm)
        assertThrows(CommunityException.InvalidResponse::class.java) {
            state.apply(StreamEvent(type = "audio", audioBase64 = b64))
        }

        state = state.apply(StreamEvent(type = "audio_config", sampleRate = 24000)).first
        val (afterAudio, audioEffect) = state.apply(StreamEvent(type = "audio", audioBase64 = b64))
        assertEquals(1, afterAudio.receivedAudioChunks)
        assertTrue(audioEffect is CaptionEffect.PlayAudio)
        val play = audioEffect as CaptionEffect.PlayAudio
        assertEquals(24000, play.sampleRate)
        assertArrayEquals(pcm, play.pcm16)

        val (_, doneEffect) = afterAudio.apply(StreamEvent(type = "state", state = "finished"))
        assertEquals(CaptionEffect.Finished, doneEffect)
    }
}
