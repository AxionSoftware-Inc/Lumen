package com.example.viewer_flutter.renderer.materials

import android.graphics.BitmapFactory
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** The original GLB material slots and CPU geometry needed for picking multi-material meshes. */
internal class VisualizationGlbMaterials private constructor(
  private val names: List<String>,
  private val descriptions: List<Description>,
  private val byNodeName: Map<String, List<List<Primitive>>>,
  private val byMaterialNames: Map<List<String>, List<List<Primitive>>>,
  private val binary: ByteBuffer?,
  val fingerprint: String,
) {
  enum class TextureClass {
    NONE,
    PRINTED_LABEL,
    WARM_WOOD,
    WOVEN_FABRIC,
    MINERAL_STONE,
    SMOOTH_PAINT,
  }

  data class Description(
    val transparent: Boolean,
    val transmission: Boolean,
    val mirrorLike: Boolean,
    val masked: Boolean,
    val unlit: Boolean,
    val hasColorMap: Boolean,
    val hasSurfaceMaps: Boolean,
    val authoredFinish: Boolean,
    val explicitMetallic: Boolean,
    val emissiveR: Float = 0f,
    val emissiveG: Float = 0f,
    val emissiveB: Float = 0f,
    val baseColorR: Float = 1f,
    val baseColorG: Float = 1f,
    val baseColorB: Float = 1f,
    val baseColorA: Float = 1f,
    val roughnessFactor: Float = 1f,
    val hasMetallicRoughnessMap: Boolean = false,
    val hasNormalMap: Boolean = false,
    val hasOcclusionMap: Boolean = false,
    val verticalGrain: Boolean = false,
    val diffuseMean: List<Float>? = null,
    val textureClass: TextureClass = TextureClass.NONE,
  ) {
    val canTuneFinish get() = !transparent && !masked && !unlit && !hasSurfaceMaps && !authoredFinish
    val canReplaceSurface get() = canTuneFinish && !hasColorMap
    /** True for neutral-white or warm emissive architectural lamp bulbs/diffusers (excludes green/blue status LEDs and screens). */
    val isArchitecturalLampEmissive: Boolean
      get() = !hasColorMap && !hasSurfaceMaps &&
        emissiveR >= 0.65f && emissiveG >= 0.35f && emissiveR >= emissiveB * 0.90f

    companion object {
      val DEFAULT = Description(false, false, false, false, false, false, false, false, false)
    }
  }

  private val descriptionsByName = names.indices.groupBy { names[it] }.mapValues { (_, indices) ->
    indices.map { descriptions[it] }.distinct().singleOrNull()
  }
  data class Accessor(val offset: Int, val stride: Int, val count: Int, val type: Int)
  data class UvDensity(val uvPerMeterU: Float, val uvPerMeterV: Float)
  data class Primitive(
    val material: Int,
    val positions: Accessor?,
    val indices: Accessor?,
    val indexed: Boolean,
    val mode: Int,
    val uvDensity: UvDensity? = null,
  )

  fun name(id: Int): String = names.getOrNull(id)?.takeIf { it.isNotBlank() } ?: "Material ${id + 1}"

  fun description(id: Int): Description? = if (id == -1) Description.DEFAULT else descriptions.getOrNull(id)

  fun description(name: String): Description? = descriptionsByName[name]

  fun primitives(nodeName: String, materialNames: List<String>): List<Primitive>? {
    val named = byNodeName[nodeName].orEmpty().filter { primitives ->
      primitives.size == materialNames.size && primitives.indices.all { index ->
        val expected = names.getOrNull(primitives[index].material).orEmpty()
        expected.isEmpty() || expected == materialNames[index]
      }
    }
    return if (named.isNotEmpty()) named.singleOrNull() else byMaterialNames[materialNames]?.singleOrNull()
  }

  fun hit(primitive: Primitive, origin: FloatArray, direction: FloatArray, depth: Float): Float? {
    val data = binary ?: return null
    val positions = primitive.positions ?: return null
    val indices = primitive.indices
    if (primitive.indexed && indices == null) return null
    val count = indices?.count ?: positions.count
    val step = if (primitive.mode == 4) 3 else 1
    if (primitive.mode !in 4..6) return null
    val a = FloatArray(3)
    val b = FloatArray(3)
    val c = FloatArray(3)
    var nearest: Float? = null
    var error = Float.POSITIVE_INFINITY
    fun vertex(index: Int, point: FloatArray): Boolean {
      val offset = indices?.let { it.offset + index * it.stride }
      val position = when (indices?.type) {
        5121 -> data.get(offset!!).toInt() and 0xff
        5123 -> data.getShort(offset!!).toInt() and 0xffff
        5125 -> data.getInt(offset!!)
        else -> index
      }
      if (position !in 0 until positions.count) return false
      val start = positions.offset + position * positions.stride
      for (axis in 0..2) point[axis] = data.getFloat(start + axis * 4)
      return true
    }
    for (i in 0 until count - 2 step step) {
      val ia = if (primitive.mode == 6) 0 else i
      if (!vertex(ia, a) || !vertex(i + 1, b) || !vertex(i + 2, c)) continue
      val t = triangleDepth(a, b, c, origin, direction) ?: continue
      val delta = if (depth.isFinite()) abs(t - depth) else t
      if (delta < error) {
        nearest = t
        error = delta
      }
    }
    return nearest
  }

  fun forEachShadowTriangle(
    primitive: Primitive,
    maxTriangles: Int = 1800,
    action: (ax: Float, ay: Float, az: Float, bx: Float, by: Float, bz: Float, cx: Float, cy: Float, cz: Float) -> Unit,
  ) {
    val data = binary ?: return
    val positions = primitive.positions ?: return
    val indices = primitive.indices
    if (primitive.indexed && indices == null) return
    if (primitive.mode !in 4..6) return
    val count = indices?.count ?: positions.count
    val triStep = if (primitive.mode == 4) 3 else 1
    val totalTris = if (primitive.mode == 4) count / 3 else count - 2
    if (totalTris <= 0) return
    val strideTris = 1 + (totalTris - 1) / maxTriangles

    fun vertexIndex(i: Int): Int {
      val off = indices?.let { it.offset + i * it.stride }
      val v = when (indices?.type) {
        5121 -> data.get(off!!).toInt() and 0xff
        5123 -> data.getShort(off!!).toInt() and 0xffff
        5125 -> data.getInt(off!!)
        else -> i
      }
      return if (v in 0 until positions.count) v else -1
    }

    for (tri in 0 until totalTris step strideTris) {
      val base = tri * triStep
      val i0 = vertexIndex(if (primitive.mode == 6) 0 else base)
      val i1 = vertexIndex(base + 1)
      val i2 = vertexIndex(base + 2)
      if (i0 < 0 || i1 < 0 || i2 < 0) continue
      val p0 = positions.offset + i0 * positions.stride
      val p1 = positions.offset + i1 * positions.stride
      val p2 = positions.offset + i2 * positions.stride
      action(
        data.getFloat(p0), data.getFloat(p0 + 4), data.getFloat(p0 + 8),
        data.getFloat(p1), data.getFloat(p1 + 4), data.getFloat(p1 + 8),
        data.getFloat(p2), data.getFloat(p2 + 4), data.getFloat(p2 + 8),
      )
    }
  }

  companion object {
    fun readFingerprint(source: ByteBuffer): String? {
      val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
      data.rewind()
      if (data.remaining() < 20 || data.getInt(0) != 0x46546c67 || data.getInt(4) != 2) return null
      val jsonLength = data.getInt(12)
      if (jsonLength !in 1..data.limit() - 20 || data.getInt(16) != 0x4e4f534a) return null
      val jsonBytes = ByteArray(jsonLength)
      data.position(20)
      data.get(jsonBytes)
      return CRC32().apply { update(jsonBytes) }.value.toString(16)
    }

    fun read(source: ByteBuffer, overrideFingerprint: String? = null): VisualizationGlbMaterials? {
      val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
      data.rewind()
      if (data.remaining() < 20 || data.getInt(0) != 0x46546c67 || data.getInt(4) != 2) return null
      val jsonLength = data.getInt(12)
      if (jsonLength !in 1..data.limit() - 20 || data.getInt(16) != 0x4e4f534a) return null
      val jsonBytes = ByteArray(jsonLength)
      data.position(20)
      data.get(jsonBytes)
      val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
      val nodes = root.optJSONArray("nodes")
      val meshes = root.optJSONArray("meshes") ?: return null
      val views = root.optJSONArray("bufferViews")
      val accessors = root.optJSONArray("accessors")
      val textures = root.optJSONArray("textures")
      val images = root.optJSONArray("images")
      val binaryStart = data.position() + 8L
      val binarySize = if (data.remaining() >= 8 && data.getInt(data.position() + 4) == 0x004e4942) {
        data.getInt(data.position()).takeIf { it >= 0 && binaryStart + it <= data.limit() } ?: 0
      } else 0
      val verticalGrain = mutableSetOf<Int>()
      val imageMeans = mutableMapOf<Int, List<Float>>()
      val imageClassCache = mutableMapOf<Int, TextureClass>()

      fun classifyColorTexture(texIndex: Int): TextureClass {
        if (texIndex < 0 || textures == null || images == null || views == null || binarySize <= 0) {
          return TextureClass.NONE
        }
        val sourceIdx = textures.optJSONObject(texIndex)?.optInt("source", -1) ?: -1
        if (sourceIdx < 0) return TextureClass.NONE
        imageClassCache[sourceIdx]?.let { return it }
        val result = runCatching {
          val bvIdx = images.optJSONObject(sourceIdx)?.optInt("bufferView", -1) ?: -1
          val view = views.optJSONObject(bvIdx) ?: return@runCatching TextureClass.NONE
          if (view.optInt("buffer") != 0) return@runCatching TextureClass.NONE
          val bvOffset = view.optInt("byteOffset").toLong()
          val bvLength = view.optInt("byteLength")
          if (bvOffset < 0 || bvLength !in 256..(16 * 1024 * 1024) || bvOffset + bvLength > binarySize) {
            return@runCatching TextureClass.NONE
          }
          val bytes = ByteArray(bvLength)
          val copy = data.asReadOnlyBuffer()
          copy.position((binaryStart + bvOffset).toInt())
          copy.get(bytes)
          analyzeTextureThumbnail(bytes) { mean, vertical ->
            imageMeans[sourceIdx] = mean
            if (vertical) verticalGrain.add(sourceIdx)
          }
        }.getOrDefault(TextureClass.NONE)
        imageClassCache[sourceIdx] = result
        return result
      }

      val materialList = root.optJSONArray("materials")
      val names = List(materialList?.length() ?: 0) { materialList?.optJSONObject(it)?.optString("name").orEmpty() }
      val descriptions = names.indices.map { index ->
        val material = materialList?.optJSONObject(index)
        val extensions = material?.optJSONObject("extensions")
        val trans = extensions?.optJSONObject("KHR_materials_transmission")
        val transmission = (trans?.optDouble("transmissionFactor", 0.0) ?: 0.0) > 0.001
        val pbr = material?.optJSONObject("pbrMetallicRoughness")
        val roughness = pbr?.optDouble("roughnessFactor", 1.0) ?: 1.0
        val packed = pbr?.has("metallicRoughnessTexture") == true
        val specular = extensions?.optJSONObject("KHR_materials_specular")
        val explicitMetallic = pbr?.has("metallicFactor") == true &&
          pbr.optDouble("metallicFactor", 0.0) > .5
        val emissive = material?.optJSONArray("emissiveFactor")
        val baseColor = pbr?.optJSONArray("baseColorFactor")
        val transparent = material?.optString("alphaMode") == "BLEND" || transmission
        val masked = material?.optString("alphaMode") == "MASK"
        val unlit = extensions?.has("KHR_materials_unlit") == true
        val hasNormal = material?.has("normalTexture") == true
        val baseColorTex = pbr?.optJSONObject("baseColorTexture")
        val texClass = if (baseColorTex != null && !hasNormal && !transparent && !masked && !unlit) {
          classifyColorTexture(baseColorTex.optInt("index", -1))
        } else TextureClass.NONE
        val image = baseColorTex?.let { textures?.optJSONObject(it.optInt("index", -1))?.optInt("source", -1) }
        Description(
          transparent = transparent,
          transmission = transmission,
          mirrorLike = roughness < .08 && !packed,
          masked = masked,
          unlit = unlit,
          hasColorMap = baseColorTex != null,
          hasSurfaceMaps = packed || hasNormal ||
            material?.has("occlusionTexture") == true || material?.has("emissiveTexture") == true,
          authoredFinish = roughness >= .08 && roughness < .97 ||
            listOf("KHR_materials_clearcoat", "KHR_materials_sheen", "KHR_materials_iridescence",
              "KHR_materials_anisotropy", "KHR_materials_pbrSpecularGlossiness", "KHR_materials_volume")
              .any { extensions?.has(it) == true } ||
            specular?.has("specularTexture") == true || specular?.has("specularColorTexture") == true ||
            emissive?.let { (0 until it.length()).any { i -> it.optDouble(i, 0.0) > .001 } } == true,
          explicitMetallic = explicitMetallic,
          emissiveR = emissive?.optDouble(0, 0.0)?.toFloat() ?: 0f,
          emissiveG = emissive?.optDouble(1, 0.0)?.toFloat() ?: 0f,
          emissiveB = emissive?.optDouble(2, 0.0)?.toFloat() ?: 0f,
          baseColorR = baseColor?.optDouble(0, 1.0)?.toFloat() ?: 1f,
          baseColorG = baseColor?.optDouble(1, 1.0)?.toFloat() ?: 1f,
          baseColorB = baseColor?.optDouble(2, 1.0)?.toFloat() ?: 1f,
          baseColorA = baseColor?.optDouble(3, 1.0)?.toFloat() ?: 1f,
          roughnessFactor = roughness.toFloat(),
          hasMetallicRoughnessMap = packed,
          hasNormalMap = hasNormal,
          hasOcclusionMap = material?.has("occlusionTexture") == true,
          verticalGrain = image != null && image in verticalGrain,
          diffuseMean = image?.let { imageMeans[it] },
          textureClass = texClass,
        )
      }
      fun accessor(index: Int, kind: Int): Accessor? {
        val desc = accessors?.optJSONObject(index) ?: return null
        if (desc.has("sparse")) return null
        val view = views?.optJSONObject(desc.optInt("bufferView", -1)) ?: return null
        if (view.optInt("buffer") != 0 || view.optJSONObject("extensions")?.has("EXT_meshopt_compression") == true) return null
        val type = desc.optInt("componentType")
        val element = when (kind) {
          0 -> {
            if (type != 5126 || desc.optString("type") != "VEC3") return null
            12
          }
          1 -> {
            if (desc.optString("type") != "SCALAR") return null
            when (type) { 5121 -> 1; 5123 -> 2; 5125 -> 4; else -> return null }
          }
          else -> {
            if (type != 5126 || desc.optString("type") != "VEC2") return null
            8
          }
        }
        val viewOffset = view.optInt("byteOffset").toLong()
        val relative = desc.optInt("byteOffset").toLong()
        val stride = view.optInt("byteStride", element)
        val count = desc.optInt("count")
        if (viewOffset < 0 || relative < 0 || stride < element || count <= 0) return null
        val length = relative + (count - 1L) * stride + element
        if (length > view.optInt("byteLength") || viewOffset + length > binarySize) return null
        return Accessor((binaryStart + viewOffset + relative).toInt(), stride, count, type)
      }
      val meshSlots = List(meshes.length()) { meshIndex ->
        val primitives = meshes.getJSONObject(meshIndex).getJSONArray("primitives")
        List(primitives.length()) { index ->
          val primitive = primitives.getJSONObject(index)
          val notDraco = primitive.optJSONObject("extensions")?.has("KHR_draco_mesh_compression") != true
          val matIdx = primitive.optInt("material", -1)
          val attrs = primitive.optJSONObject("attributes")
          val posAcc = if (notDraco) accessor(attrs?.optInt("POSITION", -1) ?: -1, 0) else null
          val idxAcc = if (notDraco) accessor(primitive.optInt("indices", -1), 1) else null
          val uvAcc = if (notDraco) accessor(attrs?.optInt("TEXCOORD_0", -1) ?: -1, 2) else null
          val desc = descriptions.getOrNull(matIdx)
          val needsDetail = desc != null && (!desc.hasNormalMap || !desc.hasMetallicRoughnessMap)
          val uvDensity = if (needsDetail && posAcc != null && uvAcc != null) {
            sampleUvDensity(data, posAcc, uvAcc, idxAcc, primitive.has("indices"), primitive.optInt("mode", 4))
          } else null
          Primitive(
            matIdx,
            posAcc,
            idxAcc,
            primitive.has("indices"),
            primitive.optInt("mode", 4),
            uvDensity,
          )
        }
      }
      val byName = mutableMapOf<String, MutableList<List<Primitive>>>()
      for (index in 0 until (nodes?.length() ?: 0)) {
        val node = nodes?.optJSONObject(index) ?: continue
        val slots = meshSlots.getOrNull(node.optInt("mesh", -1)) ?: continue
        val name = node.optString("name").ifEmpty { meshes.getJSONObject(node.getInt("mesh")).optString("name") }
        val group = byName.getOrPut(name) { mutableListOf() }
        if (slots !in group) group.add(slots)
      }
      val signatures = meshSlots.distinct().groupBy { primitives ->
        primitives.map { names.getOrNull(it.material).orEmpty() }
      }
      val fingerprint = overrideFingerprint ?: CRC32().apply { update(jsonBytes) }.value.toString(16)
      return VisualizationGlbMaterials(names, descriptions, byName, signatures,
        data.takeIf { meshSlots.any { slots -> slots.any { it.positions != null } } }, fingerprint)
    }
  }
}

