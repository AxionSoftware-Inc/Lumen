# Android renderer source ownership

The Kotlin package intentionally remains `com.example.viewer_flutter` while files are grouped by responsibility. Kotlin source discovery is recursive, so this is a source-layout refactor only and does not change runtime symbols.

- `MainActivity.kt` — Flutter host/composition entrypoint.
- `importer/` — Native Android file-import picker.
- `renderer/binary/` — GLB binary packer and matrix math.
- `renderer/city/` — Procedural background city meshes and shaders.
- `renderer/contracts/` — Shared renderer layer constants and camera pose contracts.
- `renderer/environment/` — Ground detection, entourage, foliage, grass, wind, and planar water reflections.
- `renderer/export/` — Studio photo capture and MP4 video export pipeline.
- `renderer/geometry/` — Textured glTF loading, floor slicing, interior streaming, and HLOD controllers.
- `renderer/library/` — Spatial asset library split into:
  - `AssetLibraryModels.kt` — catalog, prototype, placement, and render-stat models.
  - `AssetCatalogRepository.kt` — bundled and user-imported asset catalog management.
  - `AssetPlacementStore.kt` — per-scene SharedPreferences placement persistence.
  - `AssetPrototypeLoader.kt` — GLB / `.lumenasset` parsing, ETC2 `.ltex` texture caching, procedural unique prototypes, and LRU eviction.
  - `AssetRenderSystem.kt` — Filament renderable entities, frustum/angular culling, LOD switching, and draw-call / shadow budgets.
  - `SelectionOverlay.kt` — ground selection ring renderable.
  - `VisualizationAssetLibrary.kt` — thin coordinator tying the modules together.
- `renderer/lighting/` — Sun, sky, IBL, GI, fog, building lights, and lighting director.
- `renderer/materials/` — Material cache, ETC2 compressor, presets, auto-facade/interior, optics, and clay override.
- `renderer/optimizer/` — Auto-optimizer, mesh/texture optimization, instancing, and streaming splitters.
- `renderer/postprocess/` — Color grading and post-processing setup.
- `renderer/shadows/` — Shadow cache, proxy optimizer, caster LOD policy, and shadow module.
- `renderer/sky/` — Procedural sky shader prewarming and rendering.
- `renderer/viewport/` — Viewport composition root and focused collaborators:
  - `VisualizationSampleView.kt` — composition root wiring Filament, collaborators, and bridges.
  - `SceneLifecycle.kt` — shader prewarm, package materialization, auto-optimization, and scene initialization/loading steps.
  - `ViewportFrameScheduler.kt` — Choreographer scheduling, dynamic resolution, TAA reset, settle timers, refresh-rate sync, and perf tracking.
  - `ModelTransformStore.kt` — root model offset/rotation clamping and persistence.
  - `SceneEnvironmentCoordinator.kt` — unified environment, skybox fallback, background city, wind, and planar water reflection lifecycle.
  - `LightingChannelBridge.kt` — `lumen/visualization_lighting`.
  - `MaterialChannelBridge.kt` — `lumen/visualization_materials/$viewId`.
  - `NavigationChannelBridge.kt` — `lumen/visualization_navigation/$viewId`.
  - `LibraryChannelBridge.kt` — `lumen/visualization_library/$viewId`.
  - `VisualizationChannelBridge.kt` — thin coordinator combining the four channel bridges.
  - `VisualizationCameraRig.kt`, `VisualizationCameraMotion.kt`, `VisualizationOrbitController.kt`, `ViewportControlModule.kt`, `VisualizationViewportTouchController.kt`, `VisualizationTeleportMarker.kt`, `ViewportPerfTracker.kt`.

New renderer responsibilities must go into the narrowest owner directory rather than growing `VisualizationSampleView` or `VisualizationAssetLibrary`.
