package com.example.viewer_flutter.renderer.contracts

import com.google.android.filament.TextureSampler
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONArray
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin

internal const val WATER_LAYER = 2
internal const val PROCEDURAL_SKY_LAYER = 4
internal const val WALK_EYE_HEIGHT = 1.65

internal object ShadowContracts {
  const val MAX_TRIANGLES_PER_PRIMITIVE = 400_000
  data class Mesh(val positions: FloatArray, val indices: IntArray)
}

internal data class VisualizationWaterPlane(
  val height: Float,
  val minX: Float,
  val maxX: Float,
  val minZ: Float,
  val maxZ: Float,
) {
  val area get() = (maxX - minX) * (maxZ - minZ)
}

internal data class WindowPortal(
  val center: FloatArray,
  val inwardNormal: FloatArray,
  val tangentRight: FloatArray,
  val width: Float,
  val height: Float,
  val area: Float,
  val isSkylight: Boolean = false,
  val skyVisibility: Float = 1.0f,
  val isGlazedWindow: Boolean = false,
)

internal data class BoundSlot(
  val materialIndex: Int,
  val materialName: String,
  val slotParam: String,
  val ltexFileName: String,
  val wrapS: TextureSampler.WrapMode,
  val wrapT: TextureSampler.WrapMode,
  val maxMipLevels: Int = Int.MAX_VALUE,
)

internal data class FloorChunkMetadata(
  val floorIndex: Int,
  val minY: Float,
  val maxY: Float,
  val centerX: Float,
  val centerY: Float,
  val centerZ: Float,
  val halfX: Float,
  val halfY: Float,
  val halfZ: Float,
  val glbFile: java.io.File,
  val texBindings: List<BoundSlot>,
)

internal data class HlodSectorMetadata(
  val sectorId: Int,
  val centerX: Float,
  val centerY: Float,
  val centerZ: Float,
  val halfX: Float,
  val halfY: Float,
  val halfZ: Float,
  val switchInDist: Float,
  val glbFile: java.io.File,
  val texBindings: List<BoundSlot>,
)

internal data class InteriorLightSpec(
  val id: String,
  val name: String,
  val source: String, // "revit" | "blender" | "gltf" | "user" | "library"
  val type: String, // "spot" | "point" | "area"
  val category: String, // chandelier | pendant | downlight | sconce | floor_lamp | table_lamp | linear | spotlight
  val x: Float,
  val y: Float,
  val z: Float,
  val dx: Float,
  val dy: Float,
  val dz: Float,
  val r: Float,
  val g: Float,
  val b: Float,
  val kelvin: Int,
  val lumens: Float,
  val range: Float,
  val innerConeRad: Float,
  val outerConeRad: Float,
  val castShadows: Boolean,
  val floorTag: String = "Floor_01",
) {
  companion object {
    val VALID_CATEGORIES = setOf(
      "chandelier",
      "pendant",
      "downlight",
      "sconce",
      "floor_lamp",
      "table_lamp",
      "linear",
      "spotlight",
    )
  }
}

internal interface ShadowCacheAssetSource {
  val filamentAsset: FilamentAsset
  val renderableEntities: IntArray
  fun nameOf(entity: Int): String
}

internal data class VisualizationCameraPose(
  val x: Double,
  val y: Double,
  val z: Double,
  val yaw: Double,
  val pitch: Double,
  val focusDistance: Double,
  val walk: Boolean = false,
) {
  fun moved(right: Double, forward: Double, seconds: Double, speed: Double = 2.0): VisualizationCameraPose {
    val meters = speed * seconds
    return copy(
      x = x + (right * sin(yaw) - forward * cos(yaw)) * meters,
      z = z - (right * cos(yaw) + forward * sin(yaw)) * meters,
    )
  }

  fun interpolate(to: VisualizationCameraPose, time: Double): VisualizationCameraPose {
    val t = time.coerceIn(0.0, 1.0)
    // Quintic smootherstep for silky VR-style glide start and cushion stop.
    val eased = t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    fun mix(a: Double, b: Double) = a + (b - a) * eased
    val turn = atan2(sin(to.yaw - yaw), cos(to.yaw - yaw))
    return VisualizationCameraPose(
      mix(x, to.x), mix(y, to.y), mix(z, to.z), yaw + turn * eased,
      mix(pitch, to.pitch), mix(focusDistance, to.focusDistance), to.walk,
    )
  }

  fun toJson() = JSONArray(listOf(x, y, z, yaw, pitch, focusDistance, walk))

  companion object {
    fun fromJson(value: JSONArray): VisualizationCameraPose? {
      val values = List(6) { value.optDouble(it, Double.NaN) }
      if (values.any { !it.isFinite() } || values[5] <= 0.0) return null
      return VisualizationCameraPose(
        values[0], values[1], values[2], values[3], values[4], values[5], value.optBoolean(6),
      )
    }
  }
}
