package com.example.viewer_flutter.renderer.library

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipFile
import kotlin.math.max

/**
 * Owns bundled and user-imported library catalog metadata and on-disk asset files.
 */
internal class AssetCatalogRepository(
  private val context: Context,
) {
  companion object {
    private const val TAG = "LumenSample"
  }

  private val userDir = File(context.filesDir, "lumen_user_assets").apply { mkdirs() }
  private val userPreviewsDir = File(userDir, "previews").apply { mkdirs() }
  private val userCatalogFile = File(userDir, "user_catalog.json")
  private val catalogEntries = linkedMapOf<String, CatalogEntry>()

  fun loadCatalogMetadata() {
    catalogEntries.clear()
    runCatching {
      context.assets.open("flutter_assets/assets/library/catalog.json").bufferedReader(Charsets.UTF_8).use { reader ->
        val root = JSONObject(reader.readText())
        val arr = root.optJSONArray("assets") ?: JSONArray()
        for (i in 0 until arr.length()) {
          parseCatalogItem(arr.getJSONObject(i), isUser = false)?.let { catalogEntries[it.id] = it }
        }
      }
    }.onFailure {
      Log.w(TAG, "No bundled asset catalog loaded", it)
    }
    if (userCatalogFile.isFile) {
      runCatching {
        val root = JSONObject(userCatalogFile.readText(Charsets.UTF_8))
        val arr = root.optJSONArray("assets") ?: JSONArray()
        for (i in 0 until arr.length()) {
          parseCatalogItem(arr.getJSONObject(i), isUser = true)?.let {
            if (File(it.assetPath).isFile) catalogEntries[it.id] = it
          }
        }
      }.onFailure {
        Log.w(TAG, "Failed reading user asset catalog", it)
      }
    }
  }

  fun get(assetId: String): CatalogEntry? = catalogEntries[assetId]

  fun contains(assetId: String): Boolean = catalogEntries.containsKey(assetId)

  fun all(): Collection<CatalogEntry> = catalogEntries.values

  fun updateEntry(entry: CatalogEntry) {
    catalogEntries[entry.id] = entry
  }

  fun importUserAsset(
    sourcePath: String,
    titleOverride: String?,
    categoryOverride: String?,
    inspectGlbMeta: (ByteArray, String) -> ParsedGlbMeta?,
  ): CatalogEntry? {
    val src = File(sourcePath)
    if (!src.isFile || src.length() < 64L) return null
    val ext = src.extension.lowercase()
    if (ext != "lumenasset" && ext != "glb") return null

    val baseRaw = src.nameWithoutExtension.replace(Regex("[^A-Za-z0-9_]+"), "_").trim('_').ifEmpty { "asset" }
    val id = "usr_${baseRaw}_${System.currentTimeMillis() % 100000}"
    val dst = File(userDir, "$id.$ext")
    src.copyTo(dst, overwrite = true)

    var title = titleOverride?.trim().takeUnless { it.isNullOrEmpty() } ?: src.nameWithoutExtension
    var category = categoryOverride?.trim().takeUnless { it.isNullOrEmpty() } ?: "decor"
    var previewPath = ""
    var dims = floatArrayOf(1f, 1f, 1f)
    var sourceTris = 0
    var trisLod0 = 0
    var trisLod1 = 0
    var trisLod2 = 0

    if (ext == "glb") {
      runCatching {
        val raw = dst.readBytes()
        inspectGlbMeta(raw, category)?.let { meta ->
          dims = floatArrayOf(meta.dimW, meta.dimH, meta.dimD)
          sourceTris = meta.tris
          trisLod0 = meta.tris
          trisLod1 = meta.tris
          trisLod2 = meta.tris
        }
      }
    }

    if (ext == "lumenasset") {
      runCatching {
        ZipFile(dst).use { zip ->
          zip.getEntry("manifest.json")?.let { me ->
            val manifest = JSONObject(zip.getInputStream(me).bufferedReader(Charsets.UTF_8).use { it.readText() })
            if (titleOverride.isNullOrBlank()) title = manifest.optString("title", title)
            if (categoryOverride.isNullOrBlank()) category = manifest.optString("category", category)
            manifest.optJSONArray("dimensions")?.let { d ->
              dims = floatArrayOf(d.optDouble(0, 1.0).toFloat(), d.optDouble(1, 1.0).toFloat(), d.optDouble(2, 1.0).toFloat())
            }
            sourceTris = manifest.optInt("sourceTris", 0)
            trisLod0 = manifest.optInt("trisLod0", 0)
            trisLod1 = manifest.optInt("trisLod1", 0)
            trisLod2 = manifest.optInt("trisLod2", 0)
          }
          zip.getEntry("preview.png")?.let { pe ->
            val pOut = File(userPreviewsDir, "$id.png")
            zip.getInputStream(pe).use { input -> FileOutputStream(pOut).use { output -> input.copyTo(output) } }
            previewPath = pOut.absolutePath
          }
        }
      }
    }

    val entry = CatalogEntry(
      id = id,
      title = title,
      category = category,
      assetPath = dst.absolutePath,
      previewPath = previewPath,
      isUserAsset = true,
      dimW = dims[0],
      dimH = dims[1],
      dimD = dims[2],
      sourceTris = sourceTris,
      trisLod0 = trisLod0,
      trisLod1 = trisLod1,
      trisLod2 = trisLod2,
      sizeKb = max(1, (dst.length() / 1024L).toInt()),
    )
    catalogEntries[id] = entry
    saveUserCatalog()
    return entry
  }

  fun deleteUserAsset(assetId: String): Boolean {
    val entry = catalogEntries[assetId] ?: return false
    if (!entry.isUserAsset) return false
    catalogEntries.remove(assetId)
    runCatching { File(entry.assetPath).delete() }
    if (entry.previewPath.isNotEmpty()) runCatching { File(entry.previewPath).delete() }
    saveUserCatalog()
    return true
  }

  private fun parseCatalogItem(obj: JSONObject, isUser: Boolean): CatalogEntry? {
    val id = obj.optString("id").trim()
    val assetPath = obj.optString("assetPath").trim()
    if (id.isEmpty() || assetPath.isEmpty()) return null
    val dims = obj.optJSONArray("dimensions")
    return CatalogEntry(
      id = id,
      title = obj.optString("title", id),
      category = obj.optString("category", "decor"),
      assetPath = assetPath,
      previewPath = obj.optString("previewPath", ""),
      isUserAsset = isUser,
      dimW = (dims?.optDouble(0, 1.0) ?: 1.0).toFloat(),
      dimH = (dims?.optDouble(1, 1.0) ?: 1.0).toFloat(),
      dimD = (dims?.optDouble(2, 1.0) ?: 1.0).toFloat(),
      sourceTris = obj.optInt("sourceTris", obj.optInt("trisLod0", 0)),
      trisLod0 = obj.optInt("trisLod0", 0),
      trisLod1 = obj.optInt("trisLod1", 0),
      trisLod2 = obj.optInt("trisLod2", 0),
      sizeKb = obj.optInt("sizeKb", 0),
    )
  }

  private fun saveUserCatalog() {
    val arr = JSONArray()
    for (entry in catalogEntries.values) {
      if (!entry.isUserAsset) continue
      arr.put(
        JSONObject()
          .put("id", entry.id)
          .put("title", entry.title)
          .put("category", entry.category)
          .put("assetPath", entry.assetPath)
          .put("previewPath", entry.previewPath)
          .put("dimensions", JSONArray().put(entry.dimW).put(entry.dimH).put(entry.dimD))
          .put("sourceTris", entry.sourceTris)
          .put("trisLod0", entry.trisLod0)
          .put("trisLod1", entry.trisLod1)
          .put("trisLod2", entry.trisLod2)
          .put("sizeKb", entry.sizeKb),
      )
    }
    userCatalogFile.writeText(JSONObject().put("assets", arr).toString(2), Charsets.UTF_8)
  }
}
