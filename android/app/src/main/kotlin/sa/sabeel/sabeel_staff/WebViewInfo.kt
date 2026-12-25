package sa.sabeel.sabeel_staff

import android.content.Context
import android.os.Build
import android.webkit.WebSettings
import android.webkit.WebView

/**
 * نسخة محرك الويب في الجهاز (TAS-3482)، للتشخيص فقط: تُرسل مع بيانات الجهاز فيراها الدعم في سجل المتجر،
 * ولا يُطلب من المستخدم تحديثها، فالصفحات تتكيف مع المحرك الموجود (جهاز رواء V10 POS: Chrome 97).
 * الحزمة من النظام في أندرويد 8 فأحدث، والنسخة من user agent المحرك في الأقدم.
 */
object WebViewInfo {
    private val CHROME = Regex("""Chrome/([\d.]+)""")

    /** package وversion (مثل 97.0.4692.98)، أو خريطة فارغة إن تعذّرت القراءة */
    fun info(context: Context): Map<String, String> {
        var pkg: String? = null
        var version: String? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            runCatching { WebView.getCurrentWebViewPackage() }.getOrNull()?.let {
                pkg = it.packageName
                version = it.versionName
            }
        }
        if (version.isNullOrBlank()) {
            val ua = runCatching { WebSettings.getDefaultUserAgent(context) }.getOrNull().orEmpty()
            version = CHROME.find(ua)?.groupValues?.get(1)
        }
        return buildMap {
            pkg?.let { put("package", it) }
            version?.let { put("version", it) }
        }
    }
}
