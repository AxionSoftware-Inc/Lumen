package com.example.viewer_flutter.renderer.seasons

/**
 * Shared botanical/environment response for the four seasons.
 *
 * Keeping these values in one small profile prevents the sky, ground, grass,
 * trees and lighting animator from slowly drifting apart as seasonal features
 * evolve. Values are deliberately mobile-friendly: no seasonal texture swap or
 * extra draw pass is needed.
 */
internal data class SeasonProfile(
  val id: String,
  val numericId: Float,
  val leafTintR: Float,
  val leafTintG: Float,
  val leafTintB: Float,
  val grassRootR: Float,
  val grassRootG: Float,
  val grassRootB: Float,
  val grassTipR: Float,
  val grassTipG: Float,
  val grassTipB: Float,
  val frost: Float,
  /** 0 = full deciduous canopy, 1 = mostly bare deciduous canopy. */
  val leafDrop: Float,
  val groundTintR: Float,
  val groundTintG: Float,
  val groundTintB: Float,
  /** Snow/frost coverage for hard and soft outdoor surfaces. */
  val snowCoverage: Float,
  /** Seasonal dry/wet bias applied to outdoor ground materials. */
  val groundDryness: Float,
  val sunRScale: Float,
  val sunGScale: Float,
  val sunBScale: Float,
  val iblScale: Float,
)

internal object SeasonProfiles {
  private val spring = SeasonProfile(
    id = "spring",
    numericId = 1f,
    leafTintR = .98f, leafTintG = 1.12f, leafTintB = .90f,
    grassRootR = .022f, grassRootG = .046f, grassRootB = .014f,
    grassTipR = .125f, grassTipG = .268f, grassTipB = .048f,
    frost = 0f, leafDrop = 0f,
    groundTintR = .96f, groundTintG = 1.08f, groundTintB = .93f,
    snowCoverage = 0f, groundDryness = .12f,
    sunRScale = .98f, sunGScale = 1.00f, sunBScale = .97f, iblScale = 1.05f,
  )

  private val summer = SeasonProfile(
    id = "summer",
    numericId = 0f,
    leafTintR = .98f, leafTintG = 1.06f, leafTintB = .94f,
    grassRootR = .018f, grassRootG = .036f, grassRootB = .012f,
    grassTipR = .095f, grassTipG = .195f, grassTipB = .044f,
    frost = 0f, leafDrop = 0f,
    groundTintR = 1.00f, groundTintG = 1.04f, groundTintB = .98f,
    snowCoverage = 0f, groundDryness = .20f,
    sunRScale = 1.00f, sunGScale = .98f, sunBScale = .92f, iblScale = 1.00f,
  )

  private val autumn = SeasonProfile(
    id = "autumn",
    numericId = 2f,
    leafTintR = 1.24f, leafTintG = .92f, leafTintB = .64f,
    grassRootR = .050f, grassRootG = .038f, grassRootB = .015f,
    grassTipR = .265f, grassTipG = .168f, grassTipB = .042f,
    frost = 0f, leafDrop = .08f,
    groundTintR = 1.07f, groundTintG = .91f, groundTintB = .70f,
    snowCoverage = 0f, groundDryness = .58f,
    sunRScale = 1.00f, sunGScale = .86f, sunBScale = .68f, iblScale = .88f,
  )

  private val winter = SeasonProfile(
    id = "winter",
    numericId = 3f,
    leafTintR = .84f, leafTintG = .92f, leafTintB = 1.02f,
    grassRootR = .042f, grassRootG = .048f, grassRootB = .048f,
    grassTipR = .168f, grassTipG = .184f, grassTipB = .182f,
    frost = .78f, leafDrop = .86f,
    groundTintR = .82f, groundTintG = .89f, groundTintB = 1.02f,
    snowCoverage = .62f, groundDryness = .16f,
    sunRScale = .84f, sunGScale = .92f, sunBScale = 1.00f, iblScale = .82f,
  )

  fun resolve(id: String?): SeasonProfile = when (id?.lowercase()) {
    "spring" -> spring
    "autumn" -> autumn
    "winter" -> winter
    else -> summer
  }
}
