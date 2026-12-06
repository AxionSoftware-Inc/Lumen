#include "RuntimeSceneCache.hpp"
#include "tbe/core/Project.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <limits>
#include <map>
#include <stdexcept>
#include <tuple>
#include <type_traits>
#include <unordered_map>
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

constexpr std::size_t kLeafChunkCount = 8;

std::uint64_t source_fingerprint(const fs::path& source) {
    std::ifstream input(source, std::ios::binary);
    if (!input) throw std::runtime_error("failed to read IFC source for cache fingerprint");
    constexpr std::uint64_t offset_basis = 14695981039346656037ull;
    constexpr std::uint64_t prime = 1099511628211ull;
    std::uint64_t hash = offset_basis;
    std::array<char, 64 * 1024> buffer{};
    while (input) {
        input.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
        const auto count = input.gcount();
        for (std::streamsize index = 0; index < count; ++index) {
            hash ^= static_cast<std::uint8_t>(buffer[static_cast<std::size_t>(index)]);
            hash *= prime;
        }
    }
    if (!input.eof()) throw std::runtime_error("failed while fingerprinting IFC source");
    return hash;
}

bool is_finite_bounds(const AABB3D& bounds) {
    return std::isfinite(bounds.min.x) && std::isfinite(bounds.min.y) && std::isfinite(bounds.min.z) &&
        std::isfinite(bounds.max.x) && std::isfinite(bounds.max.y) && std::isfinite(bounds.max.z) &&
        bounds.min.x <= bounds.max.x && bounds.min.y <= bounds.max.y && bounds.min.z <= bounds.max.z;
}

AABB3D union_bounds(const AABB3D& first, const AABB3D& second) {
    return AABB3D{
        .min = {
            .x = std::min(first.min.x, second.min.x),
            .y = std::min(first.min.y, second.min.y),
            .z = std::min(first.min.z, second.min.z),
        },
        .max = {
            .x = std::max(first.max.x, second.max.x),
            .y = std::max(first.max.y, second.max.y),
            .z = std::max(first.max.z, second.max.z),
        },
    };
}

constexpr std::size_t kMinCompoundProxyTriangles = 4;
constexpr std::size_t kMaxCompoundProxyParts = 4096;
constexpr double kCompoundProxyWeldScale = 100000.0;
constexpr std::uint64_t kVirtualIfcPartTag = std::uint64_t{1} << 62;
constexpr std::uint64_t kVirtualIfcPartSourceMask = (std::uint64_t{1} << 46) - 1;
constexpr std::uint64_t kVirtualIfcPartOrdinalMask = (std::uint64_t{1} << 16) - 1;

struct WeldedPositionKey {
    std::int64_t x{};
    std::int64_t y{};
    std::int64_t z{};

    bool operator==(const WeldedPositionKey&) const = default;
};

struct WeldedPositionKeyHash {
    std::size_t operator()(const WeldedPositionKey& key) const {
        const auto mix = [](std::uint64_t value) {
            value ^= value >> 30;
            value *= 0xbf58476d1ce4e5b9ULL;
            value ^= value >> 27;
            value *= 0x94d049bb133111ebULL;
            return value ^ (value >> 31);
        };
        return static_cast<std::size_t>(mix(static_cast<std::uint64_t>(key.x)) ^
            mix(static_cast<std::uint64_t>(key.y)) ^
            mix(static_cast<std::uint64_t>(key.z)));
    }
};

class TriangleDisjointSet {
public:
    explicit TriangleDisjointSet(std::size_t size)
        : parent_(size), rank_(size, 0) {
        for (std::size_t index = 0; index < size; ++index) parent_[index] = index;
    }

    std::size_t find(std::size_t value) {
        while (parent_[value] != value) {
            parent_[value] = parent_[parent_[value]];
            value = parent_[value];
        }
        return value;
    }

    void merge(std::size_t first, std::size_t second) {
        first = find(first);
        second = find(second);
        if (first == second) return;
        if (rank_[first] < rank_[second]) std::swap(first, second);
        parent_[second] = first;
        if (rank_[first] == rank_[second]) ++rank_[first];
    }

private:
    std::vector<std::size_t> parent_;
    std::vector<std::uint8_t> rank_;
};

struct CompoundProxyPart {
    std::vector<std::uint32_t> triangle_indices{};
    AABB3D bounds{
        .min = {
            .x = std::numeric_limits<double>::max(),
            .y = std::numeric_limits<double>::max(),
            .z = std::numeric_limits<double>::max(),
        },
        .max = {
            .x = std::numeric_limits<double>::lowest(),
            .y = std::numeric_limits<double>::lowest(),
            .z = std::numeric_limits<double>::lowest(),
        },
    };
};

bool is_compound_ifc_proxy(const RenderSceneObjectDTO& object) {
    if (object.kind != ApiElementKind::Proxy) return false;
    const auto entity = object.metadata.find("ifc_entity");
    return entity != object.metadata.end() && entity->second == "IFCBUILDINGELEMENTPROXY";
}

std::map<std::string, std::string> cache_primitive_metadata(const RenderSceneObjectDTO& object) {
    if (object.kind == ApiElementKind::Slab || object.kind == ApiElementKind::FloorSystem) {
        static constexpr std::array<std::string_view, 5> floor_keys{
            "floor_type", "floor_type_name", "material_name", "material_color", "assembly_id",
        };
        std::map<std::string, std::string> metadata;
        for (const auto key : floor_keys) {
            const auto found = object.metadata.find(std::string(key));
            if (found != object.metadata.end() && !found->second.empty()) {
                metadata.emplace(found->first, found->second);
            }
        }
        return metadata;
    }
    static constexpr std::array<std::string_view, 12> keys{
        "start_x", "start_y", "end_x", "end_y", "thickness_meters",
        "height_meters", "profile_corners", "layer_profile",
        "discipline", "category", "material_color", "mep_system_classification",
    };
    std::map<std::string, std::string> metadata;
    for (const auto key : keys) {
        const auto found = object.metadata.find(std::string(key));
        if (found != object.metadata.end() && !found->second.empty()) {
            metadata.emplace(found->first, found->second);
        }
    }
    return metadata;
}

