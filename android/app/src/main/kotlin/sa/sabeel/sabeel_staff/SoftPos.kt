package sa.sabeel.sabeel_staff

import android.app.Activity
import android.app.ActivityOptions
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/**
 * الدفع اللاتلامسي من خلف شاشة العميل (TAS-3614): صفحة شاشة العميل ترسل طلب الدفع إلى الجسر LfeenSoftPos،
 * فيُستدعى تطبيق SoftPOS للمزوّد (هلا، شور باي) على الجهاز نفسه بـ Intent (app-to-app)، ويُرجع ردّه بالحقول الموحدة
 * (status، rrn، auth_code، card_scheme، masked_pan، response_code، message، amount).
 *
 * عقد الـ Intent (الحزمة، والإجراء، وأسماء الحقول) يأتي من الخادم مع الطلب (config/softpos.php)، فتغييره لا يحتاج نسخة جديدة.
 */
object SoftPos {
    private val main = Handler(Looper.getMainLooper())
    private val waiting = mutableMapOf<String, (String) -> Unit>()

    /** request = JSON الطلب من الصفحة، وdone تُستدعى مرة واحدة بنتيجة JSON */
    fun pay(ctx: Context, request: String, displayId: Int?, reply: (String) -> Unit) {
        // الرد دائمًا على الخيط الرئيسي (جسر WebView يستدعي من خيط آخر)
        val done = { json: String -> main.post { reply(json) }; Unit }
        val req = try { JSONObject(request) } catch (e: Exception) { return done(result("failed", "طلب دفع غير صالح.")) }
        val uuid = req.optString("uuid")
        val intent = req.optJSONObject("provider")?.optJSONObject("intent")
        if (uuid.isEmpty() || intent == null || intent.optString("action").isEmpty()) {
            return done(result("failed", "ربط المزوّد غير مفعّل على هذا الجهاز."))
        }
        // لا NFC أو NFC مطفأ: يُرفض فورًا ليختار الكاشير طريقة دفع أخرى
        val nfc = NfcAdapter.getDefaultAdapter(ctx)
        if (nfc == null) return done(result("failed", "هذا الجهاز بلا NFC، فلا يقبل الدفع اللاتلامسي. ادفع على جهاز الشبكة.", "NO_NFC"))
        if (!nfc.isEnabled) return done(result("failed", "NFC مطفأ في هذا الجهاز. شغّله من الإعدادات أو ادفع على جهاز الشبكة.", "NFC_OFF"))

        waiting[uuid] = done
        val open = Intent(ctx, SoftPosActivity::class.java).putExtra(SoftPosActivity.REQUEST, request)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            // على جهاز بشاشتين يُفتح تطبيق المزوّد على شاشة العميل نفسها
            val options = if (displayId != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                ActivityOptions.makeBasic().setLaunchDisplayId(displayId).toBundle() else null
            ctx.startActivity(open, options)
        } catch (e: Exception) {
            deliver(uuid, result("failed", "تعذّر فتح الدفع على هذا الجهاز."))
        }
    }

    fun deliver(uuid: String, json: String) {
        main.post { waiting.remove(uuid)?.invoke(json) }
    }

