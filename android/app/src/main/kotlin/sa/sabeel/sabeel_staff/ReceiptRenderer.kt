package sa.sabeel.sabeel_staff

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.ceil

/**
 * رسم إيصال طابعة الجهاز (TAS-3284): يحمّل صفحة الإيصال من الرابط الموقّع في WebView خارج الشاشة بعرض [dots] نقطة فعلية،
 * ويكبّر الإيصال (عرضه [mm] ملم) ليملأ العرض، ثم يرسم الصفحة كلها صورة PNG تُرجع إلى Flutter.
 */
class ReceiptRenderer(
    private val activity: Activity,
    private val url: String,
    private val dots: Int,
    private val mm: Double,
    private val result: MethodChannel.Result,
) {
    private val main = Handler(Looper.getMainLooper())
    private var finished = false
    private lateinit var web: WebView

    @SuppressLint("SetJavaScriptEnabled")
    fun start() {
        web = WebView(activity)
        web.setBackgroundColor(Color.WHITE)
        web.settings.javaScriptEnabled = true
        web.settings.useWideViewPort = false
        web.settings.loadWithOverviewMode = false
        web.settings.textZoom = 100
        web.settings.cacheMode = android.webkit.WebSettings.LOAD_NO_CACHE
        web.isVerticalScrollBarEnabled = false
        web.addJavascriptInterface(Bridge(), "LfeenReceipt")
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, loaded: String) {
                // بعد اكتمال الخطوط والصور (الشعار وQR): التكبير ثم طول الصفحة بالبكسل المنطقي
                view.evaluateJavascript(
                    """
                    (async () => {
                      try {
                        // الخطوط والصور بحد أقصى 4 ثوانٍ: صورة لا تكتمل (شعار بطيء) لا تؤخر الطباعة
                        const cap = new Promise(r => setTimeout(r, 4000));
                        await Promise.race([document.fonts.ready, cap]);
                        await Promise.race([Promise.all([...document.images].map(i => i.complete ? 0 : new Promise(r => { i.onload = i.onerror = r; }))), cap]);
                        const z = window.innerWidth / ($mm * 96 / 25.4);
                        document.body.style.zoom = String(z);
                        await new Promise(r => setTimeout(r, 80));
                        const h = document.body.getBoundingClientRect().height;
                        LfeenReceipt.done(Math.ceil(Math.max(document.documentElement.scrollHeight, h, h * z)) + 8);
                      } catch (e) { LfeenReceipt.done(1200); }
                    })();
                    """.trimIndent(),
                    null,
                )
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame) fail("http", response.statusCode.toString())
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) fail("network", error.description.toString())
            }
        }
        // مرفق بالنافذة خارج حدود الشاشة: يرسم WebView محتواه فعلًا ولا يراه الموظف
        val root = activity.window.decorView as ViewGroup
        web.translationX = -(dots * 4).toFloat()
        root.addView(web, FrameLayout.LayoutParams(dots, 900))
        web.loadUrl(url)
    }

    private inner class Bridge {
        @JavascriptInterface
        fun done(cssHeight: Double) {
            main.post { capture(cssHeight) }
        }
    }

    private fun capture(cssHeight: Double) {
        if (finished) return
        val height = ceil(cssHeight * activity.resources.displayMetrics.density).toInt().coerceIn(100, 20000)
        web.layoutParams = FrameLayout.LayoutParams(dots, height)
        web.requestLayout()
        main.postDelayed({
            if (finished) return@postDelayed
            try {
                val bitmap = Bitmap.createBitmap(dots, height, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                canvas.drawColor(Color.WHITE)
                web.draw(canvas)
                val out = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                bitmap.recycle()
                finish()
                result.success(out.toByteArray())
            } catch (e: Throwable) {
                fail("render", e.message ?: "")
            }
        }, 500)
    }

    private fun fail(code: String, message: String) {
        if (finished) return
        finish()
        result.error(code, message, null)
    }

    private fun finish() {
        finished = true
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
    }
}
