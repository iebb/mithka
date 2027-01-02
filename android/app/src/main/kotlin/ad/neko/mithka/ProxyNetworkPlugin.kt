//
//  ProxyNetworkPlugin.kt
//
//  Native side of `mithka/proxy_network`: reports the active bearer (VPN /
//  mobile data / Wi-Fi) and whether the device currently has internet, so Dart
//  can disable/restore the enabled custom proxy when the user's selected
//  network conditions match.
//
//  Registers in MainActivity.configureFlutterEngine alongside WebProxyBridge.
package ad.neko.mithka

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Reports the active bearer and whether the device has internet right now. */
private data class ProxySnapshot(
  val vpn: Boolean,
  val cellular: Boolean,
  val wifi: Boolean,
  val hasNetwork: Boolean,
) {
  fun toMap() = mapOf<String, Any>(
    "vpn" to vpn,
    "cellular" to cellular,
    "wifi" to wifi,
    "hasNetwork" to hasNetwork,
  )
}

/**
 * Host-side proxy network monitor for `mithka/proxy_network`.
 * [start] registers a default network callback and returns the current
 * snapshot; [stop] unregisters it. Bearer changes push `onNetworkChanged` to
 * Dart with a deduped snapshot map.
 *
 * ConnectivityManager invokes NetworkCallback methods on its own binder /
 * handler threads. Every callback marshals onto [mainHandler] before
 * touching state or Flutter's MethodChannel, and coalesces bursts.
 */
class ProxyNetworkPlugin(
  context: Context,
  messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

  private val channel = MethodChannel(messenger, "mithka/proxy_network")
  private val manager =
      context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
          as? ConnectivityManager
  private val mainHandler = Handler(Looper.getMainLooper())
  private var callback: ConnectivityManager.NetworkCallback? = null
  private var lastKey: String? = null
  private var lastSnapshot =
      ProxySnapshot(vpn = false, cellular = false, wifi = false, hasNetwork = false)
  private var snapshotScheduled = false
  private var running = false
  private var disposed = false

  // Reusable runnables so stop()/dispose() remove ONLY our own callbacks from
  // mainHandler (never removeCallbacksAndMessages(null)).
  private val snapshotRunnable = Runnable {
    snapshotScheduled = false
    if (running && !disposed) {
      safePostSnapshot()
    }
  }

  private val lostSettleRunnable = Runnable {
    if (running && !disposed) {
      safePostSnapshot()
    }
  }

  private val lostFollowUpRunnable = Runnable {
    if (running && !disposed) {
      safePostSnapshot()
    }
  }

  init {
    channel.setMethodCallHandler(this)
  }

  /** Tear down channel and network callback. */
  fun dispose() {
    disposed = true
    stop()
    try {
      channel.setMethodCallHandler(null)
    } catch (_: Throwable) {
    }
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    if (disposed) {
      try {
        result.error("disposed", "ProxyNetworkPlugin disposed", null)
      } catch (_: Throwable) {
      }
      return
    }
    try {
      when (call.method) {
        "start" -> result.success(start())
        "getCurrent" -> result.success(currentSnapshot().toMap())
        "stop" -> {
          stop()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    } catch (t: Throwable) {
      try {
        result.error("network_unavailable", null, null)
      } catch (_: Throwable) {
      }
    }
  }

  /** Register the default network callback and return the current snapshot. */
  fun start(): Map<String, Any> {
    if (disposed) return currentSnapshot().toMap()
    lastKey = null
    if (callback == null && manager != null) {
      val nextCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
          postToMain { scheduleSnapshot() }
        }

        override fun onCapabilitiesChanged(
          network: Network,
          networkCapabilities: NetworkCapabilities,
        ) {
          // Posted to main and coalesced; bandwidth-only capability updates
          // produce an identical snapshot map and are deduped by lastKey.
          postToMain { scheduleSnapshot() }
        }

        override fun onLost(network: Network) {
          // Do not react directly on the callback thread to a hand-off blip:
          // settle on the main handler after 250ms and once more at 800ms.
          postToMain {
            if (!running || disposed) return@postToMain
            mainHandler.removeCallbacks(lostSettleRunnable)
            mainHandler.removeCallbacks(lostFollowUpRunnable)
            mainHandler.postDelayed(lostSettleRunnable, 250L)
            mainHandler.postDelayed(lostFollowUpRunnable, 800L)
          }
        }
      }
      try {
        manager.registerDefaultNetworkCallback(nextCallback)
        callback = nextCallback
        running = true
      } catch (t: Throwable) {
        callback = null
        running = false
      }
    } else {
      running = callback != null
    }
    // Push at most once (deduped against lastKey) and reuse the read for the
    // method result instead of reading ConnectivityManager twice.
    val snap = currentSnapshot()
    pushSnapshot(snap)
    return snap.toMap()
  }

  /** Unregister the callback and stop pushing. */
  fun stop() {
    running = false
    lastKey = null
    snapshotScheduled = false
    try {
      mainHandler.removeCallbacks(snapshotRunnable)
      mainHandler.removeCallbacks(lostSettleRunnable)
      mainHandler.removeCallbacks(lostFollowUpRunnable)
    } catch (_: Throwable) {
    }
    val registered = callback
    callback = null
    if (registered != null && manager != null) {
      try {
        manager.unregisterNetworkCallback(registered)
      } catch (t: Throwable) {
        // System may already have dropped the callback.
      }
    }
  }

  private fun postToMain(action: () -> Unit) {
    if (disposed) return
    try {
      mainHandler.post {
        if (disposed) return@post
        try {
          action()
        } catch (t: Throwable) {
          // Never let an exception escape a Handler runnable on main.
        }
      }
    } catch (_: Throwable) {
    }
  }

  /** Coalesce all snapshot requests in one main-loop window into one push. */
  private fun scheduleSnapshot() {
    if (!running || disposed || snapshotScheduled) return
    snapshotScheduled = true
    try {
      mainHandler.post(snapshotRunnable)
    } catch (t: Throwable) {
      snapshotScheduled = false
    }
  }

  /**
   * Read the active network's capabilities and build a snapshot. Falls back to
   * the last good reading on transient ConnectivityManager failures so a
   * hand-off never emits a bogus offline flicker.
   */
  private fun currentSnapshot(): ProxySnapshot {
    val cm = manager ?: return lastSnapshot
    return try {
      val active = cm.activeNetwork
      val caps = active?.let { cm.getNetworkCapabilities(it) }
      val snap = ProxySnapshot(
        vpn = caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true,
        cellular = caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true,
        wifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true,
        hasNetwork =
            caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true,
      )
      lastSnapshot = snap
      snap
    } catch (t: Throwable) {
      lastSnapshot
    }
  }

  private fun safePostSnapshot() {
    try {
      pushSnapshot(currentSnapshot())
    } catch (t: Throwable) {
      // Never propagate platform errors into main-loop or callback threads.
    }
  }

  /** Post [onNetworkChanged] to Dart (on main thread) when the map changed. */
  private fun pushSnapshot(snap: ProxySnapshot) {
    if (disposed) return
    val map = snap.toMap()
    val key = map.toString()
    if (key == lastKey) return
    lastKey = key
    try {
      channel.invokeMethod("onNetworkChanged", map)
    } catch (t: Throwable) {
      // Detached messenger / teardown race: drop this push rather than crash.
    }
  }
}
