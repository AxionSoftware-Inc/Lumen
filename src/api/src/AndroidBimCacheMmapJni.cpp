#include "RuntimeSceneCache.hpp"
#include "tbe/core/Project.hpp"

#include <jni.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <limits>
#include <memory>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <string>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>
#include <vector>

#include "AndroidBimCacheMmapInternal.hpp"

namespace {

using namespace tbe_android_bim_cache;

std::mutex error_mutex;
std::string last_error;

void set_error(std::string value) {
    std::scoped_lock lock(error_mutex);
    last_error = std::move(value);
}

void clear_error() {
    std::scoped_lock lock(error_mutex);
    last_error.clear();
}

std::string error_snapshot() {
    std::scoped_lock lock(error_mutex);
    return last_error;
}

std::string to_string(JNIEnv* environment, jstring value) {
    if (value == nullptr) return {};
    const char* utf8 = environment->GetStringUTFChars(value, nullptr);
    if (utf8 == nullptr) return {};
    std::string result(utf8);
    environment->ReleaseStringUTFChars(value, utf8);
    return result;
}

NativeBimCacheHandle* to_handle(jlong value) {
    return reinterpret_cast<NativeBimCacheHandle*>(static_cast<std::uintptr_t>(value));
}

jlong to_jlong(NativeBimCacheHandle* value) {
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(value));
}



jlongArray make_long_array(JNIEnv* environment, const std::vector<std::int64_t>& values) {
    if (values.size() > static_cast<std::size_t>(std::numeric_limits<jsize>::max())) return nullptr;
    auto* result = environment->NewLongArray(static_cast<jsize>(values.size()));
    if (result != nullptr && !values.empty()) {
        environment->SetLongArrayRegion(
            result,
            0,
            static_cast<jsize>(values.size()),
            reinterpret_cast<const jlong*>(values.data())
        );
    }
    return result;
}

jdoubleArray make_double_array(JNIEnv* environment, const std::vector<double>& values) {
    if (values.size() > static_cast<std::size_t>(std::numeric_limits<jsize>::max())) return nullptr;
    auto* result = environment->NewDoubleArray(static_cast<jsize>(values.size()));
    if (result != nullptr && !values.empty()) {
        environment->SetDoubleArrayRegion(result, 0, static_cast<jsize>(values.size()), values.data());
    }
    return result;
}

jdoubleArray make_bounds_array(JNIEnv* environment, const AABB3D& bounds) {
    const std::vector<double> values{
        bounds.min.x, bounds.min.y, bounds.min.z,
        bounds.max.x, bounds.max.y, bounds.max.z,
    };
    return make_double_array(environment, values);
}


} // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeOpen(
    JNIEnv* environment,
    jclass,
    jstring cache_path,
    jstring source_ifc_path
) {
    try {
        const auto cache = to_string(environment, cache_path);
        const auto source = to_string(environment, source_ifc_path);
        if (cache.empty() || source.empty()) {
            set_error("BIM cache and IFC source paths are required");
            return 0;
        }
        auto handle = open_mapped_cache(cache, source);
        clear_error();
        return to_jlong(handle.release());
    } catch (const std::exception& error) {
        set_error(error.what());
        return 0;
    }
}

JNIEXPORT void JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeClose(
    JNIEnv*,
    jclass,
    jlong handle
) {
    delete to_handle(handle);
}

JNIEXPORT jstring JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeLastError(JNIEnv* environment, jclass) {
    const auto value = error_snapshot();
    return environment->NewStringUTF(value.c_str());
}

JNIEXPORT jint JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkCount(JNIEnv*, jclass, jlong handle) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || cache->chunks.size() > static_cast<std::size_t>(std::numeric_limits<jint>::max())) return 0;
    return static_cast<jint>(cache->chunks.size());
}

JNIEXPORT jlong JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkLevelId(
    JNIEnv*, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return 0;
    return static_cast<jlong>(cache->chunks[static_cast<std::size_t>(chunk_index)].level_id);
}

JNIEXPORT jstring JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkMaterial(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) {
        return environment->NewStringUTF("generic");
    }
    return environment->NewStringUTF(cache->chunks[static_cast<std::size_t>(chunk_index)].material_category.c_str());
}

JNIEXPORT jlong JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkKindMask(
    JNIEnv*, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return 0;
    return static_cast<jlong>(cache->chunks[static_cast<std::size_t>(chunk_index)].kind_mask);
}

