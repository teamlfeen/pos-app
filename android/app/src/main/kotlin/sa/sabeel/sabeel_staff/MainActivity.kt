package sa.sabeel.sabeel_staff

import android.os.Bundle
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
    }
}
