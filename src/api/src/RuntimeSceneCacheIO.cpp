#include "RuntimeSceneCache.hpp"
#include "tbe/core/Project.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace tbe::api::runtime_cache {

namespace {

namespace fs = std::filesystem;

constexpr std::array<char, 8> kMagic{'T', 'B', 'E', 'B', 'I', 'M', 'C', '2'};
constexpr std::uint32_t kEndianMarker = 0x01020304u;
constexpr std::uint64_t kMaxStringBytes = 16ull * 1024ull * 1024ull;
constexpr std::uint64_t kMaxCollectionEntries = 32ull * 1024ull * 1024ull;

template <typename T>
void write_scalar(std::ostream& out, T value) {
    static_assert(std::is_trivially_copyable_v<T>);
    out.write(reinterpret_cast<const char*>(&value), sizeof(T));
    if (!out) throw std::runtime_error("failed while writing BIM cache");
}

template <typename T>
T read_scalar(std::istream& in) {
    static_assert(std::is_trivially_copyable_v<T>);
    T value{};
    in.read(reinterpret_cast<char*>(&value), sizeof(T));
    if (!in) throw std::runtime_error("BIM cache is truncated or corrupt");
    return value;
}

std::size_t checked_size(std::uint64_t value, const char* label) {
    if (value > kMaxCollectionEntries || value > std::numeric_limits<std::size_t>::max()) {
        throw std::runtime_error(std::string("BIM cache has an invalid ") + label + " count");
    }
    return static_cast<std::size_t>(value);
}

void write_string(std::ostream& out, const std::string& value) {
    write_scalar<std::uint64_t>(out, value.size());
    out.write(value.data(), static_cast<std::streamsize>(value.size()));
    if (!out) throw std::runtime_error("failed while writing BIM cache string");
}

std::string read_string(std::istream& in) {
    const auto size = read_scalar<std::uint64_t>(in);
    if (size > kMaxStringBytes || size > std::numeric_limits<std::size_t>::max()) {
        throw std::runtime_error("BIM cache string is too large");
    }
    std::string value(static_cast<std::size_t>(size), '\0');
    in.read(value.data(), static_cast<std::streamsize>(value.size()));
    if (!in) throw std::runtime_error("BIM cache is truncated while reading a string");
    return value;
}

template <typename T>
void write_scalar_vector(std::ostream& out, const std::vector<T>& values) {
    static_assert(std::is_trivially_copyable_v<T>);
    write_scalar<std::uint64_t>(out, values.size());
    if (values.empty()) return;
    out.write(
        reinterpret_cast<const char*>(values.data()),
        static_cast<std::streamsize>(values.size() * sizeof(T))
    );
    if (!out) throw std::runtime_error("failed while writing BIM cache buffer");
}

template <typename T>
std::vector<T> read_scalar_vector(std::istream& in, const char* label) {
    static_assert(std::is_trivially_copyable_v<T>);
    const auto count = checked_size(read_scalar<std::uint64_t>(in), label);
    if (count > std::numeric_limits<std::size_t>::max() / sizeof(T)) {
        throw std::runtime_error(std::string("BIM cache ") + label + " buffer is too large");
    }
    std::vector<T> values(count);
    if (values.empty()) return values;
    in.read(
        reinterpret_cast<char*>(values.data()),
        static_cast<std::streamsize>(values.size() * sizeof(T))
    );
    if (!in) throw std::runtime_error(std::string("BIM cache is truncated while reading ") + label);
    return values;
}

void write_vec3(std::ostream& out, const Vec3& value) {
    write_scalar<double>(out, value.x);
    write_scalar<double>(out, value.y);
    write_scalar<double>(out, value.z);
}

Vec3 read_vec3(std::istream& in) {
    return Vec3{
        .x = read_scalar<double>(in),
        .y = read_scalar<double>(in),
        .z = read_scalar<double>(in),
    };
}

void write_bounds(std::ostream& out, const AABB3D& value) {
    write_vec3(out, value.min);
    write_vec3(out, value.max);
}

AABB3D read_bounds(std::istream& in) {
    return AABB3D{.min = read_vec3(in), .max = read_vec3(in)};
}

void write_level(std::ostream& out, const RenderSceneLevelDTO& level) {
    write_scalar<std::uint64_t>(out, level.level_id.value);
    write_string(out, level.name);
    write_scalar<double>(out, level.elevation_meters);
    write_scalar<double>(out, level.default_wall_height_meters);
}

RenderSceneLevelDTO read_level(std::istream& in) {
    return RenderSceneLevelDTO{
        .level_id = {.value = read_scalar<std::uint64_t>(in)},
        .name = read_string(in),
        .elevation_meters = read_scalar<double>(in),
        .default_wall_height_meters = read_scalar<double>(in),
    };
}

void write_primitive(std::ostream& out, const BimCachePrimitiveDTO& primitive) {
    write_scalar<std::uint64_t>(out, primitive.element_id.value);
    write_scalar<std::int32_t>(out, static_cast<std::int32_t>(primitive.kind));
    write_scalar<std::uint64_t>(out, primitive.revision);
    write_scalar<std::uint32_t>(out, primitive.first_index);
    write_scalar<std::uint32_t>(out, primitive.index_count);
    write_bounds(out, primitive.bounds);
    write_scalar<std::uint64_t>(out, primitive.feature_edges.size());
    for (const auto& edge : primitive.feature_edges) {
        write_vec3(out, edge.start);
        write_vec3(out, edge.end);
        write_scalar<std::uint8_t>(out, static_cast<std::uint8_t>(edge.role));
    }
    write_scalar<std::uint64_t>(out, primitive.metadata.size());
    for (const auto& [key, value] : primitive.metadata) {
        write_string(out, key);
        write_string(out, value);
    }
}

BimCachePrimitiveDTO read_primitive(std::istream& in) {
    BimCachePrimitiveDTO primitive{
        .element_id = {.value = read_scalar<std::uint64_t>(in)},
        .kind = static_cast<ApiElementKind>(read_scalar<std::int32_t>(in)),
        .revision = read_scalar<std::uint64_t>(in),
        .first_index = read_scalar<std::uint32_t>(in),
        .index_count = read_scalar<std::uint32_t>(in),
        .bounds = read_bounds(in),
    };
    const auto feature_edge_count = checked_size(read_scalar<std::uint64_t>(in), "primitive feature edge");
    primitive.feature_edges.reserve(feature_edge_count);
    for (std::size_t index = 0; index < feature_edge_count; ++index) {
        primitive.feature_edges.push_back(RenderSceneFeatureEdgeDTO{
            .start = read_vec3(in),
            .end = read_vec3(in),
            .role = static_cast<RenderSceneFeatureEdgeRole>(read_scalar<std::uint8_t>(in)),
        });
    }
    const auto metadata_count = checked_size(read_scalar<std::uint64_t>(in), "primitive metadata");
    for (std::size_t index = 0; index < metadata_count; ++index) {
        primitive.metadata.emplace(read_string(in), read_string(in));
    }
    return primitive;
}

void write_chunk(std::ostream& out, const BimCacheChunkDTO& chunk) {
    write_scalar<std::uint64_t>(out, chunk.level_id.value);
    write_string(out, chunk.material_category);
    write_scalar<std::int32_t>(out, chunk.tile_x);
    write_scalar<std::int32_t>(out, chunk.tile_y);
    write_bounds(out, chunk.bounds);
    write_scalar_vector(out, chunk.positions);
    write_scalar_vector(out, chunk.indices);
    write_scalar<std::uint64_t>(out, chunk.primitives.size());
    for (const auto& primitive : chunk.primitives) write_primitive(out, primitive);
}

BimCacheChunkDTO read_chunk(std::istream& in) {
    BimCacheChunkDTO chunk;
    chunk.level_id = {.value = read_scalar<std::uint64_t>(in)};
    chunk.material_category = read_string(in);
    chunk.tile_x = read_scalar<std::int32_t>(in);
    chunk.tile_y = read_scalar<std::int32_t>(in);
    chunk.bounds = read_bounds(in);
    chunk.positions = read_scalar_vector<float>(in, "position");
    chunk.indices = read_scalar_vector<std::uint32_t>(in, "index");
    const auto primitive_count = checked_size(read_scalar<std::uint64_t>(in), "primitive");
    chunk.primitives.reserve(primitive_count);
    for (std::size_t index = 0; index < primitive_count; ++index) {
        chunk.primitives.push_back(read_primitive(in));
    }
    return chunk;
}

void write_bvh_node(std::ostream& out, const BimCacheBvhNodeDTO& node) {
    write_bounds(out, node.bounds);
    write_scalar<std::int32_t>(out, node.left_child);
    write_scalar<std::int32_t>(out, node.right_child);
    write_scalar<std::uint32_t>(out, node.first_chunk);
    write_scalar<std::uint32_t>(out, node.chunk_count);
}

BimCacheBvhNodeDTO read_bvh_node(std::istream& in) {
    return BimCacheBvhNodeDTO{
        .bounds = read_bounds(in),
        .left_child = read_scalar<std::int32_t>(in),
        .right_child = read_scalar<std::int32_t>(in),
        .first_chunk = read_scalar<std::uint32_t>(in),
        .chunk_count = read_scalar<std::uint32_t>(in),
    };
}

} // namespace

