package sa.sabeel.sabeel_staff

import android.app.ActivityOptions
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.WindowManager

/**
 * شاشة العميل على الشاشة الثانية (BUG-4064): أجهزة الكاشير ذات الشاشتين (رواء، Sunmi D2/T2، iMin…) تعدّ الشاشة
 * الأمامية المواجهة للعميل «شاشة ثانية» في أندرويد. الخدمة تعرض عليها صفحة الربط /cs ثم الشاشة المربوطة،
 * والكاشير يعمل على الشاشة الرئيسية بأي تطبيق (التطبيق أو نقطة البيع في المتصفح).
 * تعرضها أولًا نشاطًا على الشاشة الثانية نفسها (SecondScreenActivity)، فيحل محل عرض الجهاز الافتراضي عند كل المصنّعين،
 * وتعيده إلى الأمام إذا غطّاه تطبيق الجهاز. وإن لم يُفتح النشاط هناك فنافذة فوق التطبيقات احتياطًا (إذن «الظهور فوق التطبيقات»).
 * لا تختفي إذا خرج الكاشير من التطبيق، وتعود بعد التشغيل (BootReceiver) وعند توصيل الشاشة. الإعداد في ملف تفضيلات مستقل
 * (PREFS) يكتبه التطبيق عند التفعيل، وطريقة العرض الفعلية في mode (activity | overlay | error) لصفحة الحساب.
 */
class SecondScreenService : Service() {
    companion object {
        const val PREFS = "lfeen_second_screen"
        private const val CHANNEL = "second_screen"
        private val SCREEN = Regex("^/screen/[A-Za-z0-9]{48}$")
        private var service: SecondScreenService? = null

        fun isScreen(path: String?) = SCREEN.matches(path ?: "")

        /** طريقة العرض الفعلية: activity أو overlay أو error:<السبب>، وتُمسح عند الإيقاف */
        fun mode(context: Context): String? = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("mode", null)

        private fun setMode(context: Context, m: String?) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().apply { if (m == null) remove("mode") else putString("mode", m) }.apply()
        }

