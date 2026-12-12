@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)

package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.Alignment
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@Composable internal fun AlbumAction(
    icon: ImageVector, label: String, enabled: Boolean, emphasized: Boolean = false, action: () -> Unit
) {
    if (emphasized) {
        FilledIconButton(onClick = action, enabled = enabled, modifier = Modifier.size(48.dp),
            shapes = IconButtonDefaults.shapes()) { Icon(icon, contentDescription = label) }
    } else {
        FilledTonalIconButton(colors = IconButtonDefaults.filledTonalIconButtonColors(
            containerColor = MaterialTheme.colorScheme.surfaceContainer, contentColor = MaterialTheme.colorScheme.primary),
            onClick = action, enabled = enabled, modifier = Modifier.size(48.dp),
            shapes = IconButtonDefaults.shapes()) { Icon(icon, contentDescription = label) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun MemberHome(vm: AlbumLibrary) {
    val s=vm.instance ?: return
    Scaffold(containerColor = MaterialTheme.colorScheme.background) { inset ->
        Box(Modifier.fillMaxSize().padding(inset).consumeWindowInsets(inset).imePadding(),contentAlignment=Alignment.TopCenter) {
            Column(if(vm.stage=="items") Modifier.fillMaxSize() else Modifier.widthIn(max = if (vm.stage == "albums") 800.dp else 600.dp).fillMaxSize().padding(horizontal = 20.dp, vertical = 8.dp),verticalArrangement=Arrangement.spacedBy(if(vm.stage=="items") 0.dp else 10.dp)) {
                if(vm.stage !in setOf("albums","items","downloadSettings")) AlbumAction(Icons.AutoMirrored.Rounded.ArrowBack,
                    when(vm.stage){"serviceCode"->vm.connectionCodeBackLabel;"create","join","serviceSettings"->L10n.text(R.string.ui_back_to_member_albums);"instance"->vm.instanceBackLabel;"share"->L10n.text(R.string.ui_back_to_album);"members"->vm.membersBackLabel;"authority","storage","downloadSettings","encryption"->L10n.text(R.string.official_admission_back);else->L10n.text(R.string.ui_leave_this_service)},!vm.busy&&!vm.running, action = vm::back)
                when(vm.stage) {
                    "password" -> AlbumAccountLoginView(vm,s)
                    "login","admit" -> {
                        AlbumAccountLoginView(vm,s)
                    }
                    "albums" -> {
                        var menu by remember { mutableStateOf(false) }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Button(vm::serviceSettings, enabled = !vm.busy, modifier = Modifier.weight(1f, fill = false).heightIn(min = 48.dp),
                                contentPadding = PaddingValues(horizontal = 16.dp),
                                colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.surfaceContainer,
                                    contentColor = MaterialTheme.colorScheme.primary)) {
                                Icon(Icons.Rounded.Storage, L10n.text(R.string.ui_album_service), Modifier.size(18.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(vm.directory?.optString("name")?.takeIf { it.isNotBlank() && s.api != AlbumServer.official } ?: s.label,
                                    maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                            }
                            Box {
                                AlbumAction(Icons.Rounded.Add, L10n.text(R.string.ui_add_album), !vm.busy, emphasized = true) { menu = true }
                                DropdownMenu(expanded=menu,onDismissRequest={menu=false}) {
                                    DropdownMenuItem(text = { Text(L10n.text(R.string.ui_refresh_albums)) },
                                        leadingIcon = { Icon(Icons.Rounded.Refresh, null) }, onClick = { menu = false; vm.refresh() })
                                    if(vm.canCreate==true) DropdownMenuItem(text={Text(L10n.text(R.string.ui_create_album))},leadingIcon={Icon(Icons.Rounded.AddPhotoAlternate,null)},onClick={menu=false;vm.form("create")})
                                    DropdownMenuItem(text={Text(L10n.text(R.string.ui_scan_to_join))},leadingIcon={Icon(Icons.Rounded.QrCodeScanner,null)},onClick={menu=false;vm.scanning=true})
                                    DropdownMenuItem(text={Text(L10n.text(R.string.ui_join_with_a_link))},leadingIcon={Icon(Icons.Rounded.Link,null)},onClick={menu=false;vm.form("join")})
                                }
                            }
                        }
                        AlbumPageTitle(L10n.text(R.string.ui_my_albums))
                        PullToRefreshBox(isRefreshing = vm.busy && vm.hasLoadedList,
                            onRefresh = { if (!vm.busy) vm.refresh() }, modifier = Modifier.fillMaxSize()) {
                            LazyVerticalGrid(
                                columns = GridCells.Adaptive(144.dp), modifier = Modifier.fillMaxSize(),
                                horizontalArrangement = Arrangement.spacedBy(14.dp),
                                verticalArrangement = Arrangement.spacedBy(12.dp),
                                contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp)
                            ) {
                                if (vm.notice.isNotBlank()) item(span = { GridItemSpan(maxLineSpan) }) { AlbumNotice(vm.notice) }
                                items(vm.applications, key = { "application:" + it.id }, span = { GridItemSpan(maxLineSpan) }) {
                                    AlbumNotice("${it.title} · ${it.label}")
                                }
                                val failure = vm.listError
                                if (vm.albums.isEmpty() || failure != null) item(span = { GridItemSpan(maxLineSpan) }) {
                                    AlbumListStatus(vm, failure)
                                }
                                items(vm.albums, key = { it.id }) { album -> AlbumCoverView(vm, album) }
                            }
                        }
                    }
                    "items" -> RemoteAlbumView(vm)
                    "serviceSettings" -> Column(Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        AlbumPageTitle(L10n.text(R.string.ui_album_service))
                        AlbumSectionTitle(L10n.text(R.string.ui_current_service))
                        AlbumGroup {
                            Text(vm.directory?.optString("name")?.takeIf { s.api != AlbumServer.official } ?: s.label)
                            val info = vm.directory
                            if (info?.optBoolean("isAdmin") == true || info?.optBoolean("claimable") == true) {
                                OutlinedButton({ vm.manageInstance() }, enabled = !vm.busy) {
                                    Text(if (info.optBoolean("isAdmin")) L10n.text(R.string.ui_manage_this_service) else L10n.text(R.string.ui_claim_this_service))
                                }
                            }
                            if (s.api != AlbumServer.official) TextButton(vm::connectionCode, enabled = !vm.busy) {
                                Text(L10n.text(R.string.ui_share_service_connection_code))
                            }
                        }
                        AlbumSectionTitle(L10n.text(R.string.ui_switch_service))
                        FilledTonalButton({ vm.scanning = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = !vm.busy) { Text(L10n.text(R.string.ui_scan_to_connect)) }
                        AlbumServerSettingsView(vm.serviceHistory.filterNot { it.api == s.api }, vm.busy,
                            standalone = false, connect = vm::selectService)
                        if (s.api != AlbumServer.official && vm.serviceHistory.none { it.api == AlbumServer.official }) {
                            TextButton(vm::openOfficialEntry, enabled = !vm.busy) { Text(L10n.text(R.string.ui_join_the_twelve_official_service)) }
                        }
                        AlbumSectionTitle(L10n.text(R.string.ui_account_and_cache))
                        AlbumGroup {
                            TextButton(vm::requestCachePurge, enabled = !vm.busy) { Text(L10n.text(R.string.ui_clear_cache_next_time_the_app_opens)) }
                            TextButton(vm::leaveService, enabled = !vm.busy) { Text(L10n.text(R.string.ui_back_to_service_selection)) }
                            if (s.auth != null) {
                                var signOut by remember { mutableStateOf(false) }
                                TextButton({ signOut = true }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_sign_out_of_this_service)) }
                                if (signOut) AlertDialog(onDismissRequest = { signOut = false },
                                    title = { Text(L10n.text(R.string.ui_sign_out_of_this_service_2)) },
                                    text = { Text(L10n.text(R.string.ui_youll_need_to_sign_in_again_next_time_you_use)) },
                                    confirmButton = { TextButton({ signOut = false; vm.signOut() }) { Text(L10n.text(R.string.ui_sign_out)) } },
                                    dismissButton = { TextButton({ signOut = false }) { Text(L10n.text(R.string.ui_cancel)) } })
                            }
                        }
                        if (vm.notice.isNotBlank()) AlbumNotice(vm.notice)
                    }
                    "downloadSettings" -> vm.downloadLimits?.let { AlbumDownloadSettingsView(vm, it) }
                    "create","join","share","members","authority","storage","instance","serviceCode","encryption" -> Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)){
                        when (vm.stage) {
                            "instance" -> {
                                val data = vm.directory
                                if (data != null) AlbumInstanceView(vm, data)
                                else if (vm.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                                else TextButton({ vm.manageInstance() }) { Text(L10n.text(R.string.ui_reload)) }
                            }
                            "serviceCode" -> AlbumConnectionCodeView(s, vm.directory?.optString("name") ?: s.name)
                            "create" -> AlbumCreationSettings(vm)
                            "authority" -> vm.authorityAction?.let { AlbumAuthorityView(vm, it) }
                            "encryption" -> vm.album?.let { AlbumEncryptionView(vm, it) }
                            "storage" -> vm.storageLimits?.let { AlbumStorageView(vm, it) }
                            else -> AlbumInvitationView(vm)
                        }
                        if (vm.notice.isNotBlank()) AlbumNotice(vm.notice)
                    }
                }
            }
        }
    }
}

@Composable
private fun AlbumListStatus(vm: AlbumLibrary, failure: String?) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        when {
            failure != null -> {
                AlbumSectionTitle(L10n.text(R.string.ui_couldnt_load_albums))
                AlbumNotice(failure, error = true)
                OutlinedButton(vm::refresh, enabled = !vm.busy) { Text(L10n.text(R.string.ui_reload)) }
            }
            !vm.hasLoadedList -> {
                Spacer(Modifier.height(48.dp))
                LoadingIndicator()
                Text(L10n.text(R.string.ui_loading_albums))
            }
            else -> {
                AlbumPrints()
                Text(L10n.text(R.string.ui_no_albums_yet), style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                val canCreate = vm.canCreate == true
                Text(L10n.text(if (canCreate) R.string.ui_create_an_album_or_join_one_with_a_friends_invitation
                    else R.string.ui_join_an_album_with_a_friends_invitation),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium,
                    textAlign = TextAlign.Center)
                if (canCreate) Button({ vm.form("create") }, enabled = !vm.busy,
                    modifier = Modifier.heightIn(min = 52.dp), contentPadding = PaddingValues(horizontal = 32.dp)) {
                    Text(L10n.text(R.string.ui_create_album), style = MaterialTheme.typography.titleMedium)
                }
                TextButton({ vm.form("join") }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_join_with_a_link)) }
            }
        }
    }
}
