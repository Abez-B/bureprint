package com.example.bureprint

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val USB_HOST_CHANNEL = "org.bureprint/usb_host"
        private const val USB_EVENTS_CHANNEL = "org.bureprint/usb_events"
        private const val SHARE_RECEIVER_CHANNEL = "org.bureprint/share_receiver"
        private const val SHARE_EVENTS_CHANNEL = "org.bureprint/share_events"
        private const val ACTION_USB_PERMISSION = "org.bureprint.USB_PERMISSION"
        private const val EXTRA_PERMISSION_DEVICE_ID = "bureprint_device_id"
    }

    private var usbMethodChannel: MethodChannel? = null
    private var usbEventSink: EventChannel.EventSink? = null
    private var shareEventSink: EventChannel.EventSink? = null

    private val permissionLock = Any()
    private val pendingPermissionResults = mutableMapOf<Int, MethodChannel.Result>()

    // Single background executor serializes USB I/O safely without spawning per-chunk threads
    private val usbExecutor = Executors.newSingleThreadExecutor()

    // Active continuous USB print sessions (deviceId -> UsbSession)
    private data class UsbSession(
        val connection: UsbDeviceConnection,
        val iface: UsbInterface,
        val outEndpoint: UsbEndpoint,
        val inEndpoint: UsbEndpoint?
    )
    private val activeUsbSessions = mutableMapOf<Int, UsbSession>()

    // Network Service Discovery (mDNS) manager
    private var nsdDiscoveryManager: NsdDiscoveryManager? = null

    // Cache of shared files from initial intent launch
    private val initialSharedFiles = mutableListOf<Map<String, Any?>>()

    private val usbReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            when (action) {
                ACTION_USB_PERMISSION -> {
                    val device: UsbDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
                    }
                    val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    val targetDeviceId = device?.deviceId ?: intent.getIntExtra(EXTRA_PERMISSION_DEVICE_ID, -1)

                    val pendingResult: MethodChannel.Result? = synchronized(permissionLock) {
                        if (targetDeviceId != -1) {
                            pendingPermissionResults.remove(targetDeviceId)
                        } else if (pendingPermissionResults.size == 1) {
                            val key = pendingPermissionResults.keys.first()
                            pendingPermissionResults.remove(key)
                        } else {
                            null
                        }
                    }

                    try {
                        pendingResult?.success(granted)
                    } catch (_: Exception) {}

                    if (granted && device != null) {
                        notifyDeviceAttached(device)
                    }
                }
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                    val device: UsbDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
                    }
                    if (device != null) {
                        notifyDeviceAttached(device)
                    }
                }
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    val device: UsbDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
                    }
                    if (device != null) {
                        closeUsbSessionInternal(device.deviceId)
                        completePendingPermissionWithFalse(device.deviceId)
                        notifyDeviceDetached(device.deviceId)
                    }
                }
            }
        }
    }

    private fun completePendingPermissionWithFalse(deviceId: Int) {
        val pending = synchronized(permissionLock) {
            pendingPermissionResults.remove(deviceId)
        }
        try {
            pending?.success(false)
        } catch (_: Exception) {}
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val filter = IntentFilter().apply {
            addAction(ACTION_USB_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(usbReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(usbReceiver, filter)
        }

        // Process startup intent for shared/opened files
        handleIncomingIntent(intent, isInitial = true)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        // Check for USB attach intent
        if (UsbManager.ACTION_USB_DEVICE_ATTACHED == intent.action) {
            val device: UsbDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
            }
            if (device != null) {
                notifyDeviceAttached(device)
            }
        }

        handleIncomingIntent(intent, isInitial = false)
    }

    override fun onDestroy() {
        super.onDestroy()
        synchronized(permissionLock) {
            for (pending in pendingPermissionResults.values) {
                try {
                    pending.success(false)
                } catch (_: Exception) {}
            }
            pendingPermissionResults.clear()
        }
        try {
            closeAllUsbSessions()
            unregisterReceiver(usbReceiver)
        } catch (_: Exception) {}
        try {
            usbExecutor.shutdownNow()
        } catch (_: Exception) {}
        try {
            nsdDiscoveryManager?.cleanUp()
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. USB Host Method Channel
        usbMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, USB_HOST_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                handleUsbMethodCall(call, result)
            }
        }

        // 2. USB Events Channel
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, USB_EVENTS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    usbEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    usbEventSink = null
                }
            }
        )

        // 3. Share Receiver Method Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_RECEIVER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedFiles" -> {
                    val filesCopy = ArrayList(initialSharedFiles)
                    initialSharedFiles.clear()
                    result.success(filesCopy)
                }
                "scanFile" -> {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        try {
                            val file = File(path)
                            val uri = Uri.fromFile(file)
                            val scanIntent = Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, uri)
                            sendBroadcast(scanIntent)
                        } catch (_: Exception) {}
                    }
                    result.success(true)
                }
                "openUrl" -> {
                    val urlString = call.argument<String>("url")
                    if (urlString != null) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(urlString)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_FAILED", e.message, null)
                        }
                    } else {
                        result.error("INVALID_URL", "URL string cannot be null", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 4. Share Events Channel
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_EVENTS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    shareEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    shareEventSink = null
                }
            }
        )

        // 5. Network Service Discovery (mDNS IPP/IPPS) Manager
        nsdDiscoveryManager = NsdDiscoveryManager(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun extractByteArray(call: MethodCall): ByteArray? {
        return when (val raw = call.argument<Any>("bytes")) {
            is ByteArray -> raw
            is List<*> -> ByteArray(raw.size) { idx ->
                (raw[idx] as? Number)?.toByte() ?: 0
            }
            else -> null
        }
    }

    private fun safeReply(result: MethodChannel.Result, value: Any?) {
        runOnUiThread {
            if (!isDestroyed && !isFinishing) {
                try {
                    result.success(value)
                } catch (_: Exception) {}
            }
        }
    }

    private fun handleUsbMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val usbManager = getSystemService(Context.USB_SERVICE) as? UsbManager
        if (usbManager == null) {
            result.error("USB_UNAVAILABLE", "UsbManager service is null", null)
            return
        }

        when (call.method) {
            "enumerateDevices" -> {
                val deviceList = mutableListOf<Map<String, Any?>>()
                for ((_, device) in usbManager.deviceList) {
                    if (isPrinterDevice(device)) {
                        deviceList.add(deviceToMap(device, usbManager))
                    }
                }
                result.success(deviceList)
            }

            "hasPermission" -> {
                val deviceId = call.argument<Int>("deviceId")
                val device = findDeviceById(usbManager, deviceId)
                if (device != null) {
                    result.success(usbManager.hasPermission(device))
                } else {
                    result.success(false)
                }
            }

            "requestPermission" -> {
                val deviceId = call.argument<Int>("deviceId")
                val device = findDeviceById(usbManager, deviceId)
                if (device == null) {
                    result.success(false)
                    return
                }

                if (usbManager.hasPermission(device)) {
                    result.success(true)
                    return
                }

                val previous = synchronized(permissionLock) {
                    pendingPermissionResults.put(device.deviceId, result)
                }
                try {
                    previous?.success(false)
                } catch (_: Exception) {}

                try {
                    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                    } else {
                        PendingIntent.FLAG_UPDATE_CURRENT
                    }
                    val permIntent = Intent(ACTION_USB_PERMISSION).apply {
                        setPackage(packageName)
                        putExtra(EXTRA_PERMISSION_DEVICE_ID, device.deviceId)
                    }
                    val permissionIntent = PendingIntent.getBroadcast(
                        this,
                        device.deviceId,
                        permIntent,
                        flags
                    )
                    usbManager.requestPermission(device, permissionIntent)
                } catch (_: Exception) {
                    completePendingPermissionWithFalse(device.deviceId)
                }
            }

            "openUsbSession" -> {
                val deviceId = call.argument<Int>("deviceId")
                val preferIppOverUsb = call.argument<Boolean>("preferIppOverUsb") ?: false
                val device = findDeviceById(usbManager, deviceId)
                if (device == null || !usbManager.hasPermission(device)) {
                    result.success(false)
                    return
                }
                usbExecutor.execute {
                    closeUsbSessionInternal(device.deviceId)
                    val success = openUsbSessionInternal(usbManager, device, preferIppOverUsb)
                    safeReply(result, success)
                }
            }

            "finishIppOverUsb" -> {
                val deviceId = call.argument<Int>("deviceId")
                usbExecutor.execute {
                    val ok = if (deviceId != null) finishIppOverUsbInternal(deviceId) else false
                    safeReply(result, ok)
                }
            }

            "writeUsbChunk" -> {
                val deviceId = call.argument<Int>("deviceId")
                val bytes = extractByteArray(call)

                if (bytes == null || deviceId == null) {
                    result.error("INVALID_ARGS", "Missing deviceId or bytes", null)
                    return
                }

                usbExecutor.execute {
                    val success = writeUsbChunkInternal(deviceId, bytes)
                    safeReply(result, success)
                }
            }

            "closeUsbSession" -> {
                val deviceId = call.argument<Int>("deviceId")
                usbExecutor.execute {
                    if (deviceId != null) {
                        closeUsbSessionInternal(deviceId)
                    }
                    safeReply(result, true)
                }
            }

            "sendBytes" -> {
                val deviceId = call.argument<Int>("deviceId")
                val bytes = extractByteArray(call)

                if (bytes == null || deviceId == null) {
                    result.error("INVALID_ARGS", "Missing deviceId or bytes", null)
                    return
                }

                val device = findDeviceById(usbManager, deviceId)
                if (device == null) {
                    result.error("DEVICE_NOT_FOUND", "USB device not found", null)
                    return
                }

                if (!usbManager.hasPermission(device)) {
                    result.error("NO_PERMISSION", "USB permission not granted", null)
                    return
                }

                usbExecutor.execute {
                    val success = transmitBytesToUsbPrinter(usbManager, device, bytes)
                    safeReply(result, success)
                }
            }

            else -> result.notImplemented()
        }
    }

    @Synchronized
    private fun openUsbSessionInternal(
        usbManager: UsbManager,
        device: UsbDevice,
        preferIppOverUsb: Boolean = false
    ): Boolean {
        var connection: UsbDeviceConnection? = null
        var targetInterface: UsbInterface? = null
        var outEndpoint: UsbEndpoint? = null
        var inEndpoint: UsbEndpoint? = null
        var bestScore = -1
        try {
            connection = usbManager.openDevice(device) ?: return false

            for (i in 0 until device.interfaceCount) {
                val itf = device.getInterface(i)
                val isPrinterClass = itf.interfaceClass == UsbConstants.USB_CLASS_PRINTER
                val isIppInterface = isPrinterClass &&
                    itf.interfaceSubclass == 1 &&
                    itf.interfaceProtocol == 4

                var candidateBulkOut: UsbEndpoint? = null
                var candidateAnyOut: UsbEndpoint? = null
                var candidateBulkIn: UsbEndpoint? = null
                for (e in 0 until itf.endpointCount) {
                    val ep = itf.getEndpoint(e)
                    if (ep.direction == UsbConstants.USB_DIR_OUT) {
                        if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && candidateBulkOut == null) {
                            candidateBulkOut = ep
                        } else if (candidateAnyOut == null) {
                            candidateAnyOut = ep
                        }
                    } else if (ep.direction == UsbConstants.USB_DIR_IN) {
                        if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && candidateBulkIn == null) {
                            candidateBulkIn = ep
                        }
                    }
                }
                val chosenOut = candidateBulkOut ?: candidateAnyOut ?: continue

                val score = when {
                    preferIppOverUsb && isIppInterface -> 4
                    !preferIppOverUsb && isPrinterClass && !isIppInterface -> 4
                    isPrinterClass -> 3
                    else -> 1
                }
                if (score > bestScore) {
                    bestScore = score
                    targetInterface = itf
                    outEndpoint = chosenOut
                    inEndpoint = candidateBulkIn
                }
            }

            if (targetInterface == null || outEndpoint == null) {
                connection.close()
                return false
            }

            if (!connection.claimInterface(targetInterface, true)) {
                connection.close()
                return false
            }

            activeUsbSessions[device.deviceId] = UsbSession(connection, targetInterface, outEndpoint, inEndpoint)
            return true
        } catch (_: Exception) {
            try {
                if (targetInterface != null && connection != null) {
                    connection.releaseInterface(targetInterface)
                }
                connection?.close()
            } catch (_: Exception) {}
            return false
        }
    }

    private fun finishIppOverUsbInternal(deviceId: Int): Boolean {
        val session = synchronized(this) { activeUsbSessions[deviceId] } ?: return false
        val inEp = session.inEndpoint ?: return true
        return try {
            val readBuf = ByteArray(4096)
            val totalResponse = StringBuilder()
            // Read HTTP/IPP response header/body up to 4 seconds so printer commits the job
            for (attempt in 0 until 4) {
                val read = session.connection.bulkTransfer(inEp, readBuf, readBuf.size, 2500)
                if (read <= 0) break
                totalResponse.append(String(readBuf, 0, read, Charsets.ISO_8859_1))
                if (totalResponse.contains("\r\n\r\n")) {
                    // Check if HTTP 200 or 100
                    break
                }
            }
            val resp = totalResponse.toString()
            if (resp.startsWith("HTTP/") && (resp.contains(" 4") || resp.contains(" 5"))) {
                false
            } else {
                true
            }
        } catch (_: Exception) {
            true
        }
    }

    private fun writeUsbChunkInternal(deviceId: Int, data: ByteArray): Boolean {
        val session = synchronized(this) { activeUsbSessions[deviceId] } ?: return false
        try {
            val endpoint = session.outEndpoint
            val connection = session.connection
            val maxPacket = endpoint.maxPacketSize.coerceAtLeast(16384)

            var offset = 0
            while (offset < data.size) {
                val len = minOf(maxPacket, data.size - offset)
                // 30-second timeout allows mechanical motors & fuser rollers to warm up
                val transferred = connection.bulkTransfer(endpoint, data, offset, len, 30000)
                if (transferred <= 0) {
                    return false
                }
                offset += transferred
            }
            return true
        } catch (_: Exception) {
            return false
        }
    }

    @Synchronized
    private fun closeUsbSessionInternal(deviceId: Int) {
        val session = activeUsbSessions.remove(deviceId) ?: return
        try {
            session.connection.releaseInterface(session.iface)
        } catch (_: Exception) {}
        try {
            session.connection.close()
        } catch (_: Exception) {}
    }

    @Synchronized
    private fun closeAllUsbSessions() {
        val deviceIds = ArrayList(activeUsbSessions.keys)
        for (id in deviceIds) {
            closeUsbSessionInternal(id)
        }
    }

    private fun transmitBytesToUsbPrinter(usbManager: UsbManager, device: UsbDevice, data: ByteArray): Boolean {
        val deviceId = device.deviceId
        val existingSession = synchronized(this) { activeUsbSessions[deviceId] }
        val wasAlreadyOpen = existingSession != null

        if (!wasAlreadyOpen) {
            val opened = openUsbSessionInternal(usbManager, device)
            if (!opened) return false
        }

        val success = writeUsbChunkInternal(deviceId, data)

        if (!wasAlreadyOpen) {
            closeUsbSessionInternal(deviceId)
        }

        return success
    }

    private fun isPrinterDevice(device: UsbDevice): Boolean {
        if (device.deviceClass == UsbConstants.USB_CLASS_PRINTER) return true
        for (i in 0 until device.interfaceCount) {
            if (device.getInterface(i).interfaceClass == UsbConstants.USB_CLASS_PRINTER) {
                return true
            }
        }
        // Allow composite devices (class 0)
        return device.deviceClass == UsbConstants.USB_CLASS_PER_INTERFACE
    }

    private fun isIppOverUsbDevice(device: UsbDevice): Boolean {
        for (i in 0 until device.interfaceCount) {
            val itf = device.getInterface(i)
            if (itf.interfaceClass == UsbConstants.USB_CLASS_PRINTER &&
                itf.interfaceSubclass == 1 &&
                itf.interfaceProtocol == 4
            ) {
                return true
            }
        }
        return device.deviceSubclass == 0x04
    }

    private fun findDeviceById(usbManager: UsbManager, deviceId: Int?): UsbDevice? {
        if (deviceId == null) return null
        return usbManager.deviceList.values.firstOrNull { it.deviceId == deviceId }
    }

    private fun deviceToMap(device: UsbDevice, usbManager: UsbManager): Map<String, Any?> {
        val hasPerm = usbManager.hasPermission(device)
        return mapOf(
            "deviceId" to device.deviceId,
            "vendorId" to device.vendorId,
            "productId" to device.productId,
            "deviceName" to device.deviceName,
            "manufacturerName" to if (hasPerm) device.manufacturerName else null,
            "productName" to if (hasPerm) device.productName else null,
            "hasPermission" to hasPerm,
            "isIppOverUsb" to isIppOverUsbDevice(device)
        )
    }

    private fun notifyDeviceAttached(device: UsbDevice) {
        val usbManager = getSystemService(Context.USB_SERVICE) as? UsbManager ?: return
        val map = mapOf(
            "type" to "attached",
            "device" to deviceToMap(device, usbManager)
        )
        runOnUiThread {
            if (!isDestroyed && !isFinishing) {
                try {
                    usbEventSink?.success(map)
                } catch (_: Exception) {}
            }
        }
    }

    private fun notifyDeviceDetached(deviceId: Int) {
        val map = mapOf(
            "type" to "detached",
            "deviceId" to deviceId
        )
        runOnUiThread {
            if (!isDestroyed && !isFinishing) {
                try {
                    usbEventSink?.success(map)
                } catch (_: Exception) {}
            }
        }
    }

    // --- Intent & File Sharing Handlers ---

    private fun handleIncomingIntent(intent: Intent?, isInitial: Boolean) {
        if (intent == null) return
        val action = intent.action ?: return
        val type = intent.type ?: "application/octet-stream"

        val incomingFiles = mutableListOf<Map<String, Any?>>()

        when (action) {
            Intent.ACTION_VIEW -> {
                intent.data?.let { uri ->
                    val fileInfo = copyUriToAppCache(uri, type)
                    if (fileInfo != null) {
                        incomingFiles.add(fileInfo)
                    }
                }
            }
            Intent.ACTION_SEND -> {
                val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (uri != null) {
                    val fileInfo = copyUriToAppCache(uri, type)
                    if (fileInfo != null) {
                        incomingFiles.add(fileInfo)
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                uris?.forEach { uri ->
                    val fileInfo = copyUriToAppCache(uri, type)
                    if (fileInfo != null) {
                        incomingFiles.add(fileInfo)
                    }
                }
            }
        }

        if (incomingFiles.isNotEmpty()) {
            if (isInitial) {
                initialSharedFiles.addAll(incomingFiles)
            } else {
                runOnUiThread {
                    if (!isDestroyed && !isFinishing) {
                        try {
                            shareEventSink?.success(incomingFiles)
                        } catch (_: Exception) {}
                    }
                }
            }
        }
    }

    private fun copyUriToAppCache(uri: Uri, mimeType: String): Map<String, Any?>? {
        return try {
            val contentResolver = applicationContext.contentResolver
            var fileName = "imported_${System.currentTimeMillis()}"

            // Query original filename from ContentResolver
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex != -1 && cursor.moveToFirst()) {
                    val queryName = cursor.getString(nameIndex)
                    if (!queryName.isNullOrBlank()) {
                        fileName = queryName
                    }
                }
            }

            // Ensure valid extension based on MIME type if none present
            if (!fileName.contains(".")) {
                val ext = when {
                    mimeType.contains("pdf") -> ".pdf"
                    mimeType.contains("jpeg") || mimeType.contains("jpg") -> ".jpg"
                    mimeType.contains("png") -> ".png"
                    mimeType.contains("wordprocessingml") -> ".docx"
                    mimeType.contains("msword") -> ".doc"
                    mimeType.contains("opendocument") -> ".odt"
                    mimeType.contains("plain") -> ".txt"
                    else -> ".bin"
                }
                fileName += ext
            }

            val cacheDir = File(applicationContext.cacheDir, "shared_documents")
            if (!cacheDir.exists()) {
                cacheDir.mkdirs()
            }

            val destinationFile = File(cacheDir, "${System.currentTimeMillis()}_$fileName")
            val inputStream: InputStream? = contentResolver.openInputStream(uri)
            if (inputStream == null) return null

            inputStream.use { input ->
                FileOutputStream(destinationFile).use { output ->
                    input.copyTo(output)
                }
            }

            mapOf(
                "filePath" to destinationFile.absolutePath,
                "mimeType" to mimeType,
                "name" to fileName
            )
        } catch (_: Exception) {
            null
        }
    }
}
