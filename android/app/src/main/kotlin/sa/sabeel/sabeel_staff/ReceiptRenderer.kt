package sa.sabeel.sabeel_staff

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Build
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
 * رسم إيصال طابعة الجهاز (TAS-3284): يحمّل صفحة الإيصال من الرابط الموقّع في WebView خارج الشاشة بعرض الإيصال نفسه ([mm] ملم
 * بالبكسل المنطقي، كما في المتصفح)، ثم يرسم الصفحة كلها صورة PNG تُرجع إلى Flutter فتصغّرها إلى [dots] نقطة الطابعة.
 *
 * BUG-4576: كان الإيصال يُرسم بعرض النقاط ثم يُكبَّر بـ CSS zoom بعد التحميل، فتُلتقط أحيانًا أجزاء من الصفحة قبل التكبير وأجزاء بعده
 * (عمود العناوين في غير مكانه، و«فاتورة» فوق الباركود)، ويختلف ذلك من طبعة لأخرى. الآن لا تغيير في التخطيط بعد التحميل،
 * ولا تُلتقط الصورة إلا بعد أن يؤكد WebView أن الإطار الأخير بطوله الكامل جاهز للرسم (postVisualStateCallback).
 *
 * TAS-3706 (تأخير الطباعة): الخطوط والصور الثابتة من ذاكرة WebView المؤقتة (الخادم يخزّنها 30 يومًا، ورابط الإيصال موقّع لا يتكرر)
 * بدل تنزيلها في كل طبعة، و[warm] يهيّئ محرك WebView ويحمّل الخطوط مرة بعد الدخول، وزمن كل مرحلة في سجل الطابعة (يصل إلى الدعم).
 */
class ReceiptRenderer(
    private val activity: Activity,
    private val url: String,
    private val dots: Int,
    private val mm: Double,
    private val result: MethodChannel.Result,
) {
    private val main = Handler(Looper.getMainLooper())
    private val started = System.currentTimeMillis()
    private var loaded = 0L
    private var ready = 0L
    private var finished = false
    private var drawn = false
    private lateinit var web: WebView

    /** عرض الإيصال بالبكسل الفعلي: [mm] ملم بالبكسل المنطقي (96 لكل بوصة) × كثافة الشاشة */
    private val width: Int by lazy {
        ceil(mm * 96 / 25.4 * activity.resources.displayMetrics.density).toInt().coerceAtMost(4000)
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun start() {
        web = WebView(activity)
        web.setBackgroundColor(Color.WHITE)
        web.settings.javaScriptEnabled = true
        web.settings.useWideViewPort = false
        web.settings.loadWithOverviewMode = false
        web.settings.textZoom = 100
        web.settings.cacheMode = android.webkit.WebSettings.LOAD_DEFAULT
        web.isVerticalScrollBarEnabled = false
        web.addJavascriptInterface(Bridge(), "LfeenReceipt")
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, page: String) {
                if (loaded == 0L) loaded = System.currentTimeMillis()
                // بعد اكتمال الخطوط والصور (الشعار وQR) وإطارين من الرسم: طول الصفحة بالبكسل المنطقي، بلا أي تغيير في التخطيط
                view.evaluateJavascript(
                    """
                    (async () => {
                      try {
                        // الخطوط والصور بحد أقصى 4 ثوانٍ: صورة لا تكتمل (شعار بطيء) لا تؤخر الطباعة
                        const cap = new Promise(r => setTimeout(r, 4000));
                        await Promise.race([document.fonts.ready, cap]);
                        await Promise.race([Promise.all([...document.images].map(i => i.complete ? 0 : new Promise(r => { i.onload = i.onerror = r; }))), cap]);
                        await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
                        const h = Math.max(document.documentElement.scrollHeight, document.body.getBoundingClientRect().height);
                        LfeenReceipt.done(Math.ceil(h) + 8);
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
        web.translationX = -(width * 4).toFloat()
        root.addView(web, FrameLayout.LayoutParams(width, 900))
        web.loadUrl(url)
    }

    private inner class Bridge {
        @JavascriptInterface
        fun done(cssHeight: Double) {
            main.post {
                if (ready == 0L) ready = System.currentTimeMillis()
                capture(cssHeight)
            }
        }
    }

    private fun capture(cssHeight: Double) {
        if (finished) return
        val height = ceil(cssHeight * activity.resources.displayMetrics.density).toInt().coerceIn(100, 20000)
        web.layoutParams = FrameLayout.LayoutParams(width, height)
        web.requestLayout()
        // بعد أن يأخذ WebView طوله الكامل: ينتظر تأكيد جاهزية الإطار الأخير، وإلا (أندرويد قديم أو لم يصل التأكيد) بعد مهلة
        main.postDelayed({
            if (finished) return@postDelayed
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                web.postVisualStateCallback(1, object : WebView.VisualStateCallback() {
                    override fun onComplete(requestId: Long) {
                        main.postDelayed({ draw(height) }, 40)
                    }
                })
                main.postDelayed({ draw(height) }, 3000)
            } else {
                main.postDelayed({ draw(height) }, 600)
            }
        }, 60)
    }

    private fun draw(height: Int) {
        if (finished || drawn) return
        drawn = true
        try {
            val frame = System.currentTimeMillis()
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.drawColor(Color.WHITE)
            web.draw(canvas)
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            val end = System.currentTimeMillis()
            BluetoothPrinters.log(
                "render ${end - started}ms: load=${loaded - started} assets=${ready - loaded} frame=${frame - ready} png=${end - frame} ${width}x$height",
            )
            finish()
            result.success(out.toByteArray())
        } catch (e: Throwable) {
            fail("render", e.message ?: "")
        }
    }

    private fun fail(code: String, message: String) {
        if (finished) return
        BluetoothPrinters.log("render failed after ${System.currentTimeMillis() - started}ms: $code $message")
        finish()
        result.error(code, message, null)
    }

    private fun finish() {
        finished = true
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
    }

    companion object {
        private var warmed: String? = null

        /**
         * تهيئة مسبقة بعد الدخول (TAS-3706): أول WebView في التطبيق يحمّل محرك Chromium (نحو نصف ثانية)، والخطوط تُنزَّل مرة إلى الذاكرة
         * المؤقتة، فلا يدفع الموظف ذلك في أول إيصال. صامتة: أي خطأ هنا لا يؤثر في الطباعة
         */
        @SuppressLint("SetJavaScriptEnabled")
        fun warm(activity: Activity, origin: String, assets: List<String>) {
            if (warmed == origin) return
            warmed = origin
            val main = Handler(Looper.getMainLooper())
            main.post {
                runCatching {
                    val started = System.currentTimeMillis()
                    val web = WebView(activity)
                    web.settings.javaScriptEnabled = true
                    web.settings.cacheMode = android.webkit.WebSettings.LOAD_DEFAULT
                    var done = false
                    fun end() {
                        if (done) return
                        done = true
                        BluetoothPrinters.log("warm ${System.currentTimeMillis() - started}ms ${assets.size} assets")
                        web.destroy()
                    }
                    web.addJavascriptInterface(object {
                        @JavascriptInterface
                        fun done() {
                            main.post { end() }
                        }
                    }, "LfeenWarm")
                    val list = assets.joinToString(",") { "'" + it.replace("'", "") + "'" }
                    val html = "<script>Promise.all([$list].map(u => fetch(u).then(r => r.arrayBuffer()).catch(() => 0))).then(() => LfeenWarm.done())</script>"
                    web.loadDataWithBaseURL(origin, html, "text/html", "utf-8", null)
                    main.postDelayed({ end() }, 20000)
                }
            }
        }
    }
}