    /** المعرّف الذي يُفتح عليه تطبيق المزوّد: شاشة السياق (شاشة العميل) */
    fun displayOf(ctx: Context): Int? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) ctx.display?.displayId else null
    } catch (e: Exception) { null }

    /** يبني Intent المزوّد من عقد الخادم */
    fun providerIntent(req: JSONObject): Intent {
        val p = req.getJSONObject("provider")
        val c = p.getJSONObject("intent")
        val extras = c.optJSONObject("extras") ?: JSONObject()
        val i = Intent(c.getString("action"))
        c.optString("package").takeIf { it.isNotEmpty() && it != "null" }?.let { i.setPackage(it) }
        val minor = req.optLong("minor")
        if (c.optString("amount_unit") == "major") i.putExtra(extras.optString("amount", "amount"), req.optDouble("amount"))
        else i.putExtra(extras.optString("amount", "amount"), minor)
        i.putExtra(extras.optString("currency", "currency"), req.optString("currency", "SAR"))
        i.putExtra(extras.optString("reference", "reference"), req.optString("reference"))
        p.optString("terminal_id").takeIf { it.isNotEmpty() && it != "null" }?.let { i.putExtra(extras.optString("terminal_id", "terminal_id"), it) }
        return i
    }

    /** يقرأ رد تطبيق المزوّد بأسماء الحقول في العقد */
    fun read(req: JSONObject, resultCode: Int, data: Intent?): String {
        val c = req.getJSONObject("provider").getJSONObject("intent")
        val keys = c.optJSONObject("result") ?: JSONObject()
        val b: Bundle = data?.extras ?: Bundle()
        fun get(name: String): String? = keys.optString(name, name).let { k -> b.get(k)?.toString()?.takeIf { it.isNotEmpty() } }

        val raw = JSONObject()
        for (k in b.keySet()) b.get(k)?.toString()?.let { if (it.length <= 200) raw.put(k, it) }
        raw.put("result_code", resultCode)

        val status = get("status")
        val approvedCodes = keys.optJSONArray("approved_codes")?.let { a -> (0 until a.length()).map { a.getString(it).lowercase() } } ?: listOf("approved")
        val unified = when {
            status != null && status.lowercase() in approvedCodes -> "approved"
            status == null && resultCode == Activity.RESULT_CANCELED -> "cancelled"
            status != null && status.lowercase() in listOf("cancelled", "canceled", "cancel") -> "cancelled"
            status != null && status.lowercase() in listOf("timeout", "timed_out") -> "timeout"
            status != null -> "declined"
            else -> "failed"
        }
        val o = JSONObject().put("status", unified).put("raw", raw)
        get("rrn")?.let { o.put("rrn", it.take(20)) }
        get("auth_code")?.let { o.put("auth_code", it.take(12)) }
        get("card_scheme")?.let { o.put("card_scheme", it.take(20)) }
        get("masked_pan")?.let { o.put("masked_pan", it.take(25)) }
        (get("response_code") ?: status?.takeIf { unified != "approved" })?.let { o.put("response_code", it.take(10)) }
        get("message")?.let { o.put("message", it.take(255)) }
        get("amount")?.toDoubleOrNull()?.let { o.put("amount", if (c.optString("amount_unit") == "major") it else it / 100.0) }
        if (unified == "cancelled" && !o.has("message")) o.put("message", "ألغى العميل الدفع.")
        if (unified == "failed" && !o.has("message")) o.put("message", "لم يرجع تطبيق المزوّد نتيجة.")
        return o.toString()
    }

    fun result(status: String, message: String, code: String? = null): String =
        JSONObject().put("status", status).put("message", message).apply { code?.let { put("response_code", it) } }.toString()
}

/** نشاط شفاف يستدعي تطبيق المزوّد ويستقبل ردّه، ثم يُغلق ويعيد شاشة العميل */
class SoftPosActivity : Activity() {
    companion object { const val REQUEST = "softpos_request" }

    private var req: JSONObject? = null
    private var sent = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        req = try { JSONObject(intent.getStringExtra(REQUEST) ?: "") } catch (e: Exception) { null }
        if (savedInstanceState != null) return // أُعيد إنشاؤه أثناء الدفع: النتيجة تصل إلى onActivityResult
        val r = req ?: return finish()
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(SoftPos.providerIntent(r), 7301)
        } catch (e: ActivityNotFoundException) {
            send(SoftPos.result("failed", "تطبيق الدفع للمزوّد غير مثبّت على هذا الجهاز. ثبّته أو ادفع على جهاز الشبكة.", "NO_APP"))
        } catch (e: Exception) {
            send(SoftPos.result("failed", "تعذّر فتح تطبيق الدفع للمزوّد."))
        }
    }

    @Deprecated("startActivityForResult")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val r = req ?: return finish()
        send(try { SoftPos.read(r, resultCode, data) } catch (e: Exception) { SoftPos.result("failed", "رد غير مفهوم من تطبيق المزوّد.") })
    }

    private fun send(json: String) {
        if (sent) return
        sent = true
        req?.optString("uuid")?.let { SoftPos.deliver(it, json) }
        finish()
    }
}
