package sa.sabeel.sabeel_staff

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.view.Display
import android.view.View
import android.view.WindowManager

/**
 * شاشة العميل نشاطًا على الشاشة الثانية (BUG-4064). الأجهزة ذات الشاشتين (رواء، Sunmi، iMin…) تعرض على الشاشة الأمامية
 * صورها الافتراضية من نظامها، وبعضها يضعها فوق نوافذ «الظهور فوق التطبيقات». النشاط المفتوح على تلك الشاشة هو الطريقة
 * القياسية في أندرويد ليكون التطبيق هو المعروض عليها، فيحل محل عرض الجهاز عند كل المصنّعين.
 * يفتحه SecondScreenService بـ setLaunchDisplayId، ولا يقبل أن يُفتح على الشاشة الرئيسية حتى لا يغطي شاشة الكاشير.
 */
class SecondScreenActivity : Activity() {
    companion object {
        /** النشاط الظاهر الآن ورقم شاشته، والخدمة تتحقق منه بعد الفتح */
        @Volatile
        var current: SecondScreenActivity? = null
            private set
    }

    private var view: SecondScreenView? = null

    val displayId: Int
        @Suppress("DEPRECATION")
        get() = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay)?.displayId ?: Display.DEFAULT_DISPLAY

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // الجهاز فتحه على الرئيسية (لا يدعم الفتح على شاشة أخرى): يُغلق فورًا، والخدمة تعرض النافذة الاحتياطية
        if (displayId == Display.DEFAULT_DISPLAY) {
            finish()
            SecondScreenService.activityRejected(this)
            return
        }
        current = this
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or WindowManager.LayoutParams.FLAG_FULLSCREEN)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
        view = SecondScreenView(this).also {
            setContentView(it.root)
            it.open()
        }
    }

    // تطبيق الجهاز أو غيره غطّاه على الشاشة الثانية: الخدمة تعيده إلى الأمام
    override fun onStop() {
        super.onStop()
        if (!isFinishing && current === this) SecondScreenService.activityCovered(this)
    }

    override fun onDestroy() {
        val mine = current === this
        if (mine) current = null
        view?.destroy()
        view = null
        super.onDestroy()
        if (mine) SecondScreenService.activityGone(this)
    }

    // لا رجوع من شاشة العميل
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {}
}
