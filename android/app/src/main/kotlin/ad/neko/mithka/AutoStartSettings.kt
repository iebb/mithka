package ad.neko.mithka

import android.app.AppOpsManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.Settings
import java.util.Locale

/**
 * The OEM "自启动" switch behind background delivery.
 *
 * Android has no public autostart permission; MIUI/HyperOS, EMUI, ColorOS,
 * OriginOS and friends each ship their own switch, and only MIUI exposes a
 * readable state (its hidden AppOps op 10008). The settings row therefore
 * offers the page on every known vendor, but only claims "not allowed" where
 * that state can actually be read — a stock Android device gets no row at all.
 */
object AutoStartSettings {
    /** MIUI's hidden app-op: MODE_ALLOWED means 自启动 is allowed. */
    private const val OP_AUTO_START = 10008

    private const val PREFS = "mithka_push"
    private const val KEY_REQUESTED = "auto_start_requested"

    private val MIUI_BRANDS = setOf("xiaomi", "redmi", "poco")

    private enum class Vendor { xiaomi, huawei, oppo, vivo, letv, meizu }

    /**
     * [granted] is null when the ROM has no readable state — the row then
     * retires itself after the first visit ([requested]) instead of nagging
     * forever about a switch nobody can verify.
     */
    fun state(context: Context): Map<String, Any?> {
        val vendor = vendor()
        return mapOf(
            "granted" to autostartGranted(context),
            "requested" to requested(context),
            "canOpen" to (vendor != null),
        )
    }

    /** Opens the vendor's autostart page; falls back to the app's own page. */
    fun open(context: Context): Boolean {
        for (component in candidates(vendor())) {
            val intent = Intent().apply {
                this.component = component
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (tryStart(context, intent)) {
                markRequested(context)
                return true
            }
        }
        val fallback = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:${context.packageName}"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val opened = tryStart(context, fallback)
        if (opened) markRequested(context)
        return opened
    }

    private fun tryStart(context: Context, intent: Intent): Boolean = try {
        context.startActivity(intent)
        true
    } catch (_: Throwable) {
        // An absent activity, a vendor rename, or a hidden component: try the
        // next candidate rather than dead-ending the tap.
        false
    }

    private fun autostartGranted(context: Context): Boolean? {
        if (!isMiui()) return null
        return try {
            val appOps =
                context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val method = AppOpsManager::class.java.getMethod(
                "checkOpNoThrow",
                Integer.TYPE,
                Integer.TYPE,
                String::class.java,
            )
            val mode =
                method.invoke(appOps, OP_AUTO_START, Process.myUid(), context.packageName) as Int
            mode == AppOpsManager.MODE_ALLOWED
        } catch (_: Throwable) {
            null
        }
    }

    private fun isMiui(): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase(Locale.ROOT)
        val brand = Build.BRAND.lowercase(Locale.ROOT)
        return manufacturer in MIUI_BRANDS || brand in MIUI_BRANDS
    }

    private fun vendor(): Vendor? =
        when (Build.MANUFACTURER.lowercase(Locale.ROOT)) {
            "xiaomi", "redmi", "poco" -> Vendor.xiaomi
            "huawei", "honor" -> Vendor.huawei
            "oppo", "realme", "oneplus" -> Vendor.oppo
            "vivo", "iqoo" -> Vendor.vivo
            "letv" -> Vendor.letv
            "meizu" -> Vendor.meizu
            else -> null
        }

    private fun candidates(vendor: Vendor?): List<ComponentName> = when (vendor) {
        Vendor.xiaomi -> listOf(
            ComponentName(
                "com.miui.securitycenter",
                "com.miui.permcenter.autostart.AutoStartManagementActivity",
            ),
        )
        Vendor.huawei -> listOf(
            ComponentName(
                "com.huawei.systemmanager",
                "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            ),
            ComponentName(
                "com.huawei.systemmanager",
                "com.huawei.systemmanager.optimize.process.ProtectActivity",
            ),
        )
        Vendor.oppo -> listOf(
            ComponentName(
                "com.coloros.safecenter",
                "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            ),
            ComponentName(
                "com.coloros.safecenter",
                "com.coloros.safecenter.startupapp.StartupAppListActivity",
            ),
            ComponentName(
                "com.oplus.safecenter",
                "com.oplus.safecenter.permission.startup.StartupAppListActivity",
            ),
        )
        Vendor.vivo -> listOf(
            ComponentName(
                "com.vivo.permissionmanager",
                "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            ),
            ComponentName(
                "com.iqoo.secure",
                "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            ),
        )
        Vendor.letv -> listOf(
            ComponentName(
                "com.letv.android.letvsafe",
                "com.letv.android.letvsafe.AutobootManageActivity",
            ),
        )
        Vendor.meizu -> listOf(
            ComponentName(
                "com.meizu.safe",
                "com.meizu.safe.permission.SmartBGActivity",
            ),
        )
        null -> emptyList()
    }

    private fun requested(context: Context): Boolean =
        prefs(context).getBoolean(KEY_REQUESTED, false)

    private fun markRequested(context: Context) {
        prefs(context).edit().putBoolean(KEY_REQUESTED, true).apply()
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