private fun analyzeTextureThumbnail(bytes: ByteArray, onMean: (List<Float>, Boolean) -> Unit): VisualizationGlbMaterials.TextureClass {
  val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
  BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
  val maxDim = max(bounds.outWidth, bounds.outHeight)
  if (maxDim <= 0) return VisualizationGlbMaterials.TextureClass.NONE
  val opts = BitmapFactory.Options().apply {
    inSampleSize = max(1, maxDim / 48)
  }
  val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    ?: return VisualizationGlbMaterials.TextureClass.NONE
  try {
    val w = bmp.width
    val h = bmp.height
    if (w < 4 || h < 4) return VisualizationGlbMaterials.TextureClass.NONE
    val pixels = IntArray(w * h)
    bmp.getPixels(pixels, 0, w, 0, 0, w, h)
    val luma = FloatArray(w * h)
    var warmCount = 0
    var vividCount = 0
    var satSum = 0f
    // Linear diffuse reflectance, sampled from the already decoded classifier image.
    val linear = FloatArray(256) {
      val x = it / 255.0
      (if (x <= 0.04045) x / 12.92 else Math.pow((x + 0.055) / 1.055, 2.4)).toFloat()
    }
    val sum = FloatArray(3)
    for (i in pixels.indices) {
      val c = pixels[i]
      sum[0] += linear[(c shr 16) and 255]
      sum[1] += linear[(c shr 8) and 255]
      sum[2] += linear[c and 255]
      val r = ((c shr 16) and 0xFF) / 255f
      val g = ((c shr 8) and 0xFF) / 255f
      val b = (c and 0xFF) / 255f
      luma[i] = 0.2126f * r + 0.7152f * g + 0.0722f * b
      val mx = max(r, max(g, b))
      val mn = min(r, min(g, b))
      val sat = if (mx > 0.02f) (mx - mn) / mx else 0f
      satSum += sat
      if (r > g && g >= b && (r - b) > 0.08f && luma[i] in 0.08f..0.78f && sat < 0.78f) warmCount++
      if (sat > 0.62f && mx > 0.45f) vividCount++
    }
    var sumGx = 0f
    var sumGy = 0f
    var sharpEdges = 0
    var gradSamples = 0
    for (y in 0 until h - 1) {
      for (x in 0 until w - 1) {
        val idx = y * w + x
        val gx = abs(luma[idx + 1] - luma[idx])
        val gy = abs(luma[idx + w] - luma[idx])
        sumGx += gx
        sumGy += gy
        if (max(gx, gy) > 0.22f) sharpEdges++
        gradSamples++
      }
    }
    if (gradSamples == 0) return VisualizationGlbMaterials.TextureClass.NONE
    val n = pixels.size.toFloat()
    onMean(sum.map { it / n }, sumGx > sumGy * 1.18f)
    val avgSat = satSum / n
    val warmFrac = warmCount / n
    val vividFrac = vividCount / n
    val sharpFrac = sharpEdges.toFloat() / gradSamples
    val avgGx = sumGx / gradSamples
    val avgGy = sumGy / gradSamples
    val gradTotal = avgGx + avgGy
    val aniso = abs(avgGx - avgGy) / (gradTotal + 1e-4f)
    return when {
      sharpFrac > 0.14f || vividFrac > 0.30f -> VisualizationGlbMaterials.TextureClass.PRINTED_LABEL
      warmFrac >= 0.44f && (aniso >= 0.16f || gradTotal in 0.012f..0.20f) ->
        VisualizationGlbMaterials.TextureClass.WARM_WOOD
      avgSat < 0.14f && gradTotal in 0.010f..0.14f && aniso < 0.25f ->
        VisualizationGlbMaterials.TextureClass.MINERAL_STONE
      gradTotal >= 0.032f && aniso < 0.30f && sharpFrac <= 0.12f ->
        VisualizationGlbMaterials.TextureClass.WOVEN_FABRIC
      else -> VisualizationGlbMaterials.TextureClass.SMOOTH_PAINT
    }
  } finally {
    bmp.recycle()
  }
}

