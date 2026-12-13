// SPDX-License-Identifier: GPL-3.0-or-later

package dev.idroid.panel;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;

/** The LUNAI wordmark shown while the guest kernel initializes the display. */
final class BootAnimation {
    static final float WIDTH = 200;
    static final float TOP = -100;
    static final float BOTTOM = 100;
    static final float INTRO = 2.0f;

    private final Drawable logo;

    BootAnimation(Context context) {
        Drawable image = context.getDrawable(R.drawable.lunai_wordmark);
        if (image == null) {
            throw new IllegalStateException("LUNAI splash artwork is missing");
        }
        logo = image.mutate();
    }

    void draw(Canvas canvas, float cx, float cy, float unit, float seconds) {
        float progress = Math.max(0f, Math.min(1f, seconds / INTRO));
        float eased = 1f - (float) Math.pow(1f - progress, 3.0);
        float scale = 0.92f + 0.08f * eased;
        int size = Math.round(WIDTH * unit * scale);
        int alpha = Math.round(255f * Math.min(1f, progress * 2.4f));

        canvas.save();
        logo.setBounds(
                Math.round(cx - size / 2f),
                Math.round(cy - size / 2f),
                Math.round(cx + size / 2f),
                Math.round(cy + size / 2f));
        logo.setAlpha(alpha);
        logo.draw(canvas);
        logo.setAlpha(255);
        canvas.restore();
    }
}