        // أحداث النشاط: فُتح على الرئيسية، أو غطّاه تطبيق آخر، أو أُغلق
        fun activityRejected(a: SecondScreenActivity) = service?.onRejected()
        fun activityCovered(a: SecondScreenActivity) = service?.onCovered()
        fun activityGone(a: SecondScreenActivity) = service?.onGone()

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
            return if (saved != null && saved.host == Uri.parse(base).host && isScreen(saved.path)) saved.toString() else "$base/cs"
        }
    }

    private val main = Handler(Looper.getMainLooper())
    /** النافذة الاحتياطية: مديرها على الشاشة الثانية، ومحتواها، ورقم الشاشة */
    private class Overlay(val wm: WindowManager, val view: SecondScreenView, val displayId: Int)

    private var overlay: Overlay? = null
    /** الشاشة التي فُتح عليها النشاط (أو يُنتظر فتحه)، ومرات إعادته إلى الأمام في الدقيقة الأخيرة */
    private var activityOn: Int? = null
    private val fronts = ArrayDeque<Long>()
    private var stopping = false
    private val verify = Runnable { checkActivity() }
    private val front = Runnable { launch() }

    private val displays = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = show()
        override fun onDisplayRemoved(id: Int) {
            if (overlay?.displayId == id || activityOn == id) hide()
        }
        override fun onDisplayChanged(id: Int) {}
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        service = this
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
        stopping = true
        (getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).unregisterDisplayListener(displays)
        hide()
        setMode(this, null)
        if (service === this) service = null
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

    /** النشاط على الشاشة الثانية أولًا (أندرويد 8 فأحدث)، والنافذة فوق التطبيقات إن لم يُفتح هناك */
    private fun show() {
        if (overlay != null || activityOn != null) return
        val d = display(this) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && launch(d.displayId)) return
        showOverlay(d)
    }

    private fun launch(id: Int? = activityOn): Boolean {
        if (id == null || stopping) return false
        return runCatching {
            val o = ActivityOptions.makeBasic().setLaunchDisplayId(id)
            startActivity(
                Intent(this, SecondScreenActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
                o.toBundle(),
            )
            activityOn = id
            main.removeCallbacks(verify)
            main.postDelayed(verify, 4_000)
            true
        }.getOrElse {
            Log.w("SecondScreen", "activity launch failed on display $id", it)
            activityOn = null
            false
        }
    }

    /** بعد الفتح: النشاط ظاهر على الشاشة الثانية، وإلا فالنافذة الاحتياطية */
    private fun checkActivity() {
        val id = activityOn ?: return
        val a = SecondScreenActivity.current
        if (a != null && a.displayId == id) {
            Log.i("SecondScreen", "activity on display $id")
            setMode(this, "activity")
            return
        }
        fallback("activity not shown on display $id")
    }

    private fun onRejected() = main.post { fallback("activity opened on the main display") }

    // غطّاه تطبيق الجهاز: يُعاد إلى الأمام، وإن تكرر التنازع (أكثر من 5 مرات في الدقيقة) فالنافذة فوق التطبيقات
    private fun onCovered() = main.post {
        if (activityOn == null || stopping) return@post
        // انطفاء الشاشة يوقف النشاط أيضًا، وعند التشغيل يعود وحده
        if (!(getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive) return@post
        val now = System.currentTimeMillis()
        fronts.addLast(now)
        while (fronts.isNotEmpty() && now - fronts.first() > 60_000) fronts.removeFirst()
        if (fronts.size > 5) return@post fallback("activity keeps being covered")
        main.removeCallbacks(front)
        main.postDelayed(front, 1_500)
    }

    // أُغلق النشاط (أغلقه النظام أو المستخدم) والخدمة تعمل: يُفتح من جديد
    private fun onGone() = main.post {
        if (activityOn == null || stopping || overlay != null) return@post
        onCovered()
    }

    private fun fallback(why: String) {
        Log.w("SecondScreen", "$why, using overlay")
        main.removeCallbacks(verify)
        main.removeCallbacks(front)
        activityOn = null
        SecondScreenActivity.current?.finish()
        display(this)?.let { showOverlay(it) }
    }

    private fun showOverlay(d: Display) {
        if (overlay != null) return
        if (!canDraw(this)) return setMode(this, "error:overlay permission")
        // نافذة فوق التطبيقات على الشاشة الثانية: تُعرض من الخدمة بلا نشاط، وتبقى إذا انتقل الكاشير إلى تطبيق آخر.
        // سياقها مبني على تلك الشاشة (ومن أندرويد 11 سياق نافذة بنوعها)، فتُضاف إليها لا إلى الرئيسية
        @Suppress("DEPRECATION")
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else WindowManager.LayoutParams.TYPE_SYSTEM_ALERT
        val dc = createDisplayContext(d)
        val ctx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) dc.createWindowContext(type, null) else dc
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val v = SecondScreenView(ctx)
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            type,
            // لا تأخذ لوحة المفاتيح من الكاشير، وتبقى الشاشة مضاءة، وتملأ الشاشة كلها
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_FULLSCREEN,
            PixelFormat.OPAQUE,
        )
        runCatching { wm.addView(v.root, lp) }.onFailure {
            Log.w("SecondScreen", "overlay failed on display ${d.displayId}", it)
            v.destroy()
            return setMode(this, "error:${it.javaClass.simpleName}")
        }
        Log.i("SecondScreen", "overlay on display ${d.displayId}")
        overlay = Overlay(wm, v, d.displayId)
        setMode(this, "overlay")
        v.open()
    }

    private fun hide() {
        main.removeCallbacks(verify)
        main.removeCallbacks(front)
        activityOn = null
        SecondScreenActivity.current?.finish()
        val o = overlay
        overlay = null
        runCatching { o?.wm?.removeViewImmediate(o.view.root) }
        o?.view?.destroy()
    }
}
