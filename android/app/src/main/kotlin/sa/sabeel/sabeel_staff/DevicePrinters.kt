package sa.sabeel.sabeel_staff

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.print.PrintAttributes
import android.print.PrintManager
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel

/**
 * طابعة الجهاز (TAS-3284): الكشف بالخدمة المثبتة لا باسم الشركة المصنّعة (أجهزة كثيرة متوافقة مع Sunmi تحمل اسمًا آخر)،
 * والطباعة عبر خدمة الطباعة في أندرويد بديلًا لأي طابعة مدمجة لها إضافة طباعة.
 */
object DevicePrinters {
    private const val SUNMI = "woyou.aidlservice.jiuiv5"
    private val KNOWN = listOf(SUNMI, "com.imin.printerservice", "net.nyx.printerservice", "recieptservice.com.recieptservice", "com.senraise.printer", "com.iposprinter.iposprinterservice")

    /** الشركة والطراز، وهل خدمة Sunmi موجودة، وخدمات الطابعات المعروفة المثبتة، وإضافات الطباعة في أندرويد */
    fun info(context: Context): Map<String, Any> {
        val pm = context.packageManager
        val sunmi = pm.queryIntentServices(Intent("woyou.aidlservice.jiuiv5.IWoyouService").setPackage(SUNMI), 0).isNotEmpty()
        val known = KNOWN.filter { pkg -> runCatching { pm.getPackageInfo(pkg, 0) }.isSuccess }
        val printServices = pm.queryIntentServices(Intent("android.printservice.PrintService"), 0).map { it.serviceInfo.packageName }.distinct()
        val web = WebViewInfo.info(context)
        return mapOf(
            "manufacturer" to Build.MANUFACTURER, "brand" to Build.BRAND, "model" to Build.MODEL, "device" to Build.DEVICE,
            "android" to Build.VERSION.RELEASE, "sunmi_service" to sunmi, "printer_packages" to known, "print_services" to printServices,
            // محرك الويب مع بيانات الجهاز (TAS-3482): يراه التاجر والمنصة في الأجهزة
            "webview" to (web["version"] ?: ""), "webview_package" to (web["package"] ?: ""),
            // سجل اتصال طابعة البلوتوث (BUG-4551): للتشخيص في جهة الدعم فقط
            "bluetooth_log" to BluetoothPrinters.logLines(),
        )
    }

    private var printing: WebView? = null

    /** يحمّل صفحة الإيصال ويرسلها إلى خدمة الطباعة في أندرويد (نافذة الطباعة بورق 58 ملم) */
    @SuppressLint("SetJavaScriptEnabled")
    fun systemPrint(activity: Activity, url: String, name: String, result: MethodChannel.Result) {
        val web = WebView(activity)
        printing = web
        web.settings.javaScriptEnabled = true
        var done = false
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, loaded: String) {
                if (done) return
                done = true
                // بعد تحميل الخط والصور
                view.postDelayed({
                    val pm = activity.getSystemService(Context.PRINT_SERVICE) as PrintManager
                    val attrs = PrintAttributes.Builder()
                        .setMediaSize(PrintAttributes.MediaSize("lfeen_58", "58 mm", 2283, 11811))
                        .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                        .setColorMode(PrintAttributes.COLOR_MODE_MONOCHROME)
                        .build()
                    runCatching { pm.print(name, view.createPrintDocumentAdapter(name), attrs) }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("print", it.message, null) }
                }, 600)
            }
        }
        web.loadUrl(url)
    }
}
