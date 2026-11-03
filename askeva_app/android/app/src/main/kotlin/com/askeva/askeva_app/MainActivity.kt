package com.askeva.askeva_app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "askeva/payment_intent")
            .setMethodCallHandler { call, result ->
                if (call.method == "open") {
                    result.success(openPaymentLink(call.argument<String>("url") ?: ""))
                } else {
                    result.notImplemented()
                }
            }
    }

    /**
     * Opens a gateway's app link (upi://…, intent://…#Intent;scheme=upi;package=…;end)
     * the way Chrome does. Returns "opened", "fallback:<url>" (the page's own
     * browser_fallback_url to load instead) or "none" (no app on the phone).
     */
    private fun openPaymentLink(url: String): String {
        val intent = try {
            if (url.startsWith("intent:")) Intent.parseUri(url, Intent.URI_INTENT_SCHEME)
            else Intent(Intent.ACTION_VIEW, Uri.parse(url))
        } catch (e: Exception) {
            return "none"
        }
        // Web content must only reach other apps' public links (as Chrome enforces).
        intent.addCategory(Intent.CATEGORY_BROWSABLE)
        intent.component = null
        intent.selector = null

        // 1. The app the gateway asked for (e.g. "Pay with PhonePe").
        if (start(intent)) return "opened"

        // 2. Any installed UPI app for the same payment link — just the link,
        //    no extras (what url_launcher sends), so non-browsable UPI
        //    handlers match too.
        val data = intent.data
        if (data != null) {
            val generic = Intent(Intent.ACTION_VIEW, data)
            val apps = packageManager.queryIntentActivities(generic, 0)
            if (apps.size == 1 && start(generic)) return "opened"
            if (apps.size > 1 && start(Intent.createChooser(generic, "Pay with"))) return "opened"
        }

        // 3. The gateway's own web fallback, if it gave one.
        val fallback = intent.getStringExtra("browser_fallback_url")
        if (!fallback.isNullOrBlank() && (fallback.startsWith("https://") || fallback.startsWith("http://"))) {
            return "fallback:$fallback"
        }
        return "none"
    }

    private fun start(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    }
}
