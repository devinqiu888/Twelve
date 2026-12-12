package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.Modifier
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.ui.Alignment
import org.json.JSONObject

internal data class DownloadSettings(val total: Int, val member: Int, val active: Int, val people: Int) {
    constructor(doc: JSONObject): this(doc.getInt("albumLimit"), doc.getInt("memberLimit"),
        doc.getInt("activeItems"), doc.getInt("activeMembers"))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun AlbumDownloadSettingsView(vm: AlbumLibrary, limits: DownloadSettings) {
    var previousTotal by rememberSaveable { mutableIntStateOf(limits.total) }
    var previousMember by rememberSaveable { mutableIntStateOf(limits.member) }
    var total by rememberSaveable { mutableIntStateOf(limits.total) }
    var member by rememberSaveable { mutableIntStateOf(limits.member.coerceAtMost(limits.total)) }
    LaunchedEffect(limits) {
        if (total == previousTotal && member == previousMember) {
            total = limits.total
            member = limits.member
        }
        previousTotal = limits.total
        previousMember = limits.member
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        AlbumAction(Icons.AutoMirrored.Rounded.ArrowBack, L10n.text(R.string.official_admission_back), !vm.busy, action = vm::back)
        Text(L10n.text(R.string.ui_simultaneous_download_limits), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
        TextButton({ vm.downloadSettings(JSONObject().put("albumLimit", total).put("memberLimit", member)) },
            enabled = !vm.busy && (total != limits.total || member != limits.member)) { Text(L10n.text(R.string.ui_save)) }
    }
    PullToRefreshBox(isRefreshing = vm.busy, onRefresh = { if (!vm.busy) vm.downloadSettings() }) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            AlbumSectionTitle(L10n.text(R.string.ui_original_download_limit))
            DownloadLimitStepper(L10n.text(R.string.ui_per_album), total, 128, !vm.busy) {
                total = it
                member = member.coerceAtMost(it)
            }
            DownloadLimitStepper(L10n.text(R.string.ui_per_member), member, total, !vm.busy) { member = it }
            Text(L10n.text(R.string.ui_each_live_photo_counts_as_one_item_browsing_thumbnails_does))
            AlbumSectionTitle(L10n.text(R.string.ui_current_downloads))
            AlbumDataRow(L10n.text(R.string.ui_items_in_progress), limits.active.toString())
            AlbumDataRow(L10n.text(R.string.ui_members_downloading), limits.people.toString())
            if (vm.notice.isNotBlank()) AlbumNotice(vm.notice)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DownloadLimitStepper(label: String, value: Int, maximum: Int, enabled: Boolean, change: (Int) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(L10n.text(R.string.ui_1_2_items, label, value), style = MaterialTheme.typography.titleSmall)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ change(value - 1) }, enabled = enabled && value > 1) {
                Text(L10n.text(R.string.ui_decrease_1, label))
            }
            OutlinedButton({ change(value + 1) }, enabled = enabled && value < maximum) {
                Text(L10n.text(R.string.ui_increase_1, label))
            }
        }
    }
}
