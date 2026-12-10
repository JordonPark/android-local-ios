package com.jordonpark.androidlocal.demo;

import android.app.Activity;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

public final class DemoActivity extends Activity {
    private int taps;

    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        if (state != null) {
            taps = state.getInt("taps");
        }

        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER);
        int padding = Math.round(24 * getResources().getDisplayMetrics().density);
        content.setPadding(padding, padding, padding, padding);

        TextView title = new TextView(this);
        title.setText("Local Demo");
        title.setTextSize(30);
        content.addView(title);

        TextView version = new TextView(this);
        version.setText("Android " + Build.VERSION.RELEASE);
        version.setTextSize(16);
        content.addView(version);

        TextView count = new TextView(this);
        count.setTextSize(22);
        count.setText("Taps: " + taps);
        content.addView(count);

        Button tap = new Button(this);
        tap.setText("Tap to test");
        tap.setOnClickListener(view -> {
            taps++;
            count.setText("Taps: " + taps);
        });
        content.addView(tap);
        setContentView(content);
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
        state.putInt("taps", taps);
        super.onSaveInstanceState(state);
    }
}
