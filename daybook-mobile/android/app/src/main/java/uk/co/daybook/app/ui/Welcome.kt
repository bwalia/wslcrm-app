package uk.co.daybook.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import uk.co.daybook.app.AppViewModel
import uk.co.daybook.app.BuildConfig
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.LoginResult

/** The screens before signing in. */
enum class Front { WELCOME, DEMOS, SIGN_IN }

@Composable
fun FrontScreens(app: AppViewModel, front: Front, go: (Front) -> Unit) = when (front) {
    Front.WELCOME -> Welcome(app, go)
    Front.DEMOS -> {
        val list by app.demoList.collectAsStateWithLifecycle()
        FrontPage("Explore a demo", back = { go(Front.WELCOME) }) {
            demoCards(app, list)
            item { QuietButton("I have an account") { go(Front.SIGN_IN) } }
        }
    }
    Front.SIGN_IN -> SignIn(app, go)
}

@Composable
fun FrontPage(title: String, back: (() -> Unit)?, content: LazyListScope.() -> Unit) {
    Column(Modifier.fillMaxSize().background(LocalPalette.current.bg).safeDrawingPadding().imePadding()) {
        if (back != null) {
            Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(back) { Icon(Icons.Back, "Back") }
                Text(title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
            }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

@Composable
private fun Welcome(app: AppViewModel, go: (Front) -> Unit) {
    val message by app.message.collectAsStateWithLifecycle()
    FrontPage("", back = null) {
        item {
            Column(Modifier.padding(top = 56.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(BuildConfig.APP_NAME, style = MaterialTheme.typography.titleLarge, color = LocalPalette.current.gold)
                Text("Your books and tax, sorted", style = MaterialTheme.typography.displaySmall, modifier = Modifier.semantics { heading() })
                Text("Daybook reads your bank statements, puts each line in the right category and shows what tax to set aside. You check it and you sign.", style = MaterialTheme.typography.bodyLarge)
            }
        }
        message?.let { item { Block(color = LocalPalette.current.amberTint) { Text(it) } } }
        item { BigButton("Explore a demo") { app.say(null); go(Front.DEMOS) } }
        item { QuietButton("Sign in") { app.say(null); go(Front.SIGN_IN) } }
        item { Note("New to Daybook? Look round a demo first: no account needed. You can start your own at daybook.co.uk.") }
        item { Note("Daybook gives information, not tax advice.") }
    }
}

@Composable
private fun SignIn(app: AppViewModel, go: (Front) -> Unit) {
    val scope = rememberCoroutineScope()
    // Kept in memory only: never written to saved state.
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var show by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var waiting by remember { mutableStateOf<LoginResult.CodeNeeded?>(null) }

    fun attempt(work: suspend () -> Unit) {
        if (busy) return
        busy = true
        problem = null
        info = null
        scope.launch {
            try {
                work()
            } catch (error: ApiError) {
                problem = error.message
            } finally {
                busy = false
            }
        }
    }

    val challenge = waiting
    FrontPage(if (challenge == null) "Sign in" else "Enter your code", back = { if (challenge == null) go(Front.WELCOME) else { waiting = null; code = ""; problem = null } }) {
        problem?.let { text ->
            item { Column(Modifier.semantics { liveRegion = LiveRegionMode.Assertive }) { Block(color = LocalPalette.current.redTint) { Text(text) } } }
        }
        info?.let { text -> item { Block(color = LocalPalette.current.accentTint) { Text(text) } } }
        if (challenge == null) {
            val send = { attempt { waiting = app.login(email, password); if (waiting != null) password = "" } }
            item {
                OutlinedTextField(
                    email, { email = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.EmailAddress },
                    label = { Text("Email") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next, autoCorrectEnabled = false),
                )
            }
            item {
                OutlinedTextField(
                    password, { password = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.Password },
                    label = { Text("Password") }, singleLine = true,
                    visualTransformation = if (show) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = { TextButton({ show = !show }) { Text(if (show) "Hide" else "Show") } },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go, autoCorrectEnabled = false),
                    keyboardActions = KeyboardActions(onGo = { if (email.isNotBlank() && password.isNotEmpty()) send() }),
                )
            }
            item { BigButton("Sign in", enabled = email.isNotBlank() && password.isNotEmpty(), busy = busy) { send() } }
            item { Note("Forgotten your password? Reset it on the website.") }
        } else {
            val send = { attempt { app.verify(challenge.sessionToken, code) } }
            item { Text("We emailed a code to ${challenge.email ?: "you"}. It works for 5 minutes.") }
            item {
                OutlinedTextField(
                    code, { code = it.filter(Char::isDigit).take(8) }, Modifier.fillMaxWidth().semantics { contentType = ContentType.SmsOtpCode },
                    label = { Text("Code") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Go),
                    keyboardActions = KeyboardActions(onGo = { if (code.length >= 4) send() }),
                )
            }
            item { BigButton("Continue", enabled = code.length >= 4, busy = busy) { send() } }
            item { QuietButton("Send a new code", enabled = !busy) { attempt { app.resend(challenge.sessionToken); info = "We've sent a new code." } } }
        }
    }
}

/** Shown over the person's own account after five minutes away. */
@Composable
fun LockedScreen(onUnlock: () -> Unit, onSignOut: () -> Unit) = FrontPage("", back = null) {
    item {
        Column(Modifier.padding(top = 72.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(BuildConfig.APP_NAME, style = MaterialTheme.typography.displaySmall, modifier = Modifier.semantics { heading() })
            Text("Locked, to keep your figures private.", style = MaterialTheme.typography.bodyLarge)
        }
    }
    item { BigButton("Unlock", onClick = onUnlock) }
    item { QuietButton("Sign out", onClick = onSignOut) }
}