JNIEXPORT jlongArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkPrimitiveRanges(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return nullptr;
    const auto& primitives = cache->chunks[static_cast<std::size_t>(chunk_index)].primitives;
    std::vector<std::int64_t> values;
    values.reserve(primitives.size() * 3);
    for (const auto& primitive : primitives) {
        values.push_back(primitive.first_index);
        values.push_back(primitive.index_count);
        values.push_back(static_cast<std::int64_t>(primitive.kind));
    }
    return make_long_array(environment, values);
}

JNIEXPORT jobjectArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkPrimitiveMetadata(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return nullptr;
    const auto& primitives = cache->chunks[static_cast<std::size_t>(chunk_index)].primitives;
    const auto item_count = primitives.size() * kWallMetadataKeys.size();
    if (item_count > static_cast<std::size_t>(std::numeric_limits<jsize>::max())) return nullptr;
    const auto string_class = environment->FindClass("java/lang/String");
    if (string_class == nullptr) return nullptr;
    auto* result = environment->NewObjectArray(static_cast<jsize>(item_count), string_class, nullptr);
    if (result == nullptr) return nullptr;
    for (std::size_t primitive_index = 0; primitive_index < primitives.size(); ++primitive_index) {
        const auto metadata = mapped_wall_metadata(*cache, primitives[primitive_index]);
        for (std::size_t key_index = 0; key_index < kWallMetadataKeys.size(); ++key_index) {
            auto* value = environment->NewStringUTF(metadata[key_index].c_str());
            if (value == nullptr) return nullptr;
            environment->SetObjectArrayElement(
                result,
                static_cast<jsize>(primitive_index * kWallMetadataKeys.size() + key_index),
                value
            );
            environment->DeleteLocalRef(value);
        }
    }
    return result;
}

JNIEXPORT jdoubleArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkBounds(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return nullptr;
    return make_bounds_array(environment, cache->chunks[static_cast<std::size_t>(chunk_index)].bounds);
}

JNIEXPORT jobject JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkPositions(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return nullptr;
    const auto& chunk = cache->chunks[static_cast<std::size_t>(chunk_index)];
    if (chunk.positions_count == 0) return nullptr;
    return environment->NewDirectByteBuffer(
        const_cast<std::byte*>(cache->mapping + chunk.positions_offset),
        static_cast<jlong>(chunk.positions_count * sizeof(float))
    );
}

JNIEXPORT jobject JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeChunkIndices(
    JNIEnv* environment, jclass, jlong handle, jint chunk_index
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr || chunk_index < 0 || static_cast<std::size_t>(chunk_index) >= cache->chunks.size()) return nullptr;
    const auto& chunk = cache->chunks[static_cast<std::size_t>(chunk_index)];
    if (chunk.indices_count == 0) return nullptr;
    return environment->NewDirectByteBuffer(
        const_cast<std::byte*>(cache->mapping + chunk.indices_offset),
        static_cast<jlong>(chunk.indices_count * sizeof(std::uint32_t))
    );
}

JNIEXPORT jlongArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativePrimitiveData(
    JNIEnv* environment, jclass, jlong handle
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr) return nullptr;
    std::size_t primitive_count = 0;
    for (const auto& chunk : cache->chunks) primitive_count += chunk.primitives.size();
    std::vector<std::int64_t> values;
    values.reserve(primitive_count * 4);
    for (const auto& chunk : cache->chunks) {
        for (const auto& primitive : chunk.primitives) {
            values.push_back(static_cast<std::int64_t>(primitive.element_id));
            values.push_back(static_cast<std::int64_t>(primitive.kind));
            values.push_back(static_cast<std::int64_t>(primitive.revision));
            values.push_back(static_cast<std::int64_t>(chunk.level_id));
        }
    }
    return make_long_array(environment, values);
}

JNIEXPORT jdoubleArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativePrimitiveBounds(
    JNIEnv* environment, jclass, jlong handle
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr) return nullptr;
    std::vector<double> values;
    for (const auto& chunk : cache->chunks) {
        for (const auto& primitive : chunk.primitives) {
            values.insert(values.end(), {
                primitive.bounds.min.x, primitive.bounds.min.y, primitive.bounds.min.z,
                primitive.bounds.max.x, primitive.bounds.max.y, primitive.bounds.max.z,
            });
        }
    }
    return make_double_array(environment, values);
}

