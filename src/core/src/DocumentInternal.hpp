#pragma once

#include "tbe/core/Document.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numbers>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <utility>
#include <string>
#include <string_view>
#include <vector>
#include <map>
#include <optional>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::core::detail {

inline constexpr auto epsilon = 1.0e-9;

inline double length(const Line2& line) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

inline double wall_centerline_length(const WallData& wall) {
    if (wall.arc.has_value()) {
        return std::abs(wall.arc->radius_meters * wall.arc->sweep_radians);
    }
    return length(wall.axis);
}

inline std::vector<Point2> wall_path_points(const WallData& wall) {
    if (!wall.arc.has_value()) {
        return {wall.axis.start, wall.axis.end};
    }

    const auto& arc = *wall.arc;
    const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
    const auto segment_count = std::clamp(
        static_cast<int>(std::ceil(path_length / 0.18)),
        16,
        96
    );
    std::vector<Point2> points;
    points.reserve(static_cast<std::size_t>(segment_count) + 1);
    for (int index = 0; index <= segment_count; ++index) {
        const auto fraction = static_cast<double>(index) /
            static_cast<double>(segment_count);
        const auto angle = arc.start_angle_radians +
            (arc.sweep_radians * fraction);
        points.push_back(Point2{
            .x = arc.center.x + (std::cos(angle) * arc.radius_meters),
            .y = arc.center.y + (std::sin(angle) * arc.radius_meters),
        });
    }
    if (!points.empty()) {
        points.front() = wall.axis.start;
        points.back() = wall.axis.end;
    }
    return points;
}

inline Point2 add(Point2 left, Point2 right) {
    return Point2{.x = left.x + right.x, .y = left.y + right.y};
}

inline Point2 subtract(Point2 left, Point2 right) {
    return Point2{.x = left.x - right.x, .y = left.y - right.y};
}

inline Point2 scale(Point2 value, double factor) {
    return Point2{.x = value.x * factor, .y = value.y * factor};
}

inline Point2 unit_direction(Line2 line) {
    const auto line_length = length(line);
    return Point2{
        .x = (line.end.x - line.start.x) / line_length,
        .y = (line.end.y - line.start.y) / line_length,
    };
}

inline Point2 perpendicular_left(Point2 direction) {
    return Point2{.x = -direction.y, .y = direction.x};
}

inline bool between(double value, double first, double second) {
    return value >= (std::min(first, second) - epsilon) && value <= (std::max(first, second) + epsilon);
}

inline bool same_point(Point2 first, Point2 second) {
    return std::abs(first.x - second.x) < epsilon && std::abs(first.y - second.y) < epsilon;
}

inline void append_unique(std::vector<ElementId>& values, ElementId value) {
    if (std::find(values.begin(), values.end(), value) == values.end()) {
        values.push_back(value);
    }
}

inline std::optional<Point2> line_intersection(Line2 first, Line2 second) {
    const auto x1 = first.start.x;
    const auto y1 = first.start.y;
    const auto x2 = first.end.x;
    const auto y2 = first.end.y;
    const auto x3 = second.start.x;
    const auto y3 = second.start.y;
    const auto x4 = second.end.x;
    const auto y4 = second.end.y;

    const auto denominator = ((x1 - x2) * (y3 - y4)) - ((y1 - y2) * (x3 - x4));
    if (std::abs(denominator) < epsilon) {
        return std::nullopt;
    }

    const auto px = (((x1 * y2) - (y1 * x2)) * (x3 - x4) - (x1 - x2) * ((x3 * y4) - (y3 * x4))) / denominator;
    const auto py = (((x1 * y2) - (y1 * x2)) * (y3 - y4) - (y1 - y2) * ((x3 * y4) - (y3 * x4))) / denominator;

    return Point2{.x = px, .y = py};
}

