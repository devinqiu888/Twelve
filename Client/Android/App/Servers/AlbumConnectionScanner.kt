package com.example.twelve

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.mlkit.vision.MlKitAnalyzer
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailabilityLight
import com.google.android.gms.tasks.Task
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.barcode.BarcodeScanner
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.mlkit.vision.common.InputImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

@Composable internal fun AlbumConnectionScanner(close: () -> Unit, found: (Uri) -> Unit,
    accepts: (Uri) -> Boolean = { AlbumLink.parse(it) != null }) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val scanner = remember { BarcodeScanning.getClient(BarcodeScannerOptions.Builder()
        .setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()) }
    DisposableEffect(scanner) { onDispose { scanner.close() } }
    var message by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }
    var cameraActive by remember { mutableStateOf(false) }
    var useGoogleScanner by remember {
        mutableStateOf(GoogleApiAvailabilityLight.getInstance().isGooglePlayServicesAvailable(context) ==
            ConnectionResult.SUCCESS)
    }
    fun validLink(value: String): Uri? = Uri.parse(value).takeIf(accepts)
    fun deliver(uri: Uri) {
        close()
        found(uri)
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) cameraActive = true else message = R.string.qr_camera_permission
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            busy = true
            message = null
            try {
                val bitmap = withContext(Dispatchers.IO) {
                    ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                        decoder.setTargetSampleSize(((maxOf(info.size.width, info.size.height).toLong() + 2047) / 2048).toInt())
                    }
                }
                val result = scanner.process(InputImage.fromBitmap(bitmap, 0)).awaitScan()
                    .firstNotNullOfOrNull { it.rawValue?.let(::validLink) }
                if (result == null) message = R.string.qr_photo_unrecognized else deliver(result)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { message = R.string.qr_photo_unrecognized }
            finally { busy = false }
        }
    }
    fun scan() {
        message = null
        if (!useGoogleScanner) {
            if (context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                cameraActive = true
            } else permission.launch(Manifest.permission.CAMERA)
            return
        }
        scope.launch {
            busy = true
            try {
                val options = GmsBarcodeScannerOptions.Builder()
                    .setBarcodeFormats(Barcode.FORMAT_QR_CODE).enableAutoZoom().build()
                val qr = GmsBarcodeScanning.getClient(context, options).startScan().awaitScan()
                val uri = qr.rawValue?.let(::validLink)
                if (uri == null) message = R.string.qr_invalid_link else deliver(uri)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                if ((error as? MlKitException)?.errorCode != MlKitException.CODE_SCANNER_CANCELLED) {
                    useGoogleScanner = false
                    message = R.string.qr_google_unavailable
                }
            } finally { busy = false }
        }
    }

    AlertDialog(onDismissRequest = close, title = { Text(stringResource(R.string.qr_title)) }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (cameraActive) {
                BundledQrCamera(scanner, onCodes = { codes ->
                    val uri = codes.firstNotNullOfOrNull { it.rawValue?.let(::validLink) }
                    if (uri != null) {
                        cameraActive = false
                        deliver(uri)
                    } else if (codes.isNotEmpty()) message = R.string.qr_invalid_link
                }, onUnavailable = {
                    cameraActive = false
                    message = R.string.qr_camera_unavailable
                })
            } else {
                FilledTonalButton(::scan, enabled = !busy, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.qr_use_camera))
                }
                OutlinedButton({ photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                    enabled = !busy, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.qr_use_photo))
                }
            }
            if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            message?.let { AlbumNotice(stringResource(it), error = true) }
        }
    }, confirmButton = {
        TextButton(onClick = close) { Text(stringResource(R.string.qr_close)) }
    })
}

@Composable
private fun BundledQrCamera(scanner: BarcodeScanner, onCodes: (List<Barcode>) -> Unit, onUnavailable: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val executor = remember(context) { ContextCompat.getMainExecutor(context) }
    val controller = remember(context) { LifecycleCameraController(context) }
    val reportCodes by rememberUpdatedState(onCodes)
    val reportFailure by rememberUpdatedState(onUnavailable)
    DisposableEffect(controller, owner, scanner) {
        var active = true
        try {
            controller.cameraSelector = CameraSelector.DEFAULT_BACK_CAMERA
            controller.setEnabledUseCases(CameraController.IMAGE_ANALYSIS)
            controller.setImageAnalysisAnalyzer(executor, MlKitAnalyzer(listOf(scanner),
                ImageAnalysis.COORDINATE_SYSTEM_ORIGINAL, executor) { result ->
                if (active) {
                    val codes = result.getValue(scanner)
                    if (codes != null) reportCodes(codes)
                    else if (result.getThrowable(scanner) != null) reportFailure()
                }
            })
            controller.bindToLifecycle(owner)
            controller.initializationFuture.addListener({
                try {
                    controller.initializationFuture.get()
                    if (active && !controller.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) reportFailure()
                } catch (_: Exception) {
                    if (active) reportFailure()
                }
            }, executor)
        } catch (_: Exception) {
            reportFailure()
        }
        onDispose {
            active = false
            controller.clearImageAnalysisAnalyzer()
            controller.unbind()
        }
    }
    AndroidView(
        factory = { PreviewView(it).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } },
        modifier = Modifier.fillMaxWidth().height(270.dp),
        update = { it.controller = controller },
        onRelease = { it.controller = null }
    )
}

private suspend fun <T> Task<T>.awaitScan(): T = suspendCancellableCoroutine { continuation ->
    addOnCompleteListener { task ->
        when {
            task.isCanceled -> continuation.cancel()
            task.isSuccessful -> continuation.resume(task.result)
            else -> continuation.resumeWithException(requireNotNull(task.exception))
        }
    }
}