std::optional<WeldedPositionKey> welded_position_key(const Vec3& point) {
    if (!std::isfinite(point.x) || !std::isfinite(point.y) || !std::isfinite(point.z)) {
        return std::nullopt;
    }
    const auto maximum = static_cast<double>(std::numeric_limits<std::int64_t>::max()) / kCompoundProxyWeldScale;
    if (std::abs(point.x) > maximum || std::abs(point.y) > maximum || std::abs(point.z) > maximum) {
        return std::nullopt;
    }
    return WeldedPositionKey{
        .x = static_cast<std::int64_t>(std::llround(point.x * kCompoundProxyWeldScale)),
        .y = static_cast<std::int64_t>(std::llround(point.y * kCompoundProxyWeldScale)),
        .z = static_cast<std::int64_t>(std::llround(point.z * kCompoundProxyWeldScale)),
    };
}

void extend_bounds(AABB3D& bounds, const Vec3& point) {
    bounds.min.x = std::min(bounds.min.x, point.x);
    bounds.min.y = std::min(bounds.min.y, point.y);
    bounds.min.z = std::min(bounds.min.z, point.z);
    bounds.max.x = std::max(bounds.max.x, point.x);
    bounds.max.y = std::max(bounds.max.y, point.y);
    bounds.max.z = std::max(bounds.max.z, point.z);
}

std::vector<CompoundProxyPart> split_compound_ifc_proxy(const RenderSceneObjectDTO& object) {
    const auto& mesh = object.mesh;
    const auto triangle_count = mesh.indices.size() / 3;
    if (!is_compound_ifc_proxy(object) || triangle_count < kMinCompoundProxyTriangles ||
        mesh.indices.size() % 3 != 0) {
        return {};
    }

    TriangleDisjointSet components(triangle_count);
    std::unordered_map<WeldedPositionKey, std::size_t, WeldedPositionKeyHash> first_triangle_by_position;
    first_triangle_by_position.reserve(mesh.indices.size());
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
        const auto first_index = triangle_index * 3;
        for (std::size_t corner = 0; corner < 3; ++corner) {
            const auto vertex_index = mesh.indices[first_index + corner];
            if (vertex_index >= mesh.positions.size()) return {};
            const auto key = welded_position_key(mesh.positions[vertex_index]);
            if (!key.has_value()) return {};
            const auto [found, inserted] = first_triangle_by_position.emplace(*key, triangle_index);
            if (!inserted) components.merge(triangle_index, found->second);
        }
    }

    std::unordered_map<std::size_t, std::size_t> part_by_root;
    part_by_root.reserve(triangle_count);
    std::vector<CompoundProxyPart> parts;
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
        const auto root = components.find(triangle_index);
        const auto [found, inserted] = part_by_root.emplace(root, parts.size());
        if (inserted) parts.emplace_back();
        auto& part = parts[found->second];
        part.triangle_indices.push_back(static_cast<std::uint32_t>(triangle_index));
        const auto first_index = triangle_index * 3;
        for (std::size_t corner = 0; corner < 3; ++corner) {
            extend_bounds(part.bounds, mesh.positions[mesh.indices[first_index + corner]]);
        }
    }

    if (parts.size() <= 1 || parts.size() > kMaxCompoundProxyParts) return {};
    return parts;
}

ElementIdDTO virtual_ifc_part_id(ElementIdDTO source_element_id, std::size_t ordinal) {
    // Some CAD/Revit exports store an entire building as one
    // IFCBUILDINGELEMENTPROXY.  The cache owns these transient part IDs only;
    // the source IFC and editable document remain untouched.
    const auto source = source_element_id.value & kVirtualIfcPartSourceMask;
    const auto part = (static_cast<std::uint64_t>(ordinal) + 1) & kVirtualIfcPartOrdinalMask;
    return {.value = kVirtualIfcPartTag | (source << 16) | part};
}

Vec3 bounds_center(const AABB3D& bounds) {
    return Vec3{
        .x = (bounds.min.x + bounds.max.x) * 0.5,
        .y = (bounds.min.y + bounds.max.y) * 0.5,
        .z = (bounds.min.z + bounds.max.z) * 0.5,
    };
}

int longest_axis(const AABB3D& bounds) {
    const auto x = bounds.max.x - bounds.min.x;
    const auto y = bounds.max.y - bounds.min.y;
    const auto z = bounds.max.z - bounds.min.z;
    if (x >= y && x >= z) return 0;
    return y >= z ? 1 : 2;
}

double axis_value(const Vec3& point, int axis) {
    return axis == 0 ? point.x : (axis == 1 ? point.y : point.z);
}

AABB3D bounds_for_chunks(const BimCacheSceneDTO& scene, const std::vector<std::uint32_t>& indices, std::size_t begin, std::size_t end) {
    if (begin >= end || end > indices.size()) {
        throw std::runtime_error("cannot build BIM cache BVH for an empty range");
    }
    AABB3D bounds = scene.chunks[indices[begin]].bounds;
    for (auto index = begin + 1; index < end; ++index) {
        bounds = union_bounds(bounds, scene.chunks[indices[index]].bounds);
    }
    return bounds;
}

std::int32_t build_bvh(
    BimCacheSceneDTO& scene,
    std::vector<std::uint32_t>& pending_indices,
    std::size_t begin,
    std::size_t end
) {
    const auto bounds = bounds_for_chunks(scene, pending_indices, begin, end);
    const auto node_index = static_cast<std::int32_t>(scene.bvh_nodes.size());
    scene.bvh_nodes.push_back(BimCacheBvhNodeDTO{.bounds = bounds});
    const auto count = end - begin;
    if (count <= kLeafChunkCount) {
        auto& node = scene.bvh_nodes[static_cast<std::size_t>(node_index)];
        node.first_chunk = static_cast<std::uint32_t>(scene.bvh_chunk_indices.size());
        node.chunk_count = static_cast<std::uint32_t>(count);
        for (auto index = begin; index < end; ++index) {
            scene.bvh_chunk_indices.push_back(pending_indices[index]);
        }
        return node_index;
    }

    const auto axis = longest_axis(bounds);
    const auto middle = begin + count / 2;
    std::nth_element(
        pending_indices.begin() + static_cast<std::ptrdiff_t>(begin),
        pending_indices.begin() + static_cast<std::ptrdiff_t>(middle),
        pending_indices.begin() + static_cast<std::ptrdiff_t>(end),
        [&](std::uint32_t first, std::uint32_t second) {
            return axis_value(bounds_center(scene.chunks[first].bounds), axis) <
                axis_value(bounds_center(scene.chunks[second].bounds), axis);
        }
    );
    const auto left = build_bvh(scene, pending_indices, begin, middle);
    const auto right = build_bvh(scene, pending_indices, middle, end);
    auto& node = scene.bvh_nodes[static_cast<std::size_t>(node_index)];
    node.left_child = left;
    node.right_child = right;
    return node_index;
}

