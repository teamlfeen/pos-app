package sa.sabeel.sabeel_staff

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * طابعات الإيصالات بالبلوتوث (BUG-4551): أي طابعة ESC/POS من أي مصنّع، بالبلوتوث الكلاسيكي (SPP/RFCOMM) أو BLE.
 * الإيصال يصل جاهزًا من Flutter بأوامر ESC/POS النقطية، وهنا الاتصال والإرسال فقط.
 * الاتصال الكلاسيكي يجرّب ثلاث طرق لأن المصنّعين يختلفون (آمن، وغير آمن، والقناة 1 مباشرة)، ثم BLE بديلًا للأجهزة المزدوجة.
 * سجل الاتصال (آخر 40 سطرًا) يُرسل مع بيانات الجهاز للدعم.
 */
@SuppressLint("MissingPermission")
object BluetoothPrinters {
    private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    /** خدمات BLE الشائعة في طابعات الإيصالات، تُفضَّل على غيرها عند اختيار خاصية الكتابة */
    private val BLE_SERVICES = listOf("000018f0", "0000ff00", "0000ffe0", "0000fee7", "49535343-fe7d-4ae5-8fa9-9fafd205e455", "e7810a71-73ae-499d-8c15-faa9aef0c3f2")

    private val log = ArrayDeque<String>()
    private val main = Handler(Looper.getMainLooper())

    @Synchronized
    fun log(line: String) {
        val time = SimpleDateFormat("MM-dd HH:mm:ss", Locale.US).format(Date())
        log.addLast("$time $line".take(300))
        while (log.size > 40) log.removeFirst()
    }

    @Synchronized
    fun logLines(): List<String> = log.toList()