void write_file(const std::string& cache_path, const BimCacheSceneDTO& scene) {
    if (scene.format_version != kBimCacheFormatVersion) {
        throw std::runtime_error("unsupported BIM cache format for writing");
    }
    if (scene.scene_compiler_version != kBimCacheSceneCompilerVersion ||
        scene.object_mapping_version != kBimCacheObjectMappingVersion ||
        scene.format_flags != kBimCacheFormatFlags ||
        scene.engine_version != tbe::core::TBE_ENGINE_VERSION ||
        !std::isfinite(scene.chunk_seed_tile_size_meters) || scene.chunk_seed_tile_size_meters <= 0.0) {
        throw std::runtime_error("BIM cache compiler metadata is invalid for writing");
    }
    const fs::path target(cache_path);
    if (target.empty()) throw std::runtime_error("BIM cache path is empty");
    if (!target.parent_path().empty()) fs::create_directories(target.parent_path());
    const auto partial = target.string() + ".partial";
    {
        std::ofstream out(partial, std::ios::binary | std::ios::trunc);
        if (!out) throw std::runtime_error("failed to open BIM cache for writing");
        out.write(kMagic.data(), static_cast<std::streamsize>(kMagic.size()));
        write_scalar<std::uint32_t>(out, scene.format_version);
        write_scalar<std::uint32_t>(out, kEndianMarker);
        write_scalar<std::uint32_t>(out, scene.scene_compiler_version);
        write_scalar<std::uint32_t>(out, scene.object_mapping_version);
        write_scalar<std::uint32_t>(out, scene.format_flags);
        write_scalar<double>(out, scene.chunk_seed_tile_size_meters);
        write_string(out, scene.engine_version);
        write_string(out, scene.source.source_path);
        write_scalar<std::uint64_t>(out, scene.source.source_size_bytes);
        write_scalar<std::int64_t>(out, scene.source.source_modified_ticks);
        write_scalar<std::uint64_t>(out, scene.source.source_fingerprint);
        write_scalar<std::uint64_t>(out, scene.source_object_count);
        write_scalar<std::uint64_t>(out, scene.source_triangle_count);
        write_scalar<std::uint64_t>(out, scene.levels.size());
        for (const auto& level : scene.levels) write_level(out, level);
        write_scalar<std::uint64_t>(out, scene.chunks.size());
        for (const auto& chunk : scene.chunks) write_chunk(out, chunk);
        write_scalar<std::uint64_t>(out, scene.bvh_nodes.size());
        for (const auto& node : scene.bvh_nodes) write_bvh_node(out, node);
        write_scalar_vector(out, scene.bvh_chunk_indices);
        out.flush();
        if (!out) throw std::runtime_error("failed to finalize BIM cache");
    }
#ifdef _WIN32
    // Replace atomically on the cache volume. Deleting the existing cache
    // first leaves a crash window where neither the old nor new artifact is
    // usable, which is unacceptable for a large IFC reopening on tablet.
    const fs::path partial_path(partial);
    if (MoveFileExW(
            partial_path.c_str(),
            target.c_str(),
            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH
        ) == 0) {
        const auto error_code = static_cast<unsigned long>(GetLastError());
        fs::remove(partial);
        throw std::runtime_error("failed to publish BIM cache (Win32 error " + std::to_string(error_code) + ")");
    }
#else
    std::error_code error;
    fs::rename(partial, target, error);
    if (error) {
        fs::remove(partial);
        throw std::runtime_error("failed to publish BIM cache: " + error.message());
    }
#endif
}