Vec3 subtract(const Vec3& first, const Vec3& second) {
    return Vec3{
        .x = first.x - second.x,
        .y = first.y - second.y,
        .z = first.z - second.z,
    };
}

Vec3 cross(const Vec3& first, const Vec3& second) {
    return Vec3{
        .x = first.y * second.z - first.z * second.y,
        .y = first.z * second.x - first.x * second.z,
        .z = first.x * second.y - first.y * second.x,
    };
}

double dot(const Vec3& first, const Vec3& second) {
    return first.x * second.x + first.y * second.y + first.z * second.z;
}

bool ray_bounds_distance(
    const Vec3& origin,
    const Vec3& direction,
    const AABB3D& bounds,
    double maximum_distance,
    double& out_distance
) {
    constexpr double kParallelEpsilon = 1.0e-12;
    double near_distance = 0.0;
    double far_distance = maximum_distance;
    const std::array<double, 3> origins{origin.x, origin.y, origin.z};
    const std::array<double, 3> directions{direction.x, direction.y, direction.z};
    const std::array<double, 3> minimums{bounds.min.x, bounds.min.y, bounds.min.z};
    const std::array<double, 3> maximums{bounds.max.x, bounds.max.y, bounds.max.z};
    for (std::size_t axis = 0; axis < origins.size(); ++axis) {
        if (std::abs(directions[axis]) < kParallelEpsilon) {
            if (origins[axis] < minimums[axis] || origins[axis] > maximums[axis]) return false;
            continue;
        }
        auto first = (minimums[axis] - origins[axis]) / directions[axis];
        auto second = (maximums[axis] - origins[axis]) / directions[axis];
        if (first > second) std::swap(first, second);
        near_distance = std::max(near_distance, first);
        far_distance = std::min(far_distance, second);
        if (near_distance > far_distance) return false;
    }
    out_distance = near_distance;
    return true;
}

std::optional<double> ray_triangle_distance(
    const Vec3& origin,
    const Vec3& direction,
    const Vec3& first,
    const Vec3& second,
    const Vec3& third
) {
    constexpr double kEpsilon = 1.0e-9;
    const auto first_edge = subtract(second, first);
    const auto second_edge = subtract(third, first);
    const auto cross_direction = cross(direction, second_edge);
    const auto determinant = dot(first_edge, cross_direction);
    if (std::abs(determinant) < kEpsilon) return std::nullopt;
    const auto inverse_determinant = 1.0 / determinant;
    const auto origin_offset = subtract(origin, first);
    const auto u = dot(origin_offset, cross_direction) * inverse_determinant;
    if (u < -kEpsilon || u > 1.0 + kEpsilon) return std::nullopt;
    const auto cross_origin = cross(origin_offset, first_edge);
    const auto v = dot(direction, cross_origin) * inverse_determinant;
    if (v < -kEpsilon || u + v > 1.0 + kEpsilon) return std::nullopt;
    const auto distance = dot(second_edge, cross_origin) * inverse_determinant;
    if (distance <= kEpsilon) return std::nullopt;
    return distance;
}

bool kind_visible(ApiElementKind kind, std::uint64_t visible_kind_mask) {
    const auto kind_index = static_cast<std::uint32_t>(kind);
    return kind_index < 64 && (visible_kind_mask & (std::uint64_t{1} << kind_index)) != 0;
}

bool opening_kind(ApiElementKind kind) {
    return kind == ApiElementKind::Door || kind == ApiElementKind::Window;
}

std::optional<Vec3> point_at(
    const BimCacheChunkDTO& chunk,
    std::uint32_t index
) {
    const auto vertex_index = static_cast<std::size_t>(index);
    if (vertex_index >= chunk.positions.size() / 3) return std::nullopt;
    const auto offset = vertex_index * 3;
    return Vec3{
        .x = static_cast<double>(chunk.positions[offset]),
        .y = static_cast<double>(chunk.positions[offset + 1]),
        .z = static_cast<double>(chunk.positions[offset + 2]),
    };
}

void pick_chunk(
    const BimCacheChunkDTO& chunk,
    const Vec3& origin,
    const Vec3& direction,
    std::uint64_t visible_kind_mask,
    double& nearest_surface_distance,
    std::optional<ElementIdDTO>& nearest_surface,
    double& nearest_opening_distance,
    std::optional<ElementIdDTO>& nearest_opening
) {
    for (const auto& primitive : chunk.primitives) {
        if (!kind_visible(primitive.kind, visible_kind_mask) || primitive.index_count < 3) continue;
        double primitive_entry{};
        const auto maximum_distance = opening_kind(primitive.kind)
            ? nearest_opening_distance
            : nearest_surface_distance;
        if (!ray_bounds_distance(origin, direction, primitive.bounds, maximum_distance, primitive_entry)) continue;
        const auto first_index = static_cast<std::size_t>(primitive.first_index);
        if (first_index >= chunk.indices.size()) continue;
        const auto available_indices = chunk.indices.size() - first_index;
        const auto index_count = std::min<std::size_t>(primitive.index_count, available_indices);
        for (std::size_t offset = 0; offset + 2 < index_count; offset += 3) {
            const auto first = point_at(chunk, chunk.indices[first_index + offset]);
            const auto second = point_at(chunk, chunk.indices[first_index + offset + 1]);
            const auto third = point_at(chunk, chunk.indices[first_index + offset + 2]);
            if (!first.has_value() || !second.has_value() || !third.has_value()) continue;
            const auto distance = ray_triangle_distance(origin, direction, *first, *second, *third);
            if (!distance.has_value()) continue;
            if (opening_kind(primitive.kind)) {
                if (*distance < nearest_opening_distance) {
                    nearest_opening_distance = *distance;
                    nearest_opening = primitive.element_id;
                }
            } else if (*distance < nearest_surface_distance) {
                nearest_surface_distance = *distance;
                nearest_surface = primitive.element_id;
            }
        }
    }
}

