package com.myfamily.sim_subs;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.provider.Settings;
import android.telephony.SubscriptionInfo;
import android.telephony.SubscriptionManager;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/**
 * Returns the subscription ids of all active SIMs, and exposes the Shorts SleepGuard
 * controls (status, time fallback, settings shortcuts) to Dart.
 */
public class SimSubsPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        ActivityAware, PluginRegistry.ActivityResultListener {
    private static final int REQ_STATUS_TREE = 7711;

    private MethodChannel channel;
    private Context context;
    private Activity activity;
    private ActivityPluginBinding activityBinding;
    private MethodChannel.Result pendingPick;
    private StatusSaver statusSaver;
    private final ExecutorService io = Executors.newFixedThreadPool(3);
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        statusSaver = new StatusSaver(context);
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
            case "statusPickFolder":
                pickStatusFolder(Boolean.TRUE.equals(call.argument("business")), result);
                break;
            case "statusList":
            case "statusThumb":
            case "statusCopy":
                statusCall(call, result);
                break;
            case "statusOpen": {
                String u = call.argument("uri");
                String mime = call.argument("mime");
                try {
                    Intent i = new Intent(Intent.ACTION_VIEW);
                    i.setDataAndType(Uri.parse(u), mime == null ? "*/*" : mime);
                    i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
                    context.startActivity(i);
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
                break;
            }
            default:
                result.notImplemented();
        }
    }

    // ---- WhatsApp Status Saver ----

    private void pickStatusFolder(boolean business, MethodChannel.Result result) {
        if (activity == null) {
            result.error("no_activity", "Screen ready nahi hai", null);
            return;
        }
        if (pendingPick != null) {
            result.error("busy", "Folder chunne ki screen pehle se khuli hai", null);
            return;
        }
        Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION);
        if (Build.VERSION.SDK_INT >= 26) {
            String pkg = business ? "com.whatsapp.w4b" : "com.whatsapp";
            String app = business ? "WhatsApp Business" : "WhatsApp";
            String path = Build.VERSION.SDK_INT >= 30
                    ? "Android/media/" + pkg + "/" + app + "/Media/" + StatusSaver.STATUS_DIR
                    : app + "/Media/" + StatusSaver.STATUS_DIR;
            i.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(
                    "content://com.android.externalstorage.documents/document/primary%3A"
                            + Uri.encode(path)));
        }
        pendingPick = result;
        try {
            activity.startActivityForResult(i, REQ_STATUS_TREE);
        } catch (Exception e) {
            pendingPick = null;
            result.error("no_picker", "Folder chunne ka option is phone me nahi mila", null);
        }
    }

    @Override
    public boolean onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQ_STATUS_TREE) return false;
        MethodChannel.Result r = pendingPick;
        pendingPick = null;
        if (r == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            r.success(null);
            return true;
        }
        Uri tree = data.getData();
        try {
            context.getContentResolver().takePersistableUriPermission(
                    tree, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (Exception ignored) {
        }
        r.success(tree.toString());
        return true;
    }

    private void statusCall(final MethodCall call, final MethodChannel.Result result) {
        final String u = call.argument("uri");
        final String name = call.argument("name");
        io.execute(() -> {
            Object out = null;
            String errCode = null;
            String errMsg = null;
            try {
                Uri uri = Uri.parse(u);
                switch (call.method) {
                    case "statusList":
                        out = statusSaver.list(uri);
                        break;
                    case "statusThumb":
                        out = statusSaver.thumbnail(uri);
                        break;
                    default:
                        out = statusSaver.copyToCache(uri, name);
                }
            } catch (SecurityException e) {
                errCode = "no_access";
                errMsg = "Folder ki permission nahi hai";
            } catch (Exception e) {
                errCode = "no_statuses".equals(e.getMessage()) ? "no_statuses" : "failed";
                errMsg = String.valueOf(e.getMessage());
            }
            final Object fo = out;
            final String fc = errCode;
            final String fm = errMsg;
            main.post(() -> {
                if (fc != null) result.error(fc, fm, null);
                else result.success(fo);
            });
        });
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding b) {
        activity = b.getActivity();
        activityBinding = b;
        b.addActivityResultListener(this);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding b) {
        onAttachedToActivity(b);
    }

    @Override
    public void onDetachedFromActivity() {
        if (activityBinding != null) activityBinding.removeActivityResultListener(this);
        activityBinding = null;
        activity = null;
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
