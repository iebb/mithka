package ad.neko.mithka

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONObject

/**
 * Native delivery for FCM messages that arrive with no Flutter engine attached.
 *
 * `firebase_messaging` routes every message through its own
 * FlutterFirebaseMessagingReceiver: with a resumed window it posts to
 * `FirebaseMessaging.onMessage`, and otherwise it hands the message to a
 * background isolate. This app registers no background handler — TDLib lives
 * in the foreground engine — so the background branch returns and the message
 * is dropped.
 *
 * A second `FirebaseMessagingService` cannot fill that gap. `MESSAGING_EVENT`
 * resolves to a single component, so declaring one competes with the plugin's:
 * if the plugin keeps it, nothing changes; if ours wins, `onMessage` goes
 * silent in the foreground. A broadcast is different — FCM delivers
 * `com.google.android.c2dm.intent.RECEIVE` to every matching receiver in the
 * package, so this receiver is purely additive: the plugin keeps its path
 * untouched, and the same message also becomes a notification whenever the
 * process has no Dart side to render it.
 */
class MithkaMessagingReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_RECEIVE) return
        val app = context.applicationContext
        // A resumed window owns presentation: `onMessage` feeds the in-app
        // banner and TDLib's own update posts the grouped notification.
        if (PushServiceStore.foreground(app)) return
        val extras = intent.extras ?: return
        val data = buildMap {
            for (key in extras.keySet()) {
                // Transport bookkeeping sent by FCM itself, never part of a
                // Telegram payload.
                if (key.startsWith("google.") || key == "from" || key == "message_type") {
                    continue
                }
                val value = extras.get(key)?.toString() ?: continue
                put(key, value)
            }
        }
        if (data.isEmpty()) return
        // Telegram ships the push JSON under "p"; a plain data message keeps
        // its fields at the top level.
        val payload = data["p"]?.takeIf { it.isNotBlank() }
            ?: JSONObject(data as Map<*, *>).toString()
        PushFallbackNotifier.post(app, payload)
    }

    private companion object {
        const val ACTION_RECEIVE = "com.google.android.c2dm.intent.RECEIVE"
    }
}