struct ChunkKey {
    std::uint64_t level_id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    std::string material_category{};
    std::int32_t tile_x{};
    std::int32_t tile_y{};

    [[nodiscard]] auto as_tuple() const {
        return std::tie(level_id, kind, material_category, tile_x, tile_y);
    }

    bool operator<(const ChunkKey& other) const {
        return as_tuple() < other.as_tuple();
    }
};



std::string normalize_lowercase(std::string_view input) {
    std::string lower;
    lower.reserve(input.size());
    for (unsigned char c : input) {
        lower.push_back(static_cast<char>(std::tolower(c)));
    }
    return lower;
}

std::string normalize_wall_material_bucket(std::string_view mat_cat, std::string_view category_value) {
    const auto lower = normalize_lowercase(mat_cat);
    if (lower.find("glass") != std::string::npos || lower.find("curtain") != std::string::npos) return "glass";
    if (lower.find("brick") != std::string::npos || lower.find("masonry") != std::string::npos) return "brick";
    if (lower.find("concrete") != std::string::npos || lower.find("cmu") != std::string::npos) return "concrete";
    if (lower.find("plaster") != std::string::npos || lower.find("gypsum") != std::string::npos ||
        lower.find("drywall") != std::string::npos || lower.find("stucco") != std::string::npos) return "plaster";
    if (lower.find("wood") != std::string::npos || lower.find("timber") != std::string::npos) return "wood";
    if (lower.find("metal") != std::string::npos || lower.find("steel") != std::string::npos ||
        lower.find("aluminum") != std::string::npos) return "metal";
    if (lower.find("stone") != std::string::npos || lower.find("granite") != std::string::npos ||
        lower.find("marble") != std::string::npos) return "stone";
    if (lower.find("tile") != std::string::npos || lower.find("ceramic") != std::string::npos) return "tile";
    const auto cat_lower = normalize_lowercase(category_value);
    if (cat_lower.find("interior") != std::string::npos || cat_lower.find("partition") != std::string::npos) {
        return "plaster";
    }
    return "generic";
}

std::string normalize_floor_material_bucket(std::string_view mat_text) {
    const auto lower = normalize_lowercase(mat_text);
    if (lower.find("wood") != std::string::npos || lower.find("timber") != std::string::npos ||
        lower.find("parquet") != std::string::npos || lower.find("laminate") != std::string::npos) return "floor:wood";
    if (lower.find("tile") != std::string::npos || lower.find("ceramic") != std::string::npos ||
        lower.find("porcelain") != std::string::npos) return "floor:tile";
    if (lower.find("concrete") != std::string::npos || lower.find("screed") != std::string::npos) return "floor:concrete";
    if (lower.find("stone") != std::string::npos || lower.find("marble") != std::string::npos ||
        lower.find("granite") != std::string::npos || lower.find("paving") != std::string::npos) return "floor:stone";
    if (lower.find("carpet") != std::string::npos) return "floor:carpet";
    if (lower.find("grass") != std::string::npos || lower.find("turf") != std::string::npos ||
        lower.find("lawn") != std::string::npos) return "floor:grass";
    return "floor";
}

bool contains_any_token(std::string_view haystack, std::initializer_list<std::string_view> needles) {
    for (const auto needle : needles) {
        if (haystack.find(needle) != std::string_view::npos) return true;
    }
    return false;
}

bool is_neutral_grey_hex(const std::string& hex) {
    if (hex.size() < 7 || hex[0] != '#') return false;
    auto parse_byte = [](char hi, char lo, int& out) -> bool {
        auto hex_val = [](char c) -> int {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
            if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
            return -1;
        };
        int h = hex_val(hi), l = hex_val(lo);
        if (h < 0 || l < 0) return false;
        out = (h << 4) | l;
        return true;
    };
    int r = 0, g = 0, b = 0;
    if (!parse_byte(hex[1], hex[2], r) || !parse_byte(hex[3], hex[4], g) || !parse_byte(hex[5], hex[6], b)) {
        return false;
    }
    return std::abs(r - g) < 14 && std::abs(g - b) < 14 && std::abs(r - b) < 14;
}

