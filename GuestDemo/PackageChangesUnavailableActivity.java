package com.jordonpark.androidlocal.demo;

import android.app.Activity;
import android.app.AlertDialog;
import android.os.Bundle;

/** Satisfies Android 9's required package handler without installing anything. */
public final class PackageChangesUnavailableActivity extends Activity {
    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        setResult(RESULT_CANCELED);
        new AlertDialog.Builder(this)
                .setMessage("This offline demo does not support installing or removing apps.")
                .setPositiveButton(android.R.string.ok, (dialog, which) -> finish())
                .setOnDismissListener(dialog -> finish())
                .show();
    }
}
