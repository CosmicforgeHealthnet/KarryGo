package com.cosmicforge.logistics.taxiprovider

import android.content.pm.PackageManager
import android.location.Geocoder
import android.os.Handler
import android.os.Looper
import java.util.Locale
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Tells the map widget whether this build carries a Maps SDK key, so
        // the map shows whenever one is configured and a placeholder when not.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "karryam/maps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isConfigured" -> result.success(mapsKeyConfigured())
                    "reverseGeocode" -> {
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        if (lat == null || lng == null) {
                            result.success(null)
                        } else {
                            reverseGeocode(lat, lng) { result.success(it) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun mapsKeyConfigured(): Boolean = try {
        val info = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
        !info.metaData?.getString("com.google.android.geo.API_KEY").isNullOrBlank()
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /// A short street address for a point, from the phone's own geocoder (no
    /// API key). Runs off the main thread; null when nothing is found.
    @Suppress("DEPRECATION")
    private fun reverseGeocode(lat: Double, lng: Double, done: (String?) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        Thread {
            val text = try {
                if (!Geocoder.isPresent()) {
                    null
                } else {
                    Geocoder(this, Locale.getDefault())
                        .getFromLocation(lat, lng, 1)
                        ?.firstOrNull()
                        ?.let { a ->
                            val street = listOfNotNull(a.subThoroughfare, a.thoroughfare)
                                .joinToString(" ")
                                .ifBlank { a.featureName }
                            listOfNotNull(
                                street?.takeIf { it.isNotBlank() },
                                (a.subLocality ?: a.locality)?.takeIf { it.isNotBlank() },
                            ).distinct().joinToString(", ").ifBlank { a.getAddressLine(0) }
                        }
                }
            } catch (e: Exception) {
                null
            }
            main.post { done(text) }
        }.start()
    }
}
