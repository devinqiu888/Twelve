package com.example.twelve

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.credentials.*
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
internal fun OfficialSignInButtons(server: Instance, busy: Boolean, authenticated: (String) -> Unit) {
    val audience = stringResource(R.string.google_server_client_id)
    if (audience.isBlank() || server.auth != "feedmebro-v1" || server.authBase != "https://api.example.com") return
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var requesting by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    OutlinedButton(enabled = !busy && !requesting, onClick = {
        requesting = true
        error = ""
        scope.launch {
            try {
                val option = GetSignInWithGoogleOption.Builder(audience).build()
                val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
                val credential = CredentialManager.create(context).getCredential(context, request).credential
                require(credential is CustomCredential && credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL)
                authenticated(GoogleIdTokenCredential.createFrom(credential.data).idToken)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: GetCredentialCancellationException) { /* Account chooser dismissed. */ }
            catch (_: NoCredentialException) { error = L10n.text(R.string.ui_no_google_account_is_available_on_this_device) }
            catch (_: Exception) { error = L10n.text(R.string.ui_google_sign_in_is_temporarily_unavailable_try_again_or_sign) }
            finally { requesting = false }
        }
    }) { Text(L10n.text(R.string.ui_sign_in_with_google)) }
    if (error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.error)
}
