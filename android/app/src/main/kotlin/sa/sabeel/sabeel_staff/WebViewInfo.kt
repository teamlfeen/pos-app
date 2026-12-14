package sa.sabeel.sabeel_staff

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.webkit.WebSettings
import android.webkit.WebView

/**
 * محرك الويب في الجهاز (TAS-3482): التطبيق يعرض صفحات النظام وشاشة العميل بـ Android System WebView، ونسخته
 * تختلف عن المتصفح (جهاز رواء V10 POS: المتصفح حديث والمحرك Chrome 97). الحزمة من النظام في أندرويد 8 فأحدث،
 * وفي الأقدم من user agent المحرك نفسه.
 */
object WebViewInfo {
    private val CHROME = Regex("""Chrome/(\d+)\.[\d.]+""")

    /** package وversion (مثل 97.0.4692.98) وmajor، أو خريطة فارغة إن تعذّرت القراءة */
    fun info(context: Context): Map<String, Any> {
        var pkg: String? = null
        var version: String? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            runCatching { WebView.getCurrentWebViewPackage() }.getOrNull()?.let {
                pkg = it.packageName
                version = it.versionName
            }
        }
        val ua = runCatching { WebSettings.getDefaultUserAgent(context) }.getOrNull().orEmpty()
        val fromUa = CHROME.find(ua)
        if (version.isNullOrBlank()) version = fromUa?.value?.removePrefix("Chrome/")
        // رقم الإصدار الرئيسي من user agent أولًا: هو ما تراه الصفحات فعلًا
        val major = fromUa?.groupValues?.get(1)?.toIntOrNull() ?: version?.substringBefore('.')?.toIntOrNull()
        return buildMap {
            pkg?.let { put("package", it) }
            version?.let { put("version", it) }
            major?.let { put("major", it) }
        }
    }

    /** صفحة المحرك في المتجر، ثم صفحتها على الويب إن لم يكن في الجهاز متجر */
    fun openStore(context: Context, pkg: String?): Boolean {
        val id = pkg ?: "com.google.android.webview"
        val market = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (runCatching { context.startActivity(market) }.isSuccess) return true
        val web = Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return runCatching { context.startActivity(web) }.isSuccess
    }
}
