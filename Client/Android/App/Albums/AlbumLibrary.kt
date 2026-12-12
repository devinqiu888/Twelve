package com.example.twelve

import android.app.Application
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.collectLatest
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

internal data class TransferState(val name: String = "", val bytes: Long = 0, val size: Long = 0, val waiting: Boolean = false, val writing: Boolean = false)
internal class AlbumTransfers {
    var selected by mutableStateOf(emptySet<String>())
    var selecting by mutableStateOf(false)
    val batch = AlbumBatchSave()
    var uploading by mutableStateOf(false)
    var saved by mutableStateOf(emptySet<String>())
    var failed by mutableStateOf(emptyMap<String,String>())
    var pendingPicks by mutableStateOf(emptyList<android.net.Uri>())
    val pendingCount get() = pendingPicks.size + uploadQueue.size
    var uploadFailure by mutableStateOf<String?>(null)
    var uploadQueue by mutableStateOf(emptyList<UploadEntry>())
    var uploadStatus by mutableStateOf("")
    var uploadTotal by mutableIntStateOf(0)
    var uploadFraction by mutableStateOf<Float?>(null)
    var stopUpload by mutableStateOf(false)
    var uploadJob: Job? = null

    fun cancel() {
        batch.stop()
        uploadJob?.cancel()
    }
}

internal class AlbumLibrary(app: Application): AndroidViewModel(app) {
    var instance by mutableStateOf<Instance?>(null); private set
    var stage by mutableStateOf("login"); private set
    var busy by mutableStateOf(false); private set
    private val jobs = mutableStateMapOf<String, AlbumTransfers>()
    private val empty = AlbumTransfers()
    fun transfers(id: String) = jobs[id] ?: empty
    private val currentTransfers get() = album?.id?.let(::transfers) ?: empty
    val running get() = currentTransfers.batch.running
    val stopping get() = currentTransfers.batch.stopping
    val uploading get() = currentTransfers.uploading
    var notice by mutableStateOf(""); private set
    var listError by mutableStateOf<String?>(null); private set
    var hasLoadedList by mutableStateOf(false); private set
    var albums by mutableStateOf(emptyList<RemoteAlbum>()); private set
    var album by mutableStateOf<RemoteAlbum?>(null); private set
    var items by mutableStateOf(emptyList<RemoteItem>()); private set
    var selected: Set<String>
        get() = currentTransfers.selected
        private set(value) { album?.id?.let { jobs.getOrPut(it) { AlbumTransfers() }.selected = value } }
    val saved get() = currentTransfers.saved
    val failed get() = currentTransfers.failed
    val targetCount get() = currentTransfers.batch.targetCount
    val batchDone get() = currentTransfers.batch.batchDone
    val progress get() = currentTransfers.batch.progress
    val transferMessage get() = currentTransfers.batch.message
    private var activeSessionState by mutableStateOf<Session?>(null, referentialEqualityPolicy())
    private var session: Session?
        get() = activeSessionState
        set(value) {
            activeSessionState?.onAdmissionDenied = null
            activeSessionState = value
            value?.onAdmissionDenied = { failure ->
                viewModelScope.launch {
                    if (session === value && !busy) handle(failure)
                }
            }
        }
    private val connections = AlbumConnections(app)
    private val admissionFixture = ShortAdmissionFixture.load(app)
    private val officialApi = admissionFixture?.api ?: AlbumServer.official
    private val officialInvites = admissionFixture?.invites ?: AlbumServer.officialInvites
    private var officialDiscovery: Job? = null
    private var officialDiscoveryGeneration = 0L

    fun cancelOfficialDiscovery() {
        officialDiscoveryGeneration++
        officialDiscovery?.cancel()
        officialDiscovery = null
    }
    private var deferredOfficialInvite by mutableStateOf<String?>(null)
    private var officialEntry by mutableStateOf(false)
    var officialNeedsCode by mutableStateOf(false); private set
    val showingOfficialAdmission get() = officialEntry ||
        (stage == "admit" && instance?.let(::isOfficialDeviceService) == true)
    val officialInvitationPending get() = isOfficialInvite(pendingInvitation) || deferredOfficialInvite != null

    fun openOfficialEntry() {
        if (busy || running) return
        cancelOfficialDiscovery()
        dismissOfficialNotice()
        officialNeedsCode = false
        officialEntry = true
    }

    fun exitOfficialEntry() {
        if (busy) return
        cancelOfficialDiscovery()
        dismissOfficialNotice()
        if (officialEntry) officialEntry = false else back()
    }

    fun dismissOfficialNotice() { notice = "" }
    private fun admissionText(id: Int) = getApplication<Application>().getString(id)
    var shortAdmissionCoolingDown by mutableStateOf(false); private set
    private var shortAdmissionRetry: Job? = null

    fun isOfficialDeviceService(server: Instance) = server.api == officialApi

    private fun isOfficialInvite(url: String?) = url?.substringBeforeLast('/') == officialInvites
    private fun inspectService(api: String) = AlbumServer.inspect(api, admissionFixture?.api)
    var incoming by mutableStateOf<AlbumLink?>(null); private set
    var pairCode by mutableStateOf<String?>(null); private set
    var directory by mutableStateOf<JSONObject?>(null); private set
    var albumAvailable by mutableStateOf(true); private set
    var filesAvailable by mutableStateOf(false); private set
    var scanning by mutableStateOf(false)
    var pendingInvitation by mutableStateOf<String?>(null); private set
    var serviceHistory by mutableStateOf(connections.history()); private set
    private var supportedDeletion by mutableStateOf<Pair<Session, DeletionCapabilities>?>(null)
    val deletionCapabilities get() = supportedDeletion?.takeIf { it.first === session }?.second
        ?: session?.instance?.deletionCapabilities
    var coverRevision by mutableIntStateOf(0); private set
    private val pendingDeletions = app.getSharedPreferences("album-deletions", 0)
    private val previews = AlbumMediaCache(app.cacheDir)
    private val cachePreferences = app.getSharedPreferences("media-cache", 0)
    fun requestCachePurge() {
        cachePreferences.edit().putBoolean("purge-on-resume", true).apply()
        notice = L10n.text(R.string.ui_clear_cache_next_time_the_app_opens)
    }

    suspend fun purgeCacheIfRequested() = withContext(Dispatchers.IO) {
        if (cachePreferences.getBoolean("purge-on-resume", false) && previews.purge()) {
            cachePreferences.edit().remove("purge-on-resume").apply()
        }
    }

    suspend fun thumbnail(a: RemoteAlbum,item: RemoteItem): android.graphics.Bitmap? {
        val s = session ?: return null
        return withContext(Dispatchers.IO) { previews.get(s,a,item) }
    }
    suspend fun readOriginal(a: RemoteAlbum, item: RemoteItem, folder: java.io.File, progress: (Long, Boolean) -> Unit): List<java.io.File> {
        val current = requireNotNull(session)
        require(album == a && item in items && canReadOriginal(item))
        return withContext(Dispatchers.IO) {
            val job = coroutineContext.job
            AlbumFileTransfer(getApplication(), current).read(a, item, folder, { !job.isActive }, progress)
        }
    }