inline std::optional<Point2> segment_intersection(Line2 first, Line2 second) {
    const auto intersection = line_intersection(first, second);
    if (!intersection.has_value()) {
        return std::nullopt;
    }
    if (!between(intersection->x, first.start.x, first.end.x) ||
        !between(intersection->y, first.start.y, first.end.y) ||
        !between(intersection->x, second.start.x, second.end.x) ||
        !between(intersection->y, second.start.y, second.end.y)) {
        return std::nullopt;
    }
    return intersection;
}

inline bool is_endpoint(Point2 point, Line2 line) {
    return same_point(point, line.start) || same_point(point, line.end);
}

inline std::string escape_json(std::string_view value) {
    std::string escaped;
    for (const auto ch : value) {
        if (ch == '"' || ch == '\\') {
            escaped.push_back('\\');
        }
        escaped.push_back(ch);
    }
    return escaped;
}

inline std::string escape_xml(std::string_view value) {
    std::string escaped;
    escaped.reserve(value.size());
    for (const auto ch : value) {
        switch (ch) {
        case '&': escaped.append("&amp;"); break;
        case '<': escaped.append("&lt;"); break;
        case '>': escaped.append("&gt;"); break;
        case '"': escaped.append("&quot;"); break;
        case '\'': escaped.append("&apos;"); break;
        default: escaped.push_back(ch); break;
        }
    }
    return escaped;
}

inline std::string svg_element_kind_name(ElementKind kind) {
    switch (kind) {
    case ElementKind::Level: return "level";
    case ElementKind::Wall: return "wall";
    case ElementKind::Door: return "door";
    case ElementKind::Window: return "window";
    case ElementKind::Room: return "room";
    case ElementKind::Roof: return "roof";
    case ElementKind::Column: return "column";
    case ElementKind::Beam: return "beam";
    case ElementKind::Stair: return "stair";
    case ElementKind::Slab: return "slab";
    case ElementKind::Proxy: return "proxy";
    }
    return "unknown";
}

inline std::string svg_hit_kind_name(ElementKind kind) {
    switch (kind) {
    case ElementKind::Wall: return "wall_body";
    case ElementKind::Door:
    case ElementKind::Window: return "opening";
    case ElementKind::Room: return "room_interior";
    case ElementKind::Roof: return "roof";
    case ElementKind::Column: return "column";
    case ElementKind::Beam: return "beam";
    case ElementKind::Stair: return "stair";
    case ElementKind::Slab: return "slab";
    case ElementKind::Proxy: return "proxy";
    case ElementKind::Level: return "level";
    }
    return "unknown";
}

inline std::string material_category_label(MaterialCategory category) {
    switch (category) {
    case MaterialCategory::Structural: return "structural";
    case MaterialCategory::Finish: return "finish";
    case MaterialCategory::Insulation: return "insulation";
    case MaterialCategory::Glass: return "glass";
    case MaterialCategory::Generic: return "generic";
    }
    return "generic";
}

inline void normalize_wall_layer_semantics(
    std::vector<WallAssemblyLayer>& layers,
    int& core_start_layer,
    int& core_end_layer
) {
    for (auto& layer : layers) {
        if (layer.side == WallLayerSide::Unspecified) {
            if (layer.function == WallLayerFunction::ExteriorFinish) {
                layer.side = WallLayerSide::Exterior;
            } else if (layer.function == WallLayerFunction::InteriorFinish) {
                layer.side = WallLayerSide::Interior;
            }
        }
    }

    if (core_start_layer >= 0 || core_end_layer >= 0) {
        if (core_start_layer >= 0 && core_end_layer >= core_start_layer &&
            core_end_layer < static_cast<int>(layers.size())) {
            for (std::size_t index = 0; index < layers.size(); ++index) {
                if (static_cast<int>(index) >= core_start_layer &&
                    static_cast<int>(index) <= core_end_layer) {
                    layers[index].function = WallLayerFunction::Core;
                } else if (layers[index].function == WallLayerFunction::Core) {
                    layers[index].function = WallLayerFunction::Generic;
                }
            }
        }
        return;
    }

    int first_core = -1;
    int last_core = -1;
    for (std::size_t index = 0; index < layers.size(); ++index) {
        if (layers[index].function != WallLayerFunction::Core) {
            continue;
        }
        if (first_core < 0) {
            first_core = static_cast<int>(index);
        }
        last_core = static_cast<int>(index);
    }
    core_start_layer = first_core;
    core_end_layer = last_core;
}