    /** الصلاحيات اللازمة: «الأجهزة القريبة» في أندرويد 12+، والموقع قبله (البحث عن الأجهزة يحتاجه) */
    fun permissions(): Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
    } else {
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }

    fun granted(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
        permissions().all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    /** الاتصال بطابعة مقترنة لا يحتاج الموقع قبل أندرويد 12، فالمطلوب للطباعة أقل من المطلوب للبحث */
    private fun canConnect(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun adapter(context: Context): BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    fun state(context: Context): Map<String, Any> {
        val a = adapter(context)
        return mapOf(
            "supported" to (a != null), "enabled" to (a?.isEnabled == true),
            "granted" to granted(context), "connect" to canConnect(context), "log" to logLines(),
        )
    }

    private fun type(d: BluetoothDevice): String = when (d.type) {
        BluetoothDevice.DEVICE_TYPE_CLASSIC -> "classic"
        BluetoothDevice.DEVICE_TYPE_LE -> "ble"
        BluetoothDevice.DEVICE_TYPE_DUAL -> "dual"
        else -> "unknown"
    }

    /** طابعة على الأرجح: فئة «التصوير» في البلوتوث الكلاسيكي، أو اسم شائع لطابعات الإيصالات */
    private fun looksLikePrinter(d: BluetoothDevice, name: String): Boolean {
        val major = runCatching { d.bluetoothClass?.majorDeviceClass }.getOrNull()
        if (major == BluetoothClass.Device.Major.IMAGING) return true
        val n = name.uppercase(Locale.US)
        return listOf("PRINT", "POS", "PT-", "RPP", "MTP", "TP", "XP-", "TA-", "BT-", "SPP", "MPT", "GP-", "ZJ", "HM-", "58", "80", "طابعة").any { n.contains(it) }
    }

    private fun describe(d: BluetoothDevice, name: String?, bonded: Boolean): Map<String, Any> {
        val n = name ?: runCatching { d.name }.getOrNull() ?: ""
        return mapOf("address" to d.address, "name" to n, "type" to type(d), "bonded" to bonded, "printer" to looksLikePrinter(d, n))
    }

    fun paired(context: Context): List<Map<String, Any>> {
        val a = adapter(context) ?: return emptyList()
        if (!canConnect(context)) return emptyList()
        return runCatching { a.bondedDevices.map { describe(it, null, true) } }.getOrDefault(emptyList())
    }

    /** يبحث [seconds] ثانية بالبلوتوث الكلاسيكي وBLE معًا، ويرجع المقترنة والجديدة بلا تكرار */
    fun scan(context: Context, seconds: Int, result: MethodChannel.Result) {
        val a = adapter(context)
        if (a == null || !a.isEnabled || !granted(context)) {
            result.success(paired(context))
            return
        }
        val found = LinkedHashMap<String, Map<String, Any>>()
        paired(context).forEach { found[it["address"] as String] = it }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                @Suppress("DEPRECATION")
                val d = intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE) ?: return
                val name = intent.getStringExtra(BluetoothDevice.EXTRA_NAME)
                synchronized(found) { if (!found.containsKey(d.address)) found[d.address] = describe(d, name, false) }
            }
        }
        val ble = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, r: ScanResult) {
                val name = r.scanRecord?.deviceName ?: runCatching { r.device.name }.getOrNull() ?: return
                synchronized(found) { if (!found.containsKey(r.device.address)) found[r.device.address] = describe(r.device, name, false) }
            }
        }
        val app = context.applicationContext
        runCatching { app.registerReceiver(receiver, IntentFilter(BluetoothDevice.ACTION_FOUND)) }
        runCatching { a.startDiscovery() }
        val scanner = runCatching { a.bluetoothLeScanner }.getOrNull()
        runCatching { scanner?.startScan(ble) }
        main.postDelayed({
            runCatching { a.cancelDiscovery() }
            runCatching { scanner?.stopScan(ble) }
            runCatching { app.unregisterReceiver(receiver) }
            log("scan: ${found.size} devices")
            result.success(synchronized(found) { found.values.toList() })
        }, seconds * 1000L)
    }

    /**
     * يرسل [bytes] إلى الطابعة [address] في خيط خلفي. [mode]: spp أو ble أو auto (حسب نوع الجهاز، وBLE بديلًا للمزدوج).
     * يرد بالطريقة التي نجحت (spp/ble) ليحفظها التطبيق ويبدأ بها في المرة القادمة.
     */
    /**
     * [rate] بايت في الثانية (0 = بلا تمهّل): طابعات 58 الصغيرة ذاكرتها محدودة ولا تطبّق تحكم التدفق، فإذا وصلها الإيصال
     * أسرع مما تطبع ضاعت أوامر الصورة وطبعت بياناتها أسطرًا فارغة طويلة (BUG-4901)
     */
    fun send(context: Context, address: String, bytes: ByteArray, mode: String, rate: Int, result: MethodChannel.Result) {
        fun reply(ok: String?, code: String?, msg: String?) {
            main.post { if (ok != null) result.success(ok) else result.error(code ?: "connect", msg, logLines()) }
        }
        val a = adapter(context)
        if (a == null) return reply(null, "unsupported", "no adapter")
        if (!canConnect(context)) return reply(null, "permission", "BLUETOOTH_CONNECT")
        if (!a.isEnabled) return reply(null, "off", "adapter off")
        // أوامر الطباعة بالترتيب على خيط واحد: الإيصال التالي ينتظر إغلاق اتصال السابق (الطابعة تقبل اتصالًا واحدًا)
        queue.execute {
            val d = runCatching { a.getRemoteDevice(address) }.getOrNull()
            if (d == null) {
                log("send $address: bad address")
                return@execute reply(null, "address", address)
            }
            runCatching { a.cancelDiscovery() }
            if (opened?.address != address) closeOpened("other printer")
            val kind = type(d)
            log("send ${d.address} type=$kind mode=$mode bytes=${bytes.size}")
            val order = when {
                mode == "ble" -> listOf("ble", "spp")
                mode == "spp" -> listOf("spp", "ble")
                kind == "ble" -> listOf("ble")
                kind == "classic" -> listOf("spp")
                else -> listOf("spp", "ble")
            }
            var last = ""
            for (m in order) {
                // يرد على التطبيق فور وصول البيانات كلها، ثم ينتظر قليلًا قبل إغلاق الاتصال (فلا ينتظر الموظف ذلك)
                var replied = false
                val sent = {
                    replied = true
                    log("sent via $m")
                    reply(m, null, null)
                }
                val error = if (m == "spp") sendSpp(d, bytes, rate, sent) else sendBle(context, d, bytes, sent)
                if (error == null) {
                    log("ok via $m")
                    if (!replied) reply(m, null, null)
                    return@execute
                }
                // خطأ بعد الإرسال (عند الإغلاق): وصلت البيانات ورُدّ بالنجاح
                if (replied) return@execute
                // انقطع الاتصال بعد أن وصل جزء من الإيصال (أُطفئت الطابعة مثلًا): لا يُعاد الإرسال بطريقة أخرى،
                // فالطابعة تكمل ما وصلها وإعادة الإيصال كله تُخرج ورقًا بلا فائدة بعد تشغيلها (BUG-4901)
                if (error.startsWith(PARTIAL)) return@execute reply(null, "partial", error)
                last = error
            }
            reply(null, "connect", last)
        }
    }

    private val queue = Executors.newSingleThreadExecutor()

    /** بادئة خطأ الإرسال الجزئي: وصل جزء من الإيصال إلى الطابعة */
    private const val PARTIAL = "partial: "

    /** اتصال SPP فُتح في أثناء رسم الإيصال ([open])، يُستخدم في الإرسال التالي للطابعة نفسها. يُقرأ ويُكتب على خيط [queue] فقط */
    private class Opened(val address: String, val way: String, val socket: BluetoothSocket)

    private var opened: Opened? = null

    /** الطريقة التي نجحت لكل طابعة (آمن، غير آمن، القناة 1): تُجرَّب أولًا فلا ينتظر الموظف فشل طريقة لا تناسب طابعته */
    private val worked = HashMap<String, String>()

    private fun ways(d: BluetoothDevice): List<Pair<String, () -> BluetoothSocket>> {
        val all = listOf<Pair<String, () -> BluetoothSocket>>(
            "secure" to { d.createRfcommSocketToServiceRecord(SPP) },
            "insecure" to { d.createInsecureRfcommSocketToServiceRecord(SPP) },
            // طابعات لا تعلن خدمة SPP في SDP: القناة 1 مباشرة
            "channel1" to { d.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType).invoke(d, 1) as BluetoothSocket },
        )
        val first = worked[d.address] ?: return all
        return all.sortedBy { if (it.first == first) 0 else 1 }
    }

    private fun closeOpened(why: String) {
        val o = opened ?: return
        opened = null
        runCatching { o.socket.close() }
        log("open spp/${o.way} closed: $why")
    }

    /**
     * يبدأ الاتصال الكلاسيكي بالطابعة قبل أن يصل الإيصال (TAS-3706): الاتصال (ثانية إلى ثلاث) يجري مع رسم الإيصال لا بعده.
     * لا يرد بشيء: إن فشل، يتصل [send] من جديد كالمعتاد. والاتصال الذي لا يُستخدم خلال 30 ثانية يُغلق (الطابعة تقبل اتصالًا واحدًا)
     */
    fun open(context: Context, address: String, mode: String) {
        val a = adapter(context) ?: return
        if (address.isEmpty() || !canConnect(context) || !a.isEnabled) return
        queue.execute {
            val d = runCatching { a.getRemoteDevice(address) }.getOrNull() ?: return@execute
            if (mode == "ble" || (mode != "spp" && type(d) == "ble")) return@execute
            val o = opened
            if (o != null && o.address == address && o.socket.isConnected) return@execute
            closeOpened("reopen")
            runCatching { a.cancelDiscovery() }
            val started = System.currentTimeMillis()
            for ((name, make) in ways(d)) {
                var socket: BluetoothSocket? = null
                try {
                    socket = make()
                    socket.connect()
                    opened = Opened(address, name, socket)
                    worked[address] = name
                    log("open spp/$name ${System.currentTimeMillis() - started}ms")
                    val mine = socket
                    main.postDelayed({ queue.execute { if (opened?.socket === mine) closeOpened("unused") } }, 30_000)
                    return@execute
                } catch (e: Exception) {
                    runCatching { socket?.close() }
                    log("open spp/$name: ${e.javaClass.simpleName} ${e.message ?: ""}")
                }
            }
        }
    }

    /** انقطاع بعد كتابة [written] بايت من الإيصال */
    private class PartialWrite(val written: Int, cause: Exception) : java.io.IOException(cause.message, cause)

    private fun sendSpp(d: BluetoothDevice, bytes: ByteArray, rate: Int, sent: () -> Unit): String? {
        var last = "spp failed"
        // اتصال فُتح مسبقًا مع الرسم: يُكتب فيه مباشرة، وإن انقطع يُتصل من جديد بالطرق المعتادة
        val o = opened?.takeIf { it.address == d.address }
        opened = null
        if (o != null) {
            try {
                if (!o.socket.isConnected) throw java.io.IOException("not connected")
                write(o.socket, bytes, "spp/${o.way} (opened)", rate, sent)
                return null
            } catch (e: PartialWrite) {
                return "${PARTIAL}spp/${o.way} (opened) ${e.written}/${bytes.size}B: ${e.message ?: ""}".also { log(it) }
            } catch (e: Exception) {
                last = "spp/${o.way} (opened): ${e.javaClass.simpleName} ${e.message ?: ""}"
                log(last)
            } finally {
                runCatching { o.socket.close() }
            }
        }
        for ((name, open) in ways(d)) {
            var socket: BluetoothSocket? = null
            try {
                val started = System.currentTimeMillis()
                socket = open()
                socket.connect()
                worked[d.address] = name
                log("spp/$name connect ${System.currentTimeMillis() - started}ms")
                write(socket, bytes, "spp/$name", rate, sent)
                return null
            } catch (e: PartialWrite) {
                return "${PARTIAL}spp/$name ${e.written}/${bytes.size}B: ${e.message ?: ""}".also { log(it) }
            } catch (e: Exception) {
                last = "spp/$name: ${e.javaClass.simpleName} ${e.message ?: ""}"
                log(last)
            } finally {
                runCatching { socket?.close() }
            }
        }
        return last
    }

    private fun write(socket: BluetoothSocket, bytes: ByteArray, way: String, rate: Int, sent: () -> Unit) {
        val started = System.currentTimeMillis()
        val out = socket.outputStream
        // بتمهّل: أجزاء صغيرة لا يتجاوز مجموعها [rate] بايتًا في الثانية
        val size = if (rate > 0) 256 else 1024
        var i = 0
        try {
            while (i < bytes.size) {
                val n = minOf(size, bytes.size - i)
                out.write(bytes, i, n)
                i += n
                if (rate > 0) {
                    val due = i * 1000L / rate - (System.currentTimeMillis() - started)
                    if (due > 0) Thread.sleep(due)
                }
            }
            out.flush()
        } catch (e: Exception) {
            if (i > 0) throw PartialWrite(i, e)
            throw e
        }
        log("$way write ${bytes.size}B ${System.currentTimeMillis() - started}ms rate=$rate")
        sent()
        // طابعات كثيرة تُسقط ما في ذاكرتها إن أُغلق الاتصال فورًا
        Thread.sleep(minOf(4000L, 600L + bytes.size / 20))
    }

    private fun sendBle(context: Context, d: BluetoothDevice, bytes: ByteArray, sent: () -> Unit): String? {
        val started = System.currentTimeMillis()
        val connected = CountDownLatch(1)
        val ready = CountDownLatch(1)
        var written = CountDownLatch(1)
        var characteristic: BluetoothGattCharacteristic? = null
        var mtu = 23
        var status = ""
        val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, s: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    connected.countDown()
                    if (!g.requestMtu(247)) g.discoverServices()
                } else {
                    status = "ble disconnected ($s)"
                    connected.countDown(); ready.countDown(); written.countDown()
                }
            }

            override fun onMtuChanged(g: BluetoothGatt, value: Int, s: Int) {
                if (s == BluetoothGatt.GATT_SUCCESS) mtu = value
                g.discoverServices()
            }

            override fun onServicesDiscovered(g: BluetoothGatt, s: Int) {
                val writable = g.services.flatMap { svc -> svc.characteristics.map { svc.uuid.toString() to it } }
                    .filter { (_, c) -> c.properties and (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0 }
                characteristic = (writable.firstOrNull { (svc, _) -> BLE_SERVICES.any { svc.startsWith(it) } } ?: writable.firstOrNull())?.second
                ready.countDown()
            }

            override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, s: Int) {
                if (s != BluetoothGatt.GATT_SUCCESS) status = "ble write status $s"
                written.countDown()
            }
        }
        val gatt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            d.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE)
        } else {
            d.connectGatt(context, false, callback)
        } ?: return "ble: connectGatt null".also { log(it) }
        try {
            if (!connected.await(10, TimeUnit.SECONDS) || status.isNotEmpty()) return "ble connect: ${status.ifEmpty { "timeout" }}".also { log(it) }
            if (!ready.await(10, TimeUnit.SECONDS)) return "ble services: timeout".also { log(it) }
            val c = characteristic ?: return "ble: no writable characteristic".also { log(it) }
            val type = if (c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0) {
                BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            } else {
                BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            }
            val chunk = maxOf(20, minOf(mtu - 3, 180))
            // TAS-3706: كل جزء ينتظر تأكيد الطابعة، فأقصر فاصل اتصال يقلّص زمن الإرسال (واجهة قياسية، والطابعة تقبله أو تبقي فاصلها)
            runCatching { gatt.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH) }
            log("ble ${c.uuid} mtu=$mtu chunk=$chunk connect ${System.currentTimeMillis() - started}ms")
            val writing = System.currentTimeMillis()
            var i = 0
            var busy = 0
            while (i < bytes.size) {
                val part = bytes.copyOfRange(i, minOf(bytes.size, i + chunk))
                written = CountDownLatch(1)
                val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeCharacteristic(c, part, type) == BluetoothGatt.GATT_SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    c.writeType = type
                    @Suppress("DEPRECATION")
                    c.value = part
                    @Suppress("DEPRECATION")
                    gatt.writeCharacteristic(c)
                }
                if (!ok) {
                    // المكدس مشغول: ننتظر قليلًا ونعيد المحاولة
                    if (++busy > 100) return "${if (i > 0) PARTIAL else ""}ble write $i/${bytes.size}B: busy".also { log(it) }
                    Thread.sleep(20)
                    continue
                }
                busy = 0
                if (!written.await(5, TimeUnit.SECONDS) || status.isNotEmpty()) {
                    return "${if (i > 0) PARTIAL else ""}ble write $i/${bytes.size}B: ${status.ifEmpty { "timeout" }}".also { log(it) }
                }
                i += part.size
            }
            log("ble write ${bytes.size}B ${System.currentTimeMillis() - writing}ms")
            sent()
            Thread.sleep(minOf(4000L, 600L + bytes.size / 20))
            return null
        } catch (e: Exception) {
            return "ble: ${e.javaClass.simpleName} ${e.message ?: ""}".also { log(it) }
        } finally {
            runCatching { gatt.disconnect() }
            runCatching { gatt.close() }
        }
    }
}
