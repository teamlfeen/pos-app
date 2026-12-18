package sa.sabeel.sabeel_staff

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // رسم الإيصال كله لطابعة الجهاز (TAS-3284): بدونها يرسم WebView الجزء الظاهر فقط. تُستدعى قبل إنشاء أي WebView
        WebView.enableSlowWholeDocumentDraw()
        super.onCreate(savedInstanceState)
    }

    override fun onResume() {
        super.onResume()
        // شاشة العميل على الشاشة الثانية (BUG-4064): تعود إن أوقفها النظام، وتبدأ بعد الرجوع من إذن «الظهور فوق التطبيقات»
        SecondScreenService.startIfEnabled(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lfeen/receipt").setMethodCallHandler { call, result ->
            if (call.method == "render") {
                ReceiptRenderer(
                    this,
                    call.argument<String>("url") ?: return@setMethodCallHandler result.error("args", "url", null),
                    call.argument<Int>("dots") ?: 384,
                    call.argument<Double>("mm") ?: 48.0,
                    result,
                ).start()
            } else if (call.method == "printerInfo") {
                result.success(DevicePrinters.info(this))
            } else if (call.method == "systemPrint") {
                DevicePrinters.systemPrint(
                    this,
                    call.argument<String>("url") ?: return@setMethodCallHandler result.error("args", "url", null),
                    call.argument<String>("name") ?: "lfeen",
                    result,
                )
            } else {
                result.notImplemented()
            }
        }
        // الدفع اللاتلامسي من خلف شاشة العميل (TAS-3614): يستدعي تطبيق SoftPOS للمزوّد ويرد بالنتيجة
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lfeen/softpos").setMethodCallHandler { call, result ->
            if (call.method == "pay") {
                SoftPos.pay(this, call.arguments as? String ?: "", null) { result.success(it) }
            } else {
                result.notImplemented()
            }
        }
        // وضع شاشة العميل (TAS-3445): الشاشة مضاءة ما دام الوضع مفتوحًا، والتطبيق خيار «الشاشة الرئيسية»
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lfeen/kiosk").setMethodCallHandler { call, result ->
            when (call.method) {
                "keepOn" -> {
                    val on = call.arguments == true
                    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    // الشاشة تمتد تحت فتحة الكاميرا بملء الشاشة، فلا يبقى شريط أسود أعلاها
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        window.attributes = window.attributes.apply {
                            layoutInDisplayCutoutMode = if (on) WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                            else WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
                        }
                    }
                    result.success(null)
                }
                // home: يفعّل الخيار ويفتح إعداد «تطبيق الشاشة الرئيسية» ليختاره المستخدم، وalias: يفعّله فقط (بعد تحديث التطبيق)
                "home", "alias" -> {
                    val on = call.arguments == true
                    packageManager.setComponentEnabledSetting(
                        ComponentName(this, "$packageName.CustomerDisplayHome"),
                        if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        PackageManager.DONT_KILL_APP,
                    )
                    // يختار المستخدم «لفين plus» شاشةً رئيسية مرة واحدة، فيفتح عليها بعد كل تشغيل
                    if (on && call.method == "home") {
                        // تُفتح صفحتان فوق بعضهما: «الظهور فوق التطبيقات» أولًا (أندرويد 10+ لا يسمح بالفتح بعد التشغيل من دونه)،
                        // وبزر الرجوع اختيار «لفين plus» تطبيقًا للشاشة الرئيسية
                        runCatching { startActivity(Intent(Settings.ACTION_HOME_SETTINGS)) }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                            runCatching { startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))) }
                        }
                    }
                    result.success(null)
                }
                // الشاشة الثانية (BUG-4064): هل في الجهاز شاشة ثانية، وهل العرض عليها مفعّل ومسموح
                "secondInfo" -> result.success(
                    mapOf(
                        "display" to (SecondScreenService.display(this) != null),
                        "on" to SecondScreenService.enabled(this),
                        "canDraw" to SecondScreenService.canDraw(this),
                        // طريقة العرض الفعلية: activity أو overlay أو error:<السبب>
                        "mode" to SecondScreenService.mode(this),
                    ),
                )
                // on + server: يحفظ الإعداد ويبدأ الخدمة، أو يفتح إذن «الظهور فوق التطبيقات» أولًا (permission)
                "secondScreen" -> {
                    val on = call.argument<Boolean>("on") == true
                    val prefs = getSharedPreferences(SecondScreenService.PREFS, MODE_PRIVATE).edit().putBoolean("on", on)
                    call.argument<String>("server")?.let { server ->
                        val old = getSharedPreferences(SecondScreenService.PREFS, MODE_PRIVATE).getString("server", null)
                        // خادم آخر: الشاشة المربوطة القديمة لا تصلح له
                        if (old != server) prefs.remove("url")
                        prefs.putString("server", server)
                    }
                    prefs.apply()
                    val svc = Intent(this, SecondScreenService::class.java)
                    when {
                        !on -> {
                            stopService(svc)
                            result.success("off")
                        }
                        !SecondScreenService.canDraw(this) -> {
                            runCatching { startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))) }
                            result.success("permission")
                        }
                        else -> {
                            // تُعاد من البداية فتقرأ الخادم الجديد
                            stopService(svc)
                            SecondScreenService.startIfEnabled(this)
                            result.success(if (SecondScreenService.display(this) == null) "nodisplay" else "on")
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