inline void normalize_layered_assembly_semantics(LayeredAssemblyData& assembly) {
    normalize_wall_layer_semantics(
        assembly.layers,
        assembly.core_start_layer,
        assembly.core_end_layer
    );
}

inline bool has_duplicate_points(const std::vector<Point2>& points) {
    for (std::size_t index = 0; index < points.size(); ++index) {
        for (std::size_t other = index + 1; other < points.size(); ++other) {
            if (same_point(points[index], points[other])) {
                return true;
            }
        }
    }
    return false;
}

inline bool polygon_has_self_intersection(const std::vector<Point2>& polygon) {
    if (polygon.size() < 4) {
        return false;
    }
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const Line2 first{
            .start = polygon[index],
            .end = polygon[(index + 1) % polygon.size()],
        };
        for (std::size_t other = index + 1; other < polygon.size(); ++other) {
            const auto first_next = (index + 1) % polygon.size();
            const auto other_next = (other + 1) % polygon.size();
            if (index == other || first_next == other || other_next == index) {
                continue;
            }
            const Line2 second{
                .start = polygon[other],
                .end = polygon[other_next],
            };
            const auto intersection = segment_intersection(first, second);
            if (intersection.has_value()) {
                return true;
            }
        }
    }
    return false;
}

inline bool valid_gable_profile(const std::vector<Point2>& polygon) {
    if (polygon.size() != 4 || polygon_has_self_intersection(polygon)) return false;
    double min_x = polygon.front().x, max_x = min_x, min_y = polygon.front().y, max_y = min_y;
    for (const auto& point : polygon) {
        min_x = std::min(min_x, point.x); max_x = std::max(max_x, point.x);
        min_y = std::min(min_y, point.y); max_y = std::max(max_y, point.y);
    }
    const double dx = max_x - min_x;
    const double dy = max_y - min_y;
    if (dx < 0.2 || dy < 0.2) return false;
    const std::vector<Point2> expected = {{min_x, min_y}, {max_x, min_y}, {max_x, max_y}, {min_x, max_y}};
    for (std::size_t offset = 0; offset < 4; ++offset) {
        bool match_fwd = true;
        for (std::size_t i = 0; i < 4; ++i) {
            if (std::hypot(polygon[i].x - expected[(i + offset) % 4].x, polygon[i].y - expected[(i + offset) % 4].y) > 1.0e-3) {
                match_fwd = false;
                break;
            }
        }
        if (match_fwd) return true;
        bool match_rev = true;
        for (std::size_t i = 0; i < 4; ++i) {
            const auto rev_idx = (offset + 4 - i) % 4;
            if (std::hypot(polygon[i].x - expected[rev_idx].x, polygon[i].y - expected[rev_idx].y) > 1.0e-3) {
                match_rev = false;
                break;
            }
        }
        if (match_rev) return true;
    }
    return false;
}

inline bool near(double first, double second) {
    return std::abs(first - second) < epsilon;
}

inline bool interval_covered(double query_min, double query_max, double range_min, double range_max) {
    return query_min >= (range_min - epsilon) && query_max <= (range_max + epsilon);
}

inline double polygon_signed_area(const std::vector<Point2>& polygon) {
    auto value = 0.0;
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const auto& current = polygon[index];
        const auto& next = polygon[(index + 1) % polygon.size()];
        value += (current.x * next.y) - (next.x * current.y);
    }
    return value / 2.0;
}

