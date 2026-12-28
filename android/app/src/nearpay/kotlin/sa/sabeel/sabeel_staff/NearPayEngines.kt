package sa.sabeel.sabeel_staff

// نير باي Terminal SDK 0.2.8 (TAS-4030). الأصناف والدوال ومستمعوها كما في التوثيق:
// https://docs.nearpay.io/sa/en/guides/terminal-sdk و.../terminal-sdk-models
// الملف لا يدخل البناء إلا مع رمز مستودع نير باي (android/local.properties: nearpay.token). أسماء الحزم أدناه
// تُطابق مع ملف AAR عند أول بناء به، لأن التوثيق يذكر الأصناف دون حزمها.
import android.app.Activity
import io.nearpay.terminalsdk.Terminal
import io.nearpay.terminalsdk.TerminalConnection
import io.nearpay.terminalsdk.TerminalSDK
import io.nearpay.terminalsdk.User
import io.nearpay.terminalsdk.data.dto.*
import io.nearpay.terminalsdk.listeners.*
import io.nearpay.terminalsdk.listeners.failures.*
import io.nearpay.terminalsdk.SdkEnvironment
import kotlinx.serialization.json.Json

object NearPayEngines {
    fun create(): NearPayEngine = TerminalSdkEngine()
}

private class TerminalSdkEngine : NearPayEngine {
    private var sdk: TerminalSDK? = null
    private var env: String? = null
    private var terminal: Terminal? = null
    private val json = Json { encodeDefaults = true; ignoreUnknownKeys = true }

    private fun ok(vararg pairs: Pair<String, Any?>): Map<String, Any?> = mapOf("ok" to true, *pairs)
    private fun fail(code: String, message: Any?) = NearPayChannel.fail(code, message?.toString())

    /** مرة واحدة لكل بيئة: تغيير البيئة (تجريبي ← حقيقي) يبني نسخة جديدة */
    override fun init(activity: Activity, args: Map<String, Any?>, done: (Map<String, Any?>) -> Unit) {
        val environment = if (args["environment"] == "production") "production" else "sandbox"
        if (sdk != null && env == environment) return done(ok())
        terminal = null
        val builder = TerminalSDK.Builder()
            .activity(activity)
            .environment(if (environment == "production") SdkEnvironment.PRODUCTION else SdkEnvironment.SANDBOX)
            .country(Country.SA)
            .initializationListener(object : TerminalSDKInitializationListener {
                override fun onInitializationSuccess() = done(ok())
                override fun onInitializationFailure(error: Throwable) = done(fail("INIT", error.localizedMessage))
            })
        (args["google_cloud_project_number"] as? Number)?.let { builder.googleCloudProjectNumber(it.toLong()) }
        (args["huawei_safety_detect_key"] as? String)?.takeIf { it.isNotBlank() }?.let { builder.huaweiSafetyDetectApiKey(it) }
        sdk = builder.build()
        env = environment
    }

    override fun jwtLogin(jwt: String, done: (Map<String, Any?>) -> Unit) {
        val s = sdk ?: return done(fail("INIT", "not initialized"))
        s.jwtLogin(JWTLoginData(jwt = jwt), object : JWTLoginListener {
            override fun onJWTLoginSuccess(terminal: Terminal) {
                this@TerminalSdkEngine.terminal = terminal
                done(ok("terminal_uuid" to terminal.terminalUUID))
            }
            override fun onJWTLoginFailure(jwtLoginFailure: JWTLoginFailure) = done(fail("LOGIN", jwtLoginFailure))
        })
    }

    override fun sendOtp(mobile: String, done: (Map<String, Any?>) -> Unit) {
        val s = sdk ?: return done(fail("INIT", "not initialized"))
        s.sendOTP(MobileLogin(mobile), object : SendOTPMobileListener {
            override fun onSendOTPMobileSuccess(otpResponse: OtpResponse) = done(ok())
            override fun onSendOTPMobileFailure(otpMobileFailure: OTPMobileFailure) = done(fail("OTP", otpMobileFailure))
        })
    }

    override fun verifyOtp(mobile: String, code: String, done: (Map<String, Any?>) -> Unit) {
        val s = sdk ?: return done(fail("INIT", "not initialized"))
        s.verify(LoginData(mobile = mobile, code = code), object : VerifyMobileListener {
            override fun onVerifyMobileSuccess(user: User) = done(ok("user_uuid" to user.userUUID, "name" to user.name))
            override fun onVerifyMobileFailure(verifyMobileFailure: VerifyMobileFailure) = done(fail("OTP", verifyMobileFailure))
        })
    }

