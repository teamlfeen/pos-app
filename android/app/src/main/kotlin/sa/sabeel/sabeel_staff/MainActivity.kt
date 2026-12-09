package sa.sabeel.sabeel_staff

import android.os.Bundle
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // رسم الإيصال كله لطابعة الجهاز (TAS-3284): بدونها يرسم WebView الجزء الظاهر فقط. تُستدعى قبل إنشاء أي WebView
        WebView.enableSlowWholeDocumentDraw()
        super.onCreate(savedInstanceState)
    }
}