inline double polygon_area(const std::vector<Point2>& polygon) {
    return std::abs(polygon_signed_area(polygon));
}

inline std::vector<Point2> simplify_polygon(std::vector<Point2> polygon) {
    if (polygon.size() <= 2) {
        return polygon;
    }

    std::vector<Point2> unique_points;
    unique_points.reserve(polygon.size());
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        if (unique_points.empty() || !same_point(unique_points.back(), polygon[index])) {
            unique_points.push_back(polygon[index]);
        }
    }
    if (unique_points.size() > 1 && same_point(unique_points.front(), unique_points.back())) {
        unique_points.pop_back();
    }
    if (unique_points.size() <= 2) {
        return unique_points;
    }

    std::vector<Point2> simplified;
    simplified.reserve(unique_points.size());
    for (std::size_t index = 0; index < unique_points.size(); ++index) {
        const auto previous = unique_points[(index + unique_points.size() - 1) % unique_points.size()];
        const auto current = unique_points[index];
        const auto next = unique_points[(index + 1) % unique_points.size()];

        const auto collinear_x = near(previous.x, current.x) && near(current.x, next.x);
        const auto collinear_y = near(previous.y, current.y) && near(current.y, next.y);
        const auto cross = (current.x - previous.x) * (next.y - current.y) - (current.y - previous.y) * (next.x - current.x);
        if (collinear_x || collinear_y || std::abs(cross) < 1e-5) {
            continue;
        }
        simplified.push_back(current);
    }
    return simplified.size() >= 3 ? simplified : unique_points;
}

inline MeshBuffer extrude_polygon_mesh(const std::vector<Point2>& polygon, double thickness, double elevation_offset) {
    MeshBuffer mesh;
    const auto vertex_count = polygon.size();
    if (vertex_count < 3 || thickness <= 0.0) {
        return mesh;
    }

    for (const auto& point : polygon) {
        mesh.vertices.push_back(Point3{.x = point.x, .y = point.y, .z = elevation_offset});
    }
    for (const auto& point : polygon) {
        mesh.vertices.push_back(Point3{.x = point.x, .y = point.y, .z = elevation_offset + thickness});
    }

    const auto top_triangles = triangulate_simple_polygon(polygon);
    for (std::size_t index = 0; index + 2 < top_triangles.size(); index += 3) {
        const auto first = top_triangles[index];
        const auto second = top_triangles[index + 1];
        const auto third = top_triangles[index + 2];
        mesh.indices.push_back(first);
        mesh.indices.push_back(second);
        mesh.indices.push_back(third);

        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + third));
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + second));
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + first));
    }

    for (std::uint32_t index = 0; index < vertex_count; ++index) {
        const auto next = (index + 1) % static_cast<std::uint32_t>(vertex_count);
        mesh.indices.push_back(index);
        mesh.indices.push_back(next);
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + next));
        mesh.indices.push_back(index);
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + next));
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + index));
    }

    return mesh;
}

inline double layered_assembly_total_thickness(const LayeredAssemblyData& assembly) {
    auto total = 0.0;
    for (const auto& layer : assembly.layers) {
        total += layer.thickness_meters;
    }
    return total;
}

inline Revision cache_assembly_revision(const LayeredAssemblyData* assembly) {
    return assembly == nullptr ? 0 : assembly->revision;
}

inline MeshBuffer build_layered_slab_mesh(
    const std::vector<Point2>& polygon,
    const LayeredAssemblyData& assembly,
    double elevation_offset
) {
    MeshBuffer mesh;
    auto layer_elevation = elevation_offset;
    for (const auto& layer : assembly.layers) {
        const auto layer_mesh = extrude_polygon_mesh(polygon, layer.thickness_meters, layer_elevation);
        const auto vertex_offset = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.insert(mesh.vertices.end(), layer_mesh.vertices.begin(), layer_mesh.vertices.end());
        for (const auto index : layer_mesh.indices) {
            mesh.indices.push_back(vertex_offset + index);
        }
        mesh.triangle_material_ids.insert(
            mesh.triangle_material_ids.end(),
            layer_mesh.indices.size() / 3,
            layer.material_id
        );
        layer_elevation += layer.thickness_meters;
    }
    return mesh;
}

