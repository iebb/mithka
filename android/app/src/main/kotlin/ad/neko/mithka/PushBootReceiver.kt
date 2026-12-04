package ad.neko.mithka

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Restarts the in-app keep-alive after a reboot, and after the app itself is
 * replaced: an update stops the foreground service and the system does not
 * send BOOT_COMPLETED, so without this the connection stays down until the
 * user opens the app.
 */
class PushBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        if (!PushServiceStore.keepAliveEnabled(context)) return
        PushKeepAliveService.start(context)
    }
}
