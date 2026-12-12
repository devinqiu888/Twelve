@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)

package com.example.twelve

import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics

class TwelveApp : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Shares outlive the chooser so that its recipient can finish reading.
        val expiry = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        for (name in listOf("shared-originals", "view-originals")) {
            java.io.File(cacheDir, name).listFiles()?.filter { it.lastModified() < expiry }?.forEach { it.deleteRecursively() }
        }
        enableEdgeToEdge()
        val library = androidx.lifecycle.ViewModelProvider(this)[AlbumLibrary::class.java]
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                launch { refreshOfficialIcon() }
                library.purgeCacheIfRequested()
                library.syncForeground()
            }
        }
        if (savedInstanceState == null && intent.action == android.content.Intent.ACTION_VIEW) {
            intent.data?.let(library::receiveLink)
        }
        setContent { TwelveTheme {
            AlbumNavigator(library)
            if (library.scanning) AlbumConnectionScanner({ library.scanning = false }, library::receiveScannedLink)
            library.incoming?.let { link ->
                AlertDialog(onDismissRequest = { if (!library.busy) library.dismissLink() },
                    title = { Text(if (link.invitation == null) L10n.text(R.string.ui_connect_to_album_service) else L10n.text(R.string.ui_open_album_invitation)) },
                    text = { Column {
                        Text(if (link.api == AlbumServer.official) L10n.text(R.string.ui_twelve_official_service) else link.api)
                        if (library.notice.isNotBlank()) Text(library.notice)
                    } },
                    confirmButton = { TextButton(library::confirmLink, enabled = !library.busy) { Text(L10n.text(R.string.ui_continue)) } },
                    dismissButton = { TextButton(library::dismissLink, enabled = !library.busy) { Text(L10n.text(R.string.ui_cancel)) } })
            }
        } }
    }

    private suspend fun refreshOfficialIcon() {
        try {
            val icon = withContext(Dispatchers.IO) {
                JSONObject(AlbumHTTP.json(AlbumServer.official + "/app-icon", limit = 1024, expectedStatus = 200)).getString("icon")
            }
            val names = listOf("Cat", "Classic", "Newyear", "Springfestival", "Valentine", "Qingming", "Labourday", "Dragonboat", "Qixi", "Nationalday", "Wintersolstice", "Christmas", "Birthday", "Redbull")
            val aliases = names.associate { it.lowercase() to ComponentName(this, "com.example.twelve.${it}Launcher") }
            val target = aliases[icon] ?: return
            val cat = aliases.getValue("cat")
            fun enabled(alias: ComponentName): Boolean = when (packageManager.getComponentEnabledSetting(alias)) {
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> alias == cat
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                else -> false
            }
            val previous = aliases.values.filter { it != target && enabled(it) }
            if (enabled(target) && previous.isEmpty()) return
            val enable = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            val disable = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            val flags = PackageManager.DONT_KILL_APP
            if (Build.VERSION.SDK_INT >= 33) {
                packageManager.setComponentEnabledSettings(listOf(
                    PackageManager.ComponentEnabledSetting(target, enable, flags)
                ) + previous.map { PackageManager.ComponentEnabledSetting(it, disable, flags) })
            } else {
                // Enable first so a process interruption always leaves a launcher entry.
                packageManager.setComponentEnabledSetting(target, enable, flags)
                previous.forEach { packageManager.setComponentEnabledSetting(it, disable, flags) }
            }
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            // Keep the installed icon and retry on the next foreground transition.
        }
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == android.content.Intent.ACTION_VIEW) intent.data?.let {
            androidx.lifecycle.ViewModelProvider(this)[AlbumLibrary::class.java].receiveLink(it)
        }
    }
}

