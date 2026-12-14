package sa.sabeel.sabeel_staff

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView

/**
 * شاشة العميل على الشاشة الثانية (BUG-4064): أجهزة الكاشير ذات الشاشتين (رواء، Sunmi D2/T2، iMin…) تعدّ الشاشة
 * الأمامية المواجهة للعميل «شاشة ثانية» في أندرويد. الخدمة تعرض عليها صفحة الربط /cs ثم الشاشة المربوطة،
 * والكاشير يعمل على الشاشة الرئيسية بأي تطبيق (التطبيق أو نقطة البيع في المتصفح).
 * تعمل نافذةً فوق التطبيقات (إذن «الظهور فوق التطبيقات»)، فلا تختفي إذا خرج الكاشير من التطبيق، وتعود بعد التشغيل
 * (BootReceiver) وعند توصيل الشاشة. الإعداد في ملف تفضيلات مستقل (PREFS) يكتبه التطبيق عند التفعيل.
 */
class SecondScreenService : Service() {
    companion object {
        const val PREFS = "lfeen_second_screen"
        private const val CHANNEL = "second_screen"
        private val SCREEN = Regex("^/screen/[A-Za-z0-9]{48}$")

        /** الشاشة الثانية إن وُجدت: المصنّفة للعرض أولًا، وإلا أي شاشة غير الرئيسية */
        fun display(context: Context): Display? {
            val dm = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
            return dm.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()
                ?: dm.displays.firstOrNull { it.displayId != Display.DEFAULT_DISPLAY }
        }

        fun canDraw(context: Context) = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)

        fun enabled(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean("on", false)

        /** يبدأ الخدمة إن كانت مفعّلة وفي الجهاز شاشة ثانية ومسموح لها بالظهور */
        fun startIfEnabled(context: Context) {
            if (!enabled(context) || !canDraw(context) || display(context) == null) return
            val i = Intent(context, SecondScreenService::class.java)
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i) else context.startService(i)
            }
        }

        /** البداية: الشاشة المربوطة المحفوظة إن كانت على الخادم نفسه، وإلا /cs لعرض كود الربط (مثل customerDisplayStart في Dart) */
        fun start(context: Context): String? {
            val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val base = (p.getString("server", null) ?: return null).trimEnd('/')
            val saved = p.getString("url", null)?.let { Uri.parse(it) }
            return if (saved != null && saved.host == Uri.parse(base).host && SCREEN.matches(saved.path ?: "")) saved.toString() else "$base/cs"
        }
    }

    private val main = Handler(Looper.getMainLooper())
    /** النافذة المعروضة: مديرها على الشاشة الثانية، وجذرها، ورقم الشاشة */
    private class Shown(val wm: WindowManager, val root: View, val displayId: Int)

    private var screen: Shown? = null
    private var web: WebView? = null
    private var notice: TextView? = null
    private var failed = false
    private val reload = Runnable { open() }
    private val timeout = Runnable { failed = true; later() }

    private val displays = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = show()
        override fun onDisplayRemoved(id: Int) {
            if (screen?.displayId == id) hide()
        }
        override fun onDisplayChanged(id: Int) {}
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        foreground()
        (getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).registerDisplayListener(displays, main)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!enabled(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        show()
        return START_STICKY
    }

    override fun onDestroy() {
        (getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).unregisterDisplayListener(displays)
        hide()
        super.onDestroy()
    }

    /** خدمة أمامية بإشعار ثابت، فلا يوقفها النظام ما دامت الشاشة تعمل */
    private fun foreground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "شاشة العميل", NotificationManager.IMPORTANCE_MIN))
        }
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        val n = b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("شاشة العميل تعمل على الشاشة الثانية")
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(1064, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(1064, n)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun show() {
        if (screen != null) return
        val d = display(this) ?: return
        if (!canDraw(this)) return
        // نافذة فوق التطبيقات على الشاشة الثانية: تُعرض من الخدمة بلا نشاط، وتبقى إذا انتقل الكاشير إلى تطبيق آخر.
        // سياقها مبني على تلك الشاشة (ومن أندرويد 11 سياق نافذة بنوعها)، فتُضاف إليها لا إلى الرئيسية
        @Suppress("DEPRECATION")
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else WindowManager.LayoutParams.TYPE_SYSTEM_ALERT
        val dc = createDisplayContext(d)
        val ctx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) dc.createWindowContext(type, null) else dc
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val w = WebView(ctx).apply {
            setBackgroundColor(Color.BLACK)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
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
                    notice?.visibility = View.GONE
                }

                override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                    if (request?.isForMainFrame != false) {
                        failed = true
                        later()
                    }
                }
            }
        }
        val t = TextView(ctx).apply {
            text = "جارٍ إعادة الاتصال…"
            setTextColor(Color.WHITE)
            textSize = 22f
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            visibility = View.GONE
        }
        val root = FrameLayout(ctx).apply {
            setBackgroundColor(Color.BLACK)
            addView(w, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
            addView(t, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            type,
            // لا تأخذ لوحة المفاتيح من الكاشير، وتبقى الشاشة مضاءة، وتملأ الشاشة كلها
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_FULLSCREEN,
            PixelFormat.OPAQUE,
        )
        runCatching { wm.addView(root, lp) }.onFailure {
            Log.w("SecondScreen", "show failed on display ${d.displayId}", it)
            w.destroy()
            return
        }
        Log.i("SecondScreen", "showing on display ${d.displayId}")
        screen = Shown(wm, root, d.displayId)
        web = w
        notice = t
        open()
    }

    /** بعد التشغيل قد تتأخر الشبكة: لكل محاولة مهلة، وتُعاد حتى تُفتح الشاشة */
    private fun open() {
        val url = start(this) ?: return
        main.removeCallbacks(reload)
        main.removeCallbacks(timeout)
        main.postDelayed(timeout, 25_000)
        web?.loadUrl(url)
    }

    private fun later() {
        notice?.visibility = View.VISIBLE
        main.removeCallbacks(timeout)
        main.removeCallbacks(reload)
        main.postDelayed(reload, 5_000)
    }

    /** تُحفظ الشاشة المربوطة فتعود إليها بعد إعادة التشغيل، وصفحة الربط (بعد فك الربط) تمسحها */
    private fun remember(url: String?) {
        val u = Uri.parse(url ?: return)
        val p = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val base = Uri.parse(p.getString("server", null) ?: return)
        if (u.host != base.host) return
        if (SCREEN.matches(u.path ?: "")) p.edit().putString("url", url).apply()
        else if (u.path == "/cs") p.edit().remove("url").apply()
    }

    private fun hide() {
        val p = screen
        val w = web
        screen = null
        web = null
        notice = null
        main.removeCallbacks(reload)
        main.removeCallbacks(timeout)
        runCatching { p?.wm?.removeViewImmediate(p.root) }
        w?.destroy()
    }
}
