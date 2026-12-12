package com.example.twelve

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.Modifier
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.input.KeyboardType
import org.json.JSONObject

internal data class AlbumStorage(val quota: Int, val ceiling: Int, val photo: Int, val video: Int, val live: Int,
    val stored: Long, val reserved: Long) {
    constructor(doc: JSONObject): this(doc.getInt("quotaMiB"), doc.getInt("ceilingMiB"), doc.getInt("photoMiB"),
        doc.getInt("videoMiB"), doc.getInt("liveMiB"), doc.getLong("storedBytes"), doc.getLong("reservedBytes"))
}

@Composable internal fun LimitField(label: String, value: String, change: (String) -> Unit, enabled: Boolean) {
    OutlinedTextField(value, { if (it.length <= 10 && it.all(Char::isDigit)) change(it) }, label = { Text(label) },
        modifier = Modifier.fillMaxWidth(), enabled = enabled, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
}

@Composable internal fun AlbumStorageView(vm: AlbumLibrary, limits: AlbumStorage) {
    var quota by rememberSaveable(limits) { mutableStateOf(limits.quota.toString()) }
    var photo by rememberSaveable(limits) { mutableStateOf(limits.photo.toString()) }
    var video by rememberSaveable(limits) { mutableStateOf(limits.video.toString()) }
    var live by rememberSaveable(limits) { mutableStateOf(limits.live.toString()) }
    AlbumPageTitle(L10n.text(R.string.ui_storage_and_uploads))
    val ctx = androidx.compose.ui.platform.LocalContext.current
    fun size(bytes: Long) = android.text.format.Formatter.formatFileSize(ctx, bytes)
    AlbumSectionTitle(L10n.text(R.string.ui_storage_usage))
    AlbumDataRow(L10n.text(R.string.original_saved), size(limits.stored))
    AlbumDataRow(L10n.text(R.string.ui_reserved_for_uploads), size(limits.reserved))
    AlbumDataRow(L10n.text(R.string.ui_available), size((limits.quota * 1048576L - limits.stored - limits.reserved).coerceAtLeast(0)))
    AlbumSectionTitle(L10n.text(R.string.ui_storage_and_upload_limits))
    LimitField(L10n.text(R.string.ui_album_capacity_up_to_1_mib, limits.ceiling), quota, { quota = it }, !vm.busy)
    LimitField(L10n.text(R.string.ui_per_photo_mib), photo, { photo = it }, !vm.busy)
    LimitField(L10n.text(R.string.ui_per_video_mib), video, { video = it }, !vm.busy)
    LimitField(L10n.text(R.string.ui_per_live_photo_mib), live, { live = it }, !vm.busy)
    val valid = quota.toIntOrNull() in 1..limits.ceiling && photo.toIntOrNull() in 1..100 &&
        video.toIntOrNull() in 1..1024 && live.toIntOrNull() in 1..1124
    Button({ vm.storage(JSONObject().put("quotaMiB",quota.toInt()).put("photoMiB",photo.toInt())
        .put("videoMiB",video.toInt()).put("liveMiB",live.toInt())) }, enabled = valid && !vm.busy) { Text(L10n.text(R.string.ui_save_limits)) }
}
