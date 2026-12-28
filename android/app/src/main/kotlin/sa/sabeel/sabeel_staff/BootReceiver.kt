package sa.sabeel.sabeel_staff

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * وضع شاشة العميل (TAS-3445): بعد تشغيل الجهاز يفتح التطبيق على الشاشة وحده إن كان الجهاز شاشةً للعميل.
 * الوضع محفوظ في تفضيلات Flutter (flutter.csMode). وإن منع النظام الفتح من الخلفية، يفتح التطبيق
 * بوصفه «الشاشة الرئيسية» المختارة (CustomerDisplayHome).
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != "android.intent.action.QUICKBOOT_POWERON") return
        // الشاشة الأمامية لأجهزة الشاشتين (BUG-4064) تعود وحدها، والشاشة الرئيسية تبقى للكاشير
        SecondScreenService.startIfEnabled(context)
        if (SecondScreenService.enabled(context) && SecondScreenService.display(context) != null) return
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (!prefs.getBoolean("flutter.csMode", false)) return
        context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
    }
}
