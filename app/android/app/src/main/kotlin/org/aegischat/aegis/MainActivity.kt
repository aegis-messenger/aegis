package org.aegischat.aegis

import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var promptCancellation: CancellationSignal? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.aegischat.aegis/biometrics")
            .setMethodCallHandler { call, result ->
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                val strong = BiometricManager.Authenticators.BIOMETRIC_STRONG
                val available = getSystemService(BiometricManager::class.java)
                    .canAuthenticate(strong) == BiometricManager.BIOMETRIC_SUCCESS
                when (call.method) {
                    "available" -> result.success(available)
                    "authenticate" -> {
                        if (!available || promptCancellation != null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val signal = CancellationSignal()
                        promptCancellation = signal
                        fun finish(success: Boolean) {
                            if (promptCancellation === signal) {
                                promptCancellation = null
                                result.success(success)
                            }
                        }
                        val prompt = BiometricPrompt.Builder(this)
                            .setTitle(call.arguments as? String ?: "Aegis")
                            .setAllowedAuthenticators(strong)
                            .setNegativeButton(getString(android.R.string.cancel), mainExecutor) { _, _ -> finish(false) }
                            .build()
                        prompt.authenticate(signal, mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                            override fun onAuthenticationSucceeded(value: BiometricPrompt.AuthenticationResult) = finish(true)
                            override fun onAuthenticationError(code: Int, message: CharSequence) = finish(false)
                        })
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        promptCancellation?.cancel()
        super.onDestroy()
    }
}
