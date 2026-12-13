package ai.vuilabs.luna.community

import ai.vuilabs.luna.community.ui.LunaCommunityController
import ai.vuilabs.luna.community.ui.LunaCommunityScreen
import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.core.content.ContextCompat

class MainActivity : ComponentActivity() {
    private lateinit var controller: LunaCommunityController

    private val recordAudioLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            controller.start(sample = false)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        controller = LunaCommunityController(applicationContext)
        setContent {
            MaterialTheme {
                LunaCommunityScreen(
                    controller = controller,
                    onStartLiveMic = { ensureMicAndStart() },
                )
            }
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        controller.destroy()
    }

    private fun ensureMicAndStart() {
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            controller.start(sample = false)
        } else {
            recordAudioLauncher.launch(Manifest.permission.RECORD_AUDIO)
        }
    }
}
