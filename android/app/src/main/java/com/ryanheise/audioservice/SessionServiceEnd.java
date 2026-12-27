package com.ryanheise.audioservice;

import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.os.Build;
import android.util.Log;
import java.lang.reflect.Method;

/**
 * audio_service only calls stopSelf, which leaves a service the activity holds
 * bound in the foreground, with its notification and wake lock. This lives in
 * the plugin's package because the service instance is package-private.
 */
public final class SessionServiceEnd {
    /** AudioService.NOTIFICATION_ID, which is private. */
    private static final int NOTIFICATION_ID = 1124;

    private SessionServiceEnd() {}

    public static void end(Context context) {
        AudioService service = AudioService.instance;
        if (service != null) {
            if (Build.VERSION.SDK_INT >= 24) {
                service.stopForeground(Service.STOP_FOREGROUND_REMOVE);
            } else {
                service.stopForeground(true);
            }
            releaseWakeLock(service);
            service.stop();
        }
        // A sentence published while not in the foreground posts its own.
        context.getSystemService(NotificationManager.class).cancel(NOTIFICATION_ID);
    }

    private static void releaseWakeLock(AudioService service) {
        try {
            Method release = AudioService.class.getDeclaredMethod("releaseWakeLock");
            release.setAccessible(true);
            release.invoke(service);
        } catch (ReflectiveOperationException e) {
            Log.e("SessionServiceEnd", "The wake lock stays held", e);
        }
    }
}
