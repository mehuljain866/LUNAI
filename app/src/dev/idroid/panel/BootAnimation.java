// SPDX-License-Identifier: GPL-3.0-or-later

package dev.idroid.panel;

import android.graphics.Canvas;
import android.graphics.Paint;

/** Geometric boot splash shown while the guest kernel initializes the display. */
final class BootAnimation {
    static final float INTRO = 2.0f;
    static final float WIDTH = 200, TOP = -100, BOTTOM = 100;

    private static final int ACCENT = 0xFF38BDF8, WHITE = 0xFFF5F5F7;
    private static final float TAU = (float) (2 * Math.PI);

    private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);

    BootAnimation() {
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeCap(Paint.Cap.ROUND);
    }

    /** Draws the boot animation at `t` seconds, centered at `(cx, cy)` scaled by `unit`. */
    void draw(Canvas c, float cx, float cy, float unit, float t) {
        c.save();
        c.translate(cx, cy);
        c.scale(unit, unit);

        float u = Math.max(0f, Math.min(1f, t / 0.6f));
        float ease = 1f - (1f - u) * (1f - u) * (1f - u);
        float pulse = t < INTRO ? 1f : 0.85f + 0.15f * (float) Math.cos(TAU * (t - INTRO) / 2.4f);
        int alpha = (int) (255 * ease);

        stroke.setColor(WHITE);
        stroke.setAlpha((int) (alpha * pulse));
        stroke.setStrokeWidth(7f);
        c.drawCircle(0f, 0f, 56f * (0.9f + 0.1f * ease), stroke);

        stroke.setColor(ACCENT);
        stroke.setAlpha(alpha);
        stroke.setStrokeWidth(11f);
        float arm = 34f * ease;
        c.drawLine(-arm, -arm, arm, arm, stroke);
        c.drawLine(arm, -arm, -arm, arm, stroke);

        c.restore();
    }
}