std::string cache_material_category(const RenderSceneObjectDTO& object) {
    // Consolidate chunk keys into bounded canonical material buckets so large
    // multi-storey models do not shatter into thousands of tiny GPU draw calls.
    const auto underlay_it = object.metadata.find("is_context_underlay");
    if (underlay_it != object.metadata.end() && normalize_lowercase(underlay_it->second) == "true") {
        return "underlay:shell";
    }
    if (object.kind == ApiElementKind::Wall) {
        const auto is_glass = object.metadata.find("is_glass");
        const bool glass = (is_glass != object.metadata.end() && is_glass->second == "true") ||
                           object.material_category == "glass";
        if (glass) {
            return "wall:glass";
        }
        const auto category = object.metadata.find("wall_type_category");
        const auto mat_it = object.metadata.find("material_category");
        const std::string mat_cat = mat_it != object.metadata.end() && !mat_it->second.empty()
            ? mat_it->second
            : (object.material_category.empty() ? "brick" : object.material_category);
        const std::string category_value = category == object.metadata.end() ? "Generic" : category->second;
        return "wall:" + normalize_wall_material_bucket(mat_cat, category_value);
    }
    if (object.kind == ApiElementKind::Door) {
        return "wood";
    }
    if (object.kind == ApiElementKind::Roof) {
        return "roof";
    }
    if (object.kind == ApiElementKind::Slab || object.kind == ApiElementKind::FloorSystem) {
        std::string floor_tokens = object.material_category;
        if (const auto it = object.metadata.find("floor_type"); it != object.metadata.end() && it->second != "generic") {
            floor_tokens += " " + it->second;
        }
        if (const auto it = object.metadata.find("material_name"); it != object.metadata.end()) {
            floor_tokens += " " + it->second;
        }
        return normalize_floor_material_bucket(floor_tokens);
    }
    if (object.kind == ApiElementKind::Proxy) {
        const auto mep_it = object.metadata.find("mep_system_classification");
        const auto mep_name_it = object.metadata.find("mep_system_name");
        const auto disc_it = object.metadata.find("discipline");
        const auto hex_it = object.metadata.find("material_color");
        const auto mat_cat_it = object.metadata.find("material_category");
        const auto cat_it = object.metadata.find("category");
        const bool is_mep_proxy =
            (mep_it != object.metadata.end() && !mep_it->second.empty()) ||
            (mep_name_it != object.metadata.end() && !mep_name_it->second.empty()) ||
            (disc_it != object.metadata.end() && normalize_lowercase(disc_it->second) == "mep");

        if (is_mep_proxy) {
            const std::string cat_lower = cat_it != object.metadata.end() ? normalize_lowercase(cat_it->second) : "";
            const bool is_equipment_or_fixture =
                cat_lower.find("plumbing fixture") != std::string::npos ||
                cat_lower.find("mechanical equipment") != std::string::npos ||
                cat_lower.find("electrical equipment") != std::string::npos;

            std::string sys_tokens;
            if (mep_it != object.metadata.end()) sys_tokens += mep_it->second + " ";
            if (mep_name_it != object.metadata.end()) sys_tokens += mep_name_it->second;
            const std::string sys_lower = normalize_lowercase(sys_tokens);

            std::string resolved_hex;
            if (!is_equipment_or_fixture && !sys_lower.empty()) {
                if (sys_lower.find("hot water") != std::string::npos || sys_lower.find("dhw") != std::string::npos || sys_lower.find("gvs") != std::string::npos) {
                    resolved_hex = "#DC2626";
                } else if (sys_lower.find("cold water") != std::string::npos || sys_lower.find("dcw") != std::string::npos || sys_lower.find("hvs") != std::string::npos) {
                    resolved_hex = "#0284C7";
                } else if (sys_lower.find("vent") != std::string::npos) {
                    resolved_hex = "#84CC16";
                } else if (sys_lower.find("storm") != std::string::npos || sys_lower.find("drain") != std::string::npos) {
                    resolved_hex = "#0D9488";
                } else if (sys_lower.find("sanitary") != std::string::npos || sys_lower.find("waste") != std::string::npos || sys_lower.find("sewer") != std::string::npos) {
                    resolved_hex = "#15803D";
                } else if (sys_lower.find("fire") != std::string::npos || sys_lower.find("sprinkler") != std::string::npos) {
                    resolved_hex = "#EF4444";
                } else if (sys_lower.find("hydronic return") != std::string::npos || sys_lower.find("chw return") != std::string::npos) {
                    resolved_hex = "#2563EB";
                } else if (sys_lower.find("hydronic") != std::string::npos || sys_lower.find("heating") != std::string::npos) {
                    resolved_hex = "#EA580C";
                } else if (sys_lower.find("outside") != std::string::npos || sys_lower.find("fresh") != std::string::npos) {
                    resolved_hex = "#10B981";
                } else if (sys_lower.find("supply air") != std::string::npos) {
                    resolved_hex = "#0EA5E9";
                } else if (sys_lower.find("return air") != std::string::npos) {
                    resolved_hex = "#8B5CF6";
                } else if (sys_lower.find("exhaust air") != std::string::npos) {
                    resolved_hex = "#F59E0B";
                } else if (sys_lower.find("data") != std::string::npos || sys_lower.find("comm") != std::string::npos ||
                           sys_lower.find("security") != std::string::npos || sys_lower.find("telephone") != std::string::npos ||
                           sys_lower.find("nurse call") != std::string::npos) {
                    resolved_hex = "#7C3AED";
                } else if (sys_lower.find("power") != std::string::npos || sys_lower.find("circuit") != std::string::npos) {
                    resolved_hex = "#EA580C";
                } else if (sys_lower.find("lighting") != std::string::npos) {
                    resolved_hex = "#FACC15";
                }
            }
            if (resolved_hex.empty()) {
                if (cat_lower.find("fire alarm") != std::string::npos || cat_lower.find("sprinkler") != std::string::npos) {
                    resolved_hex = "#EF4444";
                } else if (cat_lower.find("cable tray") != std::string::npos) {
                    resolved_hex = "#B45309";
                } else if (cat_lower.find("conduit") != std::string::npos) {
                    resolved_hex = "#D97706";
                } else if (cat_lower.find("wire") != std::string::npos) {
                    resolved_hex = "#E11D48";
                } else if (cat_lower.find("lighting fixture") != std::string::npos) {
                    resolved_hex = "#FACC15";
                } else if (cat_lower.find("lighting device") != std::string::npos) {
                    resolved_hex = "#FBBF24";
                } else if (cat_lower.find("electrical equipment") != std::string::npos) {
                    resolved_hex = "#EA580C";
                } else if (cat_lower.find("electrical fixture") != std::string::npos) {
                    resolved_hex = "#F97316";
                } else if (cat_lower.find("data device") != std::string::npos || cat_lower.find("communication") != std::string::npos ||
                           cat_lower.find("security") != std::string::npos || cat_lower.find("telephone") != std::string::npos ||
                           cat_lower.find("nurse call") != std::string::npos) {
                    resolved_hex = "#7C3AED";
                } else if (cat_lower.find("plumbing fixture") != std::string::npos) {
                    resolved_hex = "#E2E8F0";
                } else if (cat_lower.find("mechanical equipment") != std::string::npos) {
                    resolved_hex = "#475569";
                } else if (cat_lower.find("air terminal") != std::string::npos) {
                    resolved_hex = "#38BDF8";
                } else if (cat_lower.find("duct") != std::string::npos) {
                    resolved_hex = "#0EA5E9";
                } else if (cat_lower.find("pipe") != std::string::npos) {
                    resolved_hex = "#0284C7";
                }
            }

            const std::string raw_hex = hex_it != object.metadata.end() ? hex_it->second : "";
            const bool is_default_mat = mat_cat_it != object.metadata.end() && normalize_lowercase(mat_cat_it->second) == "default";
            if (!resolved_hex.empty() &&
                (raw_hex.empty() || is_default_mat || is_neutral_grey_hex(raw_hex) ||
                 raw_hex == "#0284C7" || raw_hex == "#0EA5E9")) {
                return "detail:" + resolved_hex;
            }
            if (!raw_hex.empty()) {
                return "detail:" + raw_hex;
            }
            if (!resolved_hex.empty()) {
                return "detail:" + resolved_hex;
            }
        }
        std::string search_text;
        for (const char* key : {"category", "Category", "family_name", "type_name", "name", "element_name"}) {
            if (const auto it = object.metadata.find(key); it != object.metadata.end() && !it->second.empty()) {
                search_text += ' ';
                search_text += it->second;
            }
        }
        const auto lower = normalize_lowercase(search_text);
        const auto mat_lower = normalize_lowercase(object.material_category);

        const bool is_detail = contains_any_token(lower, {
            "furniture", "planting", "tree", "shrub", "entourage", "parking",
            "mullion", "railing", "baluster", "electrical", "lighting",
            "plumbing", "sprinkler", "mechanical", "duct", "pipe", "conduit",
            "cable tray", "specialty equipment", "speciality equipment",
            "casework", "chair", "table", "desk", "sofa", "bed", "sink",
            "toilet", "fixture", "appliance", "vehicle", "car"
        });
        if (is_detail) {
            if (contains_any_token(lower, {"glass", "glazed", "shisha"}) || mat_lower == "glass") {
                return "detail:glass";
            }
            if (contains_any_token(lower, {"plant", "planting", "tree", "shrub", "entourage", "bush", "foliage", "leaf", "leaves", "daraxt", "buta", "flower", "vegetation", "flora"}) ||
                contains_any_token(mat_lower, {"plant", "planting", "tree", "shrub", "foliage", "leaf", "leaves", "grass"})) {
                return "detail:foliage";
            }
            if (contains_any_token(lower, {"wood", "timber", "furniture", "casework", "chair", "table", "desk"}) || mat_lower == "wood") {
                return "detail:wood";
            }
            if (contains_any_token(lower, {"metal", "steel", "aluminum", "aluminium", "mullion", "railing", "pipe", "duct"}) || mat_lower == "metal") {
                return "detail:metal";
            }
            return "detail:generic";
        }

        if (contains_any_token(lower, {"glass", "glazed", "curtain", "shisha", "window"})) {
            return "glass";
        }
        if (contains_any_token(lower, {"door", "flush", "wood", "timber"})) {
            return "wood";
        }
        if (lower.find("roof") != std::string::npos) {
            return "roof";
        }
        if (contains_any_token(lower, {"floor", "slab"})) {
            return "floor";
        }
        if (contains_any_token(lower, {"wall", "partition", "rainscreen", "brick"})) {
            return "wall:brick";
        }
        if (lower.find("stair") != std::string::npos) {
            return "stair";
        }
    }
    return object.material_category.empty() ? "generic" : object.material_category;
}

} // namespace

