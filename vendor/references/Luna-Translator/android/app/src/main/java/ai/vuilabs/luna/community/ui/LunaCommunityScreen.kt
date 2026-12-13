package ai.vuilabs.luna.community.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import java.util.Locale

private val LunaEmerald = Color(0xFF2F8F6B)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LunaCommunityScreen(
    controller: LunaCommunityController,
    onStartLiveMic: () -> Unit,
) {
    val state by controller.state.collectAsState()

    Scaffold(
        topBar = {
            Surface(tonalElevation = 2.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column {
                        Text(
                            text = "Luna Translator",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = "Android Community · Self-Hosted",
                            style = MaterialTheme.typography.labelSmall,
                            color = LunaEmerald,
                        )
                    }
                    if (state.phase != WorkspacePhase.DISCONNECTED && state.phase != WorkspacePhase.CONNECTING) {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            TextButton(onClick = controller::toggleMute) {
                                Text(if (state.muted) "Unmute" else "Mute")
                            }
                            TextButton(
                                onClick = controller::disconnect,
                                enabled = !state.busy,
                            ) {
                                Text("Disconnect")
                            }
                        }
                    }
                }
            }
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(16.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (state.phase == WorkspacePhase.DISCONNECTED || state.phase == WorkspacePhase.CONNECTING) {
                Text(
                    text = "Connect Self-Hosted Workspace",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    text = "Use http://10.0.2.2:8088 on Android Emulator (pointing to host ./start.sh) or your HTTPS workspace address on a physical device.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = state.address,
                    onValueChange = controller::setAddress,
                    label = { Text("Workspace URL") },
                    singleLine = true,
                    enabled = state.phase == WorkspacePhase.DISCONNECTED,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = state.password,
                    onValueChange = controller::setPassword,
                    label = { Text("Workspace Password (ADMIN_PASSWORD)") },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true,
                    enabled = state.phase == WorkspacePhase.DISCONNECTED,
                    modifier = Modifier.fillMaxWidth(),
                )
                state.error?.let { err ->
                    Text(err, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }
                Button(
                    onClick = controller::connect,
                    enabled = state.phase == WorkspacePhase.DISCONNECTED && state.address.isNotBlank(),
                    colors = ButtonDefaults.buttonColors(containerColor = LunaEmerald),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(if (state.phase == WorkspacePhase.CONNECTING) "Connecting…" else "Connect")
                }
            } else {
                val config = state.config
                if (config != null) {
                    Text("Provider", style = MaterialTheme.typography.labelMedium)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        config.readyProviders.forEach { provider ->
                            FilterChip(
                                selected = state.provider == provider.id,
                                onClick = { if (!state.busy) controller.setProvider(provider.id) },
                                enabled = !state.busy,
                                label = { Text(provider.label) },
                            )
                        }
                    }

                    Text("Source Language", style = MaterialTheme.typography.labelMedium)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        config.consumerSourceLanguages.forEach { code ->
                            FilterChip(
                                selected = state.source == code,
                                onClick = { if (!state.busy) controller.setSource(code) },
                                enabled = !state.busy,
                                label = { Text(languageLabel(code)) },
                            )
                        }
                    }

                    Text("Target Language", style = MaterialTheme.typography.labelMedium)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        config.consumerTargetLanguages.filter { it != state.source }.forEach { code ->
                            FilterChip(
                                selected = state.target == code,
                                onClick = { if (!state.busy) controller.setTarget(code) },
                                enabled = !state.busy,
                                label = { Text(languageLabel(code)) },
                            )
                        }
                    }
                }

                state.error?.let { err ->
                    Text(err, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }

                Card(
                    modifier = Modifier.fillMaxWidth(),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.45f)),
                ) {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text("ORIGINAL", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(
                            text = state.captions.original.ifEmpty { "Start live microphone interpreting or run the simulation sample." },
                            style = MaterialTheme.typography.bodyMedium,
                        )
                        HorizontalDivider()
                        Text("TRANSLATION", style = MaterialTheme.typography.labelSmall, color = LunaEmerald)
                        Text(
                            text = state.captions.translation.ifEmpty { "Translated captions and audio will appear here." },
                            style = MaterialTheme.typography.titleMedium,
                            color = if (state.captions.translation.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant else LunaEmerald,
                            fontWeight = FontWeight.Medium,
                        )
                        if (state.captions.receivedAudioChunks > 0) {
                            Text(
                                text = "Audio chunks received: ${state.captions.receivedAudioChunks}${if (state.muted) " (muted)" else ""}",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(4.dp))

                if (state.busy) {
                    Button(
                        onClick = {
                            if (state.phase == WorkspacePhase.STREAMING && !state.runningSample) {
                                controller.stop()
                            } else {
                                controller.cancel()
                            }
                        },
                        enabled = state.phase != WorkspacePhase.FINISHING,
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(if (state.phase == WorkspacePhase.FINISHING) "Finishing…" else "Stop Interpreting")
                    }
                } else {
                    Button(
                        onClick = onStartLiveMic,
                        enabled = state.canStart,
                        colors = ButtonDefaults.buttonColors(containerColor = LunaEmerald),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("Start Microphone")
                    }
                    if (state.provider == "demo") {
                        OutlinedButton(
                            onClick = { controller.start(sample = true) },
                            enabled = state.canStart,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text("Run Simulation Sample")
                        }
                    }
                }
            }
        }
    }
}

private fun languageLabel(code: String): String {
    val locale = Locale.forLanguageTag(code)
    val display = locale.getDisplayLanguage(Locale.getDefault())
    return if (display.isNotBlank()) display else code
}