inline void append_mesh_with_material(
    MeshBuffer& target,
    const MeshBuffer& source,
    double z_offset,
    ElementId material_id
) {
    const auto vertex_offset = static_cast<std::uint32_t>(target.vertices.size());
    target.vertices.reserve(target.vertices.size() + source.vertices.size());
    for (const auto& vertex : source.vertices) {
        target.vertices.push_back(Point3{
            .x = vertex.x,
            .y = vertex.y,
            .z = vertex.z + z_offset,
        });
    }
    target.indices.reserve(target.indices.size() + source.indices.size());
    for (const auto index : source.indices) {
        target.indices.push_back(vertex_offset + index);
    }
    target.triangle_material_ids.insert(
        target.triangle_material_ids.end(),
        source.indices.size() / 3,
        material_id
    );
}

inline bool point_in_polygon(Point2 point, const std::vector<Point2>& polygon) {
    if (polygon.size() < 3) return false;
    bool inside = false;
    for (std::size_t i = 0, j = polygon.size() - 1; i < polygon.size(); j = i++) {
        if (((polygon[i].y > point.y) != (polygon[j].y > point.y)) &&
            (point.x < (polygon[j].x - polygon[i].x) * (point.y - polygon[i].y) / (polygon[j].y - polygon[i].y) + polygon[i].x)) {
            inside = !inside;
        }
    }
    return inside;
}

inline bool openings_overlap(double first_offset, double first_width, double second_offset, double second_width) {
    const auto first_start = first_offset - (first_width / 2.0);
    const auto first_end = first_offset + (first_width / 2.0);
    const auto second_start = second_offset - (second_width / 2.0);
    const auto second_end = second_offset + (second_width / 2.0);
    return std::max(first_start, second_start) < (std::min(first_end, second_end) - epsilon);
}

constexpr auto default_ceiling_height_offset_meters = 2.6;

inline double normalized_ceiling_height_offset(double value) {
    return std::abs(value) < epsilon ? default_ceiling_height_offset_meters : value;
}

inline bool cyclic_polygon_equal(const std::vector<Point2>& first, const std::vector<Point2>& second) {
    if (first.size() != second.size()) {
        return false;
    }
    if (first.empty()) {
        return true;
    }

    for (std::size_t offset = 0; offset < second.size(); ++offset) {
        auto matches_forward = true;
        for (std::size_t index = 0; index < first.size(); ++index) {
            if (!same_point(first[index], second[(index + offset) % second.size()])) {
                matches_forward = false;
                break;
            }
        }
        if (matches_forward) {
            return true;
        }

        auto matches_reverse = true;
        for (std::size_t index = 0; index < first.size(); ++index) {
            const auto reverse_index = (offset + second.size() - index) % second.size();
            if (!same_point(first[index], second[reverse_index])) {
                matches_reverse = false;
                break;
            }
        }
        if (matches_reverse) {
            return true;
        }
    }

    return false;
}

// Declarations of structural helpers defined in DocumentStructural.cpp
std::vector<Point2> rectangle_polygon(Point2 center, double width, double depth);
MeshBuffer extrude_column_mesh(Point2 center, double width, double depth, double height);
MeshBuffer extrude_beam_mesh(
    Point2 start,
    Point2 end,
    double width,
    double height,
    double elevation_offset = 0.0,
    double start_cutback = 0.0,
    double end_cutback = 0.0,
    BeamVerticalJustification justification = BeamVerticalJustification::Top
);