@Composable
private fun TwelveTheme(content: @Composable () -> Unit) {
    val base = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()
    val paper = colorResource(R.color.album_paper)
    val panel = colorResource(R.color.album_panel)
    val low = colorResource(R.color.album_surface_low)
    val high = colorResource(R.color.album_surface_high)
    val ink = colorResource(R.color.album_ink)
    val muted = colorResource(R.color.album_muted)
    val accent = colorResource(R.color.album_accent)
    val onAccent = colorResource(R.color.album_on_accent)
    val tonal = colorResource(R.color.album_tonal)
    val onTonal = colorResource(R.color.album_on_tonal)
    val scheme = base.copy(
        primary = accent, onPrimary = onAccent, primaryContainer = tonal, onPrimaryContainer = onTonal,
        secondary = colorResource(R.color.album_secondary), onSecondary = colorResource(R.color.album_on_secondary),
        secondaryContainer = colorResource(R.color.album_secondary_container),
        onSecondaryContainer = colorResource(R.color.album_on_secondary_container),
        tertiary = colorResource(R.color.album_tertiary), onTertiary = colorResource(R.color.album_on_tertiary),
        tertiaryContainer = colorResource(R.color.album_tertiary_container),
        onTertiaryContainer = colorResource(R.color.album_on_tertiary_container),
        background = paper, onBackground = ink, surface = paper, onSurface = ink,
        surfaceContainerLowest = paper, surfaceContainerLow = low, surfaceContainer = panel,
        surfaceContainerHigh = high, surfaceContainerHighest = high, surfaceVariant = high, onSurfaceVariant = muted,
        surfaceDim = low, surfaceBright = panel, surfaceTint = accent,
        outline = colorResource(R.color.album_outline), outlineVariant = high,
        inverseSurface = ink, inverseOnSurface = paper, inversePrimary = onAccent,
        error = colorResource(R.color.album_error), onError = colorResource(R.color.album_on_error),
        errorContainer = colorResource(R.color.album_error_panel), onErrorContainer = colorResource(R.color.album_error)
    )
    MaterialExpressiveTheme(
        colorScheme = scheme,
        motionScheme = MotionScheme.expressive(),
        shapes = twelveShapes,
    ) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background, content = content)
    }
}

private val twelveShapes = Shapes(
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(18.dp),
    large = RoundedCornerShape(24.dp),
    extraLarge = RoundedCornerShape(32.dp)
)

@Composable
internal fun AlbumPageTitle(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.semantics { heading() }, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.headlineLarge)
}

@Composable
internal fun AlbumSectionTitle(text: String) {
    Text(text, Modifier.semantics { heading() }, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.titleSmall)
}

@Composable
internal fun AlbumGroup(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceContainer) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable
internal fun AlbumDataRow(label: String, value: String) {
    val labelStyle = MaterialTheme.typography.bodyMedium
    val labelColor = MaterialTheme.colorScheme.onSurfaceVariant
    val valueStyle = MaterialTheme.typography.bodyLarge
    BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical = 4.dp).semantics(mergeDescendants = true) {}) {
        if (maxWidth < 300.dp || LocalDensity.current.fontScale >= 1.3f) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(label, style = labelStyle, color = labelColor)
                Text(value, style = valueStyle)
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Top) {
                Text(label, Modifier.weight(1f), style = labelStyle, color = labelColor)
                Text(value, Modifier.weight(1f), style = valueStyle,
                    textAlign = androidx.compose.ui.text.style.TextAlign.End)
            }
        }
    }
}

@Composable
internal fun AlbumNotice(text: String, error: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        color = if (error) colors.errorContainer else colors.surfaceContainer,
        contentColor = if (error) colors.onErrorContainer else colors.onSurface
    ) {
        Text(text, Modifier.padding(12.dp).semantics { liveRegion = LiveRegionMode.Polite },
            style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun AlbumNavigator(library: AlbumLibrary) {
    var page by rememberSaveable { mutableStateOf("home") }
    if (library.showingOfficialAdmission) {
        OfficialDeviceAdmissionPage(library)
        return
    }
    val back = { page = "home" }
    if (library.instance != null && page == "home") {
        BackHandler(enabled = library.stage != "albums" || library.busy) { library.back() }
        MemberHome(library)
        return
    }
    BackHandler(page != "home", onBack = back)
    val states = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
    val welcome = page == "home"
    Scaffold(containerColor = if (welcome) colorResource(R.color.album_welcome) else MaterialTheme.colorScheme.background) { insets ->
        Box(Modifier.fillMaxSize().padding(insets).consumeWindowInsets(insets).imePadding(), contentAlignment = Alignment.TopCenter) {
            states.SaveableStateProvider(page) {
                if (welcome) {
                    AlbumStartView(library.busy, library.notice, library.pendingInvitation != null || library.officialInvitationPending,
                        library::openOfficialEntry, { library.scanning = true }) {
                        library.cancelOfficialDiscovery()
                        states.removeState("manual")
                        page = "manual"
                    }
                } else {
                    Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            AlbumAction(Icons.AutoMirrored.Rounded.ArrowBack, L10n.text(R.string.ui_back_to_home), true, action = back)
                            Text(L10n.text(R.string.ui_album_service), Modifier.weight(1f),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.width(48.dp))
                        }
                        Button({ library.scanning = true }, enabled = !library.busy,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.surfaceContainer,
                                contentColor = MaterialTheme.colorScheme.primary)) {
                            Icon(Icons.Rounded.QrCodeScanner, null)
                            Spacer(Modifier.width(8.dp))
                            Text(L10n.text(R.string.ui_scan_to_connect))
                        }
                        AlbumServerSettingsView(library.serviceHistory, library.busy) {
                            page = "home"
                            library.selectService(it)
                        }
                    }
                }
            }
        }
    }
}
