package com.jordonpark.androidlocal.demo;

import android.app.Activity;
import android.app.WallpaperManager;
import android.os.Bundle;
import android.util.Log;

import java.io.IOException;
import java.io.InputStream;

/** Saves the stock wallpaper into the guest data before the home state is captured. */
public final class WallpaperSetupActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        int resource = getResources().getIdentifier("default_wallpaper", "drawable", "android");
        if (resource != 0) {
            try (InputStream wallpaper = getResources().openRawResource(resource)) {
                WallpaperManager.getInstance(this).setStream(wallpaper);
                Log.i("LocalWallpaperSetup", "Stock wallpaper installed");
            } catch (IOException | RuntimeException error) {
                Log.e("LocalWallpaperSetup", "Could not install stock wallpaper", error);
            }
        } else {
            Log.e("LocalWallpaperSetup", "Stock wallpaper resource was not found");
        }
        finish();
    }
}