// Declarations of stair helpers defined in DocumentStair.cpp
MeshBuffer build_straight_stair_mesh(const StairData& stair);
MeshBuffer build_straight_assembled_stair_mesh(
    const StairData& stair,
    ElementId core_material_id,
    ElementId finish_material_id
);
MeshBuffer build_assembled_stair_mesh(
    const StairData& stair,
    ElementId core_material_id,
    ElementId finish_material_id
);
MeshBuffer build_stair_mesh(const StairData& stair);
MeshBuffer build_layered_stair_mesh(
    const StairData& stair,
    const LayeredAssemblyData& assembly
);

// Declarations of roof helpers defined in DocumentRoof.cpp
double roof_plan_area(const RoofData& roof);
double roof_surface_area(const RoofData& roof);
std::vector<Point2> resolve_roof_boundary(const RoofData& roof);
MeshBuffer build_layered_roof_mesh(const RoofData& roof, const LayeredAssemblyData& assembly);
MeshBuffer build_gable_roof_mesh(const RoofData& roof, double thickness);
MeshBuffer build_auto_footprint_roof_mesh(const RoofData& roof, double thickness);

inline Line2 wall_join_reference_axis(const WallData& wall, Point2 contact) {
    if (!wall.arc.has_value()) {
        return wall.axis;
    }

    const auto& arc = *wall.arc;
    const auto start_distance = std::hypot(
        contact.x - wall.axis.start.x,
        contact.y - wall.axis.start.y);
    const auto end_distance = std::hypot(
        contact.x - wall.axis.end.x,
        contact.y - wall.axis.end.y);
    const auto endpoint = start_distance <= end_distance ? wall.axis.start : wall.axis.end;
    const auto radial_length = std::hypot(
        endpoint.x - arc.center.x,
        endpoint.y - arc.center.y);
    if (radial_length <= epsilon) {
        return wall.axis;
    }

    const auto radial = Point2{
        .x = (endpoint.x - arc.center.x) / radial_length,
        .y = (endpoint.y - arc.center.y) / radial_length,
    };
    const auto tangent_forward = arc.sweep_radians >= 0.0
        ? Point2{.x = -radial.y, .y = radial.x}
        : Point2{.x = radial.y, .y = -radial.x};
    const auto away = tangent_forward;
    return Line2{
        .start = contact,
        .end = Point2{.x = contact.x + away.x, .y = contact.y + away.y},
    };
}

inline WallJoinKind join_kind(Point2 point, Line2 first, Line2 second) {
    const auto first_endpoint = is_endpoint(point, first);
    const auto second_endpoint = is_endpoint(point, second);

    if (first_endpoint && second_endpoint) {
        return WallJoinKind::End;
    }
    if (first_endpoint || second_endpoint) {
        return WallJoinKind::Tee;
    }
    return WallJoinKind::Cross;
}



inline void assign_cache_material(MeshBuffer& mesh, ElementId material_id) {
    if (mesh.indices.empty()) {
        mesh.triangle_material_ids.clear();
        return;
    }
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
}

inline bool rebind_envelope_material(
    GeneratedMeshCache& cache,
    MeshBuffer& active_mesh,
    bool active_is_layered,
    const LayeredAssemblyData* assembly
) {
    if (assembly == nullptr || cache.dirty || assembly->layers.empty()) {
        return false;
    }
    auto* mesh = !cache.mesh.indices.empty()
        ? &cache.mesh
        : (!active_is_layered && !active_mesh.indices.empty() ? &active_mesh : nullptr);
    if (mesh == nullptr) {
        return false;
    }
    assign_cache_material(*mesh, assembly->layers.front().material_id);
    cache.assembly_revision = assembly->revision;
    return true;
}

struct PickWallLoopResult {
    std::vector<Point2> polygon{};
    std::vector<ElementId> ordered_wall_ids{};
};

PickWallLoopResult build_pick_wall_loop(
    const Document& document,
    const std::vector<ElementId>& picked_wall_ids
);

} // namespace tbe::core::detail



