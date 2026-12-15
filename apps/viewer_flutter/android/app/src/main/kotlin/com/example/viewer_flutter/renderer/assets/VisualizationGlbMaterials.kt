package com.example.viewer_flutter

import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32
import kotlin.math.abs

/** The original GLB material slots and CPU geometry needed for picking multi-material meshes. */
internal class VisualizationGlbMaterials private constructor(
  private val names: List<String>,
  private val descriptions: List<Description>,
  private val byNodeName: Map<String, List<List<Primitive>>>,
  private val byMaterialNames: Map<List<String>, List<List<Primitive>>>,
  private val binary: ByteBuffer?,
  val fingerprint: String,
) {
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
  data class Primitive(
    val material: Int,
    val positions: Accessor?,
    val indices: Accessor?,
    val indexed: Boolean,
    val mode: Int,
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
        Description(
          transparent = material?.optString("alphaMode") == "BLEND" || transmission,
          transmission = transmission,
          mirrorLike = roughness < .08 && !packed,
          masked = material?.optString("alphaMode") == "MASK",
          unlit = extensions?.has("KHR_materials_unlit") == true,
          hasColorMap = pbr?.has("baseColorTexture") == true,
          hasSurfaceMaps = packed || material?.has("normalTexture") == true ||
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
        )
      }
      val views = root.optJSONArray("bufferViews")
      val accessors = root.optJSONArray("accessors")
      val binaryStart = data.position() + 8L
      val binarySize = if (data.remaining() >= 8 && data.getInt(data.position() + 4) == 0x004e4942) {
        data.getInt(data.position()).takeIf { it >= 0 && binaryStart + it <= data.limit() } ?: 0
      } else 0
      fun accessor(index: Int, positions: Boolean): Accessor? {
        val desc = accessors?.optJSONObject(index) ?: return null
        if (desc.has("sparse")) return null
        val view = views?.optJSONObject(desc.optInt("bufferView", -1)) ?: return null
        if (view.optInt("buffer") != 0 || view.optJSONObject("extensions")?.has("EXT_meshopt_compression") == true) return null
        val type = desc.optInt("componentType")
        val element = if (positions) {
          if (type != 5126 || desc.optString("type") != "VEC3") return null
          12
        } else {
          if (desc.optString("type") != "SCALAR") return null
          when (type) { 5121 -> 1; 5123 -> 2; 5125 -> 4; else -> return null }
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
          val multi = primitives.length() > 1 && primitive.optJSONObject("extensions")?.has("KHR_draco_mesh_compression") != true
          Primitive(
            primitive.optInt("material", -1),
            if (multi) accessor(primitive.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1, true) else null,
            if (multi) accessor(primitive.optInt("indices", -1), false) else null,
            primitive.has("indices"),
            primitive.optInt("mode", 4),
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
