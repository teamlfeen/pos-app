package sa.sabeel.sabeel_staff

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * الدفع بالبطاقة على جوال الموظف عبر نير باي Terminal SDK (TAS-4030).
 *
 * القناة lfeen/nearpay: support، وinit، وpermissions، وjwtLogin، وsendOtp، وverifyOtp، وconnect، وpurchase، وrefund،
 * وreverse، وlogout. كل رد خريطة فيها ok، ومع الفشل error (رمز ثابت) وmessage. أحداث القارئ (انتظار البطاقة،
 * القراءة، الرقم السري…) تصل إلى Dart بـ invokeMethod("event"). الحقول الخام تُوحَّد في Dart (lib/nearpay.dart).
 *
 * المحرّك [NearPayEngine] في مجموعة مصادر حسب البناء: src/nearpay (Terminal SDK، مع رمز مستودع نير باي)،
 * أو src/nearpayStub (بلا SDK: support يرجع sdk=false فيعرض التطبيق طرق الدفع الأخرى).
 */
interface NearPayEngine {
    fun init(activity: Activity, args: Map<String, Any?>, done: (Map<String, Any?>) -> Unit)
    fun jwtLogin(jwt: String, done: (Map<String, Any?>) -> Unit)
    fun sendOtp(mobile: String, done: (Map<String, Any?>) -> Unit)
    fun verifyOtp(mobile: String, code: String, done: (Map<String, Any?>) -> Unit)
    fun connect(activity: Activity, userUuid: String, tid: String, done: (Map<String, Any?>) -> Unit)
    fun purchase(activity: Activity, amount: Long, uuid: String, reference: String, event: (String, String?) -> Unit, done: (Map<String, Any?>) -> Unit)
    fun refund(activity: Activity, amount: Long, intentUuid: String, refundUuid: String, reference: String, event: (String, String?) -> Unit, done: (Map<String, Any?>) -> Unit)
    fun reverse(intentUuid: String, done: (Map<String, Any?>) -> Unit)
    /** إيقاف القراءة الجارية بطلب الكاشير (BUG-5211): الـ SDK يُنهي العملية بـ «أُلغيت» */
    fun cancel()
    /** القارئ لم يفتح ولم يرد الـ SDK (BUG-5211): تُغلق واجهته ويُترك الجهاز، فيُعاد الدخول في العملية التالية */
    fun reset()
    fun logout(userUuid: String?)
}

class NearPayChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "lfeen/nearpay")
    private val main = Handler(Looper.getMainLooper())
    private val engine: NearPayEngine? by lazy { NearPayEngines.create() }
    private var pendingPermissions: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    companion object {
        const val PERMISSIONS_REQUEST = 7402

        /** أذونات Terminal SDK التي تُطلب وقت التشغيل (NFC والإنترنت وحالة الشبكة تُمنح بالتثبيت) */
        val RUNTIME = arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.READ_PHONE_STATE)

        fun fail(code: String, message: String? = null): Map<String, Any?> = mapOf("ok" to false, "error" to code, "message" to message)
    }

    /** حالة الجهاز: SDK في هذه النسخة، وNFC (none|off|on)، وأندرويد 8 فأعلى، والأذونات الناقصة */
    private fun support(): Map<String, Any?> {
        val nfc = NfcAdapter.getDefaultAdapter(activity)
        val missing = RUNTIME.filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        val sdk = engine != null
        val nfcState = when {
            nfc == null -> "none"
            !nfc.isEnabled -> "off"
            else -> "on"
        }
        val android = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        return mapOf(
            "ok" to (sdk && nfcState == "on" && android),
            "sdk" to sdk,
            "nfc" to nfcState,
            "android" to Build.VERSION.SDK_INT,
            "android_ok" to android,
            "missing_permissions" to missing,
        )
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        // كل رد على الخيط الرئيسي ومرة واحدة (مستمعو الـ SDK قد يستدعون من خيط آخر أو أكثر من مرة)
        var sent = false
        val reply = { m: Map<String, Any?> -> main.post { if (!sent) { sent = true; result.success(m) } }; Unit }
        if (call.method == "support") return reply(support())
        if (call.method == "permissions") return requestPermissions(result)
        val e = engine ?: return reply(fail("NO_SDK", "الدفع بالجوال غير متاح في هذه النسخة من التطبيق."))
        val event = { name: String, detail: String? -> main.post { channel.invokeMethod("event", mapOf("name" to name, "detail" to detail)) }; Unit }
        try {
            when (call.method) {
                "init" -> e.init(activity, call.arguments as? Map<String, Any?> ?: emptyMap(), reply)
                "jwtLogin" -> e.jwtLogin(call.argument<String>("jwt") ?: "", reply)
                "sendOtp" -> e.sendOtp(call.argument<String>("mobile") ?: "", reply)
                "verifyOtp" -> e.verifyOtp(call.argument<String>("mobile") ?: "", call.argument<String>("code") ?: "", reply)
                "connect" -> e.connect(activity, call.argument<String>("user_uuid") ?: "", call.argument<String>("tid") ?: "", reply)
                "purchase" -> {
                    if (NfcAdapter.getDefaultAdapter(activity)?.isEnabled != true) return reply(fail("NFC_OFF", "شغّل NFC من إعدادات الجوال ثم أعد المحاولة."))
                    e.purchase(activity, (call.argument<Number>("amount") ?: 0).toLong(), call.argument<String>("uuid") ?: "", call.argument<String>("reference") ?: "", event, reply)
                }
                "refund" -> e.refund(activity, (call.argument<Number>("amount") ?: 0).toLong(), call.argument<String>("intent_uuid") ?: "",
                    call.argument<String>("refund_uuid") ?: "", call.argument<String>("reference") ?: "", event, reply)
                "reverse" -> e.reverse(call.argument<String>("intent_uuid") ?: "", reply)
                "cancel" -> { e.cancel(); reply(mapOf("ok" to true)) }
                "reset" -> { e.reset(); reply(mapOf("ok" to true)) }
                "logout" -> { e.logout(call.argument<String>("user_uuid")); reply(mapOf("ok" to true)) }
                else -> main.post { result.notImplemented() }
            }
        } catch (t: Throwable) {
            reply(fail("SDK", t.message ?: t.javaClass.simpleName))
        }
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        val missing = RUNTIME.filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) return result.success(mapOf("ok" to true, "missing_permissions" to emptyList<String>()))
        pendingPermissions?.success(fail("BUSY"))
        pendingPermissions = result
        activity.requestPermissions(missing.toTypedArray(), PERMISSIONS_REQUEST)
    }

    /** يُستدعى من MainActivity.onRequestPermissionsResult */
    fun onPermissions(requestCode: Int) {
        if (requestCode != PERMISSIONS_REQUEST) return
        val missing = RUNTIME.filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        pendingPermissions?.success(mapOf("ok" to missing.isEmpty(), "missing_permissions" to missing))
        pendingPermissions = null
    }
}
