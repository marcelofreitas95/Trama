package app.trama.trama

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val bluetoothRequest = 207
    private var pendingPermission: MethodChannel.Result? = null
    private var notificationAsked = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.trama/background")
            .setMethodCallHandler { call, result ->
                val service = Intent(this, RadioService::class.java)
                try {
                    when (call.method) {
                        "start" -> {
                            if (Build.VERSION.SDK_INT >= 26) startForegroundService(service)
                            else startService(service)
                            if (Build.VERSION.SDK_INT >= 33 && hasWindowFocus() && !notificationAsked &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                notificationAsked = true
                                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 208)
                            }
                        }
                        "stop" -> stopService(service)
                        "reconnecting" -> RadioService.reconnecting(this)
                        "message" -> RadioService.message(this)
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (e: RuntimeException) {
                    result.error("background", "Serviço em segundo plano indisponível.", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.trama/android")
            .setMethodCallHandler { call, result ->
                if (call.method == "bluetoothPermission") requestBluetooth(result)
                else result.notImplemented()
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stopService(Intent(this, RadioService::class.java))
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestBluetooth(result: MethodChannel.Result) {
        if (pendingPermission != null) {
            result.error("busy", "Já há um pedido de permissão aberto.", null)
            return
        }
        val permissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        if (permissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            result.success(true)
            return
        }
        pendingPermission = result
        requestPermissions(permissions, bluetoothRequest)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == bluetoothRequest) {
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermission?.success(granted)
            pendingPermission = null
        }
    }
}
