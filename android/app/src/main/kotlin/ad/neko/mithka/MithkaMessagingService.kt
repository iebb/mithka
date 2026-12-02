package ad.neko.mithka

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONObject

/**
 * FCM delivery for a process with no Flutter engine attached.
 *
 * `firebase_messaging` only forwards a message to Dart when a background
 * isolate is registered, and this app registers none: TDLib lives in the
 * foreground engine, so a push that arrives while the process is cold has to
 * become a notification natively — the same path the UnifiedPush listener
 * takes through [PushFallbackNotifier].
 *
 * While a window is resumed, Dart owns the presentation (`FirebaseMessaging
 * .onMessage` feeds the in-app banner and the grouped system notification), so
 * this service stays quiet to avoid posting the message twice.
 */
class MithkaMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        if (data.isEmpty()) return
        if (PushServiceStore.foreground(this)) return
        // Telegram ships the push JSON under "p"; a plain data message keeps
        // its fields at the top level.
        val payload = data["p"]?.takeIf { it.isNotBlank() }
            ?: JSONObject(data as Map<*, *>).toString()
        PushFallbackNotifier.post(this, payload)
    }
}