JNIEXPORT jlongArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativePrimitiveFeatureEdgeCounts(
    JNIEnv* environment, jclass, jlong handle
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr) return nullptr;
    std::vector<std::int64_t> values;
    for (const auto& chunk : cache->chunks) {
        for (const auto& primitive : chunk.primitives) {
            values.push_back(static_cast<std::int64_t>(primitive.feature_edge_count));
        }
    }
    return make_long_array(environment, values);
}

JNIEXPORT jdoubleArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativePrimitiveFeatureEdgeData(
    JNIEnv* environment, jclass, jlong handle
) {
    const auto* cache = to_handle(handle);
    if (cache == nullptr) return nullptr;
    std::size_t edge_count = 0;
    for (const auto& chunk : cache->chunks) {
        for (const auto& primitive : chunk.primitives) {
            if (primitive.feature_edge_count >
                (std::numeric_limits<std::size_t>::max() - edge_count)) return nullptr;
            edge_count += primitive.feature_edge_count;
        }
    }
    if (edge_count > std::numeric_limits<std::size_t>::max() / 7) return nullptr;
    std::vector<double> values;
    values.reserve(edge_count * 7);
    for (const auto& chunk : cache->chunks) {
        for (const auto& primitive : chunk.primitives) {
            append_mapped_feature_edges(*cache, primitive, values);
        }
    }
    return make_double_array(environment, values);
}

JNIEXPORT jlong JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativePick(
    JNIEnv*, jclass, jlong handle,
    jdouble origin_x, jdouble origin_y, jdouble origin_z,
    jdouble direction_x, jdouble direction_y, jdouble direction_z,
    jlong visible_kind_mask
) {
    try {
        const auto* cache = to_handle(handle);
        if (cache == nullptr) return 0;
        const auto result = pick(
            *cache,
            {.x = origin_x, .y = origin_y, .z = origin_z},
            {.x = direction_x, .y = direction_y, .z = direction_z},
            static_cast<std::uint64_t>(visible_kind_mask)
        );
        clear_error();
        return result.has_value() ? static_cast<jlong>(*result) : 0;
    } catch (const std::exception& error) {
        set_error(error.what());
        return 0;
    }
}

JNIEXPORT jlongArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeCompileFromIfc(
    JNIEnv* environment,
    jclass,
    jstring source_ifc_path,
    jstring cache_path
) {
    try {
        const auto source = to_string(environment, source_ifc_path);
        const auto cache = to_string(environment, cache_path);
        if (source.empty() || cache.empty()) {
            set_error("IFC source and BIM cache paths are required");
            return nullptr;
        }
        const auto started = std::chrono::steady_clock::now();
        auto session_result = tbe::api::create_session("Android BIM cache benchmark");
        if (!session_result.ok() || !session_result.value.has_value()) {
            set_error(session_result.message.empty()
                ? "failed to create cache compiler session"
                : session_result.message);
            return nullptr;
        }
        auto session = std::move(*session_result.value);
        const auto import_result = session->import_ifc(source);
        if (!import_result.ok()) {
            set_error(import_result.message.empty() ? "failed to import IFC for cache compilation" : import_result.message);
            return nullptr;
        }
        const auto compile_result = session->compile_bim_cache(source, cache);
        if (!compile_result.ok() || !compile_result.value.has_value()) {
            set_error(compile_result.message.empty() ? "failed to compile BIM cache" : compile_result.message);
            return nullptr;
        }
        const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now() - started
        ).count();
        const auto& stats = *compile_result.value;
        const std::vector<std::int64_t> values{
            static_cast<std::int64_t>(elapsed),
            static_cast<std::int64_t>(stats.byte_size),
            static_cast<std::int64_t>(stats.source_object_count),
            static_cast<std::int64_t>(stats.source_triangle_count),
            static_cast<std::int64_t>(stats.chunk_count),
            static_cast<std::int64_t>(stats.primitive_count),
            static_cast<std::int64_t>(stats.bvh_node_count),
        };
        clear_error();
        return make_long_array(environment, values);
    } catch (const std::exception& error) {
        set_error(error.what());
        return nullptr;
    }
}

