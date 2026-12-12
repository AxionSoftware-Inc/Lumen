package com.example.viewer_flutter

import java.io.File
import java.io.OutputStreamWriter
import android.app.Activity
import android.content.Intent
import android.content.pm.ActivityInfo
import android.os.Bundle
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformViewRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
  private data class PendingExport(
    val result: MethodChannel.Result,
    val textContents: String? = null,
    val binaryContents: ByteArray? = null,
  )

  companion object {
    private const val FILE_EXPORT_REQUEST_CODE = 4801
  }

  @Volatile
  private var nativeEngineError: String? = null
  private val nativeEngineReady = CountDownLatch(1)
  private var pendingExport: PendingExport? = null

  override fun onCreate(savedInstanceState: Bundle?) {
    // Strictly lock orientation to landscape (horizontal) mode across all Android tablets and versions
    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
    // A BIM session is an active authoring session. Keep the tablet awake
    // while this activity is visible so long IFC loads and inspections do
    // not get interrupted by the system's screen timeout.
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    enableHighRefreshRate()
    super.onCreate(savedInstanceState)
    // The native library can be expensive to initialize on a tablet. Never
    // block Flutter's first frame on System.loadLibrary: the start screen
    // must remain usable while the engine is being prepared in the background.
    startNativeEngineLoad()
    RenderSceneFilamentHostView.prewarm()
    NativeRendererBenchmarkHarness.handleIntent(this, intent)
  }

  override fun onResume() {
    super.onResume()
    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
    enableHighRefreshRate()
  }

  private fun enableHighRefreshRate() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
      try {
        val window = this.window ?: return
        val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
          this.display
        } else {
          @Suppress("DEPRECATION")
          window.windowManager?.defaultDisplay
        }
        val modes = display?.supportedModes
        val highestMode = modes?.maxByOrNull { it.refreshRate }
        if (highestMode != null && highestMode.refreshRate >= 90.0f) {
          val layoutParams = window.attributes
          layoutParams.preferredDisplayModeId = highestMode.modeId
          layoutParams.preferredRefreshRate = highestMode.refreshRate
          window.attributes = layoutParams
        }
      } catch (_: Throwable) {
        // Fallback silently if vendor ROM denies display mode updates
      }
    }
  }

  private fun startNativeEngineLoad() {
    Thread({
      try {
        // Android's classloader resolves the ABI-specific packaged library;
        // relying on a bare dlopen name from Dart is device-dependent.
        System.loadLibrary("tbe_capi")
      } catch (error: UnsatisfiedLinkError) {
        nativeEngineError = error.message ?: error.javaClass.simpleName
      } finally {
        nativeEngineReady.countDown()
      }
    }, "tbe-native-load").start()
  }

  override fun onNewIntent(intent: android.content.Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    NativeRendererBenchmarkHarness.handleIntent(this, intent)
    val ifcPath = intent.getStringExtra("ifc_path")
    val template = intent.getStringExtra("initial_template")
    val createBlank = intent.getBooleanExtra("create_blank", false)
    val selectKind = intent.getStringExtra("select_kind")
    val openMaterials = intent.getBooleanExtra("open_materials", false)
    val openRender = intent.getBooleanExtra("open_render", false)
    flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
      MethodChannel(messenger, "tbe/app_launch").invokeMethod(
        "onNewIntentArgs",
        mapOf(
          "ifc_path" to ifcPath,
          "template" to template,
          "create_blank" to createBlank,
          "select_kind" to selectKind,
          "open_materials" to openMaterials,
          "open_render" to openRender
        )
      )
    }
    intent.removeExtra("ifc_path")
    intent.removeExtra("initial_template")
    intent.removeExtra("create_blank")
    intent.removeExtra("select_kind")
    intent.removeExtra("open_materials")
    intent.removeExtra("open_render")
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val registry: PlatformViewRegistry = flutterEngine.platformViewsController.registry
    registry.registerViewFactory(
      "lumen/visualization_sample",
      VisualizationSampleFactory(flutterEngine.dartExecutor.binaryMessenger),
    )

    // IMPORTANT — viewport stability ownership.
    //
    // Keep the stability factory here until its two invariants have been moved
    // into RenderSceneFilamentHostView itself:
    //   1) every cullable renderable/batch AABB contains every uploaded vertex
    //      in the SAME coordinate space and is transformed exactly once;
    //   2) extreme orbit zoom adapts the near plane instead of putting the
    //      orbit target on the fixed 0.12 m near plane.
    //
    // Do NOT replace this with RenderScenePlatformViewFactory merely because a
    // camera-collision or SurfaceView experiment appears to help one model.
    // The real shimmer reproduced in both 2D and 3D and even at distance, so
    // camera-vs-wall contact was not the root cause. The SurfaceView/swapchain
    // churn experiment was also reverted after it produced no improvement.
    // See docs/viewport_stability_postmortem.md before changing this boundary.
    registry.registerViewFactory(
      RenderScenePlatformViewFactory.BRIDGE_VIEW_TYPE,
      RenderSceneViewportStabilityGuardFactory(flutterEngine.dartExecutor.binaryMessenger)
    )
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tbe/app_launch")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "getLaunchArgs" -> {
            val ifcPath = intent?.getStringExtra("ifc_path")
            val template = intent?.getStringExtra("initial_template")
            val createBlank = intent?.getBooleanExtra("create_blank", false) ?: false
            val selectKind = intent?.getStringExtra("select_kind")
            val openMaterials = intent?.getBooleanExtra("open_materials", false) ?: false
            val openRender = intent?.getBooleanExtra("open_render", false) ?: false
            intent?.removeExtra("ifc_path")
            intent?.removeExtra("initial_template")
            intent?.removeExtra("create_blank")
            intent?.removeExtra("select_kind")
            intent?.removeExtra("open_materials")
            intent?.removeExtra("open_render")
            result.success(
              mapOf(
                "ifc_path" to ifcPath,
                "template" to template,
                "create_blank" to createBlank,
                "select_kind" to selectKind,
                "open_materials" to openMaterials,
                "open_render" to openRender
              )
            )
          }
          else -> result.notImplemented()
        }
      }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tbe/app_storage")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "getProjectDirectory" -> {
            val directory = File(filesDir, "projects")
            if (!directory.exists() && !directory.mkdirs()) {
              result.error("storage_unavailable", "Could not create project storage", null)
            } else {
              result.success(directory.absolutePath)
            }
          }
          else -> result.notImplemented()
        }
      }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tbe/file_export")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "saveTextFile" -> beginTextFileExport(call.arguments, result)
          "saveBinaryFile" -> beginBinaryFileExport(call.arguments, result)
          else -> result.notImplemented()
        }
      }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tbe/native_engine")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "getLibraryInfo" -> Thread({
              val completed = try {
                nativeEngineReady.await(30, TimeUnit.SECONDS)
              } catch (_: InterruptedException) {
                false
              }
              val error = nativeEngineError
                ?: if (!completed) "Native engine load timed out" else null
              runOnUiThread {
                result.success(
                  mapOf(
                    "path" to File(applicationInfo.nativeLibraryDir, "libtbe_capi.so").absolutePath,
                    "loaded" to (completed && error == null),
                    "error" to error,
                  )
                )
              }
          }, "tbe-native-info").start()
          else -> result.notImplemented()
        }
      }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumen/visualization_models")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "listExternalModels" -> {
            val dir = getExternalFilesDir("models")
            val files = dir?.listFiles { file ->
              file.isFile && file.name.endsWith(".glb", ignoreCase = true)
            }?.sortedBy { it.name.lowercase() }?.map { file ->
              mapOf(
                "name" to file.name,
                "path" to file.absolutePath,
                "sizeBytes" to file.length(),
              )
            } ?: emptyList()
            result.success(files)
          }
          else -> result.notImplemented()
        }
      }
  }

  private fun beginTextFileExport(arguments: Any?, result: MethodChannel.Result) {
    if (pendingExport != null) {
      result.error("export_busy", "Another file export is already in progress", null)
      return
    }
    val values = arguments as? Map<*, *>
    val fileName = values?.get("fileName") as? String
    val mimeType = values?.get("mimeType") as? String ?: "text/plain"
    val contents = values?.get("contents") as? String
    if (fileName.isNullOrBlank() || contents == null) {
      result.error("invalid_export", "A file name and text contents are required", null)
      return
    }

    pendingExport = PendingExport(result, textContents = contents)
    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
      addCategory(Intent.CATEGORY_OPENABLE)
      type = mimeType
      putExtra(Intent.EXTRA_TITLE, fileName)
    }
    try {
      startActivityForResult(intent, FILE_EXPORT_REQUEST_CODE)
    } catch (error: Exception) {
      pendingExport = null
      result.error("export_unavailable", error.message, null)
    }
  }

  private fun beginBinaryFileExport(arguments: Any?, result: MethodChannel.Result) {
    if (pendingExport != null) {
      result.error("export_busy", "Another file export is already in progress", null)
      return
    }
    val values = arguments as? Map<*, *>
    val fileName = values?.get("fileName") as? String
    val mimeType = values?.get("mimeType") as? String ?: "image/png"
    val bytes = values?.get("bytes") as? ByteArray
    if (fileName.isNullOrBlank() || bytes == null) {
      result.error("invalid_export", "A file name and binary bytes are required", null)
      return
    }

    pendingExport = PendingExport(result, binaryContents = bytes)
    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
      addCategory(Intent.CATEGORY_OPENABLE)
      type = mimeType
      putExtra(Intent.EXTRA_TITLE, fileName)
    }
    try {
      startActivityForResult(intent, FILE_EXPORT_REQUEST_CODE)
    } catch (error: Exception) {
      pendingExport = null
      result.error("export_unavailable", error.message, null)
    }
  }

  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    if (requestCode == FILE_EXPORT_REQUEST_CODE) {
      val pending = pendingExport
      pendingExport = null
      if (pending != null) {
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
          pending.result.success(null)
        } else {
          try {
            val uri = data.data!!
            contentResolver.openOutputStream(uri)?.use { output ->
              if (pending.binaryContents != null) {
                output.write(pending.binaryContents)
              } else if (pending.textContents != null) {
                OutputStreamWriter(output, Charsets.UTF_8).use { writer ->
                  writer.write(pending.textContents)
                }
              }
            } ?: throw IllegalStateException("Could not open the selected file")
            pending.result.success(uri.toString())
          } catch (error: Exception) {
            pending.result.error("export_failed", error.message, null)
          }
        }
      }
    }
    super.onActivityResult(requestCode, resultCode, data)
  }
}
