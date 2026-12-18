package sa.sabeel.sabeel_staff

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import org.json.JSONObject

/**
 * محتوى شاشة العميل على الشاشة الثانية (BUG-4064): صفحة الربط /cs ثم الشاشة المربوطة، ورسالة «جارٍ إعادة الاتصال»
 * مع إعادة المحاولة حتى تتصل الشبكة. يعرضه نشاط الشاشة الثانية (SecondScreenActivity)، أو نافذة فوق التطبيقات احتياطًا.
 */
@SuppressLint("SetJavaScriptEnabled")
class SecondScreenView(private val ctx: Context) {
    private val main = Handler(Looper.getMainLooper())
    private var failed = false
    private val reload = Runnable { open() }
    private val timeout = Runnable { failed = true; later() }

    private val notice = TextView(ctx).apply {
        text = "جارٍ إعادة الاتصال…"
        setTextColor(Color.WHITE)
        textSize = 22f
        gravity = Gravity.CENTER
        setBackgroundColor(Color.BLACK)
        visibility = View.GONE
    }

    private val web = WebView(ctx).apply {
        setBackgroundColor(Color.BLACK)
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        // الدفع اللاتلامسي من خلف شاشة العميل (TAS-3614): الصفحة ترسل الطلب، والنتيجة تعود إلى lfeenSoftPosResult
        addJavascriptInterface(object {
            @JavascriptInterface
            fun postMessage(request: String) {
                SoftPos.pay(ctx, request, SoftPos.displayOf(ctx)) { json ->
                    evaluateJavascript("window.lfeenSoftPosResult && window.lfeenSoftPosResult(${JSONObject.quote(json)})", null)
                }
            }
        }, "LfeenSoftPos")
        webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                failed = false
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                // صفحة الخطأ تنتهي أيضًا: تبقى الرسالة ويُعاد الفتح بعد قليل
                if (failed) return later()
                main.removeCallbacks(timeout)
                remember(url)
                // دليل التثبيت وزر ملء الشاشة للمتصفح فقط
                view?.evaluateJavascript("document.querySelectorAll('[data-install-guide],#dFull').forEach(e => e.remove())", null)
                notice.visibility = View.GONE
            }

            override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                if (request?.isForMainFrame != false) {
                    failed = true
                    later()
                }
            }
        }
    }

    val root: View = FrameLayout(ctx).apply {
        setBackgroundColor(Color.BLACK)
        addView(web, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        addView(notice, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
    }

    /** بعد التشغيل قد تتأخر الشبكة: لكل محاولة مهلة، وتُعاد حتى تُفتح الشاشة */
    fun open() {
        val url = SecondScreenService.start(ctx) ?: return
        main.removeCallbacks(reload)
        main.removeCallbacks(timeout)
        main.postDelayed(timeout, 25_000)
        web.loadUrl(url)
    }

    fun destroy() {
        main.removeCallbacks(reload)
        main.removeCallbacks(timeout)
        web.destroy()
    }

    private fun later() {
        notice.visibility = View.VISIBLE
        main.removeCallbacks(timeout)
        main.removeCallbacks(reload)
        main.postDelayed(reload, 5_000)
    }

    /** تُحفظ الشاشة المربوطة فتعود إليها بعد إعادة التشغيل، وصفحة الربط (بعد فك الربط) تمسحها */
    private fun remember(url: String?) {
        val u = Uri.parse(url ?: return)
        val p = ctx.getSharedPreferences(SecondScreenService.PREFS, Context.MODE_PRIVATE)
        val base = Uri.parse(p.getString("server", null) ?: return)
        if (u.host != base.host) return
        if (SecondScreenService.isScreen(u.path)) p.edit().putString("url", url).apply()
        else if (u.path == "/cs") p.edit().remove("url").apply()
    }
}