JNIEXPORT jboolean JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeComputeVertexDataWithTangents(
    JNIEnv* environment, jclass,
    jobject positions_buffer, jint vertex_count,
    jobject indices_buffer, jint index_count,
    jobject out_vertex_data_buffer
) {
    if (positions_buffer == nullptr || indices_buffer == nullptr || out_vertex_data_buffer == nullptr ||
        vertex_count <= 0 || index_count < 3) {
        return JNI_FALSE;
    }
    const auto* positions = static_cast<const float*>(environment->GetDirectBufferAddress(positions_buffer));
    const auto* indices = static_cast<const int*>(environment->GetDirectBufferAddress(indices_buffer));
    auto* out = static_cast<float*>(environment->GetDirectBufferAddress(out_vertex_data_buffer));
    if (positions == nullptr || indices == nullptr || out == nullptr) {
        return JNI_FALSE;
    }

    std::vector<double> normals(static_cast<std::size_t>(vertex_count) * 3, 0.0);
    const int triangle_count = index_count / 3;
    for (int t = 0; t < triangle_count; ++t) {
        const int i0 = indices[t * 3];
        const int i1 = indices[t * 3 + 1];
        const int i2 = indices[t * 3 + 2];
        if (i0 < 0 || i0 >= vertex_count || i1 < 0 || i1 >= vertex_count || i2 < 0 || i2 >= vertex_count) {
            continue;
        }

        const float ax = positions[i1 * 3] - positions[i0 * 3];
        const float ay = positions[i1 * 3 + 1] - positions[i0 * 3 + 1];
        const float az = positions[i1 * 3 + 2] - positions[i0 * 3 + 2];

        const float bx = positions[i2 * 3] - positions[i0 * 3];
        const float by = positions[i2 * 3 + 1] - positions[i0 * 3 + 1];
        const float bz = positions[i2 * 3 + 2] - positions[i0 * 3 + 2];

        const double nx = static_cast<double>(ay * bz - az * by);
        const double ny = static_cast<double>(az * bx - ax * bz);
        const double nz = static_cast<double>(ax * by - ay * bx);

        normals[static_cast<std::size_t>(i0) * 3] += nx;
        normals[static_cast<std::size_t>(i0) * 3 + 1] += ny;
        normals[static_cast<std::size_t>(i0) * 3 + 2] += nz;

        normals[static_cast<std::size_t>(i1) * 3] += nx;
        normals[static_cast<std::size_t>(i1) * 3 + 1] += ny;
        normals[static_cast<std::size_t>(i1) * 3 + 2] += nz;

        normals[static_cast<std::size_t>(i2) * 3] += nx;
        normals[static_cast<std::size_t>(i2) * 3 + 1] += ny;
        normals[static_cast<std::size_t>(i2) * 3 + 2] += nz;
    }

    // Output layout: 7 floats per vertex (pos.xyz, quat.xyzw = 28 bytes)
    for (int i = 0; i < vertex_count; ++i) {
        const int out_idx = i * 7;
        out[out_idx] = positions[i * 3];
        out[out_idx + 1] = positions[i * 3 + 1];
        out[out_idx + 2] = positions[i * 3 + 2];

        double nx = normals[static_cast<std::size_t>(i) * 3];
        double ny = normals[static_cast<std::size_t>(i) * 3 + 1];
        double nz = normals[static_cast<std::size_t>(i) * 3 + 2];
        const double len = std::sqrt(nx * nx + ny * ny + nz * nz);
        if (len <= 1.0e-12) {
            nx = 0.0;
            ny = 1.0;
            nz = 0.0;
        } else {
            nx /= len;
            ny /= len;
            nz /= len;
        }

        const double dot = std::clamp(nz, -1.0, 1.0);
        if (dot < -0.9999) {
            out[out_idx + 3] = 0.0f;
            out[out_idx + 4] = 1.0f;
            out[out_idx + 5] = 0.0f;
            out[out_idx + 6] = 0.0f;
        } else {
            const double den = std::max(std::sqrt(2.0 * (1.0 + dot)), 1.0e-8);
            out[out_idx + 3] = static_cast<float>(-ny / den);
            out[out_idx + 4] = static_cast<float>(nx / den);
            out[out_idx + 5] = 0.0f;
            out[out_idx + 6] = static_cast<float>(std::sqrt((1.0 + dot) * 0.5));
        }
    }
    return JNI_TRUE;
}

} // extern "C"
