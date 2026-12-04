package com.myfamily.sim_subs;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.provider.Settings;
import android.telephony.SubscriptionInfo;
import android.telephony.SubscriptionManager;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Returns the subscription ids of all active SIMs, and exposes the Shorts SleepGuard
 * controls (status, time fallback, settings shortcuts) to Dart.
 */
public class SimSubsPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        // Switch off / Airplane mode se pehle GPS SMS (process me ek hi baar register hota hai).
        PowerEventSms.register(context);
        channel = new MethodChannel(binding.getBinaryMessenger(), "sim_subs");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "getSubscriptionIds":
                result.success(subscriptionIds());
                break;
            case "sleepGuardStatus":
                result.success(sleepGuardStatus());
                break;
            case "setSleepGuardFallback": {
                Integer sec = call.argument("seconds");
                if (sec != null) {
                    context.getSharedPreferences(SleepGuardService.PREFS, Context.MODE_PRIVATE)
                            .edit().putInt(SleepGuardService.KEY_FALLBACK_SEC, sec).apply();
                }
                result.success(null);
                break;
            }
            case "openAccessibilitySettings":
                result.success(launch(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)));
                break;
            case "requestBatteryUnrestricted": {
                Intent i = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:" + context.getPackageName()));
                if (!launch(i)) {
                    launch(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:" + context.getPackageName())));
                }
                result.success(null);
                break;
            }
            default:
                result.notImplemented();
        }
    }

    private boolean launch(Intent intent) {
        try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private Map<String, Object> sleepGuardStatus() {
        SharedPreferences p =
                context.getSharedPreferences(SleepGuardService.PREFS, Context.MODE_PRIVATE);
        String enabledList = Settings.Secure.getString(
                context.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        boolean enabled = enabledList != null
                && enabledList.contains("com.myfamily.sim_subs.SleepGuardService");
        long ageSec = (System.currentTimeMillis() - p.getLong(SleepGuardService.KEY_UPDATED, 0)) / 1000;

        Map<String, Object> m = new HashMap<>();
        m.put("enabled", enabled);
        m.put("running", enabled && ageSec < 5);
        m.put("pkg", p.getString(SleepGuardService.KEY_PKG, ""));
        m.put("shortScreen", p.getBoolean(SleepGuardService.KEY_SHORT, false));
        m.put("progressReadable", p.getBoolean(SleepGuardService.KEY_PROGRESS, false));
        m.put("wraps", p.getInt(SleepGuardService.KEY_WRAPS, 0));
        m.put("seconds", (int) p.getLong(SleepGuardService.KEY_SECONDS, 0));
        m.put("fallbackSec",
                p.getInt(SleepGuardService.KEY_FALLBACK_SEC, SleepGuardService.DEFAULT_FALLBACK_SEC));
        return m;
    }

    @SuppressLint("MissingPermission")
    private List<Integer> subscriptionIds() {
        List<Integer> ids = new ArrayList<>();
        try {
            SubscriptionManager sm = (SubscriptionManager)
                    context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE);
            List<SubscriptionInfo> list = sm == null ? null : sm.getActiveSubscriptionInfoList();
            if (list != null) {
                for (SubscriptionInfo info : list) {
                    ids.add(info.getSubscriptionId());
                }
            }
        } catch (Exception e) {
            // READ_PHONE_STATE nahi mila etc. -> khali list, app default SIM use karega.
        }
        return ids;
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        if (channel != null) {
            channel.setMethodCallHandler(null);
            channel = null;
        }
    }
}
