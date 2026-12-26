package com.example.viewer_flutter.renderer.library

import com.google.android.filament.Box
import com.google.android.filament.IndexBuffer
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.VertexBuffer

internal data class CatalogEntry(
  val id: String,
  val title: String,
  val category: String,
  val assetPath: String,
  val previewPath: String,
  val isUserAsset: Boolean,
  val dimW: Float,
  val dimH: Float,
  val dimD: Float,
  val sourceTris: Int,
  val trisLod0: Int,
  val trisLod1: Int,
  val trisLod2: Int,
  val sizeKb: Int,
) {
  fun toMap(): Map<String, Any> = mapOf(
    "id" to id,
    "title" to title,
    "category" to category,
    "assetPath" to assetPath,
    "previewPath" to previewPath,
    "isUserAsset" to isUserAsset,
    "dimensions" to listOf(dimW.toDouble(), dimH.toDouble(), dimD.toDouble()),
    "sourceTris" to sourceTris,
    "trisLod0" to trisLod0,
    "trisLod1" to trisLod1,
    "trisLod2" to trisLod2,
    "sizeKb" to sizeKb,
  )
}

internal data class PrimitiveBuffers(
  val vb: VertexBuffer,
  val ib: IndexBuffer,
  val material: MaterialInstance,
  val tris: Int,
)

internal data class LodLevel(
  val primitives: List<PrimitiveBuffers>,
  val bounds: Box,
  val tris: Int,
)

internal data class AssetPrototype(
  val entry: CatalogEntry,
  val lods: List<LodLevel>, // size 1..3
  val lod1Distance: Float,
  val lod2Distance: Float,
  val bounds: Box,
  val boundingRadius: Float,
  val ownedTextures: List<Texture>,
  val ownedMaterials: List<MaterialInstance>,
  val isProceduralUnique: Boolean = false,
  var lastUsedFrame: Long = 0L,
) {
  /** Minimum local Y of the normalized prototype, used as the contact point. */
  fun localBaseY(): Float = bounds.center[1] - bounds.halfExtent[1]
}

internal data class PlacedInstance(
  val instanceId: String,
  val assetId: String,
  var x: Float,
  var y: Float,
  var z: Float,
  var rotYDeg: Float,
  var scale: Float,
  var activeLod: Int = 0,
  var entity: Int = 0,
  var visibleNow: Boolean = true,
  var castingShadowNow: Boolean = false,
  var boundingRadius: Float = 1.0f,
  val isProceduralUnique: Boolean = false,
) {
  fun toMap(proto: AssetPrototype?): Map<String, Any> = mapOf(
    "instanceId" to instanceId,
    "assetId" to assetId,
    "title" to (proto?.entry?.title ?: if (isProceduralUnique) "Noyob obyekt" else assetId),
    "x" to x.toDouble(),
    "y" to y.toDouble(),
    "z" to z.toDouble(),
    "rotY" to rotYDeg.toDouble(),
    "scale" to scale.toDouble(),
    "dimW" to (proto?.entry?.dimW ?: 1f).toDouble(),
    "dimH" to (proto?.entry?.dimH ?: 1f).toDouble(),
    "dimD" to (proto?.entry?.dimD ?: 1f).toDouble(),
    "activeLod" to activeLod,
  )
}

internal data class ParsedGlbMeta(
  val dimW: Float,
  val dimH: Float,
  val dimD: Float,
  val tris: Int,
)

internal data class AssetRenderStats(
  val visibleCount: Int,
  val shadowCasters: Int,
  val renderedTris: Long,
)
