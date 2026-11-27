add_library(tbe_api
    src/EngineApi.cpp
    src/EngineApiMutations.cpp
    src/EngineApiQueries.cpp
    src/EngineApiRenderScene.cpp
    src/EngineApiRenderSceneBinary.cpp
    src/EngineApiRenderSceneJson.cpp
    src/EngineApiRenderSceneSection.cpp
    src/EngineApiRenderSceneViews.cpp
    src/EngineApiSchedules.cpp
    src/EngineApiTemplates.cpp
    src/EngineApiTemplatesHouse.cpp
    src/EngineApiTemplatesResidential.cpp
    src/EngineApiTemplatesShowcase.cpp
    src/TemplateRegistry.cpp
    src/RuntimeSceneCache.cpp
    src/RuntimeSceneCacheIO.cpp
    src/RuntimeSceneCacheRefinement.cpp
)

set_target_properties(tbe_api PROPERTIES POSITION_INDEPENDENT_CODE ON)

target_include_directories(tbe_api
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_features(tbe_api PUBLIC cxx_std_20)
target_link_libraries(tbe_api PRIVATE tbe_core)

add_library(tbe_capi
    src/EngineCApi.cpp
    src/EngineCApiElements.cpp
    src/EngineCApiMutations.cpp
    src/EngineCApiQueries.cpp
)

set_target_properties(tbe_capi PROPERTIES POSITION_INDEPENDENT_CODE ON)

target_include_directories(tbe_capi
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_features(tbe_capi PUBLIC cxx_std_20)
target_link_libraries(tbe_capi PUBLIC tbe_api)

set(TBE_CAPI_SHARED_SOURCES
    src/EngineCApi.cpp
    src/EngineCApiElements.cpp
    src/EngineCApiMutations.cpp
    src/EngineCApiQueries.cpp
)

# Android's Filament view consumes the compiled runtime cache through JNI
# direct buffers. Keep the desktop C ABI free of JNI dependencies.
if(ANDROID)
    # LARGE-SCENE CONTRACT: Android maps `.bimcache` read-only and hands
    # chunk-local views to Filament. Do not switch this back to the legacy
    # heap-loading bridge: doing so makes the entire campus geometry resident
    # in native RAM before camera-driven streaming can make a decision.
    list(APPEND TBE_CAPI_SHARED_SOURCES
        src/AndroidBimCacheMmapJni.cpp
        src/AndroidBimGeometryJni.cpp
    )
endif()

add_library(tbe_capi_shared SHARED ${TBE_CAPI_SHARED_SOURCES})

set_target_properties(tbe_capi_shared PROPERTIES
    OUTPUT_NAME tbe_capi
    POSITION_INDEPENDENT_CODE ON
)

if(WIN32)
    # The Flutter desktop/integration test loader opens the shared C ABI
    # directly. Export the C entry points from the MSVC DLL just as ELF and
    # Mach-O toolchains do by default for this target.
    set_target_properties(tbe_capi_shared PROPERTIES
        WINDOWS_EXPORT_ALL_SYMBOLS ON
    )
endif()

target_include_directories(tbe_capi_shared
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/../core/include"
)

target_compile_features(tbe_capi_shared PUBLIC cxx_std_20)
target_link_libraries(tbe_capi_shared PUBLIC tbe_api)

if(ANDROID)
    target_link_libraries(tbe_api PRIVATE log)
    target_link_libraries(tbe_capi_shared PRIVATE log)
endif()

if(MSVC)
    target_compile_options(tbe_api PRIVATE /W4)
    target_compile_options(tbe_capi PRIVATE /W4)
    target_compile_options(tbe_capi_shared PRIVATE /W4)
else()
    target_compile_options(tbe_api PRIVATE -Wall -Wextra -Wpedantic)
    target_compile_options(tbe_capi PRIVATE -Wall -Wextra -Wpedantic)
    target_compile_options(tbe_capi_shared PRIVATE -Wall -Wextra -Wpedantic)
endif()