    var applications by mutableStateOf(emptyList<ApplicationStatus>()); private set
    var canCreate by mutableStateOf<Boolean?>(null); private set
    var invitation by mutableStateOf<Invitation?>(null); private set
    var link by mutableStateOf(""); private set
    var membership by mutableStateOf<Membership?>(null); private set
    private val author get()=AlbumService(requireNotNull(session))
    private var revision = 0L

    suspend fun cover(a: RemoteAlbum): android.graphics.Bitmap? {
        val current = session ?: return null
        if (a.locked) return null
        return withContext(Dispatchers.IO) {
            val item = current.items(a, coverOnly = true).firstOrNull() ?: return@withContext null
            previews.get(current, a, item)
        }
    }

    suspend fun syncForeground(): Unit = coroutineScope {
        val wake = Channel<Unit>(Channel.CONFLATED)
        var connected = false
        launch {
            snapshotFlow { session }.collectLatest { current ->
                connected = false
                wake.trySend(Unit)
                if (current != null) AlbumEventSocket.listen(current, receive = { type ->
                    connected = true
                    if (type == "photo") mediaNeedsRefresh = true
                    wake.trySend(Unit)
                }, disconnected = { connected = false; wake.trySend(Unit) })
            }
        }
        while (currentCoroutineContext().isActive) {
            val current = session
            val page = stage
            val previous = album
            val started = revision
            fun applicable() = !busy && revision == started && session === current && stage == page && album == previous
            if (current != null && page in setOf("albums", "items", "members") && applicable() &&
                !(page == "albums" && !hasLoadedList && listError != null)) {
                try {
                    if (deletionCapabilities == null) {
                        val capabilities = try {
                            withContext(Dispatchers.IO) { AlbumServer.deletionCapabilities(current.instance.api) }
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (_: Exception) { null }
                        if (session === current && capabilities != null) supportedDeletion = current to capabilities
                    }
                    val latest = withContext(Dispatchers.IO) { current.albums() }
                    if (applicable()) {
                        applyAlbumList(latest)
                        if (page == "albums") {
                            listError = null
                            hasLoadedList = true
                            val service = AlbumService(current)
                            val createAllowed = withContext(Dispatchers.IO) { service.mayCreate() }
                            if (applicable()) canCreate = createAllowed
                            val pending = withContext(Dispatchers.IO) { service.applications() }
                            if (applicable()) applications = pending
                        } else if (previous != null) {
                            val updated = latest.find { it.id == previous.id }
                            if (updated == null) {
                                closeRevokedAlbum()
                            } else {
                                val reload = updated.mediaVersion == null || updated.mediaVersion != previous.mediaVersion ||
                                    updated.revision != previous.revision
                                // Apply revoked access even if the next manifest request fails.
                                if (page == "members" && (!updated.manage || updated.serverMembership != previous.serverMembership)) {
                                    membership = null
                                }
                                album = updated
                                selected = selected.intersect(selectableIds)
                                if (!canSelectMedia) selecting = false
                                if (reload) mediaNeedsRefresh = true
                                if (page == "members" && updated.manage) {
                                    val rows = withContext(Dispatchers.IO) { AlbumService(current).membership(updated, emptyMap()) }
                                    if (!busy && revision == started && session === current && album == updated && stage == page) {
                                        membership = rows
                                    }
                                }
                                if (page == "items" && mediaNeedsRefresh) {
                                    val rows = withContext(Dispatchers.IO) { current.items(updated) }
                                    if (revision == started && session === current && album == updated && stage == page) {
                                        updateItems(rows)
                                        mediaNeedsRefresh = false
                                    }
                                }
                            }
                        }
                    }
                } catch (cancelled: CancellationException) { throw cancelled }
                catch (error: AlbumFailure) {
                    if (revision == started && session === current && stage == page &&
                        (error.status == 401 || (error.admissionDenied || error.code == "CONNECTION_REQUIRED"))) handle(error)
                } catch (_: java.io.IOException) {
                    // Keep the last successful list during a transient foreground refresh failure.
                } catch (_: org.json.JSONException) {
                    // A manual refresh still surfaces an incompatible server response.
                } catch (_: IllegalArgumentException) {
                    // Invalid remote manifests cannot replace the current list.
                } catch (_: IllegalStateException) {
                    // Discard a malformed paginated response.
                }
            }
            withTimeoutOrNull(if (connected) 30_000L else 3000L) { wake.receive() }
        }
    }

    private var mediaNeedsRefresh = false
    private fun updateItems(rows: List<RemoteItem>) {
        val ids = rows.mapTo(mutableSetOf()) { it.id }
        val removed = items.map { it.id }.filterNot(ids::contains)
        if (removed.isNotEmpty()) {
            invalidatePreviews()
            val transfers = currentTransfers
            transfers.batch.stop()
            transfers.saved -= removed.toSet()
            transfers.failed -= removed.toSet()
        }
        mediaLoadFailed = false
        items = rows
        selected = selected.intersect(ids)
    }

    private var draftId=""
    fun form(target:String) {
        if(busy || running) return
        if(stage!="albums" || target !in setOf("create","join") || (target=="create" && canCreate!=true)) return
        notice=""; invitation=null; draftId=java.util.UUID.randomUUID().toString(); stage=target
    }
    private suspend fun show(a:RemoteAlbum) {
        resetItems(); album=a; albums=listOf(a)+albums.filterNot { it.id==a.id }; stage="items"
        readAlbumItems(a)
    }

    private suspend fun readAlbumItems(a: RemoteAlbum) {
        mediaLoadFailed = false
        try {
            val updated = withContext(Dispatchers.IO) { requireNotNull(session).items(a) }
            if (album?.id == a.id) updateItems(updated)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            if (failure is AlbumFailure && failure.status in setOf(403, 404)) updateItems(emptyList())
            mediaLoadFailed = true
            mediaErrorVersion++
            throw failure
        }
    }

    fun create(title:String,mode:String,days:Int,total:Int?,per:Int,encrypted:Boolean)=act {
        require(stage=="create" && canCreate==true)
        require(days in listOf(0,1,7,30) && (total==null || total in 1..128 && per in 1..total))
        val a=withContext(Dispatchers.IO){author.create(draftId,title.trim(),if(days>0) "approval" else mode,encrypted)}
        val msg=withContext(Dispatchers.IO){author.configure(a,mode,days,total,per)}
        show(a); notice=msg
    }
    fun preview(url: String) {
        val target = AlbumLink.parse(android.net.Uri.parse(url.trim()))
        if (target?.invitation == null) {
            if (!busy) notice = L10n.text(R.string.ui_enter_a_valid_https_album_invitation_link)
        } else routeLink(target)
    }
    private suspend fun previewSelected(url: String) {
        invitation = null
        invitation=withContext(Dispatchers.IO){author.preview(url)}
        if(invitation?.status=="joined") show(withContext(Dispatchers.IO){author.joined(requireNotNull(invitation))})
    }
    fun joinLegacyInvite() = act {
        val invite = requireNotNull(invitation)
        require(invite.legacy)
        show(withContext(Dispatchers.IO) { author.joined(invite) })
    }
    fun applyInvite(name:String,note:String)=act {
        val i=requireNotNull(invitation)
        require(i.status=="new" && i.mode in setOf("approval","link"))
        val result=withContext(Dispatchers.IO){author.apply(i,name,note)}; invitation=result
        if(result.status=="joined") show(withContext(Dispatchers.IO){author.joined(result)}) else applications=withContext(Dispatchers.IO){author.applications()}
    }
    var systemShareRequested by mutableStateOf(false)
        private set

    fun consumeSystemShare() { systemShareRequested = false }

    fun inviteLink(systemShare: Boolean = false) = act {
        systemShareRequested = systemShare
        val selectedAlbum = requireNotNull(album)
        stage = "share"
        link = ""
        link = withContext(Dispatchers.IO) { author.share(selectedAlbum) }
    }
    val listedAlbum get() = album?.let { current -> albums.find { it.id == current.id } }

    private var membersParent = "items"
    fun albumSettings() = act {
        val target = album ?: return@act
        if (stage != "items") return@act
        membersParent = "items"
        membership = null
        stage = "members"
        if (target.manage) {
            membership = withContext(Dispatchers.IO) { author.membership(target, emptyMap()) }
        }
    }

    fun openApprovals(target: RemoteAlbum) = act {
        require(stage == "albums" && target.manage)
        val rows = withContext(Dispatchers.IO) { author.membership(target, emptyMap()) }
        album = target
        membersParent = "albums"
        applyMembership(target, rows)
    }

    fun review(fields: Map<String, String> = emptyMap()) = act {
        val target = requireNotNull(album)
        val rows = withContext(Dispatchers.IO) { author.membership(target, fields) }
        if (stage == "items") membersParent = "items"
        applyMembership(target, rows)
    }

    private fun applyMembership(target: RemoteAlbum, rows: Membership) {
        val updated = target.copy(pendingCount = rows.requests.size)
        album = updated
        albums = albums.map { if (it.id == updated.id) updated else it }
        membership = rows
        stage = "members"
    }

    val membersBackLabel get() = if (membersParent == "albums") L10n.text(R.string.ui_back_to_member_albums) else L10n.text(R.string.ui_back_to_album)
    private var instanceParent = "albums"
    fun serviceSettings() {
        if (!busy && stage == "albums") {
            cancelOfficialDiscovery()
            notice = ""
            stage = "serviceSettings"
        }
    }

    private var connectionCodeParent = "albums"
    val connectionCodeBackLabel get() = when (connectionCodeParent) {
        "instance" -> L10n.text(R.string.ui_back_to_service_management)
        "serviceSettings" -> L10n.text(R.string.ui_back_to_album_service)
        else -> L10n.text(R.string.ui_back_to_member_albums)
    }
    val instanceBackLabel get() = if (instanceParent == "serviceSettings") L10n.text(R.string.ui_back_to_album_service) else L10n.text(R.string.ui_back_to_member_albums)
    fun connectionCode() {
        if (!busy && instance?.api != AlbumServer.official) {
            connectionCodeParent = stage
            stage = "serviceCode"
        }
    }
    fun manageInstance(change: JSONObject? = null, claim: String? = null) = act {
        val current = requireNotNull(session)
        if (stage != "instance") instanceParent = stage
        stage = "instance"
        val doc = try {
            withContext(Dispatchers.IO) {
                when {
                    claim != null -> JSONObject(current.call("/instance/claim", "POST", JSONObject().put("code", claim)))
                    change != null -> JSONObject(current.call("/instance", "PATCH", change))
                    else -> JSONObject(current.call("/instance"))
                }
            }
        } catch (error: Exception) {
            if (error !is CancellationException && change == null && claim == null) albumAvailable = false
            throw error
        }
        albumAvailable = true
        directory = doc
        canCreate = doc.getBoolean("canCreate")
        if (claim != null) pairCode = null
        if (doc.optBoolean("isAdmin")) filesAvailable = withContext(Dispatchers.IO) {
            try {
                val response = JSONObject(AlbumHTTP.json(current.instance.files + "/server-info", limit = 16384))
                response.getString("service") == "friend-album-transfer" && response.getInt("version") == 1
            } catch (_: java.io.IOException) { false }
        }
        if (claim != null) notice = L10n.text(R.string.ui_this_account_is_now_a_service_administrator)
        else if (change != null) notice = L10n.text(R.string.ui_settings_saved)
    }

    fun receiveLink(uri: android.net.Uri) {
        val target = AlbumLink.parse(uri)
        if (target == null) notice = L10n.text(R.string.ui_unrecognized_album_link) else incoming = target
    }

    fun receiveScannedLink(uri: android.net.Uri) {
        val target = AlbumLink.parse(uri)
        if (target == null) {
            if (!busy) notice = L10n.text(R.string.ui_unrecognized_album_link)
        } else routeLink(target)
    }

    fun dismissLink() { incoming = null }

    fun confirmLink() {
        incoming?.let(::routeLink)
    }

    private fun routeLink(target: AlbumLink) {
        val url = target.invitation
        if (url != null && isOfficialInvite(url)) {
            if (busy || running) return
            incoming = null
            if (showingOfficialAdmission) {
                cancelOfficialDiscovery()
                deferredOfficialInvite = url
            } else if (!(stage == "join" && openedInvitation == url)) {
                discoverOfficial(url)
            }
        } else {
            cancelOfficialDiscovery()
            act {
                officialEntry = false
                openLink(target)
            }
        }
    }

    fun selectService(server: Instance) {
        cancelOfficialDiscovery()
        if (server.api == officialApi) {
            joinOfficial()
        } else act {
            if (isOfficialInvite(pendingInvitation)) deferredOfficialInvite = pendingInvitation
            pendingInvitation = null
            pairCode = null
            switchService(server)
        }
    }

    private suspend fun openLink(target: AlbumLink) {
        val current = session
        val invitation = target.invitation
        if (current != null && invitation != null && invitation.substringBeforeLast('/') == current.instance.invites) {
            incoming = null
            pendingInvitation = invitation
            stage = "join"
            previewSelected(invitation)
            pendingInvitation = null
        } else {
            val known = serviceHistory.firstOrNull {
                if (invitation == null) it.api == target.api else invitation.substringBeforeLast("/") == it.invites
            }
            val server = known ?: withContext(Dispatchers.IO) { inspectService(target.api) }
            require(invitation == null || invitation.substringBeforeLast('/') == server.invites) { L10n.text(R.string.ui_the_invitation_does_not_match_the_selected_service) }
            incoming = null
            require(target.pairing == null || server.auth != null) { L10n.text(R.string.ui_enable_account_authentication_before_claiming_this_service) }
            pairCode = target.pairing
            if (isOfficialInvite(pendingInvitation)) deferredOfficialInvite = pendingInvitation
            pendingInvitation = invitation
            if (current?.instance == server) loadAlbums() else switchService(server)
        }
    }

    private suspend fun switchService(server: Instance) {
        val saved = withContext(Dispatchers.IO) {
            connections.remember(server)
            runCatching { connections.restore(server.api) }.getOrNull()
                ?.takeIf { it.instance.copy(installationProof = server.installationProof, deletionCapabilities = server.deletionCapabilities,
                    shortDeviceAdmission = server.shortDeviceAdmission, playProject = server.playProject) == server }
                ?.copy(instance = server)
                .also { if (it == null) connections.forget() else connections.select(it) }
        }
        serviceHistory = connections.history()
        connect(server)
        if (saved != null) restoreSession(saved)
        else if (server.auth == null && !server.password) enterDevice(server)
    }

    init {
        act {
            val previous = withContext(Dispatchers.IO) {
                try { connections.restore() } catch (_: Exception) { connections.forget(); null }
            } ?: return@act
            withContext(Dispatchers.IO) { connections.select(previous) }
            serviceHistory = connections.history()
            val current = if (previous.instance.api == officialApi && previous.instance.deviceInvite) {
                val fresh = withContext(Dispatchers.IO) {
                    try { inspectService(officialApi) }
                    catch (cancelled: CancellationException) { throw cancelled }
                    catch (_: Exception) { null }
                }
                previous.copy(instance = previous.instance.copy(shortDeviceAdmission = fresh?.shortDeviceAdmission == true, playProject = fresh?.playProject))
            } else previous
            instance = current.instance
            restoreSession(current)
        }
    }

    private suspend fun restoreSession(previous: Session) {
        if (previous.instance.password && previous.pass == null) {
            passwordResume = previous
            stage = "password"
        } else if (previous.instance.deviceInvite) {
            enterDevice(previous.instance, previous.pass)
        } else {
            val restored = restoreInstallationIdentity(previous)
            instance = restored.instance
            session = restored
            serviceHistory = connections.history()
            loadAlbums()
        }
    }

    private suspend fun restoreInstallationIdentity(previous: Session): Session = withContext(Dispatchers.IO) {
        if (previous.member != null || previous.instance.auth == null) return@withContext previous
        try {
            val fresh = AlbumServer.inspect(previous.instance.api)
            if (!fresh.installationProof || fresh.auth != previous.instance.auth ||
                fresh.authBase != previous.instance.authBase) return@withContext previous
            val updated = previous.copy(instance = fresh, member = AlbumAccountService.restoreMember(previous))
            connections.select(updated)
            updated
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            // An optional registration must not prevent access with a still-valid session.
            previous
        }
    }

    private var connectionPass: String? = null
    private var passwordResume: Session? = null

    fun unlockConnection(password: String) = act {
        val server = requireNotNull(instance)
        connectionPass = withContext(Dispatchers.IO) { AlbumAccountService.connect(server, password) }
        val previous = passwordResume
        passwordResume = null
        stage = "login"
        if (previous != null) {
            val restored = previous.copy(pass = connectionPass)
            withContext(Dispatchers.IO) { connections.select(restored) }
            restoreSession(restored)
        } else if (server.auth == null) enterDevice(server, connectionPass)
    }

    private suspend fun enterDevice(server: Instance, pass: String? = null) {
        if (!server.deviceInvite) {
            if (isOfficialDeviceService(server)) stage = "admit" else enter("", "")
            return
        }
        connectionPass = pass
        val restored = withContext(Dispatchers.IO) {
            val app = getApplication<Application>()
            AlbumDeviceIdentity(app, server).savedToken()?.let { bearer ->
                Session(server, bearer, pass, AlbumKeyStore(app, server.api)).also(connections::select)
            }
        }
        session = restored
        if (restored == null) {
            if (isOfficialDeviceService(server) && server.shortDeviceAdmission) officialNeedsCode = true
            stage = "admit"
        } else loadAlbums()
    }

    private suspend fun enter(phone: String, code: String, googleIDToken: String? = null) {
        val server = requireNotNull(instance)
        val current = withContext(Dispatchers.IO) {
            AlbumAccountService.login(getApplication(), server, phone, code, connectionPass, googleIDToken).also(connections::select)
        }
        serviceHistory = connections.history()
        session = current
        loadAlbums()
    }

    var storageLimits by mutableStateOf<AlbumStorage?>(null); private set
    var downloadLimits by mutableStateOf<DownloadSettings?>(null); private set
    var authorityAction by mutableStateOf<AuthorityAction?>(null); private set

    private suspend fun ownerSettings(path: String, change: JSONObject?): JSONObject {
        require(membership?.owner == true)
        val current = requireNotNull(session)
        val a = requireNotNull(album)
        return withContext(Dispatchers.IO) {
            JSONObject(current.call("/" + a.id + "/" + path, if (change == null) "GET" else "PATCH", change))
        }
    }

    fun encryptionSettings() {
        if (!busy && instance?.api == AlbumServer.official) { notice = ""; stage = "encryption" }
    }
    fun activeSession() = requireNotNull(session)
    suspend fun refreshProtection(current: Session, a: RemoteAlbum) {
        val rows = withContext(Dispatchers.IO) { current.albums() }
        if (session === current && album?.id == a.id) {
            albums = rows
            album = rows.find { it.id == a.id }
            if (album == null) { resetItems(); stage = "albums" }
        }
    }

    fun storage(change: JSONObject? = null) = act {
        storageLimits = AlbumStorage(ownerSettings("storage", change))
        stage = "storage"
        if (change != null) notice = L10n.text(R.string.ui_settings_saved)
    }

    fun downloadSettings(change: JSONObject? = null) = act {
        downloadLimits = DownloadSettings(ownerSettings("download-settings", change))
        stage = "downloadSettings"
        if (change != null) notice = L10n.text(R.string.ui_settings_saved)
    }

    fun resetInvitation() = act {
        require(membership?.owner == true)
        withContext(Dispatchers.IO) { requireNotNull(session).call("/" + requireNotNull(album).id + "/invite", "POST") }
        link = ""
        notice = L10n.text(R.string.ui_new_invitation_link_created)
    }

    fun authority(action: AuthorityAction) {
        if (busy || running || instance?.auth == null) return
        authorityAction = action
        notice = ""
        stage = "authority"
    }

    fun authorize(action: AuthorityAction, phone: String, code: String, googleIDToken: String? = null) = act {
        require(authorityAction == action && stage == "authority")
        val current = requireNotNull(session)
        val a = requireNotNull(album)
        val scope = listOf(a.id, action.operation, action.member).joinToString(":")
        withContext(Dispatchers.IO) {
            val proof = AlbumAccountService.adminProof(current.instance, scope, phone, code, googleIDToken)
            val body = JSONObject().put("action", action.operation).put("id", action.member).put("proof", proof)
            current.call("/" + a.id + "/authority", "POST", body)
        }
        authorityAction = null
        stage = "items"
        val latest = withContext(Dispatchers.IO) { current.albums() }
        albums = latest
        album = latest.find { it.id == a.id }
        if (album == null) { resetItems(); stage = "albums" }
        else if (album?.manage == true) {
            membership = withContext(Dispatchers.IO) { author.membership(requireNotNull(album), emptyMap()) }
            stage = "members"
        }
        notice = L10n.text(R.string.ui_administrator_settings_updated)
    }

    fun joinOfficial() = discoverOfficial(deferredOfficialInvite ?: pendingInvitation?.takeIf(::isOfficialInvite))

    fun connectAuthorizedOfficialDevice() = act {
        cancelOfficialDiscovery()
        val server = discoverOfficialForEntry() ?: return@act
        val invitation = officialInvitationFor(server)
        val app = getApplication<Application>()
        val current = withContext(Dispatchers.IO) {
            AlbumDeviceIdentity(app, server).savedToken()?.let { bearer ->
                Session(server, bearer, null, AlbumKeyStore(app, server.api))
            }
        }
        val needsCode = admissionText(if (server.shortDeviceAdmission) R.string.official_device_needs_code
            else R.string.official_short_admission_unavailable)
        if (current == null) {
            if (server.shortDeviceAdmission) officialNeedsCode = true
            notice = needsCode
            return@act
        }
        val latest = try {
            withContext(Dispatchers.IO) { current.albums() }
        } catch (error: AlbumFailure) {
            if (error.admissionDenied && server.shortDeviceAdmission) officialNeedsCode = true
            notice = if (error.admissionDenied) needsCode
                else displayError(error, admissionText(R.string.official_discovery_failure))
            return@act
        }
        withContext(Dispatchers.IO) { connections.select(current) }
        activateOfficialSession(current, invitation)
        loadAlbums(latest)
    }

    private fun discoverOfficial(url: String?) {
        if (busy || running) return
        cancelOfficialDiscovery()
        deferredOfficialInvite = url
        notice = ""
        val generation = officialDiscoveryGeneration
        officialDiscovery = viewModelScope.launch {
            var discoveryError: String? = null
            val server = try {
                withContext(Dispatchers.IO) { inspectService(officialApi) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                if (generation != officialDiscoveryGeneration) return@launch
                currentCoroutineContext().ensureActive()
                discoveryError = officialDiscoveryError(error)
                serviceHistory.firstOrNull { it.api == officialApi }?.copy(shortDeviceAdmission = false, playProject = null)
                    ?: run {
                        if (url != null) officialEntry = true
                        notice = discoveryError.orEmpty()
                        return@launch
                    }
            }
            if (generation != officialDiscoveryGeneration) return@launch
            currentCoroutineContext().ensureActive()
            act {
                if (generation != officialDiscoveryGeneration) return@act
                require(url == null || url.substringBeforeLast('/') == server.invites) {
                    admissionText(R.string.official_invitation_mismatch)
                }
                deferredOfficialInvite = null
                pendingInvitation = url
                pairCode = null
                val active = session
                if (active?.instance == server) {
                    if (url != null) openPendingInvitation() else loadAlbums()
                } else switchService(server)
                if (stage != "admit") officialEntry = false
                if (showingOfficialAdmission) {
                    notice = when {
                        discoveryError != null -> discoveryError.orEmpty()
                        !server.shortDeviceAdmission -> admissionText(R.string.official_short_admission_unavailable)
                        else -> notice
                    }
                }
            }
        }
    }

    private fun connect(i: Instance) {
        officialEntry = false
        openedInvitation = null
        invitation = null
        leaveTransfers()
        resetItems()
        applications = emptyList()
        albums = emptyList()
        listError = null
        hasLoadedList = false
        canCreate = null
        album = null
        directory = null
        instance = i
        connectionPass = null
        passwordResume = null
        stage = if (i.password) "password" else "login"
        notice = ""
        session = null
    }
    fun back() {
        if(busy) return
        revision++
        if (stage == "items" && selecting && !running) { changeSelection(); return }
        notice=""
        if (stage == "serviceCode") stage = connectionCodeParent
        else if (stage == "instance") { stage = instanceParent; pairCode = null }
        else if(stage in setOf("create","join","serviceSettings")) {stage="albums"; invitation=null; pairCode=null}
        else if (stage == "encryption") stage = "members"
        else if (stage in setOf("storage","downloadSettings")) stage = "members"
        else if (stage == "authority") {
            stage = if (authorityAction?.operation == "accept") "items" else "members"
            authorityAction = null
        }
        else if (stage == "members") {
            stage = membersParent
            membership = null
            if (stage == "albums") { album = null; resetItems() }
        }
        else if (stage == "share") { stage = "items"; link = "" }
        else if(stage=="items") { stage="albums"; album=null; resetItems() }
        else if (stage != "albums") {
            leaveService()
        }
    }

    fun leaveService() {
        if (busy || running) return
        cancelOfficialDiscovery()
        if (isOfficialInvite(pendingInvitation)) deferredOfficialInvite = pendingInvitation
        connections.forget()
        resetServiceView()
        instance = null
        connectionPass = null
        stage = "login"
    }

    fun signOut() {
        val current = session ?: return
        if (busy || running || current.instance.auth == null) return
        val app = getApplication<Application>()
        if (current.instance.auth == "feedmebro-v1" && app.getString(R.string.google_server_client_id).isNotEmpty()) {
            viewModelScope.launch {
                try {
                    androidx.credentials.CredentialManager.create(app)
                        .clearCredentialState(androidx.credentials.ClearCredentialStateRequest())
                } catch (_: androidx.credentials.exceptions.ClearCredentialException) {
                    // Local sign-out also succeeds on devices without a credential provider.
                }
            }
        }
        connections.forget(current.instance.api)
        resetServiceView()
        connectionPass = current.pass
        stage = if (current.instance.password && connectionPass == null) "password" else "login"
    }

    private fun resetServiceView() {
        revision++
        leaveTransfers()
        pendingInvitation = null
        pairCode = null
        directory = null
        passwordResume = null
        albums = emptyList()
        applications = emptyList()
        album = null
        session = null
        notice = ""
        listError = null
        hasLoadedList = false
        canCreate = null
        resetItems()
    }
    private fun leaveTransfers() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
        previews.clear()
    }
    private fun resetItems() {
        items = emptyList()
        mediaLoadFailed = false
    }
    private fun displayError(e:Exception,fallback:String):String {
        val msg=e.message?.takeIf { it.isNotBlank() } ?: return fallback
        return if((showingOfficialAdmission || instance?.api==AlbumServer.official) && Regex("""(?i)https?:|[a-z0-9-]+\.[a-z]{2,}""").containsMatchIn(msg)) fallback else msg
    }
    private fun handle(e: Exception) {
        if (e is ShortAdmissionFailure) {
            val error = e.failure
            val app = getApplication<Application>()
            val detail = when (error.status to error.code) {
                400 to "INVALID_INPUT" -> app.getString(R.string.short_admission_invalid_input)
                401 to "DEVICE_REQUIRED" -> app.getString(R.string.short_admission_device_required)
                404 to "NOT_FOUND" -> app.getString(R.string.short_admission_not_found)
                403 to "ADMISSION_REQUIRED" -> app.getString(R.string.short_admission_required)
                403 to "GITHUB_PROOF_REJECTED" -> L10n.text(R.string.ui_the_service_did_not_accept_this_devices_proof_verify_again)
                429 to "RATE_LIMITED", 429 to "SLOW_DOWN" -> {
                    shortAdmissionRetry?.cancel()
                    shortAdmissionCoolingDown = true
                    shortAdmissionRetry = viewModelScope.launch {
                        delay(error.retryAfter.coerceAtMost(Long.MAX_VALUE / 1000) * 1000)
                        shortAdmissionCoolingDown = false
                    }
                    app.getString(R.string.short_admission_slow_down, error.retryAfter)
                }
                503 to "ADMISSION_UNAVAILABLE" -> app.getString(R.string.short_admission_unavailable)
                else -> app.getString(R.string.short_admission_failure)
            }
            notice = e.stage?.let { "$it：$detail" } ?: detail
            return
        }
        notice=if(e is AlbumFailure || e is java.io.IOException || e is IllegalArgumentException) displayError(e,L10n.text(R.string.ui_couldnt_complete_the_action_try_again)) else L10n.text(R.string.ui_unexpected_service_response_try_again)
        if(e is AlbumFailure) {
            if(e.code=="CREATE_FORBIDDEN") {canCreate=false; stage="albums"}
            if(e.admissionDenied) {
                if (instance?.let(::isOfficialDeviceService) == true) officialNeedsCode = true
                if (stage == "admit") {
                    notice = if (showingOfficialAdmission) admissionText(R.string.official_device_needs_code)
                        else L10n.text(R.string.ui_this_device_invitation_code_is_invalid_expired_or_revoked)
                    return
                }
                if (instance?.deviceInvite == true) {
                    val invitationToResume = pendingInvitation ?: openedInvitation.takeIf { stage == "join" }
                    val pass = session?.pass ?: connectionPass
                    invalidatePreviews()
                    resetServiceView()
                    pendingInvitation = invitationToResume
                    connectionPass = pass
                } else {
                    leaveTransfers()
                    invalidatePreviews()
                }
                notice = ""
                stage = "admit"
            }
            else if ((e.status == 401 || e.code == "CONNECTION_REQUIRED") && stage != "password") {
                val needsPassword = e.code == "CONNECTION_REQUIRED"
                passwordResume = session?.takeIf { needsPassword }?.copy(pass = null)
                connectionPass = session?.pass.takeUnless { needsPassword } ?: connectionPass.takeUnless { needsPassword }
                leaveTransfers()
                invalidatePreviews()
                val resumable = passwordResume
                if (resumable == null || !runCatching { connections.select(resumable) }.isSuccess) {
                    connections.forget(instance?.api)
                }
                album = null
                session = null
                stage = if (needsPassword || (instance?.password == true && connectionPass == null)) "password" else "login"
                resetItems()
                albums = emptyList()
                applications = emptyList()
                listError = null
                hasLoadedList = false
            }
        }
    }
    private fun act(block: suspend () -> Unit) {
        if(busy || running) return
        revision++
        busy=true; notice=""
        viewModelScope.launch { try { block() } catch(e: CancellationException) { throw e }
            catch(e: Exception) { handle(e) } finally { busy=false } }
    }
    fun sms(phone: String) = act {
        withContext(Dispatchers.IO) { AlbumAccountService.sendCode(requireNotNull(instance),phone) }; notice=L10n.text(R.string.ui_verification_code_sent)
    }
    fun login(phone: String, code: String, googleIDToken: String? = null) = act {
        applications=emptyList()
        enter(phone, code, googleIDToken)
    }
    fun admitOfficial(rawCode: String) = act {
        if (!showingOfficialAdmission || shortAdmissionCoolingDown) return@act
        cancelOfficialDiscovery()
        val code = requireNotNull(ShortInviteCode.normalize(rawCode)?.takeIf { it.length == ShortInviteCode.length })
        val fresh = discoverOfficialForEntry() ?: return@act
        if (!fresh.shortDeviceAdmission) {
            notice = admissionText(R.string.official_short_admission_unavailable)
            return@act
        }
        val invitation = officialInvitationFor(fresh)
        val app = getApplication<Application>()
        val admitted = withContext(Dispatchers.IO) {
            val device = AlbumDeviceIdentity(app, fresh)
            val fixture = admissionFixture?.takeIf { it.api == fresh.api }
            val tag = fixture?.androidDevice ?: device.tag()
            val bearer = device.pendingShortToken(fixture?.bearer)
            Session(fresh, bearer, null, AlbumKeyStore(app, fresh.api)).also {
                if (BuildConfig.GITHUB_ADMISSION) it.redeemGithubAdmission(code, tag)
                else it.redeemShortAdmission(code, tag, app)
                ensureActive()
                device.install(it.bearer)
                connections.select(it)
            }
        }
        activateOfficialSession(admitted, invitation)
        loadAlbums()
    }

    private fun officialDiscoveryError(error: Exception): String =
        (error as? OfficialConnectionFailure)?.message ?: admissionText(R.string.official_discovery_failure)

    private suspend fun discoverOfficialForEntry(): Instance? {
        val server = try {
            withContext(Dispatchers.IO) { inspectService(officialApi) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            notice = officialDiscoveryError(error)
            return null
        }
        if (server.auth != null || server.password) {
            notice = admissionText(R.string.official_short_admission_unavailable)
            return null
        }
        return server
    }

    private fun officialInvitationFor(server: Instance): String? {
        val invitation = deferredOfficialInvite ?: pendingInvitation?.takeIf(::isOfficialInvite)
        require(invitation == null || invitation.substringBeforeLast('/') == server.invites) {
            admissionText(R.string.official_invitation_mismatch)
        }
        return invitation
    }

    private fun activateOfficialSession(current: Session, invitation: String?) {
        connect(current.instance)
        deferredOfficialInvite = null
        pendingInvitation = invitation
        pairCode = null
        session = current
        serviceHistory = connections.history()
    }

    fun admit(code: String) = act {
        require(code.isNotBlank()) { L10n.text(R.string.ui_enter_your_invitation_code) }
        val server = requireNotNull(instance)
        require(!isOfficialDeviceService(server)) { L10n.text(R.string.ui_the_official_service_only_accepts_five_character_device_invitation_codes) }
        if (server.deviceInvite) {
            val app = getApplication<Application>()
            val pass = session?.pass ?: connectionPass
            session = withContext(Dispatchers.IO) {
                val device = AlbumDeviceIdentity(app, server)
                val invite = code.trim().lowercase()
                val tag = device.tag()
                val bearer = AndroidAdmission.credential(tag, invite)
                val admitted = Session(server, bearer, pass, AlbumKeyStore(app, server.api)).also {
                    val proof = JSONObject().put("code", invite).put("androidDevice", tag)
                    check(JSONObject(it.call("/admission/android", "POST", proof)).getBoolean("admitted"))
                }
                device.install(admitted.bearer)
                connections.select(admitted)
                admitted
            }
        } else {
            val current = requireNotNull(session)
            withContext(Dispatchers.IO) { current.call("/admission","POST",JSONObject().put("code",code.trim())) }
        }
        loadAlbums()
    }
    private var retainedDevice: Session? = null
    private var openedInvitation: String? = null

    private suspend fun openPendingInvitation() {
        val url = pendingInvitation ?: return
        stage = "join"
        previewSelected(url)
        openedInvitation = url
        pendingInvitation = null
    }
    private suspend fun loadAlbums(verifiedAlbums: List<RemoteAlbum>? = null) {
        val current = requireNotNull(session)
        stage = "albums"
        listError = null
        try {
            applyAlbumList(verifiedAlbums ?: withContext(Dispatchers.IO) { current.albums() })
            hasLoadedList = true
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (error is AlbumFailure && (error.status == 401 ||
                    (error.admissionDenied || error.code == "CONNECTION_REQUIRED"))) throw error
            listError = displayError(error, L10n.text(R.string.ui_couldnt_load_albums_try_again))
            return
        }
        canCreate = null
        if (current.instance.deviceInvite && retainedDevice !== current) {
            retainedDevice = current
            viewModelScope.launch {
                val saved = withContext(Dispatchers.IO) {
                    AlbumDeviceIdentity(getApplication(),current.instance).retain(current.bearer)
                }
                if (!saved && retainedDevice === current) retainedDevice = null
            }
        }
        directory = try {
            withContext(Dispatchers.IO) { JSONObject(current.call("/instance")) }
        } catch (e: AlbumFailure) {
            if (e.status != 404) throw e
            null
        }
        canCreate = directory?.optBoolean("canCreate", true) ?: true
        try { applications=withContext(Dispatchers.IO){author.applications()} } catch(e:AlbumFailure) { if(e.status!=404) throw e; applications=emptyList() }
        if (pairCode != null) { instanceParent = "albums"; stage = "instance" }
        openPendingInvitation()
    }
    private fun invalidatePreviews() {
        previews.invalidate()
        coverRevision++
        viewModelScope.launch(Dispatchers.IO) { previews.removeInvalidated() }
    }

    private fun applyAlbumList(latest: List<RemoteAlbum>) {
        val byID = latest.associateBy { it.id }
        val removed = albums.filterNot { it.id in byID }
        removed.forEach { jobs.remove(it.id)?.cancel() }
        for (previous in albums) {
            val updated = byID[previous.id] ?: continue
            val transfers = jobs[previous.id] ?: continue
            if (previous.download && !updated.download) transfers.batch.stop()
            if (previous.access == "contribute" && updated.access != "contribute") {
                transfers.uploadJob?.cancel()
                transfers.pendingPicks = emptyList()
                transfers.uploadFailure = null
                transfers.uploadQueue = emptyList()
                transfers.uploadStatus = ""
            }
        }
        if (removed.isNotEmpty() || albums.any { old ->
            byID[old.id]?.let { it.revision != old.revision } == true
        }) invalidatePreviews()
        albums = latest
    }

    private fun closeRevokedAlbum() {
        stage = "albums"
        album = null
        membership = null
        resetItems()
    }

    private suspend fun reconcileDeletion(current: Session) {
        val latest = withContext(Dispatchers.IO) { current.albums() }
        if (session !== current) return
        applyAlbumList(latest)
        val opened = album ?: return
        val updated = latest.find { it.id == opened.id }
        if (updated == null) closeRevokedAlbum()
        else {
            album = updated
            if (!updated.manage) membership = null
            if (stage == "items") readAlbumItems(updated) else mediaNeedsRefresh = true
        }
    }

    fun delete(albumID: String, action: AlbumDestructiveAction, complete: (Exception?) -> Unit) =
        act { deleteConfirmed(albumID, action, complete = complete) }

    fun deletePhotos(albumID: String, ids: Set<String>, fromSelection: Boolean, retainedFailures: Set<String>,
        complete: (Map<String, Exception>) -> Unit) = act {
        val current = requireNotNull(session)
        val failures = linkedMapOf<String, Exception>()
        var refresh = false
        // Use the same authorization and durable operation key as a single deletion.
        for (id in ids) {
            if (session !== current || album?.id != albumID) break
            deleteConfirmed(albumID, AlbumDestructiveAction.DeletePhoto(id), refreshImmediately = false) { error ->
                if (error == null || error is AlbumFailure && error.code == "PHOTO_NOT_FOUND") {
                    refresh = true
                } else {
                    failures[id] = error
                    if (!AlbumDestructiveAction.retryable(error)) refresh = true
                }
            }
        }
        if (refresh && session === current && album?.id == albumID &&
            failures.values.none(AlbumDestructiveAction::retryable)) refreshAfterDeletion(current)
        if (fromSelection && session === current && album?.id == albumID && selecting) {
            selected = selectableIds.intersect(failures.keys + retainedFailures)
        }
        complete(failures)
    }

    private suspend fun deleteConfirmed(albumID: String, action: AlbumDestructiveAction,
        refreshImmediately: Boolean = true, complete: (Exception?) -> Unit) {
        val current = requireNotNull(session)
        val target = listedAlbum
        val allowed = if (action is AlbumDestructiveAction.DeletePhoto) {
            items.find { it.id == action.id }?.let { AlbumDestructiveAction.forPhoto(target, deletionCapabilities, it) }
        } else AlbumDestructiveAction.forAlbum(target, deletionCapabilities)
        if (target?.id != albumID || action != allowed) {
            complete(AlbumFailure(403, "MEMBERSHIP_CHANGED", 0, L10n.text(R.string.ui_your_permissions_or_membership_have_changed_please_confirm_again)))
            return
        }
        val identity = MessageDigest.getInstance("SHA-256").digest(
            listOf(current.instance.api, current.member ?: current.bearer, albumID, action.path)
                .joinToString("\n").toByteArray()).joinToString("") { "%02x".format(it) }
        try {
            withContext(Dispatchers.IO) {
                val previous = pendingDeletions.getString(identity, null)?.let {
                    runCatching { JSONObject(it) }.getOrNull()
                }?.takeIf { (it.opt("condition") as? String) == action.condition }
                val now = System.currentTimeMillis()
                if (previous != null && now - previous.getLong("started") >= 7 * 86_400_000L) {
                    pendingDeletions.edit().remove(identity).commit()
                    throw AlbumFailure(409, "RECEIPT_EXPIRED", 0, L10n.text(R.string.ui_this_confirmation_has_expired_refresh_and_confirm_again_2))
                }
                val operation = previous?.getString("key")?.let(UUID::fromString) ?: UUID.randomUUID()
                if (previous == null) {
                    val pending = JSONObject().put("key", operation.toString()).put("started", now)
                        .put("condition", action.condition)
                    if (!pendingDeletions.edit().putString(identity, pending.toString()).commit()) {
                        throw java.io.IOException(L10n.text(R.string.ui_couldnt_save_changes_try_again))
                    }
                }
                current.delete(target, action, operation)
                pendingDeletions.edit().remove(identity).apply()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            if (!AlbumDestructiveAction.retryable(error)) {
                pendingDeletions.edit().remove(identity).apply()
                if (error is AlbumFailure) {
                    if (error.code == "PHOTO_NOT_FOUND") {
                        updateItems(items.filterNot { it.id == action.photoID })
                    }
                    if (error.status == 401 || (error.admissionDenied || error.code == "CONNECTION_REQUIRED")) {
                        handle(error)
                    } else {
                        if (error.status == 412) {
                            album = album?.copy(membershipETag = null)
                            albums = albums.map { if (it.id == albumID) it.copy(membershipETag = null) else it }
                        }
                        if (refreshImmediately) refreshAfterDeletion(current)
                    }
                }
            }
            complete(error)
            return
        }
        if (action.photoID != null) {
            updateItems(items.filterNot { it.id == action.photoID })
            mediaNeedsRefresh = true
        } else {
            invalidatePreviews()
            jobs.remove(albumID)?.cancel()
            albums = albums.filterNot { it.id == albumID }
            closeRevokedAlbum()
        }
        if (refreshImmediately) refreshAfterDeletion(current)
        complete(null)
    }

    private suspend fun refreshAfterDeletion(current: Session) {
        try {
            reconcileDeletion(current)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            if (error is AlbumFailure && (error.status == 401 ||
                    (error.admissionDenied || error.code == "CONNECTION_REQUIRED"))) handle(error)
            else mediaNeedsRefresh = true
        }
    }

    var refreshingMedia by mutableStateOf(false); private set
    var mediaLoadFailed by mutableStateOf(false); private set
    var mediaErrorVersion by mutableIntStateOf(0); private set
    fun refreshMedia() = act {
        val a=album ?: return@act
        refreshingMedia=true
        try {
            readAlbumItems(a)
        } finally {refreshingMedia=false}
    }
    fun refresh() = act { loadAlbums() }
    fun open(a: RemoteAlbum) = act {
        resetItems()
        album = a
        stage = "items"
        readAlbumItems(a)
    }
    val pendingUploadCount get() = currentTransfers.pendingCount
    val uploadStatus get() = currentTransfers.uploadStatus
    fun upload(uris: List<android.net.Uri> = emptyList()) {
        val a = album ?: return
        val current = session ?: return
        val state = jobs.getOrPut(a.id) { AlbumTransfers() }
        if (busy || state.uploading || a.locked || a.access != "contribute") return
        if (uris.isNotEmpty()) {
            if (state.pendingCount > 0) return
            state.pendingPicks = uris
            state.uploadTotal = 0
        }
        if (state.pendingCount == 0) return
        state.uploadFailure = null
        revision++
        state.uploading = true
        state.stopUpload = false
        state.uploadJob = viewModelScope.launch {
            val service = AlbumUploads(getApplication(), current)
            val job = coroutineContext.job
            try {
                val picks = state.pendingPicks
                if (picks.isNotEmpty()) {
                    state.uploadStatus = L10n.text(R.string.ui_preparing_upload)
                    state.uploadQueue = withContext(Dispatchers.IO) {
                        NativeLivePhoto.group(getApplication<Application>().contentResolver, picks)
                    }
                    state.pendingPicks = emptyList()
                    state.uploadTotal = state.uploadQueue.size
                }
                while (state.uploadQueue.isNotEmpty() && !state.stopUpload) {
                    val entry = state.uploadQueue.first()
                    state.uploadFraction = null
                    state.uploadStatus = L10n.text(R.string.ui_preparing_upload_remaining) + state.uploadQueue.size + L10n.text(R.string.ui_items)
                    withContext(Dispatchers.IO) {
                        service.send(a, entry, {
                            job.ensureActive()
                            if (state.stopUpload) throw CancellationException("Upload stopped")
                        }) { n, size ->
                            state.uploadFraction = n.toFloat() / size
                            state.uploadStatus = L10n.text(R.string.ui_uploading_1_2_b, n, size)
                        }
                    }
                    state.uploadQueue = state.uploadQueue.drop(1)
                }
                state.uploadStatus = if (state.uploadQueue.isEmpty()) L10n.text(R.string.ui_upload_complete) else L10n.text(R.string.ui_stopped_remaining) + state.uploadQueue.size + L10n.text(R.string.ui_items)
            } catch (cancelled: CancellationException) {
                if (!state.stopUpload) throw cancelled
                state.uploadStatus = L10n.text(R.string.ui_stopped_remaining) + state.pendingCount + L10n.text(R.string.ui_items)
            } catch (error: Exception) {
                if (!state.stopUpload) {
                    state.uploadStatus = ""
                    state.uploadFailure = displayError(error, L10n.text(R.string.ui_upload_failed_try_again))
                    if (session === current && error is AlbumFailure && error.status == 401) handle(error)
                }
            } finally {
                if (state.uploadTotal > state.uploadQueue.size && session === current && album?.id == a.id && stage == "items") {
                    val started = revision
                    viewModelScope.launch {
                        try {
                            val rows = withContext(Dispatchers.IO) { current.items(a) }
                            if (started == revision && session === current && album?.id == a.id) updateItems(rows)
                        } catch (cancelled: CancellationException) { throw cancelled }
                        catch (failure: Exception) {
                            if (session === current && album?.id == a.id) {
                                if (failure is AlbumFailure && failure.status in setOf(401, 403)) handle(failure)
                                else mediaNeedsRefresh = true
                            }
                        }
                    }
                }
                state.stopUpload = false
                state.uploading = false
                state.uploadFraction = null
                state.uploadJob = null
            }
        }
    }
    fun stopUpload() {
        val state = currentTransfers
        if (state.uploading && !state.stopUpload) {
            state.stopUpload = true
            state.uploadJob?.cancel()
        }
    }
    fun discardUploads() {
        val state = currentTransfers
        if (!state.uploading) {
            state.pendingPicks = emptyList()
            state.uploadQueue = emptyList()
            state.uploadStatus = ""
            state.uploadFailure = null
            state.uploadTotal = 0
        }
    }
    var selecting: Boolean
        get() = currentTransfers.selecting
        private set(value) { album?.id?.let { jobs.getOrPut(it) { AlbumTransfers() }.selecting = value } }
    fun changeSelection() {
        if(!busy && !running) { selecting=!selecting; selected=emptySet() }
    }
    fun toggle(id: String) { if(!running) selected=if(id in selected) selected-id else selected+id }
    fun photoDeletion(item: RemoteItem) = AlbumDestructiveAction.forPhoto(listedAlbum, deletionCapabilities, item)
    fun canReadOriginal(item: RemoteItem) = album?.download == true && item.supported
    fun canSave(item: RemoteItem) = canReadOriginal(item) && item.id !in saved
    fun canSelect(item: RemoteItem) = canSave(item) || photoDeletion(item) != null
    val canSelectMedia get() = album?.download == true || items.any { photoDeletion(it) != null }
    private val selectableIds get() = items.filter(::canSelect).map { it.id }.toSet()
    val allSelected get() = selected.isNotEmpty() && selected == selectableIds
    fun all() { if (!running) selected = if (allSelected) emptySet() else selectableIds }
    fun stop() { currentTransfers.batch.stop() }
    override fun onCleared() { leaveTransfers(); super.onCleared() }
    fun download(ids: Set<String>) {
        val a=album ?: return; val s=session ?: return
        if (busy || running) return
        val queue = items.filter { it.id in ids && canSave(it) }
        if(queue.isEmpty()) return
        revision++
        val state = jobs.getOrPut(a.id) { AlbumTransfers() }
        notice = ""
        val transfer = AlbumFileTransfer(getApplication(), s)
        state.batch.start(viewModelScope, queue, save = { item, stopped ->
            state.failed = state.failed - item.id
            withContext(Dispatchers.IO) {
                transfer.save(a, item, stopped, writing = {
                    state.batch.progress.value = TransferState(item.original.name, item.transferSize, item.transferSize, writing = true)
                }) { bytes, waiting ->
                    state.batch.progress.value = TransferState(item.original.name, bytes, item.transferSize, waiting)
                }
            }
            state.saved = state.saved + item.id
            state.selected -= item.id
            if (state.selected.isEmpty()) state.selecting = false
        }, failed = { item, error ->
            state.failed = state.failed + (item.id to displayError(error, L10n.text(R.string.ui_download_failed_try_again)))
            if (state.selecting) state.selected += item.id
            val denied = error is AlbumFailure && (error.status == 401 || error.status == 403)
            if (denied && session === s && ((error as AlbumFailure).status == 401 || album?.id == a.id)) handle(error)
            denied
        })
    }
}
