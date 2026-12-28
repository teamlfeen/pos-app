package sa.sabeel.sabeel_staff

import android.bluetooth.BluetoothAdapter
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
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var nearPay: NearPayChannel? = null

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
            } else if (call.method == "warm") {
                ReceiptRenderer.warm(this, call.argument<String>("origin") ?: "", call.argument<List<String>>("assets") ?: emptyList())
                result.success(null)
            } else if (call.method == "printerInfo") {
                result.success(DevicePrinters.info(this))
            } else if (call.method == "systemPrint") {
                DevicePrinters.systemPrint(
                    this,
                    call.argument<String>("url") ?: return@setMethodCallHandler result.error("args", "url", null),
                    call.argument<String>("name") ?: "lfeen",
                    result,
                )
            } else if (call.method.startsWith("bt")) {
                bluetooth(call.method, call, result)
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
        // الدفع بالبطاقة على جوال الموظف (نير باي Terminal SDK، TAS-4030)
        nearPay = NearPayChannel(this, flutterEngine.dartExecutor.binaryMessenger)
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

    private var btPending: MethodChannel.Result? = null

    /** طابعات البلوتوث (BUG-4551): الحالة، والمقترنة، والبحث، والإرسال، وطلب الصلاحية وتشغيل البلوتوث من نافذة النظام */
    private fun bluetooth(method: String, call: MethodCall, result: MethodChannel.Result) {
        when (method) {
            "btState" -> result.success(BluetoothPrinters.state(this))
            "btPaired" -> result.success(BluetoothPrinters.paired(this))
            "btScan" -> BluetoothPrinters.scan(this, call.argument<Int>("seconds") ?: 8, result)
            "btSend" -> BluetoothPrinters.send(
                this,
                call.argument<String>("address") ?: return result.error("args", "address", null),
                call.argument<ByteArray>("bytes") ?: return result.error("args", "bytes", null),
                call.argument<String>("mode") ?: "auto",
                call.argument<Int>("rate") ?: 0,
                result,
            )
            // TAS-3706: الاتصال بالطابعة في أثناء رسم الإيصال، وزمن مراحل الطباعة في سجل الطابعة
            "btOpen" -> {
                BluetoothPrinters.open(this, call.argument<String>("address") ?: "", call.argument<String>("mode") ?: "auto")
                result.success(null)
            }
            "btLog" -> {
                BluetoothPrinters.log(call.arguments as? String ?: "")
                result.success(null)
            }
            "btPermission" -> {
                if (BluetoothPrinters.granted(this) || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return result.success(BluetoothPrinters.granted(this))
                btPending?.success(false)
                btPending = result
                requestPermissions(BluetoothPrinters.permissions(), BT_PERMISSION)
            }
            "btEnable" -> {
                btPending?.success(false)
                btPending = result
                val ok = runCatching { startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), BT_ENABLE) }.isSuccess
                if (!ok) {
                    btPending = null
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        nearPay?.onPermissions(requestCode)
        if (requestCode == BT_PERMISSION) {
            val ok = BluetoothPrinters.granted(this)
            BluetoothPrinters.log("permission ${if (ok) "granted" else "denied"}")
            btPending?.success(ok)
            btPending = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == BT_ENABLE) {
            btPending?.success(resultCode == RESULT_OK)
            btPending = null
        }
    }

    companion object {
        private const val BT_PERMISSION = 4551
        private const val BT_ENABLE = 4552
    }
}