BimCacheSourceDTO source_signature(const std::string& source_ifc_path) {
    if (source_ifc_path.empty()) {
        return BimCacheSourceDTO{
            .source_path = "",
            .source_size_bytes = 0,
            .source_modified_ticks = 0,
            .source_fingerprint = 0,
        };
    }
    const fs::path source(source_ifc_path);
    if (!fs::exists(source) || !fs::is_regular_file(source)) {
        return BimCacheSourceDTO{
            .source_path = source_ifc_path,
            .source_size_bytes = 0,
            .source_modified_ticks = 0,
            .source_fingerprint = static_cast<std::uint64_t>(std::hash<std::string>{}(source_ifc_path)),
        };
    }
    const auto modified = fs::last_write_time(source).time_since_epoch().count();
    return BimCacheSourceDTO{
        .source_path = fs::absolute(source).lexically_normal().string(),
        .source_size_bytes = fs::file_size(source),
        .source_modified_ticks = static_cast<std::int64_t>(modified),
        .source_fingerprint = source_fingerprint(source),
    };
}

BimCacheSceneDTO compile(
    const RenderSceneDTO& scene,
    BimCacheSourceDTO source,
    const BimCacheChunkingPolicy& policy
) {
    if (!std::isfinite(policy.seed_tile_size_meters) || policy.seed_tile_size_meters <= 0.0) {
        throw std::runtime_error("BIM cache chunk seed size must be finite and positive");
    }
    BimCacheSceneDTO compiled;
    compiled.format_version = kBimCacheFormatVersion;
    compiled.scene_compiler_version = kBimCacheSceneCompilerVersion;
    compiled.object_mapping_version = kBimCacheObjectMappingVersion;
    compiled.format_flags = kBimCacheFormatFlags;
    compiled.chunk_seed_tile_size_meters = policy.seed_tile_size_meters;
    compiled.engine_version = std::string(tbe::core::TBE_ENGINE_VERSION);
    compiled.source = std::move(source);
    compiled.levels = scene.levels;
    compiled.source_object_count = scene.objects.size();
    compiled.source_triangle_count = scene.index_count / 3;

    std::map<ChunkKey, std::size_t> chunk_by_key;
    for (const auto& object : scene.objects) {
        if (object.mesh.positions.empty() || object.mesh.indices.size() < 3 || !is_finite_bounds(object.bounds)) {
            continue;
        }
        const auto center = bounds_center(object.bounds);
        const ChunkKey key{
            .level_id = object.level_id.value,
            .kind = object.kind,
            .material_category = cache_material_category(object),
            .tile_x = static_cast<std::int32_t>(std::floor(center.x / policy.seed_tile_size_meters)),
            .tile_y = static_cast<std::int32_t>(std::floor(center.y / policy.seed_tile_size_meters)),
        };
        auto [found, inserted] = chunk_by_key.emplace(key, compiled.chunks.size());
        if (inserted) {
            compiled.chunks.push_back(BimCacheChunkDTO{
                .level_id = object.level_id,
                .material_category = key.material_category,
                .tile_x = key.tile_x,
                .tile_y = key.tile_y,
                .bounds = object.bounds,
            });
        }
        auto& chunk = compiled.chunks[found->second];
        const auto vertex_offset = chunk.positions.size() / 3;
        const auto first_index = chunk.indices.size();
        if (vertex_offset > std::numeric_limits<std::uint32_t>::max() ||
            first_index > std::numeric_limits<std::uint32_t>::max() ||
            object.mesh.indices.size() > std::numeric_limits<std::uint32_t>::max()) {
            throw std::runtime_error("BIM cache chunk exceeds 32-bit GPU buffer limits");
        }
        std::vector<std::uint8_t> valid_vertex(object.mesh.positions.size(), 1);
        for (std::size_t v_idx = 0; v_idx < object.mesh.positions.size(); ++v_idx) {
            const auto& point = object.mesh.positions[v_idx];
            if (!std::isfinite(point.x) || !std::isfinite(point.y) || !std::isfinite(point.z)) {
                valid_vertex[v_idx] = 0;
            }
        }
        const auto is_valid_triangle = [&](std::uint32_t i0, std::uint32_t i1, std::uint32_t i2) {
            if (i0 >= object.mesh.positions.size() ||
                i1 >= object.mesh.positions.size() ||
                i2 >= object.mesh.positions.size()) {
                return false;
            }
            if (!valid_vertex[i0] || !valid_vertex[i1] || !valid_vertex[i2]) return false;
            if (i0 == i1 || i1 == i2 || i2 == i0) return false;
            const auto& p0 = object.mesh.positions[i0];
            const auto& p1 = object.mesh.positions[i1];
            const auto& p2 = object.mesh.positions[i2];
            const auto c = cross(subtract(p1, p0), subtract(p2, p0));
            return dot(c, c) >= 1.0e-20;
        };

        // Emit triangles with crease-aware vertex splitting (dot >= 0.75, ~41 deg):
        // smooth curved shells keep shared vertices while 90-degree corners split
        // cleanly so vertex tangent/normal generation never blurs hard edges.
        const auto emit_split_triangles = [&](const std::vector<std::array<std::uint32_t, 3>>& tris) {
            if (tris.empty()) return;
            const auto vcount = object.mesh.positions.size();
            std::vector<Vec3> face_normals(tris.size());
            std::vector<std::vector<std::size_t>> vert_tris(vcount);
            for (std::size_t ti = 0; ti < tris.size(); ++ti) {
                const auto i0 = tris[ti][0];
                const auto i1 = tris[ti][1];
                const auto i2 = tris[ti][2];
                const auto c = cross(
                    subtract(object.mesh.positions[i1], object.mesh.positions[i0]),
                    subtract(object.mesh.positions[i2], object.mesh.positions[i0])
                );
                const auto len = std::sqrt(dot(c, c));
                face_normals[ti] = len > 1.0e-12
                    ? Vec3{c.x / len, c.y / len, c.z / len}
                    : Vec3{0.0, 0.0, 1.0};
                vert_tris[i0].push_back(ti);
                vert_tris[i1].push_back(ti);
                vert_tris[i2].push_back(ti);
            }

            std::vector<std::array<std::uint32_t, 3>> out_tris(tris.size());
            constexpr double kCreaseDotThreshold = 0.75;
            for (std::size_t vi = 0; vi < vcount; ++vi) {
                const auto& inc = vert_tris[vi];
                if (inc.empty()) continue;
                const auto& pt = object.mesh.positions[vi];

                struct SmoothGroup {
                    Vec3 ref_normal{};
                    std::uint32_t emitted_index{};
                };
                std::vector<SmoothGroup> groups;
                groups.reserve(2);

                for (const auto ti : inc) {
                    const auto& n = face_normals[ti];
                    std::uint32_t target_idx = std::numeric_limits<std::uint32_t>::max();
                    for (const auto& g : groups) {
                        if (dot(n, g.ref_normal) >= kCreaseDotThreshold) {
                            target_idx = g.emitted_index;
                            break;
                        }
                    }
                    if (target_idx == std::numeric_limits<std::uint32_t>::max()) {
                        const auto next_vertex = chunk.positions.size() / 3;
                        if (next_vertex > std::numeric_limits<std::uint32_t>::max()) {
                            throw std::runtime_error("BIM cache chunk exceeds 32-bit GPU buffer limits");
                        }
                        target_idx = static_cast<std::uint32_t>(next_vertex);
                        chunk.positions.push_back(static_cast<float>(pt.x));
                        chunk.positions.push_back(static_cast<float>(pt.y));
                        chunk.positions.push_back(static_cast<float>(pt.z));
                        groups.push_back(SmoothGroup{n, target_idx});
                    }
                    for (int corner = 0; corner < 3; ++corner) {
                        if (tris[ti][corner] == vi) {
                            out_tris[ti][corner] = target_idx;
                        }
                    }
                }
            }
            for (const auto& tri : out_tris) {
                chunk.indices.push_back(tri[0]);
                chunk.indices.push_back(tri[1]);
                chunk.indices.push_back(tri[2]);
            }
        };

        const auto parts = split_compound_ifc_proxy(object);
        if (parts.empty()) {
            std::vector<std::array<std::uint32_t, 3>> valid_tris;
            valid_tris.reserve(object.mesh.indices.size() / 3);
            for (std::size_t idx = 0; idx + 2 < object.mesh.indices.size(); idx += 3) {
                const auto i0 = object.mesh.indices[idx];
                const auto i1 = object.mesh.indices[idx + 1];
                const auto i2 = object.mesh.indices[idx + 2];
                if (!is_valid_triangle(i0, i1, i2)) continue;
                valid_tris.push_back({i0, i1, i2});
            }
            emit_split_triangles(valid_tris);
            const auto emitted_index_count = chunk.indices.size() - first_index;
            if (emitted_index_count > 0) {
                chunk.primitives.push_back(BimCachePrimitiveDTO{
                    .element_id = object.element_id,
                    .kind = object.kind,
                    .revision = object.revision,
                    .first_index = static_cast<std::uint32_t>(first_index),
                    .index_count = static_cast<std::uint32_t>(emitted_index_count),
                    .bounds = object.bounds,
                    .feature_edges = object.feature_edges,
                    .metadata = cache_primitive_metadata(object),
                });
            }
        } else {
            for (std::size_t part_index = 0; part_index < parts.size(); ++part_index) {
                const auto& part = parts[part_index];
                const auto part_first_index = chunk.indices.size();
                std::vector<std::array<std::uint32_t, 3>> part_tris;
                part_tris.reserve(part.triangle_indices.size());
                for (const auto triangle_index : part.triangle_indices) {
                    const auto source_index = static_cast<std::size_t>(triangle_index) * 3;
                    if (source_index + 2 >= object.mesh.indices.size()) continue;
                    const auto i0 = object.mesh.indices[source_index];
                    const auto i1 = object.mesh.indices[source_index + 1];
                    const auto i2 = object.mesh.indices[source_index + 2];
                    if (!is_valid_triangle(i0, i1, i2)) continue;
                    part_tris.push_back({i0, i1, i2});
                }
                emit_split_triangles(part_tris);
                const auto part_index_count = chunk.indices.size() - part_first_index;
                if (part_index_count == 0) continue;
                chunk.primitives.push_back(BimCachePrimitiveDTO{
                    .element_id = virtual_ifc_part_id(object.element_id, part_index),
                    .kind = object.kind,
                    .revision = object.revision,
                    .first_index = static_cast<std::uint32_t>(part_first_index),
                    .index_count = static_cast<std::uint32_t>(part_index_count),
                    .bounds = part.bounds,
                    .metadata = cache_primitive_metadata(object),
                });
            }
        }
        chunk.bounds = union_bounds(chunk.bounds, object.bounds);
    }

    if (!compiled.chunks.empty()) {
        std::vector<std::uint32_t> chunk_indices(compiled.chunks.size());
        for (std::size_t index = 0; index < chunk_indices.size(); ++index) {
            chunk_indices[index] = static_cast<std::uint32_t>(index);
        }
        (void)build_bvh(compiled, chunk_indices, 0, chunk_indices.size());
    }
    return compiled;
}

