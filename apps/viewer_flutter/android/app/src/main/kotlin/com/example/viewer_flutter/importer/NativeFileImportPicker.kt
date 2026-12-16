package com.example.viewer_flutter.importer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Streams single or multi-selected SAF document URIs into app cache storage
 * without passing huge byte arrays over MethodChannel or applying restrictive
 * Android MIME filters that hide 3D/CAD extensions.
 */
internal class NativeFileImportPicker(
  private val activity: Activity,
) {
  companion object {
    const val PICK_MODEL_REQUEST_CODE = 4802
    private const val STREAM_BUFFER_SIZE = 64 * 1024
  }

  private val executor: ExecutorService = Executors.newSingleThreadExecutor()
  private var pendingResult: MethodChannel.Result? = null

  fun pickModelFiles(result: MethodChannel.Result) {
    if (pendingResult != null) {
      result.error("pick_busy", "Another file selection is already in progress", null)
      return
    }
    pendingResult = result
    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
      addCategory(Intent.CATEGORY_OPENABLE)
      type = "*/*"
      putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
    }
    try {
      activity.startActivityForResult(intent, PICK_MODEL_REQUEST_CODE)
    } catch (error: Exception) {
      pendingResult = null
      result.error("pick_unavailable", error.message, null)
    }
  }

  fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
    if (requestCode != PICK_MODEL_REQUEST_CODE) return false
    val result = pendingResult
    pendingResult = null
    if (result == null) return true

    if (resultCode != Activity.RESULT_OK || data == null) {
      result.success(null)
      return true
    }

    val uris = collectUris(data)
    if (uris.isEmpty()) {
      result.success(null)
      return true
    }

    executor.execute {
      val stagingRoot = File(activity.cacheDir, "lumen_import")
      val stagingDir = File(stagingRoot, UUID.randomUUID().toString())
      try {
        if (!stagingDir.exists() && !stagingDir.mkdirs()) {
          throw IllegalStateException("Could not create import staging directory")
        }
        val usedNames = HashSet<String>()
        val copiedFiles = ArrayList<Map<String, Any?>>(uris.size)
        val buffer = ByteArray(STREAM_BUFFER_SIZE)

        for ((index, uri) in uris.withIndex()) {
          val rawName = resolveDisplayName(uri, index)
          val uniqueName = makeUniqueFileName(rawName, usedNames)
          val target = File(stagingDir, uniqueName)

          activity.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { output ->
              while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                output.write(buffer, 0, read)
              }
              output.fd.sync()
            }
          } ?: throw IllegalStateException("Could not open selected file: $uniqueName")

          copiedFiles.add(
            mapOf(
              "name" to uniqueName,
              "path" to target.absolutePath,
              "sizeBytes" to target.length(),
              "mimeType" to activity.contentResolver.getType(uri),
            ),
          )
        }

        activity.runOnUiThread {
          result.success(
            mapOf(
              "stagingDir" to stagingDir.absolutePath,
              "files" to copiedFiles,
            ),
          )
        }
      } catch (error: Exception) {
        stagingDir.deleteRecursively()
        activity.runOnUiThread {
          result.error(
            "pick_failed",
            error.message ?: "Tanlangan faylni o‘qib bo‘lmadi.",
            null,
          )
        }
      }
    }
    return true
  }

  fun clearStagingDir(path: String?) {
    if (path.isNullOrBlank()) return
    try {
      val stagingRoot = File(activity.cacheDir, "lumen_import").canonicalFile
      val target = File(path).canonicalFile
      if (target.path.startsWith(stagingRoot.path + File.separator)) {
        target.deleteRecursively()
      }
    } catch (_: Exception) {
      // Best-effort cleanup only.
    }
  }

  fun dispose() {
    executor.shutdownNow()
  }

  private fun collectUris(data: Intent): List<Uri> {
    val result = ArrayList<Uri>()
    val seen = HashSet<String>()
    val clipData = data.clipData
    if (clipData != null && clipData.itemCount > 0) {
      for (i in 0 until clipData.itemCount) {
        val uri = clipData.getItemAt(i)?.uri ?: continue
        if (seen.add(uri.toString())) {
          result.add(uri)
        }
      }
    }
    val single = data.data
    if (single != null && seen.add(single.toString())) {
      result.add(single)
    }
    return result
  }

  private fun resolveDisplayName(uri: Uri, index: Int): String {
    var displayName: String? = null
    try {
      activity.contentResolver.query(
        uri,
        arrayOf(OpenableColumns.DISPLAY_NAME),
        null,
        null,
        null,
      )?.use { cursor ->
        if (cursor.moveToFirst()) {
          val col = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
          if (col >= 0 && !cursor.isNull(col)) {
            displayName = cursor.getString(col)
          }
        }
      }
    } catch (_: Exception) {
      // Fall back to URI segment below.
    }

    val raw = displayName?.takeIf { it.isNotBlank() }
      ?: uri.lastPathSegment?.substringAfterLast('/')?.substringAfterLast(':')
      ?: "model_${index + 1}"

    return sanitizeFileName(raw, fallback = "model_${index + 1}")
  }

  private fun sanitizeFileName(raw: String, fallback: String): String {
    val leaf = raw.substringAfterLast('/').substringAfterLast('\\').trim()
    val cleaned = leaf
      .replace("..", "_")
      .replace(Regex("""[\\/:*?"<>|\u0000-\u001F]"""), "_")
      .trim()
    if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") {
      return fallback
    }
    return cleaned
  }

  private fun makeUniqueFileName(name: String, usedLowerNames: MutableSet<String>): String {
    if (usedLowerNames.add(name.lowercase())) return name
    val dot = name.lastIndexOf('.')
    val stem = if (dot > 0) name.substring(0, dot) else name
    val ext = if (dot > 0) name.substring(dot) else ""
    var counter = 2
    while (true) {
      val candidate = "${stem}_$counter$ext"
      if (usedLowerNames.add(candidate.lowercase())) {
        return candidate
      }
      counter++
    }
  }
}
