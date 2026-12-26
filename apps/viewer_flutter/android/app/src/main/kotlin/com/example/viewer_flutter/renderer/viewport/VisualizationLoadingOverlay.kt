package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View as AndroidView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * Self-contained loading pill overlay attached to the Filament viewport container.
 */
internal class VisualizationLoadingOverlay(
  context: Context,
  container: FrameLayout,
) {
  private val loadingPill = LinearLayout(context)
  private val loadingLabel = TextView(context)
  private val loadingProgress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)

  init {
    val density = context.resources.displayMetrics.density
    loadingPill.apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER_HORIZONTAL
      val padH = (22f * density).toInt()
      val padV = (14f * density).toInt()
      setPadding(padH, padV, padH, padV)
      background = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = 18f * density
        setColor(0xCC141820.toInt())
        setStroke((1f * density).toInt().coerceAtLeast(1), 0x33FFFFFF)
      }
    }
    loadingLabel.apply {
      text = "Sahna yuklanmoqda…"
      textSize = 14.5f
      setTextColor(0xFFF4F6FA.toInt())
      gravity = Gravity.CENTER
    }
    loadingProgress.apply {
      max = 100
      progress = 0
      isIndeterminate = true
      progressTintList = ColorStateList.valueOf(0xFFD4AF7A.toInt())
      progressBackgroundTintList = ColorStateList.valueOf(0x33FFFFFF)
      indeterminateTintList = ColorStateList.valueOf(0xFFD4AF7A.toInt())
    }
    loadingPill.addView(
      loadingLabel,
      LinearLayout.LayoutParams(
        LinearLayout.LayoutParams.WRAP_CONTENT,
        LinearLayout.LayoutParams.WRAP_CONTENT,
      ),
    )
    loadingPill.addView(
      loadingProgress,
      LinearLayout.LayoutParams((210f * density).toInt(), (4f * density).toInt()).apply {
        topMargin = (9f * density).toInt()
      },
    )
    container.addView(
      loadingPill,
      FrameLayout.LayoutParams(
        FrameLayout.LayoutParams.WRAP_CONTENT,
        FrameLayout.LayoutParams.WRAP_CONTENT,
        Gravity.CENTER,
      ),
    )
  }

  fun update(text: String, progressPercent: Int?) {
    loadingPill.visibility = AndroidView.VISIBLE
    loadingLabel.text = text
    if (progressPercent != null) {
      loadingProgress.visibility = AndroidView.VISIBLE
      loadingProgress.isIndeterminate = false
      loadingProgress.progress = progressPercent.coerceIn(0, 100)
    } else {
      loadingProgress.visibility = AndroidView.GONE
    }
  }

  fun hide() {
    loadingPill.visibility = AndroidView.GONE
  }
}