    /** دخول الموظف (OTP): يبحث عن الجهاز برقمه TID بين أجهزة المستخدم ثم يتصل به */
    override fun connect(activity: Activity, userUuid: String, tid: String, done: (Map<String, Any?>) -> Unit) {
        val s = sdk ?: return done(fail("INIT", "not initialized"))
        val user = try { s.getUserByUUID(userUuid) } catch (e: Exception) { return done(fail("LOGIN", e.message)) }
        user.listTerminals(page = 1, pageSize = 10, filter = tid, object : GetTerminalsListener {
            override fun onGetTerminalsSuccess(terminalsConnection: List<TerminalConnection>, pagination: Pagination) {
                val match = terminalsConnection.firstOrNull() ?: return done(fail("NO_TERMINAL", tid))
                match.connect(activity = activity, listener = object : ConnectTerminalListener {
                    override fun onConnectTerminalSuccess(terminal: Terminal) {
                        this@TerminalSdkEngine.terminal = terminal
                        done(ok("terminal_uuid" to terminal.terminalUUID))
                    }
                    override fun onConnectTerminalFailure(connectTerminalFailure: ConnectTerminalFailure) = done(fail("CONNECT", connectTerminalFailure))
                })
            }
            override fun onGetTerminalsFailure(getTerminalsFailure: GetTerminalsFailure) = done(fail("NO_TERMINAL", getTerminalsFailure))
        })
    }

    private fun reader(event: (String, String?) -> Unit) = object : ReadCardListener {
        override fun onReaderDisplayed() = event("displayed", null)
        override fun onReaderDismissed() = event("dismissed", null)
        override fun onReadingStarted() = event("started", null)
        override fun onReaderWaiting() = event("waiting", null)
        override fun onReaderReading() = event("reading", null)
        override fun onReaderRetry() = event("retry", null)
        override fun onPinEntering() = event("pin", null)
        override fun onReaderFinished() = event("finished", null)
        override fun onReadCardSuccess() = event("read", null)
        override fun onReadCardFailure(readCardFailure: ReadCardFailure) = event("read_failed", readCardFailure.toString())
        override fun onReaderClosed() = event("closed", null)
        override fun onReaderError(error: String?) = event("error", error)
    }

    override fun purchase(activity: Activity, amount: Long, uuid: String, reference: String, event: (String, String?) -> Unit, done: (Map<String, Any?>) -> Unit) {
        val t = terminal ?: return done(fail("NOT_CONNECTED", null))
        t.purchase(
            amount = amount,
            scheme = null, // كل الشبكات (مدى، فيزا، ماستركارد…)
            intentUUID = uuid,
            customerReferenceNumber = reference,
            readCardListener = reader(event),
            sendTransactionListener = object : SendTransactionListener {
                override fun onSendTransactionCompleted(purchaseResponse: PurchaseResponse) =
                    done(ok("status" to purchaseResponse.status, "response" to encode { json.encodeToString(PurchaseResponse.serializer(), purchaseResponse) },
                        "receipt" to encode { purchaseResponse.getLastReceipt()?.getMadaReceipt()?.toString() }))
                override fun onSendTransactionFailure(failure: SendTransactionFailure) = done(fail("TRANSACTION", failure))
            },
        )
    }

    override fun refund(activity: Activity, amount: Long, intentUuid: String, refundUuid: String, reference: String, event: (String, String?) -> Unit, done: (Map<String, Any?>) -> Unit) {
        val t = terminal ?: return done(fail("NOT_CONNECTED", null))
        t.refund(
            amount = amount,
            scheme = null,
            intentUUID = intentUuid,
            refundUUID = refundUuid,
            customerReferenceNumber = reference,
            readCardListener = reader(event),
            refundTransactionListener = object : RefundTransactionListener {
                override fun onRefundTransactionCompleted(refundResponse: RefundResponse) =
                    done(ok("status" to refundResponse.status, "response" to encode { json.encodeToString(RefundResponse.serializer(), refundResponse) },
                        "receipt" to encode { refundResponse.getLastReceipt()?.getMadaReceipt()?.toString() }))
                override fun onRefundTransactionFailure(refundTransactionFailure: RefundTransactionFailure) = done(fail("TRANSACTION", refundTransactionFailure))
            },
        )
    }

    /** عكس العملية خلال 60 ثانية (بعدها الخطأ 5004 ويلزم الاسترداد) */
    override fun reverse(intentUuid: String, done: (Map<String, Any?>) -> Unit) {
        val t = terminal ?: return done(fail("NOT_CONNECTED", null))
        t.reverseTransaction(intentId = intentUuid, object : ReverseTransactionListener {
            override fun onReverseTransactionCompleted(reverseResponse: ReverseResponse) =
                done(ok("status" to reverseResponse.status, "response" to encode { json.encodeToString(ReverseResponse.serializer(), reverseResponse) }))
            override fun onReverseTransactionFailure(reverseTransactionFailure: ReverseTransactionFailure) = done(fail("REVERSE", reverseTransactionFailure))
        })
    }

    override fun cancel() {
        terminal?.let { t -> runCatching { t.cancelReading() }; runCatching { t.dismissReaderUi() } }
    }

    override fun reset() {
        cancel()
        terminal = null
    }

    override fun logout(userUuid: String?) {
        terminal = null
        userUuid?.takeIf { it.isNotBlank() }?.let { runCatching { sdk?.logout(it) } }
    }

    /** الرد كاملًا نصًّا (JSON) ليقرأه Dart، وإن تعذّر التحويل فنصه المقروء */
    private inline fun encode(block: () -> String?): String? = try { block() } catch (e: Throwable) { null }
}