BimCacheSceneDTO read_file(const std::string& cache_path, const std::string& expected_source_ifc_path) {
    const fs::path path(cache_path);
    std::ifstream in(path, std::ios::binary);
    if (!in) throw std::runtime_error("BIM cache does not exist: " + cache_path);
    std::array<char, kMagic.size()> magic{};
    in.read(magic.data(), static_cast<std::streamsize>(magic.size()));
    if (!in || magic != kMagic) throw std::runtime_error("BIM cache has an invalid magic header");
    const auto version = read_scalar<std::uint32_t>(in);
    if (version != kBimCacheFormatVersion) throw std::runtime_error("BIM cache format version is unsupported");
    if (read_scalar<std::uint32_t>(in) != kEndianMarker) {
        throw std::runtime_error("BIM cache byte order is unsupported");
    }
    BimCacheSceneDTO scene;
    scene.format_version = version;
    scene.scene_compiler_version = read_scalar<std::uint32_t>(in);
    if (scene.scene_compiler_version != kBimCacheSceneCompilerVersion) {
        throw std::runtime_error("BIM cache scene compiler version is unsupported");
    }
    scene.object_mapping_version = read_scalar<std::uint32_t>(in);
    if (scene.object_mapping_version != kBimCacheObjectMappingVersion) {
        throw std::runtime_error("BIM cache object mapping version is unsupported");
    }
    scene.format_flags = read_scalar<std::uint32_t>(in);
    if (scene.format_flags != kBimCacheFormatFlags) {
        throw std::runtime_error("BIM cache format flags are unsupported");
    }
    scene.chunk_seed_tile_size_meters = read_scalar<double>(in);
    if (!std::isfinite(scene.chunk_seed_tile_size_meters) || scene.chunk_seed_tile_size_meters <= 0.0) {
        throw std::runtime_error("BIM cache chunk seed size is invalid");
    }
    scene.engine_version = read_string(in);
    if (scene.engine_version != tbe::core::TBE_ENGINE_VERSION) {
        throw std::runtime_error("BIM cache engine version is unsupported");
    }
    scene.source.source_path = read_string(in);
    scene.source.source_size_bytes = read_scalar<std::uint64_t>(in);
    scene.source.source_modified_ticks = read_scalar<std::int64_t>(in);
    scene.source.source_fingerprint = read_scalar<std::uint64_t>(in);
    scene.source_object_count = checked_size(read_scalar<std::uint64_t>(in), "source object");
    scene.source_triangle_count = checked_size(read_scalar<std::uint64_t>(in), "source triangle");
    const auto level_count = checked_size(read_scalar<std::uint64_t>(in), "level");
    scene.levels.reserve(level_count);
    for (std::size_t index = 0; index < level_count; ++index) scene.levels.push_back(read_level(in));
    const auto chunk_count = checked_size(read_scalar<std::uint64_t>(in), "chunk");
    scene.chunks.reserve(chunk_count);
    for (std::size_t index = 0; index < chunk_count; ++index) scene.chunks.push_back(read_chunk(in));
    const auto node_count = checked_size(read_scalar<std::uint64_t>(in), "BVH node");
    scene.bvh_nodes.reserve(node_count);
    for (std::size_t index = 0; index < node_count; ++index) scene.bvh_nodes.push_back(read_bvh_node(in));
    scene.bvh_chunk_indices = read_scalar_vector<std::uint32_t>(in, "BVH chunk index");
    if (in.peek() != std::char_traits<char>::eof()) {
        throw std::runtime_error("BIM cache has unexpected trailing bytes");
    }
    if (!expected_source_ifc_path.empty()) {
        const auto current = source_signature(expected_source_ifc_path);
        if (current.source_path != scene.source.source_path ||
            current.source_size_bytes != scene.source.source_size_bytes ||
            current.source_modified_ticks != scene.source.source_modified_ticks ||
            current.source_fingerprint != scene.source.source_fingerprint) {
            throw std::runtime_error("BIM cache is stale for the current IFC source");
        }
    }
    return scene;
}

} // namespace tbe::api::runtime_cache
