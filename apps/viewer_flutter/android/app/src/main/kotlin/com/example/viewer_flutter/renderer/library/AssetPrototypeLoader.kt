package com.example.viewer_flutter.renderer.library

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.environment.FoliageMeshAccumulator
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.LumenTexCompressor
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.filamat.MaterialBuilder
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.zip.ZipFile
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Loads, caches, parses (GLB / `.lumenasset`), compresses (ETC2 `.ltex`), and LRU-evicts
 * shared GPU asset prototypes along with procedural unique prototypes for stress tests.
 */
internal class AssetPrototypeLoader(
  private val context: Context,
  private val engine: Engine,
) {
  companion object {
    private const val TAG = "LumenSample"
    private const val VERTEX_STRIDE = 36 // POS(12) + TANGENT_QUAT(16) + UV0(8)
    private const val MAX_ASSET_TEX_DIM = 512
    private const val MAX_RESIDENT_PROTOTYPES = 64

    private const val ASSET_PBR_SHADER = """
      void material(inout MaterialInputs material) {
        highp float2 uv = getUV0();
        float3 nSample = texture(materialParams_normalMap, uv).rgb * 2.0 - 1.0;
        material.normal = normalize(float3(nSample.xy * (materialParams.pbrFactor.w * 0.72), max(nSample.z, 0.35)));
        prepareMaterial(material);
        float4 albedo = texture(materialParams_albedoMap, uv) * materialParams.baseFactor;
        float3 orm = texture(materialParams_ormMap, uv).rgb;
        float3 safeRgb = max(albedo.rgb, float3(0.038));
        float aoTex = mix(0.56, 1.0, clamp(orm.r, 0.0, 1.0));
        material.baseColor = float4(safeRgb, 1.0);
        material.ambientOcclusion = mix(1.0, aoTex, materialParams.pbrFactor.z);
        material.roughness = clamp(orm.g * materialParams.pbrFactor.y, 0.08, 1.0);
        material.metallic = clamp(orm.b * materialParams.pbrFactor.x, 0.0, 1.0);
        material.reflectance = 0.36;
      }
    """
  }

  private val prototypes = linkedMapOf<String, AssetPrototype>()
  private var sharedPbrMat: Material? = null
  private var defaultWhiteTex: Texture? = null
  private var defaultNormalTex: Texture? = null
  private var defaultOrmTex: Texture? = null
  private val defaultSampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }
  private var uniquePrototypesStat = 0

  fun getLoaded(assetId: String): AssetPrototype? = prototypes[assetId]

  fun libraryPrototypeCount(): Int = prototypes.size - uniquePrototypesStat

  fun uniquePrototypeCount(): Int = uniquePrototypesStat

  fun ensurePrototype(
    entry: CatalogEntry,
    frameCounter: Long,
    activeVisibleAssetIds: Set<String>,
    onEvictAssetId: (String) -> Unit,
    onEntryNormalized: (CatalogEntry) -> Unit,
  ): AssetPrototype? {
    prototypes[entry.id]?.let {
      it.lastUsedFrame = frameCounter
      return it
    }
    evictColdLibPrototypesIfNeeded(activeVisibleAssetIds, onEvictAssetId)
    val pbrMat = ensureSharedPbrMaterial() ?: return null
    val t0 = System.nanoTime()
    return runCatching {
      val proto = if (entry.assetPath.endsWith(".glb", ignoreCase = true)) {
        loadGlbAsPrototype(entry, pbrMat, onEntryNormalized)
      } else {
        loadLumenAssetPrototype(entry, pbrMat)
      }
      if (proto != null) {
        proto.lastUsedFrame = frameCounter
        prototypes[entry.id] = proto
        val ms = (System.nanoTime() - t0) / 1_000_000L
        Log.i(TAG, "Loaded shared GPU asset '${entry.id}' (${proto.lods.size} LODs, LOD0=${proto.lods[0].tris} tris) in ${ms}ms")
      }
      proto
    }.onFailure {
      Log.w(TAG, "Failed loading library asset ${entry.id}", it)
    }.getOrNull()
  }

  fun createUniqueProceduralPrototype(
    id: String,
    shapeKind: Int,
    w: Float,
    h: Float,
    d: Float,
    rng: Random,
    frameCounter: Long,
  ): AssetPrototype? {
    val pbrMat = ensureSharedPbrMaterial() ?: return null
    val lod0Mesh = FoliageMeshAccumulator()
    val lod1Mesh = FoliageMeshAccumulator()
    fun appendBox(acc: FoliageMeshAccumulator, cx: Float, cy: Float, cz: Float, sx: Float, sy: Float, sz: Float) {
      val hx = sx * 0.5f; val hy = sy * 0.5f; val hz = sz * 0.5f
      val faces = arrayOf(
        floatArrayOf(0f, 1f, 0f, -hx, cy + hy, -hz, hx, cy + hy, -hz, hx, cy + hy, hz, -hx, cy + hy, hz),
        floatArrayOf(0f, -1f, 0f, -hx, cy - hy, hz, hx, cy - hy, hz, hx, cy - hy, -hz, -hx, cy - hy, -hz),
        floatArrayOf(0f, 0f, 1f, -hx, cy - hy, hz, hx, cy - hy, hz, hx, cy + hy, hz, -hx, cy + hy, hz),
        floatArrayOf(0f, 0f, -1f, hx, cy - hy, -hz, -hx, cy - hy, -hz, -hx, cy + hy, -hz, hx, cy + hy, -hz),
        floatArrayOf(1f, 0f, 0f, hx, cy - hy, hz, hx, cy - hy, -hz, hx, cy + hy, -hz, hx, cy + hy, hz),
        floatArrayOf(-1f, 0f, 0f, -hx, cy - hy, -hz, -hx, cy - hy, hz, -hx, cy + hy, hz, -hx, cy + hy, -hz),
      )
      for (f in faces) {
        val nx = f[0]; val ny = f[1]; val nz = f[2]
        val v0 = acc.addVertex(cx + f[3], f[4], cz + f[5], nx, ny, nz, 0f, 0f, 1f, 1f, 1f, 0f)
        val v1 = acc.addVertex(cx + f[6], f[7], cz + f[8], nx, ny, nz, 1f, 0f, 1f, 1f, 1f, 0f)
        val v2 = acc.addVertex(cx + f[9], f[10], cz + f[11], nx, ny, nz, 1f, 1f, 1f, 1f, 1f, 0f)
        val v3 = acc.addVertex(cx + f[12], f[13], cz + f[14], nx, ny, nz, 0f, 1f, 1f, 1f, 1f, 0f)
        acc.addQuad(v0, v1, v2, v3)
      }
    }

    // Build distinct silhouette on LOD0 (multiple parts) + ultra-lightweight silhouette on LOD1 (1-2 boxes)
    when (shapeKind) {
      0 -> { // Sculpted sofa/chair silhouette
        appendBox(lod0Mesh, 0f, h * 0.25f, 0f, w, h * 0.34f, d)
        appendBox(lod0Mesh, 0f, h * 0.68f, -d * 0.36f, w, h * 0.56f, d * 0.24f)
        appendBox(lod0Mesh, -w * 0.42f, h * 0.48f, 0f, w * 0.16f, h * 0.44f, d * 0.92f)
        appendBox(lod0Mesh, w * 0.42f, h * 0.48f, 0f, w * 0.16f, h * 0.44f, d * 0.92f)
        for (lx in floatArrayOf(-w * 0.4f, w * 0.4f)) {
          for (lz in floatArrayOf(-d * 0.36f, d * 0.36f)) {
            appendBox(lod0Mesh, lx, h * 0.06f, lz, 0.06f, h * 0.12f, 0.06f)
          }
        }
        appendBox(lod1Mesh, 0f, h * 0.45f, 0f, w, h * 0.85f, d)
      }
      1 -> { // Dining/coffee table
        appendBox(lod0Mesh, 0f, h * 0.92f, 0f, w, h * 0.10f, d)
        appendBox(lod0Mesh, 0f, h * 0.45f, 0f, w * 0.26f, h * 0.86f, d * 0.26f)
        appendBox(lod0Mesh, 0f, h * 0.04f, 0f, w * 0.58f, h * 0.08f, d * 0.58f)
        appendBox(lod1Mesh, 0f, h * 0.48f, 0f, w, h * 0.92f, d)
      }
      2 -> { // Bookshelf / credenza
        appendBox(lod0Mesh, 0f, h * 0.5f, 0f, w, h, d)
        appendBox(lod0Mesh, 0f, h * 0.25f, d * 0.51f, w * 0.88f, h * 0.35f, 0.03f)
        appendBox(lod0Mesh, 0f, h * 0.72f, d * 0.51f, w * 0.88f, h * 0.35f, 0.03f)
        appendBox(lod1Mesh, 0f, h * 0.5f, 0f, w, h, d)
      }
      else -> { // Tall lamp / planter pedestal (strict 1.25..1.75m ergonomic height)
        appendBox(lod0Mesh, 0f, h * 0.04f, 0f, w * 0.52f, h * 0.08f, d * 0.52f)
        appendBox(lod0Mesh, 0f, h * 0.48f, 0f, 0.06f, h * 0.80f, 0.06f)
        appendBox(lod0Mesh, 0f, h * 0.88f, 0f, w * 0.68f, h * 0.24f, d * 0.68f)
        appendBox(lod1Mesh, 0f, h * 0.5f, 0f, w * 0.60f, h, d * 0.60f)
      }
    }

    fun uploadAcc(acc: FoliageMeshAccumulator, mat: MaterialInstance): LodLevel {
      val vCount = acc.vertexCount
      val vBuf = ByteBuffer.allocateDirect(vCount * VERTEX_STRIDE).order(ByteOrder.nativeOrder())
      for (v in 0 until vCount) {
        val o = v * 13
        vBuf.putFloat(acc.vertexFloats[o]); vBuf.putFloat(acc.vertexFloats[o + 1]); vBuf.putFloat(acc.vertexFloats[o + 2])
        vBuf.putFloat(acc.vertexFloats[o + 3]); vBuf.putFloat(acc.vertexFloats[o + 4]); vBuf.putFloat(acc.vertexFloats[o + 5]); vBuf.putFloat(acc.vertexFloats[o + 6])
        vBuf.putFloat(acc.vertexFloats[o + 7]); vBuf.putFloat(acc.vertexFloats[o + 8])
      }
      vBuf.flip()
      val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(vCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, VERTEX_STRIDE)
        .build(engine).also { it.setBufferAt(engine, 0, vBuf) }

      val iBuf = ByteBuffer.allocateDirect(acc.indexCount * 2).order(ByteOrder.nativeOrder())
      for (idx in 0 until acc.indexCount) iBuf.putShort(acc.indices[idx].toShort())
      iBuf.flip()
      val ib = IndexBuffer.Builder().indexCount(acc.indexCount).bufferType(IndexBuffer.Builder.IndexType.USHORT)
        .build(engine).also { it.setBuffer(engine, iBuf) }
      val box = acc.bounds()
      return LodLevel(listOf(PrimitiveBuffers(vb, ib, mat, acc.indexCount / 3)), box, acc.indexCount / 3)
    }

    // Separate MaterialInstance per object (deliberately non-instanced!) with unique tint & roughness
    val cr = 0.25f + rng.nextFloat() * 0.65f
    val cg = 0.25f + rng.nextFloat() * 0.65f
    val cb = 0.25f + rng.nextFloat() * 0.65f
    val mi = pbrMat.createInstance().apply {
      setParameter("albedoMap", defaultWhiteTex!!, defaultSampler)
      setParameter("normalMap", defaultNormalTex!!, defaultSampler)
      setParameter("ormMap", defaultOrmTex!!, defaultSampler)
      setParameter("baseFactor", cr, cg, cb, 1f)
      setParameter("pbrFactor", rng.nextFloat() * 0.4f, 0.35f + rng.nextFloat() * 0.6f, 0.7f, 1f)
    }

    val lod0 = uploadAcc(lod0Mesh, mi)
    val lod1 = uploadAcc(lod1Mesh, mi)
    val radius = (sqrt(w * w + h * h + d * d) * 0.5f).coerceAtLeast(0.35f)
    val entry = CatalogEntry(
      id = id, title = "Noyob #$id", category = "decor",
      assetPath = "", previewPath = "", isUserAsset = false,
      dimW = w, dimH = h, dimD = d,
      sourceTris = lod0.tris, trisLod0 = lod0.tris, trisLod1 = lod1.tris, trisLod2 = lod1.tris, sizeKb = 4,
    )
    val proto = AssetPrototype(
      entry = entry,
      lods = listOf(lod0, lod1),
      lod1Distance = 10f,
      lod2Distance = 24f,
      bounds = lod0.bounds,
      boundingRadius = radius,
      ownedTextures = emptyList(),
      ownedMaterials = listOf(mi),
      isProceduralUnique = true,
      lastUsedFrame = frameCounter,
    )
    prototypes[id] = proto
    uniquePrototypesStat++
    return proto
  }

  fun removePrototype(assetId: String) {
    prototypes.remove(assetId)?.let { proto ->
      if (proto.isProceduralUnique && uniquePrototypesStat > 0) uniquePrototypesStat--
      destroyPrototype(proto)
    }
  }

  fun clearProceduralPrototypes() {
    val procKeys = prototypes.filterValues { it.isProceduralUnique }.keys.toList()
    for (k in procKeys) {
      prototypes.remove(k)?.let(::destroyPrototype)
    }
    uniquePrototypesStat = 0
  }

  fun inspectNormalizedGlbMeta(glbBytes: ByteArray, categoryHint: String): ParsedGlbMeta? {
    if (glbBytes.size < 20) return null
    val buf = ByteBuffer.wrap(glbBytes).order(ByteOrder.LITTLE_ENDIAN)
    if (buf.getInt(0) != 0x46546C67) return null
    var jsonText: String? = null
    var binStart = -1
    var pos = 12
    while (pos + 8 <= glbBytes.size) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataPos = pos + 8
      if (dataPos + chunkLen > glbBytes.size) break
      if (chunkType == 0x4E4F534A) jsonText = String(glbBytes, dataPos, chunkLen, Charsets.UTF_8)
      else if (chunkType == 0x004E4942 && binStart < 0) binStart = dataPos
      pos = dataPos + chunkLen
    }
    if (jsonText == null || binStart < 0) return null
    val gltf = JSONObject(jsonText)
    val accessors = gltf.optJSONArray("accessors") ?: return null
    val bufferViews = gltf.optJSONArray("bufferViews") ?: return null
    val meshes = gltf.optJSONArray("meshes") ?: return null
    var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
    var tris = 0
    for (mIdx in 0 until meshes.length()) {
      val prims = meshes.getJSONObject(mIdx).optJSONArray("primitives") ?: continue
      for (pIdx in 0 until prims.length()) {
        val prim = prims.getJSONObject(pIdx)
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAcc = attrs.optInt("POSITION", -1)
        if (posAcc < 0) continue
        val positions = readFloatVec(buf, binStart, accessors, bufferViews, posAcc, 3) ?: continue
        val vCount = positions.size / 3
        for (v in 0 until vCount) {
          val x = positions[v * 3]; val y = positions[v * 3 + 1]; val z = positions[v * 3 + 2]
          if (x < minX) minX = x; if (x > maxX) maxX = x
          if (y < minY) minY = y; if (y > maxY) maxY = y
          if (z < minZ) minZ = z; if (z > maxZ) maxZ = z
        }
        val idxAcc = prim.optInt("indices", -1)
        val idxCount = if (idxAcc >= 0) (accessors.optJSONObject(idxAcc)?.optInt("count", vCount) ?: vCount) else vCount
        tris += idxCount / 3
      }
    }
    if (!minX.isFinite()) return null
    val s = computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, categoryHint)
    return ParsedGlbMeta(
      dimW = ((maxX - minX) * s).coerceAtLeast(0.1f),
      dimH = ((maxY - minY) * s).coerceAtLeast(0.1f),
      dimD = ((maxZ - minZ) * s).coerceAtLeast(0.1f),
      tris = tris,
    )
  }

  private fun ensureSharedPbrMaterial(): Material? {
    sharedPbrMat?.let { return it }
    ensureDefaultTextures()
    val mat = LumenMaterialCache.getOrCompile(
      engine,
      "LumenLibraryAssetPbr",
      "lib_pbr|v3|flip0|ds=1|opt=PERF|$ASSET_PBR_SHADER",
    ) { fl ->
      MaterialBuilder().name("LumenLibraryAssetPbr")
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .flipUV(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "albedoMap")
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "normalMap")
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "ormMap")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "baseFactor")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "pbrFactor")
        .material(ASSET_PBR_SHADER)
        .build(fl)
    } ?: return null
    sharedPbrMat = mat
    return mat
  }

  private fun ensureDefaultTextures() {
    if (defaultWhiteTex == null) defaultWhiteTex = solidTex(255, 255, 255, 255, srgb = true)
    if (defaultNormalTex == null) defaultNormalTex = solidTex(128, 128, 255, 255, srgb = false)
    if (defaultOrmTex == null) defaultOrmTex = solidTex(255, 160, 0, 255, srgb = false)
  }

  private fun solidTex(r: Int, g: Int, b: Int, a: Int, srgb: Boolean): Texture {
    val tex = Texture.Builder()
      .width(1).height(1).levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .usage(Texture.Usage.DEFAULT)
      .format(if (srgb) Texture.InternalFormat.SRGB8_A8 else Texture.InternalFormat.RGBA8)
      .build(engine)
    val buf = ByteBuffer.allocateDirect(4).apply {
      put(r.toByte()); put(g.toByte()); put(b.toByte()); put(a.toByte())
      flip()
    }
    tex.setImage(engine, 0, Texture.PixelBufferDescriptor(buf, Texture.Format.RGBA, Texture.Type.UBYTE))
    return tex
  }

  private fun evictColdLibPrototypesIfNeeded(
    activeVisibleAssetIds: Set<String>,
    onEvictAssetId: (String) -> Unit,
  ) {
    val residentLibProtos = prototypes.values.filter { !it.isProceduralUnique }
    if (residentLibProtos.size < MAX_RESIDENT_PROTOTYPES) return
    val victim = residentLibProtos
      .filter { it.entry.id !in activeVisibleAssetIds }
      .minByOrNull { it.lastUsedFrame } ?: return
    val victimId = victim.entry.id
    onEvictAssetId(victimId)
    prototypes.remove(victimId)?.let(::destroyPrototype)
  }

  private fun openStream(path: String, isUser: Boolean): InputStream =
    if (isUser) FileInputStream(File(path)) else context.assets.open(
      if (path.startsWith("flutter_assets/")) path else "flutter_assets/$path",
    )

  private fun loadLumenAssetPrototype(entry: CatalogEntry, pbrMat: Material): AssetPrototype? {
    val pkgFile: File = if (entry.isUserAsset) {
      File(entry.assetPath)
    } else {
      val cachePkg = File(context.cacheDir, "lumen_lib_cache/${entry.id}_${entry.sizeKb}.lumenasset")
      if (!cachePkg.isFile || cachePkg.length() < 64L) {
        cachePkg.parentFile?.mkdirs()
        val tmp = File(cachePkg.parentFile, "${cachePkg.name}.tmp")
        openStream(entry.assetPath, false).use { input ->
          FileOutputStream(tmp).use { output -> input.copyTo(output) }
        }
        if (cachePkg.exists()) cachePkg.delete()
        tmp.renameTo(cachePkg)
      }
      cachePkg
    }

    val ownedTextures = mutableListOf<Texture>()
    val ownedMaterials = mutableListOf<MaterialInstance>()
    try {
      ZipFile(pkgFile).use { zip ->
        val manifest = zip.getEntry("manifest.json")?.let { me ->
          JSONObject(zip.getInputStream(me).bufferedReader(Charsets.UTF_8).use { it.readText() })
        } ?: JSONObject()

        fun decodeZipTex(entryName: String, srgb: Boolean, compressEtc2: Boolean): Texture? {
          val e = zip.getEntry(entryName) ?: return null
          val rawBytes = zip.getInputStream(e).use { it.readBytes() }
          return uploadTextureBytes(
            cacheTag = "${entry.id}_${entry.sizeKb}_$entryName",
            rawBytes = rawBytes,
            srgb = srgb,
            compressEtc2 = compressEtc2,
            ownedTextures = ownedTextures,
          )
        }

        val albedoTex = decodeZipTex("albedo.png", srgb = true, compressEtc2 = true) ?: defaultWhiteTex!!
        val normalTex = decodeZipTex("normal.png", srgb = false, compressEtc2 = false) ?: defaultNormalTex!!
        val ormTex = decodeZipTex("orm.png", srgb = false, compressEtc2 = true) ?: defaultOrmTex!!

        val sharedMat = pbrMat.createInstance().apply {
          setParameter("albedoMap", albedoTex, defaultSampler)
          setParameter("normalMap", normalTex, defaultSampler)
          setParameter("ormMap", ormTex, defaultSampler)
          setParameter("baseFactor", 1f, 1f, 1f, 1f)
          setParameter("pbrFactor", 1f, 1f, 1f, 1f)
        }.also { ownedMaterials.add(it) }

        val lodLevels = mutableListOf<LodLevel>()
        for (lodKey in listOf("lod0", "lod1", "lod2")) {
          val glbName = manifest.optString(lodKey, "$lodKey.glb")
          val glbEntry = zip.getEntry(glbName) ?: continue
          val glbBytes = zip.getInputStream(glbEntry).use { it.readBytes() }
          val lod = parseGlbToLod(glbBytes, forcedMaterial = sharedMat, ownedTextures = ownedTextures, ownedMaterials = ownedMaterials, pbrMat = pbrMat)
          if (lod != null) lodLevels.add(lod)
        }
        if (lodLevels.isEmpty()) return null
        val b = lodLevels[0].bounds
        val rad = sqrt(b.halfExtent[0] * b.halfExtent[0] + b.halfExtent[1] * b.halfExtent[1] + b.halfExtent[2] * b.halfExtent[2]).coerceAtLeast(0.35f)
        return AssetPrototype(
          entry = entry,
          lods = lodLevels,
          lod1Distance = manifest.optDouble("lod1Distance", 12.0).toFloat(),
          lod2Distance = manifest.optDouble("lod2Distance", 28.0).toFloat(),
          bounds = b,
          boundingRadius = rad,
          ownedTextures = ownedTextures,
          ownedMaterials = ownedMaterials,
        )
      }
    } catch (e: Exception) {
      ownedMaterials.forEach(engine::destroyMaterialInstance)
      ownedTextures.forEach(engine::destroyTexture)
      throw e
    }
  }

  private fun loadGlbAsPrototype(
    entry: CatalogEntry,
    pbrMat: Material,
    onEntryNormalized: (CatalogEntry) -> Unit,
  ): AssetPrototype? {
    val ownedTextures = mutableListOf<Texture>()
    val ownedMaterials = mutableListOf<MaterialInstance>()
    try {
      val glbBytes = openStream(entry.assetPath, entry.isUserAsset).use { it.readBytes() }
      val lod0 = parseGlbToLod(
        glbBytes = glbBytes,
        forcedMaterial = null,
        ownedTextures = ownedTextures,
        ownedMaterials = ownedMaterials,
        pbrMat = pbrMat,
        normalizeUnitsAndPivot = true,
      ) ?: return null
      val b = lod0.bounds
      val w = (b.halfExtent[0] * 2f).coerceAtLeast(0.1f)
      val h = (b.halfExtent[1] * 2f).coerceAtLeast(0.1f)
      val d = (b.halfExtent[2] * 2f).coerceAtLeast(0.1f)
      val normalizedEntry = entry.copy(dimW = w, dimH = h, dimD = d, sourceTris = lod0.tris, trisLod0 = lod0.tris)
      onEntryNormalized(normalizedEntry)
      val rad = sqrt(b.halfExtent[0] * b.halfExtent[0] + b.halfExtent[1] * b.halfExtent[1] + b.halfExtent[2] * b.halfExtent[2]).coerceAtLeast(0.35f)
      return AssetPrototype(
        entry = normalizedEntry,
        lods = listOf(lod0),
        lod1Distance = 16f,
        lod2Distance = 36f,
        bounds = b,
        boundingRadius = rad,
        ownedTextures = ownedTextures,
        ownedMaterials = ownedMaterials,
      )
    } catch (e: Exception) {
      ownedMaterials.forEach(engine::destroyMaterialInstance)
      ownedTextures.forEach(engine::destroyTexture)
      throw e
    }
  }

  private fun uploadTextureBytes(
    cacheTag: String,
    rawBytes: ByteArray,
    srgb: Boolean,
    compressEtc2: Boolean,
    ownedTextures: MutableList<Texture>,
  ): Texture? {
    val texDir = LumenMaterialCache.bundledTexCacheDir()
    val hash = sha1Short(cacheTag, rawBytes.size)
    if (compressEtc2 && texDir != null && LumenTexCompressor.isAvailable && LumenTexCompressor.supportsEtc2(engine)) {
      val ltexFile = File(texDir, "lib_${hash}_${if (srgb) "srgb" else "lin"}.ltex")
      if (!ltexFile.isFile || ltexFile.length() < 28L) {
        val bmp = decodeScaledBitmap(rawBytes, MAX_ASSET_TEX_DIM)
        if (bmp != null) {
          try {
            LumenTexCompressor.encodeBitmapToLtex(bmp, isSrgb = srgb, preserveAlpha = false, maxDimension = MAX_ASSET_TEX_DIM)
              ?.let { encoded ->
                val tmp = File(texDir, "${ltexFile.name}.tmp")
                tmp.writeBytes(encoded)
                if (ltexFile.exists()) ltexFile.delete()
                if (!tmp.renameTo(ltexFile)) tmp.delete()
              }
          } finally {
            bmp.recycle()
          }
        }
      }
      if (ltexFile.isFile && ltexFile.length() >= 28L) {
        LumenTexCompressor.loadTextureFromLtex(engine, ltexFile)?.let { (tex, _) ->
          ownedTextures.add(tex)
          return tex
        }
      }
    }

    val bmp = decodeScaledBitmap(rawBytes, MAX_ASSET_TEX_DIM) ?: return null
    val levels = 32 - Integer.numberOfLeadingZeros(max(bmp.width, bmp.height))
    val tex = Texture.Builder()
      .width(bmp.width).height(bmp.height).levels(levels)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .format(if (srgb) Texture.InternalFormat.SRGB8_A8 else Texture.InternalFormat.RGBA8)
      .build(engine)
    return try {
      TextureHelper.setBitmap(engine, tex, 0, bmp)
      tex.generateMipmaps(engine)
      ownedTextures.add(tex)
      tex
    } catch (e: Exception) {
      engine.destroyTexture(tex)
      null
    } finally {
      bmp.recycle()
    }
  }

  private fun decodeScaledBitmap(raw: ByteArray, maxDim: Int): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
    val srcMax = max(bounds.outWidth, bounds.outHeight)
    if (srcMax <= 0) return null
    var sample = 1
    while (srcMax / (sample * 2) >= maxDim) sample *= 2
    val opts = BitmapFactory.Options().apply {
      inScaled = false
      inPreferredConfig = Bitmap.Config.ARGB_8888
      inSampleSize = sample
    }
    val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, opts) ?: return null
    val curMax = max(decoded.width, decoded.height)
    if (curMax <= maxDim) return decoded
    val ratio = maxDim.toFloat() / curMax.toFloat()
    val nw = max(1, (decoded.width * ratio).roundToInt())
    val nh = max(1, (decoded.height * ratio).roundToInt())
    return Bitmap.createScaledBitmap(decoded, nw, nh, true).also {
      if (it !== decoded) decoded.recycle()
    }
  }

  private fun computeUnitNormalizeScale(spanX: Float, spanY: Float, spanZ: Float, categoryHint: String): Float {
    val maxSpan = max(spanX, max(spanY, spanZ)).coerceAtLeast(1e-4f)
    val unitFactor = when {
      maxSpan > 150f -> 0.001f // millimeters -> meters
      maxSpan > 14f -> 0.01f   // centimeters -> meters
      maxSpan < 0.08f -> (1.2f / maxSpan) // tiny units -> ergonomic prop scale
      else -> 1.0f
    }
    val scaledMax = maxSpan * unitFactor
    val cat = categoryHint.lowercase()
    return if (cat !in setOf("building", "architecture", "exterior_env") && scaledMax > 4.2f) {
      unitFactor * (1.85f / scaledMax)
    } else {
      unitFactor
    }
  }

  private fun parseGlbToLod(
    glbBytes: ByteArray,
    forcedMaterial: MaterialInstance?,
    ownedTextures: MutableList<Texture>,
    ownedMaterials: MutableList<MaterialInstance>,
    pbrMat: Material,
    normalizeUnitsAndPivot: Boolean = false,
  ): LodLevel? {
    if (glbBytes.size < 20) return null
    val buf = ByteBuffer.wrap(glbBytes).order(ByteOrder.LITTLE_ENDIAN)
    if (buf.getInt(0) != 0x46546C67) return null

    var jsonText: String? = null
    var binStart = -1
    var pos = 12
    while (pos + 8 <= glbBytes.size) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataPos = pos + 8
      if (dataPos + chunkLen > glbBytes.size) break
      if (chunkType == 0x4E4F534A) {
        jsonText = String(glbBytes, dataPos, chunkLen, Charsets.UTF_8)
      } else if (chunkType == 0x004E4942 && binStart < 0) {
        binStart = dataPos
      }
      pos = dataPos + chunkLen
    }
    if (jsonText == null || binStart < 0) return null

    val gltf = JSONObject(jsonText)
    val accessors = gltf.optJSONArray("accessors") ?: return null
    val bufferViews = gltf.optJSONArray("bufferViews") ?: return null
    val meshes = gltf.optJSONArray("meshes") ?: return null
    if (meshes.length() == 0) return null
    val materialsArr = gltf.optJSONArray("materials")
    val texturesArr = gltf.optJSONArray("textures")
    val imagesArr = gltf.optJSONArray("images")

    val glbMatCache = mutableMapOf<Int, MaterialInstance>()
    fun materialFor(matIdx: Int): MaterialInstance {
      if (forcedMaterial != null) return forcedMaterial
      glbMatCache[matIdx]?.let { return it }
      var r = 0.85f; var g = 0.85f; var b = 0.85f; var a = 1f
      var metallic = 0f; var roughness = 0.55f
      var albTex: Texture? = null
      var normTex: Texture? = null

      val matJson = if (materialsArr != null && matIdx in 0 until materialsArr.length()) materialsArr.getJSONObject(matIdx) else null
      val pbr = matJson?.optJSONObject("pbrMetallicRoughness")
      if (pbr != null) {
        pbr.optJSONArray("baseColorFactor")?.let { f ->
          r = f.optDouble(0, 1.0).toFloat()
          g = f.optDouble(1, 1.0).toFloat()
          b = f.optDouble(2, 1.0).toFloat()
          a = f.optDouble(3, 1.0).toFloat()
        }
        metallic = pbr.optDouble("metallicFactor", 0.0).toFloat()
        roughness = pbr.optDouble("roughnessFactor", 0.55).toFloat()

        fun decodeGltfTex(texObj: JSONObject?, srgb: Boolean): Texture? {
          val texIndex = texObj?.optInt("index", -1) ?: -1
          if (texturesArr == null || imagesArr == null || texIndex !in 0 until texturesArr.length()) return null
          val imgIndex = texturesArr.getJSONObject(texIndex).optInt("source", -1)
          if (imgIndex !in 0 until imagesArr.length()) return null
          val imgJson = imagesArr.getJSONObject(imgIndex)
          val bvIdx = imgJson.optInt("bufferView", -1)
          if (bvIdx !in 0 until bufferViews.length()) return null
          val bv = bufferViews.getJSONObject(bvIdx)
          val off = binStart + bv.optInt("byteOffset", 0)
          val len = bv.optInt("byteLength", 0)
          if (off < binStart || off + len > glbBytes.size || len <= 0) return null
          val imgBytes = glbBytes.copyOfRange(off, off + len)
          return uploadTextureBytes("glb_${glbBytes.size}_$imgIndex", imgBytes, srgb, compressEtc2 = srgb, ownedTextures = ownedTextures)
        }

        albTex = decodeGltfTex(pbr.optJSONObject("baseColorTexture"), srgb = true)
        normTex = decodeGltfTex(matJson.optJSONObject("normalTexture"), srgb = false)
      }

      val mi = pbrMat.createInstance().apply {
        setParameter("albedoMap", albTex ?: defaultWhiteTex!!, defaultSampler)
        setParameter("normalMap", normTex ?: defaultNormalTex!!, defaultSampler)
        setParameter("ormMap", defaultOrmTex!!, defaultSampler)
        setParameter("baseFactor", r, g, b, a)
        setParameter("pbrFactor", if (metallic > 0f) metallic else 0.05f, roughness / 0.63f, 0.65f, 1f)
      }.also {
        ownedMaterials.add(it)
        glbMatCache[matIdx] = it
      }
      return mi
    }

    var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
    data class RawPrim(
      val pos: FloatArray,
      val norm: FloatArray,
      val uv: FloatArray,
      val tan: FloatArray,
      val indices: IntArray,
      val mat: MaterialInstance,
    )
    val rawPrims = mutableListOf<RawPrim>()

    for (mIdx in 0 until meshes.length()) {
      val meshObj = meshes.getJSONObject(mIdx)
      val prims = meshObj.optJSONArray("primitives") ?: continue
      for (pIdx in 0 until prims.length()) {
        val prim = prims.getJSONObject(pIdx)
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAccIdx = attrs.optInt("POSITION", -1)
        if (posAccIdx < 0) continue
        val positions = readFloatVec(buf, binStart, accessors, bufferViews, posAccIdx, 3) ?: continue
        val vCount = positions.size / 3
        if (vCount <= 0) continue
        val normals = attrs.optInt("NORMAL", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 3) }
          ?: FloatArray(vCount * 3).also { arr -> for (i in 0 until vCount) arr[i * 3 + 1] = 1f }
        val uvs = attrs.optInt("TEXCOORD_0", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 2) }
          ?: FloatArray(vCount * 2)
        val idxAccIdx = prim.optInt("indices", -1)
        val indices = if (idxAccIdx >= 0) {
          readIndices(buf, binStart, accessors, bufferViews, idxAccIdx) ?: IntArray(vCount) { it }
        } else {
          IntArray(vCount) { it }
        }
        if (indices.size < 3) continue
        val tangents = attrs.optInt("TANGENT", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 4) }
          ?: computeTangents(positions, normals, uvs, indices)

        for (v in 0 until vCount) {
          val px = positions[v * 3]; val py = positions[v * 3 + 1]; val pz = positions[v * 3 + 2]
          if (px < minX) minX = px; if (px > maxX) maxX = px
          if (py < minY) minY = py; if (py > maxY) maxY = py
          if (pz < minZ) minZ = pz; if (pz > maxZ) maxZ = pz
        }
        val mat = materialFor(prim.optInt("material", -1))
        rawPrims.add(RawPrim(positions, normals, uvs, tangents, indices, mat))
      }
      if (forcedMaterial != null) break
    }
    if (rawPrims.isEmpty()) return null

    // Auto-normalize cm/mm exports and enforce ground-center pivot (centerX=0, minY=0, centerZ=0).
    val autoScale = if (normalizeUnitsAndPivot) {
      computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, "decor")
    } else {
      val rawSpan = max(maxX - minX, max(maxY - minY, maxZ - minZ))
      if (rawSpan > 14f || rawSpan < 0.08f) computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, "decor") else 1.0f
    }
    val doRecenter = normalizeUnitsAndPivot || autoScale != 1.0f || abs(minY) > 0.04f
    val pivotX = if (doRecenter) (minX + maxX) * 0.5f else 0f
    val pivotY = if (doRecenter) minY else 0f
    val pivotZ = if (doRecenter) (minZ + maxZ) * 0.5f else 0f

    val primsOut = mutableListOf<PrimitiveBuffers>()
    var totalTris = 0
    val q = FloatArray(4)
    for (rp in rawPrims) {
      val vCount = rp.pos.size / 3
      val vBuf = ByteBuffer.allocateDirect(vCount * VERTEX_STRIDE).order(ByteOrder.nativeOrder())
      for (v in 0 until vCount) {
        val px = (rp.pos[v * 3] - pivotX) * autoScale
        val py = (rp.pos[v * 3 + 1] - pivotY) * autoScale
        val pz = (rp.pos[v * 3 + 2] - pivotZ) * autoScale
        packTangentQuaternion(
          nx = rp.norm[v * 3], ny = rp.norm[v * 3 + 1], nz = rp.norm[v * 3 + 2],
          tx = rp.tan[v * 4], ty = rp.tan[v * 4 + 1], tz = rp.tan[v * 4 + 2], tw = rp.tan[v * 4 + 3],
          out = q,
        )
        vBuf.putFloat(px); vBuf.putFloat(py); vBuf.putFloat(pz)
        vBuf.putFloat(q[0]); vBuf.putFloat(q[1]); vBuf.putFloat(q[2]); vBuf.putFloat(q[3])
        vBuf.putFloat(rp.uv[v * 2]); vBuf.putFloat(rp.uv[v * 2 + 1])
      }
      vBuf.flip()

      val vb = VertexBuffer.Builder()
        .bufferCount(1).vertexCount(vCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, VERTEX_STRIDE)
        .build(engine).also { it.setBufferAt(engine, 0, vBuf) }

      val compact = vCount <= 65535
      val iBuf = ByteBuffer.allocateDirect(rp.indices.size * (if (compact) 2 else 4)).order(ByteOrder.nativeOrder())
      if (compact) for (i in rp.indices) iBuf.putShort(i.toShort()) else for (i in rp.indices) iBuf.putInt(i)
      iBuf.flip()
      val ib = IndexBuffer.Builder()
        .indexCount(rp.indices.size)
        .bufferType(if (compact) IndexBuffer.Builder.IndexType.USHORT else IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, iBuf) }

      val tris = rp.indices.size / 3
      totalTris += tris
      primsOut.add(PrimitiveBuffers(vb, ib, rp.mat, tris))
    }

    val outMinX = (minX - pivotX) * autoScale; val outMaxX = (maxX - pivotX) * autoScale
    val outMinY = (minY - pivotY) * autoScale; val outMaxY = (maxY - pivotY) * autoScale
    val outMinZ = (minZ - pivotZ) * autoScale; val outMaxZ = (maxZ - pivotZ) * autoScale
    val box = Box(
      (outMinX + outMaxX) * 0.5f, (outMinY + outMaxY) * 0.5f, (outMinZ + outMaxZ) * 0.5f,
      ((outMaxX - outMinX) * 0.5f).coerceAtLeast(0.10f),
      ((outMaxY - outMinY) * 0.5f).coerceAtLeast(0.10f),
      ((outMaxZ - outMinZ) * 0.5f).coerceAtLeast(0.10f),
    )
    return LodLevel(primsOut, box, totalTris)
  }

  private fun readFloatVec(
    buf: ByteBuffer,
    binStart: Int,
    accessors: JSONArray,
    bufferViews: JSONArray,
    accIdx: Int,
    compCount: Int,
  ): FloatArray? {
    val acc = accessors.optJSONObject(accIdx) ?: return null
    val bvIdx = acc.optInt("bufferView", -1)
    if (bvIdx < 0) return null
    val bv = bufferViews.optJSONObject(bvIdx) ?: return null
    val count = acc.optInt("count", 0)
    val base = binStart + bv.optInt("byteOffset", 0) + acc.optInt("byteOffset", 0)
    val stride = bv.optInt("byteStride", compCount * 4).coerceAtLeast(compCount * 4)
    val out = FloatArray(count * compCount)
    for (i in 0 until count) {
      val off = base + i * stride
      for (c in 0 until compCount) {
        out[i * compCount + c] = buf.getFloat(off + c * 4)
      }
    }
    return out
  }

  private fun readIndices(
    buf: ByteBuffer,
    binStart: Int,
    accessors: JSONArray,
    bufferViews: JSONArray,
    accIdx: Int,
  ): IntArray? {
    val acc = accessors.optJSONObject(accIdx) ?: return null
    val bvIdx = acc.optInt("bufferView", -1)
    if (bvIdx < 0) return null
    val bv = bufferViews.optJSONObject(bvIdx) ?: return null
    val count = acc.optInt("count", 0)
    val compType = acc.optInt("componentType", 5123)
    val compBytes = when (compType) {
      5121 -> 1
      5123 -> 2
      5125 -> 4
      else -> return null
    }
    val base = binStart + bv.optInt("byteOffset", 0) + acc.optInt("byteOffset", 0)
    val stride = bv.optInt("byteStride", compBytes).coerceAtLeast(compBytes)
    val out = IntArray(count)
    for (i in 0 until count) {
      val off = base + i * stride
      out[i] = when (compType) {
        5121 -> buf.get(off).toInt() and 0xFF
        5123 -> buf.getShort(off).toInt() and 0xFFFF
        else -> buf.getInt(off)
      }
    }
    return out
  }

  private fun computeTangents(pos: FloatArray, norm: FloatArray, uv: FloatArray, idx: IntArray): FloatArray {
    val vCount = pos.size / 3
    val tanAccum = FloatArray(vCount * 3)
    var i = 0
    while (i + 2 < idx.size) {
      val i0 = idx[i]; val i1 = idx[i + 1]; val i2 = idx[i + 2]
      i += 3
      val dx1 = pos[i1 * 3] - pos[i0 * 3]; val dy1 = pos[i1 * 3 + 1] - pos[i0 * 3 + 1]; val dz1 = pos[i1 * 3 + 2] - pos[i0 * 3 + 2]
      val dx2 = pos[i2 * 3] - pos[i0 * 3]; val dy2 = pos[i2 * 3 + 1] - pos[i0 * 3 + 1]; val dz2 = pos[i2 * 3 + 2] - pos[i0 * 3 + 2]
      val du1 = uv[i1 * 2] - uv[i0 * 2]; val dv1 = uv[i1 * 2 + 1] - uv[i0 * 2 + 1]
      val du2 = uv[i2 * 2] - uv[i0 * 2]; val dv2 = uv[i2 * 2 + 1] - uv[i0 * 2 + 1]
      val det = du1 * dv2 - du2 * dv1
      if (abs(det) < 1e-8f) continue
      val inv = 1f / det
      val tx = (dx1 * dv2 - dx2 * dv1) * inv
      val ty = (dy1 * dv2 - dy2 * dv1) * inv
      val tz = (dz1 * dv2 - dz2 * dv1) * inv
      for (vi in intArrayOf(i0, i1, i2)) {
        tanAccum[vi * 3] += tx; tanAccum[vi * 3 + 1] += ty; tanAccum[vi * 3 + 2] += tz
      }
    }
    val out = FloatArray(vCount * 4)
    for (v in 0 until vCount) {
      val nx = norm[v * 3]; val ny = norm[v * 3 + 1]; val nz = norm[v * 3 + 2]
      var tx = tanAccum[v * 3]; var ty = tanAccum[v * 3 + 1]; var tz = tanAccum[v * 3 + 2]
      val dotNT = nx * tx + ny * ty + nz * tz
      tx -= nx * dotNT; ty -= ny * dotNT; tz -= nz * dotNT
      val len = sqrt(tx * tx + ty * ty + tz * tz)
      if (len > 1e-5f) {
        out[v * 4] = tx / len; out[v * 4 + 1] = ty / len; out[v * 4 + 2] = tz / len; out[v * 4 + 3] = 1f
      } else {
        val ax = if (abs(nz) < 0.9f) 0f else 1f
        val az = if (abs(nz) < 0.9f) 1f else 0f
        val fx = ny * az - nz * 0f
        val fy = nz * ax - nx * az
        val fz = nx * 0f - ny * ax
        val flen = sqrt(fx * fx + fy * fy + fz * fz).coerceAtLeast(1e-5f)
        out[v * 4] = fx / flen; out[v * 4 + 1] = fy / flen; out[v * 4 + 2] = fz / flen; out[v * 4 + 3] = 1f
      }
    }
    return out
  }

  private fun packTangentQuaternion(
    nx: Float, ny: Float, nz: Float,
    tx: Float, ty: Float, tz: Float, tw: Float,
    out: FloatArray,
  ) {
    val nLen = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
    val n0 = nx / nLen; val n1 = ny / nLen; val n2 = nz / nLen
    val dot = n0 * tx + n1 * ty + n2 * tz
    var t0 = tx - n0 * dot; var t1 = ty - n1 * dot; var t2 = tz - n2 * dot
    val tLen = sqrt(t0 * t0 + t1 * t1 + t2 * t2)
    if (tLen < 1e-5f) {
      val w = sqrt(((1f + n2) * 0.5f).coerceAtLeast(0f))
      out[0] = if (w < 1e-4f) 1f else -n1 / (2f * w)
      out[1] = if (w < 1e-4f) 0f else n0 / (2f * w)
      out[2] = 0f
      out[3] = w
      return
    }
    t0 /= tLen; t1 /= tLen; t2 /= tLen
    val sign = if (tw < 0f) -1f else 1f
    val b0 = (n1 * t2 - n2 * t1) * sign
    val b1 = (n2 * t0 - n0 * t2) * sign
    val b2 = (n0 * t1 - n1 * t0) * sign
    val m00 = t0; val m01 = b0; val m02 = n0
    val m10 = t1; val m11 = b1; val m12 = n1
    val m20 = t2; val m21 = b2; val m22 = n2
    val trace = m00 + m11 + m22
    var qx: Float; var qy: Float; var qz: Float; var qw: Float
    if (trace > 0f) {
      val s = sqrt(trace + 1f) * 2f
      qw = 0.25f * s
      qx = (m21 - m12) / s
      qy = (m02 - m20) / s
      qz = (m10 - m01) / s
    } else if (m00 > m11 && m00 > m22) {
      val s = sqrt(1f + m00 - m11 - m22) * 2f
      qw = (m21 - m12) / s
      qx = 0.25f * s
      qy = (m01 + m10) / s
      qz = (m02 + m20) / s
    } else if (m11 > m22) {
      val s = sqrt(1f + m11 - m00 - m22) * 2f
      qw = (m02 - m20) / s
      qx = (m01 + m10) / s
      qy = 0.25f * s
      qz = (m12 + m21) / s
    } else {
      val s = sqrt(1f + m22 - m00 - m11) * 2f
      qw = (m10 - m01) / s
      qx = (m02 + m20) / s
      qy = (m12 + m21) / s
      qz = 0.25f * s
    }
    if (qw < 0f) {
      qx = -qx; qy = -qy; qz = -qz; qw = -qw
    }
    val qLen = sqrt(qx * qx + qy * qy + qz * qz + qw * qw).coerceAtLeast(1e-5f)
    out[0] = qx / qLen; out[1] = qy / qLen; out[2] = qz / qLen; out[3] = qw / qLen
  }

  private fun sha1Short(tag: String, size: Int): String {
    val md = MessageDigest.getInstance("SHA-1")
    md.update(tag.toByteArray())
    md.update(size.toString().toByteArray())
    return md.digest().take(8).joinToString("") { "%02x".format(it) }
  }

  private fun destroyPrototype(proto: AssetPrototype) {
    for (lod in proto.lods) {
      for (p in lod.primitives) {
        engine.destroyVertexBuffer(p.vb)
        engine.destroyIndexBuffer(p.ib)
      }
    }
    proto.ownedMaterials.forEach(engine::destroyMaterialInstance)
    proto.ownedTextures.forEach(engine::destroyTexture)
  }

  fun destroy() {
    for (proto in prototypes.values) destroyPrototype(proto)
    prototypes.clear()
    uniquePrototypesStat = 0
    defaultWhiteTex?.let(engine::destroyTexture); defaultWhiteTex = null
    defaultNormalTex?.let(engine::destroyTexture); defaultNormalTex = null
    defaultOrmTex?.let(engine::destroyTexture); defaultOrmTex = null
    sharedPbrMat?.let(engine::destroyMaterial); sharedPbrMat = null
  }
}