std::optional<ElementIdDTO> pick(
    const BimCacheSceneDTO& scene,
    const Vec3& ray_origin,
    const Vec3& ray_direction,
    std::uint64_t visible_kind_mask
) {
    if (!std::isfinite(ray_origin.x) || !std::isfinite(ray_origin.y) || !std::isfinite(ray_origin.z) ||
        !std::isfinite(ray_direction.x) || !std::isfinite(ray_direction.y) || !std::isfinite(ray_direction.z) ||
        dot(ray_direction, ray_direction) < 1.0e-18) {
        return std::nullopt;
    }

    auto nearest_surface_distance = std::numeric_limits<double>::infinity();
    auto nearest_opening_distance = std::numeric_limits<double>::infinity();
    std::optional<ElementIdDTO> nearest_surface;
    std::optional<ElementIdDTO> nearest_opening;
    const auto visit_chunk = [&](std::uint32_t chunk_index) {
        if (chunk_index >= scene.chunks.size()) return;
        const auto& chunk = scene.chunks[chunk_index];
        if (chunk.material_category.rfind("underlay:", 0) == 0) return;
        double entry_distance{};
        if (!ray_bounds_distance(
                ray_origin,
                ray_direction,
                chunk.bounds,
                std::max(nearest_surface_distance, nearest_opening_distance),
                entry_distance
            )) {
            return;
        }
        pick_chunk(
            chunk,
            ray_origin,
            ray_direction,
            visible_kind_mask,
            nearest_surface_distance,
            nearest_surface,
            nearest_opening_distance,
            nearest_opening
        );
    };

    if (scene.bvh_nodes.empty()) {
        for (std::size_t index = 0; index < scene.chunks.size(); ++index) {
            visit_chunk(static_cast<std::uint32_t>(index));
        }
    } else {
        std::vector<std::int32_t> pending_nodes{0};
        while (!pending_nodes.empty()) {
            const auto node_index = pending_nodes.back();
            pending_nodes.pop_back();
            if (node_index < 0 || static_cast<std::size_t>(node_index) >= scene.bvh_nodes.size()) continue;
            const auto& node = scene.bvh_nodes[static_cast<std::size_t>(node_index)];
            double entry_distance{};
            if (!ray_bounds_distance(
                    ray_origin,
                    ray_direction,
                    node.bounds,
                    std::max(nearest_surface_distance, nearest_opening_distance),
                    entry_distance
                )) {
                continue;
            }
            if (node.chunk_count > 0) {
                const auto first_chunk = static_cast<std::size_t>(node.first_chunk);
                const auto available_chunks = first_chunk <= scene.bvh_chunk_indices.size()
                    ? scene.bvh_chunk_indices.size() - first_chunk
                    : 0;
                const auto chunk_count = std::min<std::size_t>(node.chunk_count, available_chunks);
                for (std::size_t offset = 0; offset < chunk_count; ++offset) {
                    visit_chunk(scene.bvh_chunk_indices[first_chunk + offset]);
                }
            } else {
                if (node.left_child >= 0) pending_nodes.push_back(node.left_child);
                if (node.right_child >= 0) pending_nodes.push_back(node.right_child);
            }
        }
    }

    // Door/window panels are intentionally slightly inset in their hosts.
    // Matching the normal renderer's preference keeps a tap on an opening
    // from always resolving to its wall face.
    if (nearest_opening.has_value() &&
        (!nearest_surface.has_value() || nearest_opening_distance <= nearest_surface_distance + 0.35)) {
        return nearest_opening;
    }
    return nearest_surface;
}



BimCacheStatsDTO stats_for(const BimCacheSceneDTO& scene, std::size_t byte_size, bool source_valid) {
    std::size_t primitive_count = 0;
    for (const auto& chunk : scene.chunks) primitive_count += chunk.primitives.size();
    return BimCacheStatsDTO{
        .format_version = scene.format_version,
        .source_valid = source_valid,
        .source_object_count = scene.source_object_count,
        .source_triangle_count = scene.source_triangle_count,
        .chunk_count = scene.chunks.size(),
        .primitive_count = primitive_count,
        .bvh_node_count = scene.bvh_nodes.size(),
        .byte_size = byte_size,
    };
}

} // namespace tbe::api::runtime_cache