private fun sampleUvDensity(
  data: ByteBuffer,
  positions: VisualizationGlbMaterials.Accessor,
  texcoords: VisualizationGlbMaterials.Accessor,
  indices: VisualizationGlbMaterials.Accessor?,
  indexed: Boolean,
  mode: Int,
): VisualizationGlbMaterials.UvDensity? {
  if (mode !in 4..6 || (indexed && indices == null)) return null
  val count = indices?.count ?: positions.count
  val triStep = if (mode == 4) 3 else 1
  val totalTris = if (mode == 4) count / 3 else count - 2
  if (totalTris <= 0) return null
  val strideTris = max(1, totalTris / 48)
  val rates = mutableListOf<Float>()
  val aspects = mutableListOf<Float>()

  fun vertexIndex(i: Int): Int {
    val off = indices?.let { it.offset + i * it.stride }
    val v = when (indices?.type) {
      5121 -> data.get(off!!).toInt() and 0xff
      5123 -> data.getShort(off!!).toInt() and 0xffff
      5125 -> data.getInt(off!!)
      else -> i
    }
    return if (v in 0 until positions.count && v in 0 until texcoords.count) v else -1
  }

  for (tri in 0 until totalTris step strideTris) {
    val base = tri * triStep
    val i0 = vertexIndex(if (mode == 6) 0 else base)
    val i1 = vertexIndex(base + 1)
    val i2 = vertexIndex(base + 2)
    if (i0 < 0 || i1 < 0 || i2 < 0) continue

    val p0 = positions.offset + i0 * positions.stride
    val p1 = positions.offset + i1 * positions.stride
    val p2 = positions.offset + i2 * positions.stride
    val ax = data.getFloat(p0); val ay = data.getFloat(p0 + 4); val az = data.getFloat(p0 + 8)
    val e1x = data.getFloat(p1) - ax; val e1y = data.getFloat(p1 + 4) - ay; val e1z = data.getFloat(p1 + 8) - az
    val e2x = data.getFloat(p2) - ax; val e2y = data.getFloat(p2 + 4) - ay; val e2z = data.getFloat(p2 + 8) - az
    val cx = e1y * e2z - e1z * e2y
    val cy = e1z * e2x - e1x * e2z
    val cz = e1x * e2y - e1y * e2x
    val area2 = sqrt(cx * cx + cy * cy + cz * cz)
    if (!area2.isFinite() || area2 < 1e-6f) continue

    val t0 = texcoords.offset + i0 * texcoords.stride
    val t1 = texcoords.offset + i1 * texcoords.stride
    val t2 = texcoords.offset + i2 * texcoords.stride
    val u0 = data.getFloat(t0); val v0 = data.getFloat(t0 + 4)
    val du1 = data.getFloat(t1) - u0; val dv1 = data.getFloat(t1 + 4) - v0
    val du2 = data.getFloat(t2) - u0; val dv2 = data.getFloat(t2 + 4) - v0
    val uvArea2 = abs(du1 * dv2 - du2 * dv1)
    if (!uvArea2.isFinite()) continue
    if (uvArea2 < 1e-10f) {
      rates.add(0f)
      continue
    }
    rates.add(sqrt(uvArea2 / area2))

    val l1 = sqrt(e1x * e1x + e1y * e1y + e1z * e1z).coerceAtLeast(1e-5f)
    val l2 = sqrt(e2x * e2x + e2y * e2y + e2z * e2z).coerceAtLeast(1e-5f)
    val l3 = sqrt((e2x - e1x) * (e2x - e1x) + (e2y - e1y) * (e2y - e1y) + (e2z - e1z) * (e2z - e1z)).coerceAtLeast(1e-5f)
    val rU = max(abs(du1) / l1, max(abs(du2) / l2, abs(du2 - du1) / l3))
    val rV = max(abs(dv1) / l1, max(abs(dv2) / l2, abs(dv2 - dv1) / l3))
    if (rU > 1e-5f && rV > 1e-5f) {
      aspects.add((rU / rV).coerceIn(0.25f, 4.0f))
    }
  }
  if (rates.isEmpty()) return null
  rates.sort()
  val medianRate = rates[rates.size / 2]
  if (medianRate < 0.002f) return VisualizationGlbMaterials.UvDensity(0f, 0f)
  val aspect = if (aspects.isNotEmpty()) {
    aspects.sort()
    aspects[aspects.size / 2]
  } else 1f
  val rootAspect = sqrt(aspect)
  return VisualizationGlbMaterials.UvDensity(medianRate * rootAspect, medianRate / rootAspect)
}

private fun triangleDepth(a: FloatArray, b: FloatArray, c: FloatArray, o: FloatArray, d: FloatArray): Float? {
  val ex = b[0] - a[0]; val ey = b[1] - a[1]; val ez = b[2] - a[2]
  val fx = c[0] - a[0]; val fy = c[1] - a[1]; val fz = c[2] - a[2]
  val px = d[1] * fz - d[2] * fy; val py = d[2] * fx - d[0] * fz; val pz = d[0] * fy - d[1] * fx
  val determinant = ex * px + ey * py + ez * pz
  if (abs(determinant) < 1e-10f) return null
  val x = o[0] - a[0]; val y = o[1] - a[1]; val z = o[2] - a[2]
  val u = (x * px + y * py + z * pz) / determinant
  if (u < -0.0001f || u > 1.0001f) return null
  val qx = y * ez - z * ey; val qy = z * ex - x * ez; val qz = x * ey - y * ex
  val v = (d[0] * qx + d[1] * qy + d[2] * qz) / determinant
  if (v < -0.0001f || u + v > 1.0001f) return null
  return ((fx * qx + fy * qy + fz * qz) / determinant).takeIf { it.isFinite() && it > 0f }
}
