package com.xiaomi.moseynetfix;

import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Binder;
import android.os.SystemClock;
import android.util.Log;
import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage;
import java.io.IOException;
import java.net.Proxy;
import java.net.ProxySelector;
import java.net.SocketAddress;
import java.net.URI;
import java.util.Collections;
import java.util.List;

public class MoseyNetFixHook implements IXposedHookLoadPackage {
    private static final String TAG = "MoseyNetFix";
    private static final String MOSEY_PKG = "com.google.android.mosey";
    private static final String PERM_NETWORK_FACTORY = "android.permission.NETWORK_FACTORY";
    private static final String PERM_CREATE_APP_NET = "android.permission.CREATE_APP_SPECIFIC_NETWORK";

    private static volatile int cachedAppId = -1;
    private static volatile long lastLookupMs = 0L;
    private static final ThreadLocal<Boolean> IN_HOOK = new ThreadLocal<Boolean>() {
        @Override
        protected Boolean initialValue() {
            return Boolean.FALSE;
        }
    };

    private static boolean isTargetPerm(String perm) {
        return PERM_NETWORK_FACTORY.equals(perm) || PERM_CREATE_APP_NET.equals(perm);
    }

    private static boolean isMoseyUid(Context ctx, int uid) {
        if (uid < 10000) {
            return false;
        }
        int appId = uid % 100000;
        int cached = cachedAppId;
        if (cached > 0 && cached == appId) {
            return true;
        }
        long now = SystemClock.uptimeMillis();
        if (cached > 0 && (now - lastLookupMs) < 15000L) {
            return false;
        }
        lastLookupMs = now;
        long token = Binder.clearCallingIdentity();
        try {
            PackageManager pm = ctx.getPackageManager();
            if (pm != null) {
                int resolved = pm.getApplicationInfo(MOSEY_PKG, 0).uid;
                int resolvedAppId = resolved % 100000;
                cachedAppId = resolvedAppId;
                if (resolvedAppId == appId) {
                    Log.i(TAG, "Resolved " + MOSEY_PKG + " appId=" + resolvedAppId);
                    return true;
                }
            }
        } catch (Throwable ignored) {
        } finally {
            Binder.restoreCallingIdentity(token);
        }
        return false;
    }

    private static boolean isLinkLocalUri(URI uri) {
        if (uri == null) return false;
        String host = uri.getHost();
        if (host == null) return false;
        String h = host.toLowerCase();
        if (h.startsWith("[")) h = h.substring(1);
        return h.startsWith("fe80:") || h.startsWith("fe8") || h.startsWith("fe9")
            || h.startsWith("fea") || h.startsWith("feb") || h.contains("%mosey");
    }

    private static final class LinkLocalBypassProxySelector extends ProxySelector {
        private final ProxySelector delegate;

        LinkLocalBypassProxySelector(ProxySelector delegate) {
            this.delegate = delegate;
        }

        @Override
        public List<Proxy> select(URI uri) {
            if (isLinkLocalUri(uri)) {
                return Collections.singletonList(Proxy.NO_PROXY);
            }
            if (delegate != null) {
                return delegate.select(uri);
            }
            return Collections.singletonList(Proxy.NO_PROXY);
        }

        @Override
        public void connectFailed(URI uri, SocketAddress sa, IOException ioe) {
            if (delegate != null && !isLinkLocalUri(uri)) {
                delegate.connectFailed(uri, sa, ioe);
            }
        }
    }

    private void hookSystemServer(XC_LoadPackage.LoadPackageParam lpparam) {
        XposedBridge.log(TAG + ": hooking android.app.ContextImpl.checkPermission in system_server");
        XC_MethodHook hook = new XC_MethodHook() {
            @Override
            protected void beforeHookedMethod(MethodHookParam param) {
                if (Boolean.TRUE.equals(IN_HOOK.get())) {
                    return;
                }
                String perm = (String) param.args[0];
                if (!isTargetPerm(perm)) {
                    return;
                }
                int uid = (Integer) param.args[2];
                IN_HOOK.set(Boolean.TRUE);
                try {
                    Context ctx = (Context) param.thisObject;
                    if (isMoseyUid(ctx, uid)) {
                        param.setResult(PackageManager.PERMISSION_GRANTED);
                        Log.i(TAG, "Granted " + perm + " to " + MOSEY_PKG + " (uid=" + uid + ")");
                    }
                } finally {
                    IN_HOOK.set(Boolean.FALSE);
                }
            }
        };

        try {
            XposedHelpers.findAndHookMethod(
                "android.app.ContextImpl",
                lpparam.classLoader,
                "checkPermission",
                String.class,
                int.class,
                int.class,
                hook
            );
            Log.i(TAG, "Hooked ContextImpl.checkPermission(3) successfully");
        } catch (Throwable t) {
            XposedBridge.log(t);
        }

        try {
            XposedHelpers.findAndHookMethod(
                "android.app.ContextImpl",
                lpparam.classLoader,
                "checkPermission",
                String.class,
                int.class,
                int.class,
                android.os.IBinder.class,
                hook
            );
        } catch (Throwable ignored) {}
    }

    private void hookMoseyApp(XC_LoadPackage.LoadPackageParam lpparam) {
        XposedBridge.log(TAG + ": hooking ProxySelector in " + MOSEY_PKG + " to bypass VPN HTTP proxy for fe80::");
        try {
            ProxySelector cur = ProxySelector.getDefault();
            if (!(cur instanceof LinkLocalBypassProxySelector)) {
                ProxySelector.setDefault(new LinkLocalBypassProxySelector(cur));
            }
        } catch (Throwable t) {
            XposedBridge.log(t);
        }

        // Also wrap any future ProxySelector.setDefault(...) calls (e.g. Android ActivityThread PROXY_CHANGE)
        try {
            XposedHelpers.findAndHookMethod(
                ProxySelector.class,
                "setDefault",
                ProxySelector.class,
                new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        ProxySelector ps = (ProxySelector) param.args[0];
                        if (!(ps instanceof LinkLocalBypassProxySelector)) {
                            param.args[0] = new LinkLocalBypassProxySelector(ps);
                        }
                    }
                }
            );
        } catch (Throwable t) {
            XposedBridge.log(t);
        }

        // Also intercept ProxySelector.getDefault() in case default was set before our hook loaded
        try {
            XposedHelpers.findAndHookMethod(
                ProxySelector.class,
                "getDefault",
                new XC_MethodHook() {
                    @Override
                    protected void afterHookedMethod(MethodHookParam param) {
                        ProxySelector ps = (ProxySelector) param.getResult();
                        if (!(ps instanceof LinkLocalBypassProxySelector)) {
                            param.setResult(new LinkLocalBypassProxySelector(ps));
                        }
                    }
                }
            );
            Log.i(TAG, "Hooked ProxySelector in " + MOSEY_PKG + " successfully");
        } catch (Throwable t) {
            XposedBridge.log(t);
        }
    }

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        if ("android".equals(lpparam.packageName)) {
            hookSystemServer(lpparam);
        } else if (MOSEY_PKG.equals(lpparam.packageName)) {
            hookMoseyApp(lpparam);
        }
    }
}
