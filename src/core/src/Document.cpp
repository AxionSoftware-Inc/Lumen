#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <fstream>
#include <limits>
#include <numbers>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <utility>
#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::core {

namespace {

constexpr auto epsilon = 1.0e-9;

std::map<double, ElementId> build_level_elevation_index(const std::vector<Element>& elements) {
    std::map<double, ElementId> index;
    for (const auto& element : elements) {
        const auto* level = element.level();
        if (level == nullptr) {
            continue;
        }
        const auto next = index.lower_bound(level->elevation_meters);
        const auto conflicts = [&](const auto iterator) {
            return iterator != index.end() &&
                std::abs(iterator->first - level->elevation_meters) <= epsilon;
        };
        if (conflicts(next) || (next != index.begin() && conflicts(std::prev(next)))) {
            throw std::invalid_argument("level elevations must be unique");
        }
        index.emplace(level->elevation_meters, element.id());
    }
    return index;
}

double length(const Line2& line) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

double wall_centerline_length(const WallData& wall) {
    if (wall.arc.has_value()) {
        return std::abs(wall.arc->radius_meters * wall.arc->sweep_radians);
    }
    return length(wall.axis);
}

// A curved wall remains one authored element, but every downstream profile
// operation needs a bounded approximation of its centerline. Keep this
// tessellation policy in the core so Pick Walls, room detection and their
// dependent floor/ceiling systems use the same path rather than falling back
// to the arc chord.
std::vector<Point2> wall_path_points(const WallData& wall) {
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

// WallJoin stores a reference line consumed by the geometry service. For a
// curved wall its endpoint chord is not a usable direction: a straight wall
// joining the arc must see the arc tangent at the contact, otherwise its
// miter cap is solved against an unrelated diagonal.
Line2 wall_join_reference_axis(const WallData& wall, Point2 contact) {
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
    // Keep the reference axis in the authored tangent orientation.  The
    // straight-wall join solver already asks direction_away_from() which way
    // to travel from the contact point; reversing the arc tangent here at its
    // end makes that second reversal produce the opposite cap side.  That
    // leaves the arc and straight wall with crossing, rather than shared,
    // miter planes.
    const auto away = tangent_forward;
    return Line2{
        .start = contact,
        .end = Point2{.x = contact.x + away.x, .y = contact.y + away.y},
    };
}

Point2 add(Point2 left, Point2 right) {
    return Point2{.x = left.x + right.x, .y = left.y + right.y};
}

Point2 subtract(Point2 left, Point2 right) {
    return Point2{.x = left.x - right.x, .y = left.y - right.y};
}

Point2 scale(Point2 value, double factor) {
    return Point2{.x = value.x * factor, .y = value.y * factor};
}

Point2 unit_direction(Line2 line) {
    const auto line_length = length(line);
    return Point2{
        .x = (line.end.x - line.start.x) / line_length,
        .y = (line.end.y - line.start.y) / line_length,
    };
}

Point2 perpendicular_left(Point2 direction) {
    return Point2{.x = -direction.y, .y = direction.x};
}

bool between(double value, double first, double second) {
    return value >= (std::min(first, second) - epsilon) && value <= (std::max(first, second) + epsilon);
}

bool same_point(Point2 first, Point2 second) {
    return std::abs(first.x - second.x) < epsilon && std::abs(first.y - second.y) < epsilon;
}

void append_unique(std::vector<ElementId>& values, ElementId value) {
    if (std::find(values.begin(), values.end(), value) == values.end()) {
        values.push_back(value);
    }
}



std::optional<Point2> line_intersection(Line2 first, Line2 second) {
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

std::optional<Point2> segment_intersection(Line2 first, Line2 second) {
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

bool is_endpoint(Point2 point, Line2 line) {
    return same_point(point, line.start) || same_point(point, line.end);
}

WallJoinKind join_kind(Point2 point, Line2 first, Line2 second) {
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


bool near(double first, double second) {
    return std::abs(first - second) < 1.0e-9;
}



double layered_assembly_total_thickness(const LayeredAssemblyData& assembly) {
    auto total = 0.0;
    for (const auto& layer : assembly.layers) {
        total += layer.thickness_meters;
    }
    return total;
}

Revision cache_assembly_revision(const LayeredAssemblyData* assembly) {
    return assembly == nullptr ? 0 : assembly->revision;
}

void assign_cache_material(MeshBuffer& mesh, ElementId material_id) {
    if (mesh.indices.empty()) {
        mesh.triangle_material_ids.clear();
        return;
    }
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
}

bool rebind_envelope_material(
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

void normalize_layered_assembly_semantics(LayeredAssemblyData& assembly) {
    detail::normalize_wall_layer_semantics(
        assembly.layers,
        assembly.core_start_layer,
        assembly.core_end_layer
    );
}

std::string material_category_label(MaterialCategory category) {
    switch (category) {
    case MaterialCategory::Structural: return "Structural";
    case MaterialCategory::Finish: return "Finish";
    case MaterialCategory::Insulation: return "Insulation";
    case MaterialCategory::Glass: return "Glass";
    case MaterialCategory::Generic: return "Generic";
    }
    return "Generic";
}



bool has_duplicate_points(const std::vector<Point2>& points) {
    for (std::size_t index = 0; index < points.size(); ++index) {
        for (std::size_t other = index + 1; other < points.size(); ++other) {
            if (same_point(points[index], points[other])) {
                return true;
            }
        }
    }
    return false;
}

bool polygon_has_self_intersection(const std::vector<Point2>& polygon) {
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


struct PickWallLoopResult {
    std::vector<Point2> polygon{};
    std::vector<ElementId> ordered_wall_ids{};
};

PickWallLoopResult build_pick_wall_loop(
    const Document& document,
    const std::vector<ElementId>& picked_wall_ids
) {
    if (picked_wall_ids.size() < 3) {
        throw std::invalid_argument("pick-walls profile needs at least 3 walls");
    }

    struct LoopWallRef {
        ElementId wall_id{};
        Point2 start{};
        Point2 end{};
        std::vector<Point2> path{};
        std::size_t start_node{};
        std::size_t end_node{};
    };

    std::vector<Point2> nodes;
    auto find_or_add_node = [&](Point2 point, std::optional<std::size_t> exclude_node = std::nullopt) {
        for (std::size_t index = 0; index < nodes.size(); ++index) {
            if (exclude_node.has_value() && *exclude_node == index) {
                continue;
            }
            if (same_point(nodes[index], point) || std::hypot(nodes[index].x - point.x, nodes[index].y - point.y) <= 0.15) {
                return index;
            }
        }
        nodes.push_back(point);
        return nodes.size() - 1;
    };

    std::vector<LoopWallRef> walls;
    walls.reserve(picked_wall_ids.size());
    for (const auto wall_id : picked_wall_ids) {
        if (std::find_if(
                walls.begin(),
                walls.end(),
                [wall_id](const LoopWallRef& wall) { return wall.wall_id == wall_id; }) != walls.end()) {
            throw std::invalid_argument("pick-walls profile contains duplicate walls");
        }
        const auto* wall_element = document.find_ptr(wall_id);
        const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
        if (wall == nullptr) {
            throw std::invalid_argument("pick-walls profile references a non-wall element");
        }
        const auto start_node = find_or_add_node(wall->axis.start);
        const auto end_node = find_or_add_node(wall->axis.end, start_node);
        if (start_node == end_node) {
            throw std::invalid_argument("pick-walls profile contains a zero-length wall");
        }
        walls.push_back(LoopWallRef{
            .wall_id = wall_id,
            .start = wall->axis.start,
            .end = wall->axis.end,
            .path = wall_path_points(*wall),
            .start_node = start_node,
            .end_node = end_node,
        });
    }

    std::vector<std::vector<std::size_t>> adjacency(nodes.size());
    for (std::size_t index = 0; index < walls.size(); ++index) {
        adjacency[walls[index].start_node].push_back(index);
        adjacency[walls[index].end_node].push_back(index);
    }
    for (const auto& connected : adjacency) {
        if (connected.size() != 2) {
            throw std::invalid_argument("pick-walls profile must form one connected closed loop");
        }
    }

    std::vector<bool> visited(walls.size(), false);
    std::vector<ElementId> ordered_wall_ids;
    std::vector<Point2> polygon;
    ordered_wall_ids.reserve(walls.size());
    polygon.reserve(walls.size());

    std::size_t current_wall_index = 0;
    std::size_t current_node = walls[current_wall_index].start_node;
    const auto start_node = current_node;
    for (std::size_t step = 0; step < walls.size(); ++step) {
        if (visited[current_wall_index]) {
            throw std::invalid_argument("pick-walls profile contains an ambiguous or repeated loop");
        }
        visited[current_wall_index] = true;
        const auto& wall = walls[current_wall_index];
        const auto append_path_point = [&](Point2 point) {
            if (polygon.empty() || !same_point(polygon.back(), point)) {
                polygon.push_back(point);
            }
        };
        if (wall.start_node == current_node) {
            for (const auto point : wall.path) append_path_point(point);
        } else {
            for (auto point = wall.path.rbegin(); point != wall.path.rend(); ++point) {
                append_path_point(*point);
            }
        }
        ordered_wall_ids.push_back(wall.wall_id);

        const auto next_node = wall.start_node == current_node ? wall.end_node : wall.start_node;
        const auto& connected = adjacency[next_node];
        const auto next_wall_it = std::find_if(
            connected.begin(),
            connected.end(),
            [&](std::size_t candidate) { return candidate != current_wall_index; });
        current_node = next_node;
        if (step + 1 == walls.size()) {
            if (current_node != start_node) {
                throw std::invalid_argument("pick-walls profile does not close back to its start");
            }
            continue;
        }
        if (next_wall_it == connected.end()) {
            throw std::invalid_argument("pick-walls profile became disconnected while ordering walls");
        }
        current_wall_index = *next_wall_it;
    }

    if (polygon.size() > 1 && same_point(polygon.front(), polygon.back())) {
        polygon.pop_back();
    }

    if (std::find(visited.begin(), visited.end(), false) != visited.end()) {
        throw std::invalid_argument("pick-walls profile must be a single simple loop");
    }

    polygon = detail::simplify_polygon(std::move(polygon));
    if (polygon.size() < 3 || has_duplicate_points(polygon) || polygon_has_self_intersection(polygon)) {
        throw std::invalid_argument("pick-walls profile produced an invalid closed boundary");
    }
    if (detail::polygon_signed_area(polygon) < 0.0) {
        std::reverse(polygon.begin(), polygon.end());
        std::reverse(ordered_wall_ids.begin(), ordered_wall_ids.end());
    }
    return PickWallLoopResult{
        .polygon = std::move(polygon),
        .ordered_wall_ids = std::move(ordered_wall_ids),
    };
}

void validate_profile_polygon(
    const std::vector<Point2>& polygon,
    ProfileTargetKind target_kind
) {
    const auto target_label = [target_kind]() -> const char* {
        switch (target_kind) {
        case ProfileTargetKind::WallPath: return "wall";
        case ProfileTargetKind::FloorBoundary: return "floor";
        case ProfileTargetKind::CeilingBoundary: return "ceiling";
        case ProfileTargetKind::RoofBoundary: return "roof";
        }
        return "profile";
    }();

    if (polygon.size() < 3) {
        throw std::invalid_argument(std::string(target_label) + " profile needs at least 3 unique points");
    }
    if (has_duplicate_points(polygon)) {
        throw std::invalid_argument(std::string(target_label) + " profile contains duplicate points");
    }
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const Line2 edge{
            .start = polygon[index],
            .end = polygon[(index + 1) % polygon.size()],
        };
        if (length(edge) <= epsilon) {
            throw std::invalid_argument(std::string(target_label) + " profile contains a too-short edge");
        }
    }
    if (polygon_has_self_intersection(polygon)) {
        throw std::invalid_argument(std::string(target_label) + " profile self-intersects");
    }
    if (detail::polygon_area(polygon) <= epsilon) {
        throw std::invalid_argument(std::string(target_label) + " profile must enclose a positive area");
    }
}

MeshBuffer extrude_polygon_mesh(const std::vector<Point2>& polygon, double thickness, double elevation_offset) {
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

MeshBuffer build_layered_slab_mesh(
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





} // namespace

Document::Document(std::string name)
    : name_(std::move(name)) {
    if (name_.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }
}

std::string_view Document::name() const noexcept {
    return name_;
}

const UnitSettings& Document::unit_settings() const noexcept {
    return unit_settings_;
}

void Document::set_unit_settings(UnitSettings settings) {
    unit_settings_ = std::move(settings);
}

void Document::rename(std::string name) {
    if (name.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }

    name_ = std::move(name);
}

ElementId Document::create_material(
    std::string name,
    MaterialCategory category,
    std::optional<double> density_kg_per_m3,
    std::optional<double> unit_cost,
    std::map<std::string, std::string> metadata,
    std::string display_color
) {
    if (name.empty()) {
        throw std::invalid_argument("material name must not be empty");
    }

    const auto material_id = allocate_id();
    materials_[material_id] = MaterialDefinition{
        .material_id = material_id,
        .name = std::move(name),
        .category = category,
        .density_kg_per_m3 = density_kg_per_m3,
        .unit_cost = unit_cost,
        .display_color = display_color.empty() ? "#B0B7C3" : std::move(display_color),
        .metadata = std::move(metadata),
    };
    return material_id;
}

const MaterialDefinition* Document::get_material(ElementId material_id) const noexcept {
    const auto found = materials_.find(material_id);
    return found == materials_.end() ? nullptr : &found->second;
}

void Document::update_material(MaterialDefinition material) {
    if (material.material_id == 0 || material.name.empty()) {
        throw std::invalid_argument("material definition is invalid");
    }
    if (material.category == MaterialCategory::Glass) {
        const auto uses_material = [&](const auto& layers) {
            return std::any_of(layers.begin(), layers.end(), [&](const auto& layer) {
                return layer.material_id == material.material_id;
            });
        };
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            if (wall == nullptr || wall->openings.empty()) {
                return false;
            }
            if (wall->wall_type_id != 0) {
                const auto* wall_type = get_wall_type(wall->wall_type_id);
                if (wall_type != nullptr && uses_material(wall_type->layers)) {
                    return true;
                }
            }
            if (wall->assembly_id != 0) {
                const auto* assembly = get_layered_assembly(wall->assembly_id);
                if (assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall && uses_material(assembly->layers)) {
                    return true;
                }
            }
            return false;
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a material used by a wall with hosted openings cannot be changed to glass");
        }
    }
    materials_[material.material_id] = std::move(material);
    invalidate_dependency_graph_cache();
}

ElementId Document::create_wall_type(std::string name, std::vector<WallAssemblyLayer> layers, WallTypeCategory category) {
    if (name.empty()) {
        throw std::invalid_argument("wall type name must not be empty");
    }
    if (layers.empty()) {
        throw std::invalid_argument("wall type must contain layers");
    }

    for (const auto& layer : layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("wall type layer thickness must be positive");
        }
    }

    const auto wall_type_id = allocate_id();
    WallTypeData wall_type{
        .wall_type_id = wall_type_id,
        .name = std::move(name),
        .category = category,
        .layers = std::move(layers),
    };
    detail::normalize_wall_layer_semantics(
        wall_type.layers,
        wall_type.core_start_layer,
        wall_type.core_end_layer
    );
    wall_types_[wall_type_id] = std::move(wall_type);
    return wall_type_id;
}

const WallTypeData* Document::get_wall_type(ElementId wall_type_id) const noexcept {
    const auto found = wall_types_.find(wall_type_id);
    return found == wall_types_.end() ? nullptr : &found->second;
}

void Document::update_wall_type(WallTypeData wall_type) {
    if (wall_type.wall_type_id == 0 || wall_type.name.empty() || wall_type.layers.empty()) {
        throw std::invalid_argument("wall type is invalid");
    }
    for (const auto& layer : wall_type.layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("wall type layer thickness must be positive");
        }
    }
    detail::normalize_wall_layer_semantics(
        wall_type.layers,
        wall_type.core_start_layer,
        wall_type.core_end_layer
    );
    if (wall_type.core_start_layer < -1 || wall_type.core_end_layer < -1 ||
        (wall_type.core_start_layer < 0) != (wall_type.core_end_layer < 0) ||
        (wall_type.core_start_layer >= 0 &&
         (wall_type.core_start_layer > wall_type.core_end_layer ||
          wall_type.core_end_layer >= static_cast<int>(wall_type.layers.size())))) {
        throw std::invalid_argument("wall type core layer range is invalid");
    }
    const auto wall_type_id = wall_type.wall_type_id;
    if (wall_type_uses_glass(wall_type)) {
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            return wall != nullptr && wall->wall_type_id == wall_type_id && !wall->openings.empty();
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a glass wall type cannot be assigned while the wall has hosted openings");
        }
    }
    const auto previous = get_wall_type(wall_type_id);
    const auto previous_thickness = previous == nullptr ? -1.0 : total_wall_type_thickness(*previous);
    // The interactive envelope only depends on the total wall thickness.
    // Splitting that thickness into more layers is a detailed-cache change,
    // not a reason to rebuild the lightweight viewport mesh.
    const auto envelope_geometry_changed = previous == nullptr ||
        std::abs(previous_thickness - total_wall_type_thickness(wall_type)) > epsilon;
    const auto layered_geometry_changed = envelope_geometry_changed || previous == nullptr ||
        previous->core_start_layer != wall_type.core_start_layer ||
        previous->core_end_layer != wall_type.core_end_layer ||
        previous->layers.size() != wall_type.layers.size() ||
        std::any_of(previous->layers.begin(), previous->layers.end(), [&](const auto& layer) {
            const auto index = static_cast<std::size_t>(&layer - previous->layers.data());
            if (index >= wall_type.layers.size()) {
                return true;
            }
            const auto& next_layer = wall_type.layers[index];
            return layer.material_id != next_layer.material_id ||
                layer.function != next_layer.function ||
                layer.priority != next_layer.priority ||
                layer.structural != next_layer.structural ||
                layer.side != next_layer.side ||
                layer.wraps_openings != next_layer.wraps_openings ||
                layer.wraps_ends != next_layer.wraps_ends ||
                std::abs(layer.thickness_meters - next_layer.thickness_meters) > epsilon;
        });
    wall_types_[wall_type.wall_type_id] = std::move(wall_type);
    const auto total_thickness = total_wall_type_thickness(wall_types_.at(wall_type_id));
    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr && wall->wall_type_id == wall_type_id) {
            if (layered_geometry_changed) {
                wall->layered_geometry.dirty = true;
            }
            if (envelope_geometry_changed) {
                wall->thickness_meters = total_thickness;
                mark_wall_dirty(element);
            }
        }
    }
    invalidate_dependency_graph_cache();
}

ElementId Document::create_layered_assembly(LayeredAssemblyKind kind, std::string name, std::vector<WallAssemblyLayer> layers) {
    if (name.empty() || layers.empty()) {
        throw std::invalid_argument("layered assembly is invalid");
    }
    for (const auto& layer : layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("assembly layer thickness must be positive");
        }
    }

    const auto assembly_id = allocate_id();
    LayeredAssemblyData assembly{
        .assembly_id = assembly_id,
        .kind = kind,
        .name = std::move(name),
        .layers = std::move(layers),
        .revision = 1,
    };
    normalize_layered_assembly_semantics(assembly);
    layered_assemblies_[assembly_id] = std::move(assembly);
    invalidate_dependency_graph_cache();
    return assembly_id;
}

const LayeredAssemblyData* Document::get_layered_assembly(ElementId assembly_id) const noexcept {
    const auto found = layered_assemblies_.find(assembly_id);
    return found == layered_assemblies_.end() ? nullptr : &found->second;
}

void Document::update_layered_assembly(LayeredAssemblyData assembly) {
    if (assembly.assembly_id == 0 || assembly.name.empty() || assembly.layers.empty()) {
        throw std::invalid_argument("layered assembly is invalid");
    }
    for (const auto& layer : assembly.layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("assembly layer thickness must be positive");
        }
    }
    normalize_layered_assembly_semantics(assembly);
    if (assembly.core_start_layer < -1 || assembly.core_end_layer < -1 ||
        (assembly.core_start_layer < 0) != (assembly.core_end_layer < 0) ||
        (assembly.core_start_layer >= 0 &&
         (assembly.core_start_layer > assembly.core_end_layer ||
          assembly.core_end_layer >= static_cast<int>(assembly.layers.size())))) {
        throw std::invalid_argument("assembly core layer range is invalid");
    }
    const auto assembly_id = assembly.assembly_id;
    if (assembly.kind == LayeredAssemblyKind::Wall && layered_assembly_uses_glass(assembly)) {
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            return wall != nullptr && wall->assembly_id == assembly_id && !wall->openings.empty();
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a glass wall assembly cannot be assigned while the wall has hosted openings");
        }
    }
    const auto previous = get_layered_assembly(assembly_id);
    const auto previous_thickness = previous == nullptr ? -1.0 : layered_assembly_total_thickness(*previous);
    const auto next_thickness = layered_assembly_total_thickness(assembly);
    // The interactive envelope only depends on the total wall thickness.
    // Changes to the layer split stay in the detailed cache and are loaded
    // only by a section/documentation request.
    const auto envelope_geometry_changed = previous == nullptr ||
        std::abs(previous_thickness - next_thickness) > epsilon;
    const auto layered_geometry_changed = envelope_geometry_changed || previous == nullptr ||
        previous->core_start_layer != assembly.core_start_layer ||
        previous->core_end_layer != assembly.core_end_layer ||
        previous->layers.size() != assembly.layers.size() ||
        std::any_of(previous->layers.begin(), previous->layers.end(), [&](const auto& layer) {
            const auto index = static_cast<std::size_t>(&layer - previous->layers.data());
            if (index >= assembly.layers.size()) {
                return true;
            }
            const auto& next_layer = assembly.layers[index];
            return layer.material_id != next_layer.material_id ||
                layer.function != next_layer.function ||
                layer.priority != next_layer.priority ||
                layer.structural != next_layer.structural ||
                layer.side != next_layer.side ||
                layer.wraps_openings != next_layer.wraps_openings ||
                layer.wraps_ends != next_layer.wraps_ends ||
                std::abs(layer.thickness_meters - next_layer.thickness_meters) > epsilon;
        });
    assembly.revision = previous == nullptr
        ? 1
        : (layered_geometry_changed ? previous->revision + 1 : previous->revision);
    const auto assembly_was_missing = previous == nullptr;
    layered_assemblies_[assembly_id] = std::move(assembly);
    const auto& stored_assembly = layered_assemblies_.at(assembly_id);
    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr && wall->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !wall->geometry.dirty && !wall->geometry.mesh.indices.empty();
            if (layered_geometry_changed) {
                wall->layered_geometry.dirty = true;
            }
            if (envelope_geometry_changed) {
                wall->thickness_meters = layered_assembly_total_thickness(stored_assembly);
                if (preserve_loaded_envelope) {
                    wall->geometry.assembly_revision = stored_assembly.revision;
                } else {
                    mark_wall_dirty(element);
                }
            }
        } else if (auto* slab = element.slab(); slab != nullptr && slab->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !slab->generated_geometry_dirty && !slab->envelope_geometry.dirty &&
                (!slab->envelope_geometry.mesh.indices.empty() || !slab->mesh.indices.empty());
            if (layered_geometry_changed) {
                slab->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        slab->envelope_geometry,
                        slab->mesh,
                        slab->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!slab->geometry_is_layered && !slab->envelope_geometry.mesh.indices.empty()) {
                        slab->mesh = slab->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    slab->envelope_geometry.dirty = false;
                } else {
                    slab->envelope_geometry.dirty = slab->envelope_geometry.dirty || envelope_geometry_changed;
                    slab->generated_geometry_dirty = slab->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        } else if (auto* roof = element.roof(); roof != nullptr && roof->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !roof->generated_geometry_dirty && !roof->envelope_geometry.dirty &&
                (!roof->envelope_geometry.mesh.indices.empty() || !roof->mesh.indices.empty());
            if (layered_geometry_changed) {
                roof->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        roof->envelope_geometry,
                        roof->mesh,
                        roof->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!roof->geometry_is_layered && !roof->envelope_geometry.mesh.indices.empty()) {
                        roof->mesh = roof->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    roof->envelope_geometry.dirty = false;
                } else {
                    roof->envelope_geometry.dirty = roof->envelope_geometry.dirty || envelope_geometry_changed;
                    roof->generated_geometry_dirty = roof->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        } else if (auto* stair = element.stair(); stair != nullptr && stair->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !stair->generated_geometry_dirty && !stair->envelope_geometry.dirty &&
                (!stair->envelope_geometry.mesh.indices.empty() || !stair->mesh.indices.empty());
            if (layered_geometry_changed) {
                stair->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        stair->envelope_geometry,
                        stair->mesh,
                        stair->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!stair->geometry_is_layered && !stair->envelope_geometry.mesh.indices.empty()) {
                        stair->mesh = stair->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    stair->envelope_geometry.dirty = false;
                } else {
                    stair->envelope_geometry.dirty = stair->envelope_geometry.dirty || envelope_geometry_changed;
                    stair->generated_geometry_dirty = stair->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        }
    }
    invalidate_dependency_graph_cache();
}

ElementId Document::create_level(std::string name, double elevation_meters, double default_wall_height_meters) {
    if (name.empty()) {
        throw std::invalid_argument("level name must not be empty");
    }
    if (!std::isfinite(elevation_meters)) {
        throw std::invalid_argument("level elevation must be finite");
    }
    if (!std::isfinite(default_wall_height_meters) || default_wall_height_meters <= 0.0) {
        throw std::invalid_argument("default wall height must be positive");
    }
    ensure_level_elevation_available(elevation_meters);

    const auto id = allocate_id();
    const auto level_name = name;
    elements_.emplace_back(id, ElementKind::Level, std::move(name), LevelData{
        .name = level_name,
        .elevation_meters = elevation_meters,
        .default_wall_height_meters = default_wall_height_meters,
    });
    index_element(id);
    index_level(id, elevation_meters);
    invalidate_dependency_graph_cache();
    return id;
}

void Document::set_element_assembly(ElementId element_id, ElementId assembly_id) {
    const auto* assembly = get_layered_assembly(assembly_id);
    if (assembly == nullptr) throw std::invalid_argument("compound assembly does not exist");
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        // Floor systems are document-owned authoring records rather than
        // Element variants, but their stable IDs are exposed by the same
        // render-scene selection contract. Keep one assembly command for both
        // slab elements and generated/manual floor systems.
        const auto system = floor_systems_.find(element_id);
        if (system == floor_systems_.end()) {
            throw std::invalid_argument("element does not exist");
        }
        if (assembly->kind != LayeredAssemblyKind::Floor) {
            throw std::invalid_argument("floor system requires Floor assembly");
        }
        system->second.assembly_id = assembly_id;
        system->second.dirty = true;
        invalidate_dependency_graph_cache();
        return;
    }
    if (auto* wall = element->wall()) {
        if (assembly->kind != LayeredAssemblyKind::Wall) throw std::invalid_argument("wall requires Wall assembly");
        if (!wall->openings.empty() && layered_assembly_uses_glass(*assembly)) {
            throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
        }
        // Wall-kind assemblies are accepted only for old callers. Convert
        // them to the canonical wall-type store immediately; no active wall
        // is allowed to keep an assembly_id source.
        const auto wall_type_id = wall_type_for_assembly(*assembly);
        set_wall_type(element_id, wall_type_id);
    } else if (auto* slab = element->slab()) {
        if (assembly->kind != LayeredAssemblyKind::Floor) throw std::invalid_argument("slab requires Floor assembly");
        slab->assembly_id = assembly_id;
        slab->thickness_meters = layered_assembly_total_thickness(*assembly);
        slab->envelope_geometry.dirty = true;
        slab->layered_geometry.dirty = true;
        slab->generated_geometry_dirty = true;
        element->touch();
    } else if (auto* roof = element->roof()) {
        if (assembly->kind != LayeredAssemblyKind::Roof) throw std::invalid_argument("roof requires Roof assembly");
        roof->assembly_id = assembly_id;
        roof->thickness_meters = layered_assembly_total_thickness(*assembly);
        roof->envelope_geometry.dirty = true;
        roof->layered_geometry.dirty = true;
        roof->generated_geometry_dirty = true;
        element->touch();
    } else if (auto* stair = element->stair()) {
        if (assembly->kind != LayeredAssemblyKind::Stair) throw std::invalid_argument("stair requires Stair assembly");
        stair->assembly_id = assembly_id;
        stair->envelope_geometry.dirty = true;
        stair->layered_geometry.dirty = true;
        stair->generated_geometry_dirty = true;
        element->touch();
    } else {
        throw std::invalid_argument("element does not support compound assemblies");
    }
    invalidate_dependency_graph_cache();
}

void Document::set_element_material(ElementId element_id, ElementId material_id) {
    auto mat_it = materials_.find(material_id);
    if (mat_it == materials_.end()) {
        materials_[material_id] = MaterialDefinition{
            .material_id = material_id,
            .name = "Material " + std::to_string(material_id),
            .category = MaterialCategory::Generic,
            .density_kg_per_m3 = 1800.0,
            .unit_cost = 0.0,
            .display_color = "#B0B7C3",
            .metadata = {},
        };
        mat_it = materials_.find(material_id);
    }
    const auto* material = &mat_it->second;

    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        // Check if element_id is a hosted opening in a wall
        for (auto& elem : elements_) {
            if (auto* w = elem.wall()) {
                for (const auto& op : w->openings) {
                    if (op.element_id == element_id) {
                        element = &elem;
                        elem.metadata()["material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
                        elem.metadata()["material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
                        elem.metadata()["material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
                        elem.touch();
                        invalidate_dependency_graph_cache();
                        return;
                    }
                }
            }
        }
        const auto floor_sys = floor_systems_.find(element_id);
        if (floor_sys != floor_systems_.end()) {
            const auto assembly_id = create_layered_assembly(
                LayeredAssemblyKind::Floor,
                material->name + " Floor System",
                {{.material_id = material_id, .thickness_meters = 0.20, .function = WallLayerFunction::Core, .structural = true}}
            );
            floor_sys->second.assembly_id = assembly_id;
            floor_sys->second.dirty = true;
            invalidate_dependency_graph_cache();
            return;
        }
        const auto ceil_sys = ceiling_systems_.find(element_id);
        if (ceil_sys != ceiling_systems_.end()) {
            const auto assembly_id = create_layered_assembly(
                LayeredAssemblyKind::Ceiling,
                material->name + " Ceiling System",
                {{.material_id = material_id, .thickness_meters = 0.05, .function = WallLayerFunction::Core, .structural = true}}
            );
            ceil_sys->second.assembly_id = assembly_id;
            ceil_sys->second.dirty = true;
            invalidate_dependency_graph_cache();
            return;
        }
        throw std::invalid_argument("element does not exist");
    }

    if (auto* wall = element->wall()) {
        const double thickness = wall->thickness_meters > 0.02 ? wall->thickness_meters : 0.20;
        const auto wall_type_id = create_wall_type(
            material->name + " Wall",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        auto wt_it = wall_types_.find(wall_type_id);
        if (wt_it != wall_types_.end()) {
            wt_it->second.category = material->category == MaterialCategory::Glass ? WallTypeCategory::Exterior : WallTypeCategory::Generic;
        }
        set_wall_type(element_id, wall_type_id);
    } else if (auto* slab = element->slab()) {
        const double thickness = slab->thickness_meters > 0.01 ? slab->thickness_meters : 0.20;
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Floor,
            material->name + " Slab",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* roof = element->roof()) {
        const double thickness = roof->thickness_meters > 0.01 ? roof->thickness_meters : 0.25;
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Roof,
            material->name + " Roof",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* stair = element->stair()) {
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Stair,
            material->name + " Stair",
            {{.material_id = material_id, .thickness_meters = 0.20, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* column = element->column()) {
        column->material_id = material_id;
        column->generated_geometry_dirty = true;
    } else if (auto* beam = element->beam()) {
        beam->material_id = material_id;
        beam->generated_geometry_dirty = true;
    }

    element->metadata()["material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
    element->metadata()["material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
    element->metadata()["material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
    element->touch();
    invalidate_dependency_graph_cache();
}

void Document::set_element_family_reference(
    ElementId element_id,
    std::string family_asset_id,
    std::string family_name,
    std::string family_type_id,
    std::string family_type_name,
    std::string family_category,
    std::string family_asset_path,
    std::string family_parameter_definitions_json,
    std::string family_parameter_values_json,
    std::string family_plan_svg
) {
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        throw std::invalid_argument("element does not exist");
    }
    if (family_asset_id.empty() || family_name.empty() || family_type_id.empty() ||
        family_type_name.empty() || family_category.empty()) {
        throw std::invalid_argument("family reference fields are required");
    }
    const auto is_structural_family = (family_category == "column" || family_category == "structural");

    auto& metadata = element->metadata();
    metadata["family_asset_id"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_asset_id),
    };
    metadata["family_name"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_name),
    };
    metadata["family_type_id"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_type_id),
    };
    metadata["family_type_name"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_type_name),
    };
    metadata["family_category"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_category),
    };
    if (!family_asset_path.empty()) {
        metadata["family_asset_path"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_asset_path),
        };
    } else {
        metadata.erase("family_asset_path");
    }
    if (!family_parameter_definitions_json.empty()) {
        metadata["family_parameter_definitions_json"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_parameter_definitions_json),
        };
    } else {
        metadata.erase("family_parameter_definitions_json");
    }
    if (!family_parameter_values_json.empty()) {
        metadata["family_parameter_values_json"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_parameter_values_json),
        };
    } else {
        metadata.erase("family_parameter_values_json");
    }
    if (!family_plan_svg.empty()) {
        metadata["family_plan_svg"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_plan_svg),
        };
    } else {
        metadata.erase("family_plan_svg");
    }
    element->touch();
    if (is_structural_family) {
        auto_join_structural_elements();
    }
}

void Document::move_element(ElementId element_id, Point2 delta) {
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y)) {
        throw std::invalid_argument("element move delta must be finite");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");
    if (auto* column = element->column()) {
        column->position.x += delta.x;
        column->position.y += delta.y;
        column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
        if (column->material_id != 0 && !column->mesh.indices.empty()) {
            column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
        }
        column->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        return;
    }
    if (auto* beam = element->beam()) {
        beam->start.x += delta.x;
        beam->start.y += delta.y;
        beam->end.x += delta.x;
        beam->end.y += delta.y;
        beam->mesh = detail::extrude_beam_mesh(
            beam->start,
            beam->end,
            beam->width_meters,
            beam->height_meters,
            beam->elevation_offset_meters,
            beam->start_cutback_meters,
            beam->end_cutback_meters,
            beam->vertical_justification
        );
        if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
            beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
        }
        beam->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        return;
    }
    if (auto* wall = element->wall()) {
        wall->axis.start.x += delta.x;
        wall->axis.start.y += delta.y;
        wall->axis.end.x += delta.x;
        wall->axis.end.y += delta.y;
        mark_wall_dirty(*element);
        element->touch();
        auto_join_walls();
        auto_join_structural_elements();
        return;
    }
    if (auto* proxy = element->proxy()) {
        proxy->position.x += delta.x;
        proxy->position.y += delta.y;
        for (auto& vertex : proxy->mesh.vertices) {
            vertex.x += delta.x;
            vertex.y += delta.y;
        }
        element->touch();
        const auto it = element->metadata().find("family_category");
        if (it != element->metadata().end() && (it->second.value == "column" || it->second.value == "structural")) {
            auto_join_structural_elements();
        }
        return;
    }
    throw std::invalid_argument("element kind is not movable by plane translation");
}

void Document::rotate_element(ElementId element_id, double angle_radians, Point2 center) {
    if (!std::isfinite(angle_radians) || !std::isfinite(center.x) || !std::isfinite(center.y)) {
        throw std::invalid_argument("element rotate parameters must be finite");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");

    const double cos_a = std::cos(angle_radians);
    const double sin_a = std::sin(angle_radians);

    if (auto* column = element->column()) {
        const double rx = column->position.x - center.x;
        const double ry = column->position.y - center.y;
        column->position.x = center.x + rx * cos_a - ry * sin_a;
        column->position.y = center.y + rx * sin_a + ry * cos_a;
        const double half_pi = M_PI / 2.0;
        const double angle_mod_pi = std::fmod(std::abs(angle_radians), M_PI);
        if (std::abs(angle_mod_pi - half_pi) < 0.1) {
            std::swap(column->width_meters, column->depth_meters);
        }
        column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
        if (column->material_id != 0 && !column->mesh.indices.empty()) {
            column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
        }
        column->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        return;
    }
    if (auto* beam = element->beam()) {
        const double sx = beam->start.x - center.x;
        const double sy = beam->start.y - center.y;
        beam->start.x = center.x + sx * cos_a - sy * sin_a;
        beam->start.y = center.y + sx * sin_a + sy * cos_a;

        const double ex = beam->end.x - center.x;
        const double ey = beam->end.y - center.y;
        beam->end.x = center.x + ex * cos_a - ey * sin_a;
        beam->end.y = center.y + ex * sin_a + ey * cos_a;

        beam->length_meters = length(Line2{.start = beam->start, .end = beam->end});
        beam->volume_cubic_meters = beam->length_meters * beam->width_meters * beam->height_meters;
        beam->mesh = detail::extrude_beam_mesh(
            beam->start,
            beam->end,
            beam->width_meters,
            beam->height_meters,
            beam->elevation_offset_meters,
            beam->start_cutback_meters,
            beam->end_cutback_meters,
            beam->vertical_justification
        );
        if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
            beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
        }
        beam->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        return;
    }
    if (auto* wall = element->wall()) {
        const double sx = wall->axis.start.x - center.x;
        const double sy = wall->axis.start.y - center.y;
        wall->axis.start.x = center.x + sx * cos_a - sy * sin_a;
        wall->axis.start.y = center.y + sx * sin_a + sy * cos_a;

        const double ex = wall->axis.end.x - center.x;
        const double ey = wall->axis.end.y - center.y;
        wall->axis.end.x = center.x + ex * cos_a - ey * sin_a;
        wall->axis.end.y = center.y + ex * sin_a + ey * cos_a;

        mark_wall_dirty(*element);
        element->touch();
        auto_join_walls();
        auto_join_structural_elements();
        return;
    }
    if (auto* proxy = element->proxy()) {
        const double rx = proxy->position.x - center.x;
        const double ry = proxy->position.y - center.y;
        proxy->position.x = center.x + rx * cos_a - ry * sin_a;
        proxy->position.y = center.y + rx * sin_a + ry * cos_a;
        for (auto& vertex : proxy->mesh.vertices) {
            const double vx = vertex.x - center.x;
            const double vy = vertex.y - center.y;
            vertex.x = center.x + vx * cos_a - vy * sin_a;
            vertex.y = center.y + vx * sin_a + vy * cos_a;
        }
        const double half_pi = M_PI / 2.0;
        const double angle_mod_pi = std::fmod(std::abs(angle_radians), M_PI);
        if (std::abs(angle_mod_pi - half_pi) < 0.1) {
            std::swap(proxy->width_meters, proxy->depth_meters);
        }
        double current_rot = 0.0;
        const auto it = element->metadata().find("rotation_radians");
        if (it != element->metadata().end()) {
            try { current_rot = std::stod(it->second.value); } catch (...) {}
        }
        current_rot += angle_radians;
        while (current_rot >= 2.0 * M_PI) current_rot -= 2.0 * M_PI;
        while (current_rot < 0.0) current_rot += 2.0 * M_PI;
        element->metadata()["rotation_radians"] = MetadataValue{.value = std::to_string(current_rot)};
        element->metadata()["rotation_degrees"] = MetadataValue{.value = std::to_string(current_rot * 180.0 / M_PI)};
        element->touch();
        const auto cat_it = element->metadata().find("family_category");
        if (cat_it != element->metadata().end() && (cat_it->second.value == "column" || cat_it->second.value == "structural")) {
            auto_join_structural_elements();
        }
        return;
    }
    throw std::invalid_argument("element kind is not rotatable");
}

void Document::update_family_instance(
    ElementId element_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    MeshBuffer mesh
) {
    if (!std::isfinite(position.x) || !std::isfinite(position.y) ||
        !std::isfinite(width_meters) || !std::isfinite(depth_meters) ||
        !std::isfinite(height_meters) || width_meters <= 0.0 ||
        depth_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("family instance geometry is invalid");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");
    if (auto* column = element->column()) {
        column->position = position;
        column->width_meters = width_meters;
        column->depth_meters = depth_meters;
        column->height_meters = height_meters;
        column->generated_geometry_dirty = true;
        element->touch();
        return;
    }
    if (auto* proxy = element->proxy()) {
        if (mesh.vertices.empty() || mesh.indices.empty() || mesh.indices.size() % 3 != 0) {
            throw std::invalid_argument("family proxy mesh must contain triangles");
        }
        for (const auto index : mesh.indices) {
            if (index >= mesh.vertices.size()) {
                throw std::invalid_argument("family proxy mesh index is out of range");
            }
        }
        proxy->position = position;
        proxy->width_meters = width_meters;
        proxy->depth_meters = depth_meters;
        proxy->height_meters = height_meters;
        proxy->mesh = std::move(mesh);
        element->touch();
        return;
    }
    throw std::invalid_argument("element kind is not a reusable family instance");
}





ElementId Document::create_slab(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    double thickness_meters,
    ElementId material_id,
    ElementId assembly_id,
    double elevation_offset_meters
) {
    (void)require_level(level_id);
    if (boundary_polygon.size() < 3 || thickness_meters <= 0.0) {
        throw std::invalid_argument("slab boundary and thickness must be valid");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("slab material does not exist");
    }
    const auto* slab_assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && slab_assembly == nullptr) {
        throw std::invalid_argument("slab assembly does not exist");
    }
    if (slab_assembly != nullptr && slab_assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("slab assembly kind must be Floor");
    }
    const auto resolved_thickness = slab_assembly == nullptr
        ? thickness_meters
        : layered_assembly_total_thickness(*slab_assembly);

    const auto id = allocate_id();
    auto area = detail::polygon_area(boundary_polygon);
    // Creation is an interactive operation. Keep the initial mesh at the
    // envelope level and defer the compound build until a detail consumer
    // explicitly asks for it.
    auto mesh = extrude_polygon_mesh(boundary_polygon, resolved_thickness, elevation_offset_meters);
    const auto envelope_material_id = slab_assembly != nullptr && !slab_assembly->layers.empty()
        ? slab_assembly->layers.front().material_id
        : material_id;
    assign_cache_material(mesh, envelope_material_id);
    SlabData slab{
        .level_id = level_id,
        .boundary_polygon = std::move(boundary_polygon),
        .thickness_meters = resolved_thickness,
        .material_id = material_id,
        .assembly_id = assembly_id,
        .elevation_offset_meters = elevation_offset_meters,
        .generated_geometry_dirty = false,
        .mesh = std::move(mesh),
        .area_square_meters = area,
        .volume_cubic_meters = area * resolved_thickness,
    };
    slab.envelope_geometry.dirty = false;
    slab.envelope_geometry.assembly_revision = cache_assembly_revision(slab_assembly);
    slab.envelope_geometry.mesh = slab.mesh;
    elements_.emplace_back(id, ElementKind::Slab, "Slab", std::move(slab));
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}




ElementId Document::create_proxy(
    std::string name,
    ElementId level_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    MeshBuffer mesh
) {
    if (name.empty()) {
        throw std::invalid_argument("proxy name must not be empty");
    }
    (void)require_level(level_id);
    if (width_meters <= 0.0 || depth_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("proxy dimensions must be positive");
    }
    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Proxy, std::move(name), ProxyData{
        .level_id = level_id,
        .position = position,
        .width_meters = width_meters,
        .depth_meters = depth_meters,
        .height_meters = height_meters,
        .mesh = std::move(mesh),
    });
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}



void Document::delete_element(ElementId element_id) {
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        throw std::invalid_argument("element does not exist");
    }
    const auto is_level = element->level() != nullptr;

    if (const auto* wall = element->wall()) {
        std::vector<ElementId> hosted_ids;
        for (const auto& opening : wall->openings) {
            // Doors and windows are owned by their host wall. Structural
            // voids are only derived cut relations: their column/beam cutter
            // remains an independent semantic element and must survive when
            // the wall is deleted.
            if (opening.kind == OpeningKind::Door || opening.kind == OpeningKind::Window) {
                hosted_ids.push_back(opening.element_id);
            }
        }
        for (const auto hosted_id : hosted_ids) {
            remove_element(hosted_id);
        }
        remove_element(element_id);
        auto_join_walls();
        detect_rooms();
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* door = element->door()) {
        remove_hosted_opening(door->host_wall_id, element_id);
        remove_element(element_id);
        detect_rooms();
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* window = element->window()) {
        remove_hosted_opening(window->host_wall_id, element_id);
        remove_element(element_id);
        detect_rooms();
        invalidate_dependency_graph_cache();
        return;
    }

    const auto is_structural = element->column() != nullptr || element->beam() != nullptr;
    remove_element(element_id);
    if (is_structural) {
        // Structural cuts and joins are derived, never owned by the deleted
        // element. Re-resolve immediately so no wall retains a stale void.
        auto_join_structural_elements();
    }
    if (is_level) {
        detect_rooms();
    }
    invalidate_dependency_graph_cache();
}



void Document::auto_join_walls() {
    constexpr double endpoint_join_tolerance_meters = 0.35;

    std::unordered_map<ElementId, std::vector<Element*>> walls_by_level;
    for (auto& element : elements_) {
        if (auto* wall = element.wall()) {
            if (!wall->joins.empty()) {
                wall->joins.clear();
                mark_wall_dirty(element);
            }
            walls_by_level[wall->level_id].push_back(&element);
        }
    }

    for (auto& [level_id, walls] : walls_by_level) {
        const auto count = walls.size();
        for (std::size_t i = 0; i < count; ++i) {
            auto* first = walls[i];
            auto* first_wall = first->wall();
            if (first_wall == nullptr) {
                continue;
            }

            const auto first_min_x = std::min(first_wall->axis.start.x, first_wall->axis.end.x) - endpoint_join_tolerance_meters;
            const auto first_max_x = std::max(first_wall->axis.start.x, first_wall->axis.end.x) + endpoint_join_tolerance_meters;
            const auto first_min_y = std::min(first_wall->axis.start.y, first_wall->axis.end.y) - endpoint_join_tolerance_meters;
            const auto first_max_y = std::max(first_wall->axis.start.y, first_wall->axis.end.y) + endpoint_join_tolerance_meters;

            for (std::size_t j = i + 1; j < count; ++j) {
                auto* second = walls[j];
                auto* second_wall = second->wall();
                if (second_wall == nullptr) {
                    continue;
                }

                const auto second_min_x = std::min(second_wall->axis.start.x, second_wall->axis.end.x) - endpoint_join_tolerance_meters;
                const auto second_max_x = std::max(second_wall->axis.start.x, second_wall->axis.end.x) + endpoint_join_tolerance_meters;
                if (first_max_x < second_min_x || second_max_x < first_min_x) continue;

                const auto second_min_y = std::min(second_wall->axis.start.y, second_wall->axis.end.y) - endpoint_join_tolerance_meters;
                const auto second_max_y = std::max(second_wall->axis.start.y, second_wall->axis.end.y) + endpoint_join_tolerance_meters;
                if (first_max_y < second_min_y || second_max_y < first_min_y) continue;

            // A curved wall's axis is an endpoint chord, not its visible
            // centerline. Never run the straight-line intersection/mitre
            // solver against that chord: it can pull the curve endpoint to a
            // false crossing and corrupt the authored arc. Curved walls only
            // participate in safe end-to-end joins for now.
            if (first_wall->arc.has_value() || second_wall->arc.has_value()) {
                auto closest_distance = endpoint_join_tolerance_meters;
                std::optional<Point2> first_contact;
                std::optional<Point2> second_contact;
                for (const auto first_point : {first_wall->axis.start, first_wall->axis.end}) {
                    if (first_point.x == first_wall->axis.start.x && first_point.y == first_wall->axis.start.y && first_wall->disallow_join_start) continue;
                    if (first_point.x == first_wall->axis.end.x && first_point.y == first_wall->axis.end.y && first_wall->disallow_join_end) continue;
                    for (const auto second_point : {second_wall->axis.start, second_wall->axis.end}) {
                        if (second_point.x == second_wall->axis.start.x && second_point.y == second_wall->axis.start.y && second_wall->disallow_join_start) continue;
                        if (second_point.x == second_wall->axis.end.x && second_point.y == second_wall->axis.end.y && second_wall->disallow_join_end) continue;
                        const auto distance = length(Line2{.start = first_point, .end = second_point});
                        if (distance <= closest_distance) {
                            closest_distance = distance;
                            first_contact = first_point;
                            second_contact = second_point;
                        }
                    }
                }
                if (!first_contact.has_value() || !second_contact.has_value()) {
                    continue;
                }
                const auto first_is_arc = first_wall->arc.has_value();
                const auto second_is_arc = second_wall->arc.has_value();
                // A small touch gap is repaired on the straight wall only.
                // Moving an arc endpoint would invalidate its circle, while
                // snapping the line endpoint preserves both authored curves
                // and a single exact cap plane at the join.
                auto straight_snapped = false;
                if (first_is_arc != second_is_arc) {
                    auto& straight_wall = first_is_arc ? *second_wall : *first_wall;
                    const auto straight_contact = first_is_arc ? *second_contact : *first_contact;
                    const auto arc_contact = first_is_arc ? *first_contact : *second_contact;
                    auto snapped_axis = straight_wall.axis;
                    const auto start_distance = length(Line2{
                        .start = snapped_axis.start,
                        .end = straight_contact});
                    const auto end_distance = length(Line2{
                        .start = snapped_axis.end,
                        .end = straight_contact});
                    if (start_distance <= end_distance) {
                        snapped_axis.start = arc_contact;
                    } else {
                        snapped_axis.end = arc_contact;
                    }
                    auto candidate = straight_wall;
                    candidate.axis = snapped_axis;
                    try {
                        validate_wall_axis(
                            candidate.axis,
                            candidate.thickness_meters,
                            resolved_wall_height(candidate));
                        validate_wall_openings(candidate);
                        straight_wall.axis = snapped_axis;
                        straight_snapped = true;
                    } catch (const std::invalid_argument&) {
                        // Keep the user's original line if snapping would
                        // invalidate an opening or collapse a short wall.
                    }
                    if (straight_snapped) {
                        if (first_is_arc) {
                            second_contact = arc_contact;
                        } else {
                            first_contact = arc_contact;
                        }
                    }
                }
                const auto join_point = straight_snapped
                    ? (first_is_arc ? *first_contact : *second_contact)
                    : Point2{
                        .x = (first_contact->x + second_contact->x) * 0.5,
                        .y = (first_contact->y + second_contact->y) * 0.5,
                    };
                const auto first_other_axis = second_wall->arc.has_value()
                    ? wall_join_reference_axis(*second_wall, *second_contact)
                    : second_wall->axis;
                const auto second_other_axis = first_wall->arc.has_value()
                    ? wall_join_reference_axis(*first_wall, *first_contact)
                    : first_wall->axis;
                first_wall->joins.push_back(WallJoin{
                    .other_wall_id = second->id(),
                    .point = join_point,
                    .other_axis = first_other_axis,
                    .kind = WallJoinKind::End,
                    .other_thickness_meters = second_wall->thickness_meters,
                });
                second_wall->joins.push_back(WallJoin{
                    .other_wall_id = first->id(),
                    .point = join_point,
                    .other_axis = second_other_axis,
                    .kind = WallJoinKind::End,
                    .other_thickness_meters = first_wall->thickness_meters,
                });
                mark_wall_dirty(*first);
                mark_wall_dirty(*second);
                continue;
            }

            auto line_intersection_point = line_intersection(first_wall->axis, second_wall->axis);
            auto parallel_endpoint_join = false;
            if (!line_intersection_point.has_value()) {
                // Parallel axes are normally not a join. The one safe
                // exception is a single, almost-collinear end-to-end contact
                // caused by hand-drawn noise. Reject overlapping parallel
                // segments so nearby walls never become accidental joins.
                constexpr double collinear_tolerance_meters = 0.15;
                const auto first_length = length(first_wall->axis);
                const auto second_length = length(second_wall->axis);
                if (first_length > epsilon && second_length > epsilon) {
                    const auto first_direction = unit_direction(first_wall->axis);
                    const auto second_offset = Point2{
                        .x = second_wall->axis.start.x - first_wall->axis.start.x,
                        .y = second_wall->axis.start.y - first_wall->axis.start.y,
                    };
                    const auto parallel_error = std::abs(
                        first_direction.x * second_offset.y - first_direction.y * second_offset.x);
                    if (parallel_error <= collinear_tolerance_meters) {
                        const auto project = [&](Point2 point) {
                            return (point.x - first_wall->axis.start.x) * first_direction.x +
                                (point.y - first_wall->axis.start.y) * first_direction.y;
                        };
                        const auto first_min = 0.0;
                        const auto first_max = first_length;
                        const auto second_a = project(second_wall->axis.start);
                        const auto second_b = project(second_wall->axis.end);
                        const auto second_min = std::min(second_a, second_b);
                        const auto second_max = std::max(second_a, second_b);
                        const auto overlap = std::min(first_max, second_max) -
                            std::max(first_min, second_min);
                        std::optional<Point2> first_contact;
                        std::optional<Point2> second_contact;
                        int contact_count = 0;
                        for (const auto first_point : {first_wall->axis.start, first_wall->axis.end}) {
                            for (const auto second_point : {second_wall->axis.start, second_wall->axis.end}) {
                                if (length(Line2{.start = first_point, .end = second_point}) <=
                                    endpoint_join_tolerance_meters) {
                                    ++contact_count;
                                    first_contact = first_point;
                                    second_contact = second_point;
                                }
                            }
                        }
                        if (contact_count == 1 && overlap <= collinear_tolerance_meters &&
                            first_contact.has_value() && second_contact.has_value()) {
                            line_intersection_point = Point2{
                                .x = (first_contact->x + second_contact->x) * 0.5,
                                .y = (first_contact->y + second_contact->y) * 0.5,
                            };
                            parallel_endpoint_join = true;
                        }
                    }
                }
            }
            if (!line_intersection_point.has_value()) {
                continue;
            }

            const auto endpoint_distance = [](Point2 point, Line2 line) {
                return std::min(length(Line2{.start = point, .end = line.start}),
                                length(Line2{.start = point, .end = line.end}));
            };
            const auto first_on_segment =
                between(line_intersection_point->x, first_wall->axis.start.x, first_wall->axis.end.x) &&
                between(line_intersection_point->y, first_wall->axis.start.y, first_wall->axis.end.y);
            const auto second_on_segment =
                between(line_intersection_point->x, second_wall->axis.start.x, second_wall->axis.end.x) &&
                between(line_intersection_point->y, second_wall->axis.start.y, second_wall->axis.end.y);
            const auto first_near_endpoint = endpoint_distance(*line_intersection_point, first_wall->axis) <= endpoint_join_tolerance_meters;
            const auto second_near_endpoint = endpoint_distance(*line_intersection_point, second_wall->axis) <= endpoint_join_tolerance_meters;
            if ((!first_on_segment && !first_near_endpoint) ||
                (!second_on_segment && !second_near_endpoint)) {
                continue;
            }

            if (first_near_endpoint) {
                const auto dist_start = length(Line2{.start = first_wall->axis.start, .end = *line_intersection_point});
                const auto dist_end = length(Line2{.start = first_wall->axis.end, .end = *line_intersection_point});
                if (dist_start <= dist_end && first_wall->disallow_join_start) continue;
                if (dist_end < dist_start && first_wall->disallow_join_end) continue;
            }
            if (second_near_endpoint) {
                const auto dist_start = length(Line2{.start = second_wall->axis.start, .end = *line_intersection_point});
                const auto dist_end = length(Line2{.start = second_wall->axis.end, .end = *line_intersection_point});
                if (dist_start <= dist_end && second_wall->disallow_join_start) continue;
                if (dist_end < dist_start && second_wall->disallow_join_end) continue;
            }

            // A short authoring chord is especially sensitive to the
            // infinite-line repair above: a later arc chord can cross a long
            // straight wall just beyond its own endpoint and get pulled onto
            // that unrelated intersection. Short segments may therefore join
            // only when one of their actual endpoints is close to an endpoint
            // of the other wall. Longer hand-drawn walls retain the tolerant
            // endpoint repair and true T-junction behavior.
            const auto first_length = length(first_wall->axis);
            const auto second_length = length(second_wall->axis);
            if (first_length <= endpoint_join_tolerance_meters * 2.0 ||
                second_length <= endpoint_join_tolerance_meters * 2.0) {
                const auto short_segment_length = std::min(first_length, second_length);
                const auto short_join_tolerance = std::min(
                    endpoint_join_tolerance_meters,
                    short_segment_length * 0.5);
                const auto endpoints_are_close = [&](Line2 first_axis, Line2 second_axis) {
                    for (const auto first_point : {first_axis.start, first_axis.end}) {
                        for (const auto second_point : {second_axis.start, second_axis.end}) {
                            if (length(Line2{.start = first_point, .end = second_point}) <=
                                short_join_tolerance) {
                                return true;
                            }
                        }
                    }
                    return false;
                };
                if (!endpoints_are_close(first_wall->axis, second_wall->axis)) {
                    continue;
                }
            }

            // Two short, gently turning wall chords can still have an
            // ambiguous intersection just beyond both endpoints. The
            // endpoint-pair rule above normally filters this already; retain
            // this explicit guard for the case where both axes are short and
            // their endpoints happen to be within tolerance on opposite
            // sides of the same crossing.
            if (!first_on_segment && !second_on_segment &&
                first_length <= endpoint_join_tolerance_meters * 2.0 &&
                second_length <= endpoint_join_tolerance_meters * 2.0) {
                continue;
            }

            // Extend only the endpoint that is close to the true line
            // intersection. This is the small automatic trim that makes a
            // hand-drawn 10–15 degree corner join without changing the rest
            // of either wall.
            const auto move_nearest_endpoint = [&](Line2& axis, bool disallow_start, bool disallow_end) {
                if (first_on_segment && second_on_segment) return;
                const auto start_distance = length(Line2{.start = axis.start, .end = *line_intersection_point});
                const auto end_distance = length(Line2{.start = axis.end, .end = *line_intersection_point});
                if (start_distance <= end_distance && start_distance <= endpoint_join_tolerance_meters && !disallow_start) {
                    axis.start = *line_intersection_point;
                } else if (end_distance <= endpoint_join_tolerance_meters && !disallow_end) {
                    axis.end = *line_intersection_point;
                }
            };
            auto first_axis = first_wall->axis;
            auto second_axis = second_wall->axis;
            if (parallel_endpoint_join) {
                const auto snap_nearest_endpoint = [&](Line2& axis, bool disallow_start, bool disallow_end) {
                    const auto start_distance = length(Line2{.start = axis.start, .end = *line_intersection_point});
                    const auto end_distance = length(Line2{.start = axis.end, .end = *line_intersection_point});
                    if (start_distance <= end_distance && start_distance <= endpoint_join_tolerance_meters && !disallow_start) {
                        axis.start = *line_intersection_point;
                    } else if (end_distance <= endpoint_join_tolerance_meters && !disallow_end) {
                        axis.end = *line_intersection_point;
                    }
                };
                snap_nearest_endpoint(first_axis, first_wall->disallow_join_start, first_wall->disallow_join_end);
                snap_nearest_endpoint(second_axis, second_wall->disallow_join_start, second_wall->disallow_join_end);
            } else {
                move_nearest_endpoint(first_axis, first_wall->disallow_join_start, first_wall->disallow_join_end);
                move_nearest_endpoint(second_axis, second_wall->disallow_join_start, second_wall->disallow_join_end);
            }
            if (!(first_axis.start.x == first_wall->axis.start.x &&
                  first_axis.start.y == first_wall->axis.start.y &&
                  first_axis.end.x == first_wall->axis.end.x &&
                  first_axis.end.y == first_wall->axis.end.y)) {
                first_wall->axis = first_axis;
                mark_wall_dirty(*first);
            }
            if (!(second_axis.start.x == second_wall->axis.start.x &&
                  second_axis.start.y == second_wall->axis.start.y &&
                  second_axis.end.x == second_wall->axis.end.x &&
                  second_axis.end.y == second_wall->axis.end.y)) {
                second_wall->axis = second_axis;
                mark_wall_dirty(*second);
            }

            auto intersection = segment_intersection(first_wall->axis, second_wall->axis);
            if (!intersection.has_value() && parallel_endpoint_join) {
                intersection = line_intersection_point;
            }
            if (!intersection.has_value()) {
                continue;
            }

            const auto kind = join_kind(*intersection, first_wall->axis, second_wall->axis);
            const auto duplicate_join = [&](const std::vector<WallJoin>& joins, ElementId other_wall_id) {
                return std::any_of(joins.begin(), joins.end(), [&](const WallJoin& join) {
                    return join.other_wall_id == other_wall_id && same_point(join.point, *intersection);
                });
            };
            if (!duplicate_join(first_wall->joins, second->id())) {
                first_wall->joins.push_back(WallJoin{
                    .other_wall_id = second->id(),
                    .point = *intersection,
                    .other_axis = second_wall->axis,
                    .kind = kind,
                    .other_thickness_meters = second_wall->thickness_meters,
                });
            }
            if (!duplicate_join(second_wall->joins, first->id())) {
                second_wall->joins.push_back(WallJoin{
                    .other_wall_id = first->id(),
                    .point = *intersection,
                    .other_axis = first_wall->axis,
                    .kind = kind,
                    .other_thickness_meters = first_wall->thickness_meters,
                });
            }
            mark_wall_dirty(*first);
            mark_wall_dirty(*second);
        }
    }
}

    auto_join_structural_elements();
    invalidate_dependency_graph_cache();
}

void Document::set_automatic_wall_join_enabled(bool enabled) noexcept {
    automatic_wall_join_enabled_ = enabled;
}



const std::vector<HostRelation>& Document::host_relations() const noexcept {
    return host_relations_;
}



double Document::level_elevation(ElementId level_id) const {
    if (level_id == 0) {
        return 0.0;
    }
    const auto* element = find_ptr(level_id);
    const auto* level = element == nullptr ? nullptr : element->level();
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    return level->elevation_meters;
}

double Document::resolved_wall_base_elevation(const WallData& wall) const {
    return level_elevation(wall.base_level_id != 0 ? wall.base_level_id : wall.level_id) + wall.base_offset_meters;
}

double Document::resolved_wall_height(const WallData& wall) const {
    if (wall.height_mode == WallHeightMode::TopLevel && wall.top_level_id != 0) {
        const auto top = level_elevation(wall.top_level_id) + wall.top_offset_meters;
        return std::max(0.01, top - resolved_wall_base_elevation(wall));
    }
    return std::max(0.01, wall.height_meters);
}

void Document::update_level(
    ElementId level_id,
    std::optional<std::string> name,
    std::optional<double> elevation_meters,
    std::optional<double> default_wall_height_meters
) {
    auto& level_element = require_level(level_id);
    auto* level = const_cast<LevelData*>(level_element.level());
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    if (name.has_value()) {
        if (name->empty()) {
            throw std::invalid_argument("level name must not be empty");
        }
        level->name = *name;
    }
    if (default_wall_height_meters.has_value()) {
        if (!std::isfinite(*default_wall_height_meters) || *default_wall_height_meters <= 0.0) {
            throw std::invalid_argument("default wall height must be positive");
        }
        level->default_wall_height_meters = *default_wall_height_meters;
    }
    if (elevation_meters.has_value()) {
        move_level_elevation(level_id, *elevation_meters);
        return;
    }
    level_element.touch();
    invalidate_dependency_graph_cache();
}

void Document::move_level_elevation(ElementId level_id, double elevation_meters) {
    auto& level_element = require_level(level_id);
    auto* level = const_cast<LevelData*>(level_element.level());
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    if (!std::isfinite(elevation_meters)) {
        throw std::invalid_argument("level elevation must be finite");
    }
    if (std::abs(level->elevation_meters - elevation_meters) <= epsilon) {
        return;
    }
    ensure_level_elevation_available(elevation_meters, level_id);

    const auto elevation_for = [&](ElementId candidate_id) {
        return candidate_id == level_id ? elevation_meters : level_elevation(candidate_id);
    };
    for (const auto& element : elements_) {
        if (const auto* wall = element.wall(); wall != nullptr &&
            wall->height_mode == WallHeightMode::TopLevel && wall->top_level_id != 0) {
            const auto base_id = wall->base_level_id != 0 ? wall->base_level_id : wall->level_id;
            const auto base = elevation_for(base_id) + wall->base_offset_meters;
            const auto top = elevation_for(wall->top_level_id) + wall->top_offset_meters;
            if (!std::isfinite(base) || !std::isfinite(top) || top <= base + epsilon) {
                throw std::invalid_argument("moving level would invert a wall top/base constraint");
            }
        }
        if (const auto* stair = element.stair(); stair != nullptr &&
            stair->top_level_id != 0 && stair->top_level_id != stair->base_level_id &&
            elevation_for(stair->top_level_id) <= elevation_for(stair->base_level_id) + epsilon) {
            throw std::invalid_argument("moving level would invert a stair top/base constraint");
        }
    }
    const auto previous_elevation = level->elevation_meters;
    unindex_level(level_id, previous_elevation);
    level->elevation_meters = elevation_meters;
    index_level(level_id, elevation_meters);
    level_element.touch();

    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr) {
            if (wall->level_id == level_id || wall->base_level_id == level_id || wall->top_level_id == level_id) {
                mark_wall_dirty(element);
                for (const auto& opening : wall->openings) {
                    const auto* opening_element = find_ptr(opening.element_id);
                    const auto follows_level = opening_element != nullptr &&
                        ((opening_element->door() != nullptr && opening_element->door()->level_locked) ||
                         (opening_element->window() != nullptr && opening_element->window()->level_locked));
                    if (follows_level) {
                        sync_opening_level_constraint(opening.element_id);
                    }
                }
                refresh_dependencies_for_wall(element.id());
            }
        } else if (auto* door = element.door(); door != nullptr) {
            if (door->level_locked && door->level_id == level_id) {
                sync_opening_level_constraint(element.id());
                element.touch();
            }
        } else if (auto* window = element.window(); window != nullptr) {
            if (window->level_locked && window->level_id == level_id) {
                sync_opening_level_constraint(element.id());
                element.touch();
            }
        } else if (auto* slab = element.slab(); slab != nullptr) {
            if (slab->level_id == level_id) {
                slab->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* roof = element.roof(); roof != nullptr) {
            if (roof->level_id == level_id) {
                roof->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* column = element.column(); column != nullptr) {
            if (column->level_id == level_id) {
                column->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* beam = element.beam(); beam != nullptr) {
            if (beam->level_id == level_id) {
                beam->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* stair = element.stair(); stair != nullptr) {
            if (stair->base_level_id == level_id || stair->top_level_id == level_id) {
                stair->generated_geometry_dirty = true;
                element.touch();
            }
        }
    }

    for (auto& [system_id, system] : floor_systems_) {
        if (system.level_id == level_id) {
            system.dirty = true;
        }
    }
    for (auto& [system_id, system] : ceiling_systems_) {
        if (system.level_id == level_id) {
            system.dirty = true;
        }
    }
    invalidate_dependency_graph_cache();
}

void Document::set_wall_level_constraints(
    ElementId wall_id,
    ElementId base_level_id,
    ElementId top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    WallHeightMode height_mode
) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (base_level_id != 0) {
        (void)require_level(base_level_id);
    }
    if (top_level_id != 0) {
        (void)require_level(top_level_id);
    }
    if (height_mode == WallHeightMode::TopLevel && top_level_id == 0) {
        throw std::invalid_argument("top level constraint requires top_level_id");
    }
    if (!std::isfinite(base_offset_meters) || !std::isfinite(top_offset_meters)) {
        throw std::invalid_argument("wall level offsets must be finite");
    }
    if (height_mode == WallHeightMode::TopLevel) {
        const auto base = level_elevation(base_level_id) + base_offset_meters;
        const auto top = level_elevation(top_level_id) + top_offset_meters;
        if (!std::isfinite(base) || !std::isfinite(top) || top <= base + epsilon) {
            throw std::invalid_argument("wall top level must be above base level");
        }
    }
    wall->base_level_id = base_level_id;
    wall->level_id = base_level_id;
    wall->top_level_id = top_level_id;
    wall->base_offset_meters = base_offset_meters;
    wall->top_offset_meters = top_offset_meters;
    wall->height_mode = height_mode;
    for (const auto& opening : wall->openings) {
        const auto* opening_element = find_ptr(opening.element_id);
        const auto follows_level = opening_element != nullptr &&
            ((opening_element->door() != nullptr && opening_element->door()->level_locked) ||
             (opening_element->window() != nullptr && opening_element->window()->level_locked));
        if (follows_level) {
            sync_opening_level_constraint(opening.element_id);
        }
    }
    validate_wall_axis(wall->axis, wall->thickness_meters, resolved_wall_height(*wall));
    validate_wall_openings(*wall);
    mark_wall_dirty(wall_element);
    refresh_dependencies_for_wall(wall_id);
    invalidate_dependency_graph_cache();
}



std::vector<Point2> Document::normalized_profile_polygon(const ProfileDraft& draft) const {
    std::vector<Point2> polygon;
    switch (draft.mode) {
    case ProfileDraftMode::Rectangle: {
        if (draft.points.size() < 2) {
            break;
        }
        const auto first = draft.points.front();
        const auto last = draft.points.back();
        polygon = {
            Point2{.x = std::min(first.x, last.x), .y = std::min(first.y, last.y)},
            Point2{.x = std::max(first.x, last.x), .y = std::min(first.y, last.y)},
            Point2{.x = std::max(first.x, last.x), .y = std::max(first.y, last.y)},
            Point2{.x = std::min(first.x, last.x), .y = std::max(first.y, last.y)},
        };
        break;
    }
    case ProfileDraftMode::PickWalls: {
        try {
            polygon = build_pick_wall_loop(*this, draft.picked_wall_ids).polygon;
        } catch (...) {
            if (draft.points.size() >= 3) {
                polygon = draft.points;
            } else {
                throw;
            }
        }
        break;
    }
    case ProfileDraftMode::Polyline:
    case ProfileDraftMode::AutoRoom:
        polygon = draft.points;
        break;
    }
    if (!polygon.empty() && same_point(polygon.front(), polygon.back())) {
        polygon.pop_back();
    }
    return detail::simplify_polygon(std::move(polygon));
}

std::vector<ElementId> Document::create_elements_from_profile(const ProfileDraft& draft) {
    if (draft.level_id != 0) {
        (void)require_level(draft.level_id);
    }

    // Pick Walls is also an authoring operation: repair small touch gaps and
    // refresh joins before the profile solver validates the selected loop.
    if (draft.mode == ProfileDraftMode::PickWalls && automatic_wall_join_enabled_) {
        auto_join_walls();
    }

    std::vector<ElementId> created_ids;
    if (draft.target_kind == ProfileTargetKind::WallPath) {
        const auto points = normalized_profile_polygon(draft);
        if (points.size() < 2) {
            throw std::invalid_argument("wall path needs at least 2 points");
        }
        const auto default_height = draft.level_id == 0 ? 3.0 : require_level(draft.level_id).level()->default_wall_height_meters;
        for (std::size_t index = 1; index < points.size(); ++index) {
            if (same_point(points[index - 1], points[index])) {
                continue;
            }
            created_ids.push_back(create_wall(
                "Wall",
                Line2{.start = points[index - 1], .end = points[index]},
                draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
                draft.height_meters > 0.0 ? draft.height_meters : default_height,
                draft.level_id
            ));
        }
        if (draft.closed && points.size() > 2 && !same_point(points.front(), points.back())) {
            created_ids.push_back(create_wall(
                "Wall",
                Line2{.start = points.back(), .end = points.front()},
                draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
                draft.height_meters > 0.0 ? draft.height_meters : default_height,
                draft.level_id
            ));
        }
        auto_join_walls();
        return created_ids;
    }

    auto polygon = normalized_profile_polygon(draft);
    validate_profile_polygon(polygon, draft.target_kind);

    switch (draft.target_kind) {
    case ProfileTargetKind::FloorBoundary:
        created_ids.push_back(create_floor_system_from_profile(
            draft.level_id,
            std::move(polygon),
            draft.assembly_id,
            draft.thickness_meters
        ));
        break;
    case ProfileTargetKind::CeilingBoundary:
        created_ids.push_back(create_ceiling_system_from_profile(
            draft.level_id,
            std::move(polygon),
            draft.assembly_id,
            detail::normalized_ceiling_height_offset(draft.vertical_offset_meters)
        ));
        break;
    case ProfileTargetKind::RoofBoundary: {
        // Keep the engine-side wall relationship.  The UI may provide a
        // preview polygon, but it must not become the only source of truth.
        std::vector<ElementId> roof_source_wall_ids;
        if (draft.mode == ProfileDraftMode::PickWalls) {
            try {
                roof_source_wall_ids = build_pick_wall_loop(*this, draft.picked_wall_ids).ordered_wall_ids;
            } catch (...) {
                roof_source_wall_ids = draft.picked_wall_ids;
            }
        }
        created_ids.push_back(create_roof(
            draft.level_id,
            std::move(polygon),
            draft.roof_type,
            draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
            draft.material_id,
            draft.assembly_id,
            std::nullopt,
            std::nullopt,
            std::move(roof_source_wall_ids)
        ));
        break;
    }
    case ProfileTargetKind::WallPath:
        break;
    }
    invalidate_dependency_graph_cache();
    return created_ids;
}



void Document::regenerate_dirty_geometry(GeometryDetail detail) {
    GeometryService geometry;
    for (auto& element : elements_) {
        auto* wall = element.wall();
        if (wall != nullptr) {
            auto resolved = *wall;
            resolved.height_meters = resolved_wall_height(*wall);
            const auto* wall_assembly = wall->assembly_id == 0 ? nullptr : get_layered_assembly(wall->assembly_id);
            const auto* wall_type = wall->wall_type_id == 0 ? nullptr : get_wall_type(wall->wall_type_id);
            // WallTypeData is authoritative whenever a malformed/legacy
            // record happens to carry both references. Normal project loads
            // remove the second reference, but regeneration must remain safe
            // for raw documents too.
            const auto* layers = wall_type != nullptr
                ? &wall_type->layers
                : (wall_assembly != nullptr ? &wall_assembly->layers : nullptr);
            const auto assembly_revision = cache_assembly_revision(wall_assembly);
            if (layers != nullptr && !layers->empty()) {
                resolved.thickness_meters = std::accumulate(layers->begin(), layers->end(), 0.0, [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                });
            }

            if (detail == GeometryDetail::Envelope) {
                const auto envelope_needs_rebuild = wall->geometry.dirty || wall->geometry_is_layered;
                if (envelope_needs_rebuild) {
                    wall->geometry = geometry.build_wall_geometry(
                        resolved,
                        element.revision(),
                        {}
                    );
                    wall->geometry_is_layered = false;
                }
                if (layers != nullptr && !layers->empty() &&
                    !wall->geometry.mesh.indices.empty()) {
                    // One proxy material slot keeps the envelope
                    // material-aware without expanding the viewport mesh
                    // into every compound layer. Refresh the slot even when
                    // only layer metadata changed and the envelope vertices
                    // were reusable.
                    const auto triangle_count = wall->geometry.mesh.indices.size() / 3;
                    const auto material_changed =
                        wall->geometry.mesh.triangle_material_ids.size() != triangle_count ||
                        std::any_of(
                            wall->geometry.mesh.triangle_material_ids.begin(),
                            wall->geometry.mesh.triangle_material_ids.end(),
                            [&](ElementId material_id) {
                                return material_id != layers->front().material_id;
                            }
                        );
                    if (material_changed) {
                        wall->geometry.mesh.triangle_material_ids.assign(
                            triangle_count,
                            layers->front().material_id
                        );
                    }
                }
            } else if (wall->layered_geometry.dirty ||
                       wall->layered_geometry.assembly_revision != assembly_revision) {
                wall->layered_geometry = geometry.build_wall_geometry(
                    resolved,
                    element.revision(),
                    layers == nullptr ? std::vector<WallAssemblyLayer>{} : *layers
                );
                wall->layered_geometry.assembly_revision = assembly_revision;
            }
            if (detail == GeometryDetail::Layered) {
                // Keep the historical geometry field as the requested active
                // detail for callers that explicitly ask for Layered. The
                // envelope cache remains available for the next interactive
                // preview without rebuilding the compound mesh.
                wall->geometry = wall->layered_geometry;
                wall->geometry_is_layered = true;
            }
        }

        auto* slab = element.slab();
        if (slab != nullptr) {
            const auto needs_recompute = slab->generated_geometry_dirty;
            const auto* slab_assembly = slab->assembly_id == 0 ? nullptr : get_layered_assembly(slab->assembly_id);
            const auto assembly_revision = cache_assembly_revision(slab_assembly);
            const auto thickness = slab_assembly == nullptr
                ? slab->thickness_meters
                : layered_assembly_total_thickness(*slab_assembly);
            if (needs_recompute) {
                slab->area_square_meters = detail::polygon_area(slab->boundary_polygon);
                slab->thickness_meters = thickness;
                slab->volume_cubic_meters = slab->area_square_meters * thickness;
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = extrude_polygon_mesh(
                    slab->boundary_polygon,
                    thickness,
                    slab->elevation_offset_meters
                );
                if (slab_assembly != nullptr && !slab_assembly->layers.empty() &&
                    !envelope_mesh.indices.empty()) {
                    envelope_mesh.triangle_material_ids.assign(
                        envelope_mesh.indices.size() / 3,
                        slab_assembly->layers.front().material_id
                    );
                }
                slab->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                slab->mesh = slab->envelope_geometry.mesh;
                slab->geometry_is_layered = false;
                slab->layered_geometry.dirty = slab_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    slab->envelope_geometry,
                    slab->mesh,
                    slab->geometry_is_layered,
                    slab_assembly
                );
            };
            if (!slab->envelope_geometry.dirty &&
                slab->envelope_geometry.assembly_revision != assembly_revision) {
                // Rebind only material metadata when the shared assembly
                // changed without changing its total thickness. This keeps
                // imported/exact vertices intact and avoids a full rebuild.
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || slab->geometry_is_layered ||
                    slab->envelope_geometry.dirty) {
                    if (!needs_recompute && !slab->envelope_geometry.dirty &&
                        !slab->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        slab->mesh = slab->envelope_geometry.mesh;
                        slab->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (slab_assembly != nullptr &&
                       (needs_recompute || slab->layered_geometry.dirty ||
                        slab->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = build_layered_slab_mesh(
                    slab->boundary_polygon,
                    *slab_assembly,
                    slab->elevation_offset_meters
                );
                slab->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                slab->mesh = slab->layered_geometry.mesh;
                slab->geometry_is_layered = true;
            } else if (slab_assembly == nullptr && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                slab->generated_geometry_dirty = false;
            }
        }

        auto* roof = element.roof();
        if (roof != nullptr) {
            const auto needs_recompute = roof->generated_geometry_dirty;
            const auto* roof_assembly = roof->assembly_id == 0 ? nullptr : get_layered_assembly(roof->assembly_id);
            const auto assembly_revision = cache_assembly_revision(roof_assembly);
            if (needs_recompute && !roof->source_wall_ids.empty()) {
                // A wall can be moved through a short invalid intermediate
                // state while the user drags it.  Retain the last valid roof
                // footprint until all source walls close into a loop again.
                try {
                    auto refreshed = build_pick_wall_loop(*this, roof->source_wall_ids);
                    if (!detail::cyclic_polygon_equal(roof->boundary_polygon, refreshed.polygon)) {
                        roof->boundary_polygon = std::move(refreshed.polygon);
                        element.touch();
                    }
                    roof->source_wall_ids = std::move(refreshed.ordered_wall_ids);
                } catch (const std::invalid_argument&) {
                    // Keep the previously valid boundary; the wall edit itself
                    // remains authoritative and can be completed or repaired.
                }
            }
            const auto thickness = roof_assembly != nullptr
                ? layered_assembly_total_thickness(*roof_assembly)
                : roof->thickness_meters;
            if (needs_recompute) {
                roof->thickness_meters = thickness;
                roof->area_square_meters = roof->roof_type == RoofType::Flat
                    ? detail::roof_plan_area(*roof)
                    : detail::roof_surface_area(RoofData{
                        .boundary_polygon = roof->boundary_polygon,
                        .roof_type = roof->roof_type,
                        .thickness_meters = thickness,
                        .slope_degrees = roof->slope_degrees,
                        .overhang_meters = roof->overhang_meters,
                    });
                roof->volume_cubic_meters = roof->area_square_meters * thickness;
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = roof->roof_type == RoofType::Flat
                    ? extrude_polygon_mesh(detail::resolve_roof_boundary(*roof), thickness, 0.0)
                    : roof->roof_type == RoofType::SimpleGable
                        ? detail::build_gable_roof_mesh(*roof, thickness)
                        : detail::build_auto_footprint_roof_mesh(*roof, thickness);
                if (envelope_mesh.indices.empty()) {
                    envelope_mesh = extrude_polygon_mesh(detail::resolve_roof_boundary(*roof), thickness, 0.0);
                }
                if (roof_assembly != nullptr && !roof_assembly->layers.empty() &&
                    !envelope_mesh.indices.empty()) {
                    assign_cache_material(envelope_mesh, roof_assembly->layers.front().material_id);
                }
                roof->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                roof->mesh = roof->envelope_geometry.mesh;
                roof->geometry_is_layered = false;
                roof->layered_geometry.dirty = roof_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    roof->envelope_geometry,
                    roof->mesh,
                    roof->geometry_is_layered,
                    roof_assembly
                );
            };
            if (!roof->envelope_geometry.dirty &&
                roof->envelope_geometry.assembly_revision != assembly_revision) {
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || roof->geometry_is_layered ||
                    roof->envelope_geometry.dirty || roof->mesh.indices.empty()) {
                    if (!needs_recompute && !roof->envelope_geometry.dirty &&
                        !roof->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        roof->mesh = roof->envelope_geometry.mesh;
                        roof->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (const auto* assembly = roof->assembly_id == 0
                           ? nullptr
                           : get_layered_assembly(roof->assembly_id);
                       assembly != nullptr &&
                       (needs_recompute || roof->layered_geometry.dirty ||
                        roof->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = detail::build_layered_roof_mesh(*roof, *assembly);
                roof->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                roof->mesh = roof->layered_geometry.mesh;
                roof->geometry_is_layered = true;
            } else if (roof->assembly_id == 0 && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                roof->generated_geometry_dirty = false;
            }
        }

        auto* column = element.column();
        if (column != nullptr && column->generated_geometry_dirty) {
            column->volume_cubic_meters = column->width_meters * column->depth_meters * column->height_meters;
            column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
            if (column->material_id != 0 && !column->mesh.indices.empty()) {
                column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
            }
            column->generated_geometry_dirty = false;
        }

        auto* beam = element.beam();
        if (beam != nullptr && beam->generated_geometry_dirty) {
            beam->length_meters = length(Line2{.start = beam->start, .end = beam->end});
            beam->volume_cubic_meters = beam->length_meters * beam->width_meters * beam->height_meters;
            beam->mesh = detail::extrude_beam_mesh(
                beam->start,
                beam->end,
                beam->width_meters,
                beam->height_meters,
                beam->elevation_offset_meters,
                beam->start_cutback_meters,
                beam->end_cutback_meters,
                beam->vertical_justification
            );
            if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
                beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
            }
            beam->generated_geometry_dirty = false;
        }

        auto* stair = element.stair();
        if (stair != nullptr) {
            const auto needs_recompute = stair->generated_geometry_dirty;
            const auto* stair_assembly = stair->assembly_id == 0 ? nullptr : get_layered_assembly(stair->assembly_id);
            const auto assembly_revision = cache_assembly_revision(stair_assembly);

            if (needs_recompute) {
                // Legacy/unconnected stairs may carry their own rise with
                // base and top set to the same level. Only a distinct top
                // level is a live vertical constraint.
                if (stair->top_level_id != 0 && stair->top_level_id != stair->base_level_id) {
                    const auto* base_element = find_ptr(stair->base_level_id);
                    const auto* top_element = find_ptr(stair->top_level_id);
                    const auto* base = base_element == nullptr ? nullptr : base_element->level();
                    const auto* top = top_element == nullptr ? nullptr : top_element->level();
                    if (base != nullptr && top != nullptr) {
                        stair->total_rise_meters = std::max(
                            epsilon, top->elevation_meters - base->elevation_meters);
                    }
                }
                stair->footprint_area_square_meters = stair->width_meters * stair->total_run_meters;
                stair->volume_cubic_meters = stair->footprint_area_square_meters * (stair->total_rise_meters / 2.0);
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = detail::build_stair_mesh(*stair);
                if (stair_assembly != nullptr && !stair_assembly->layers.empty()) {
                    assign_cache_material(envelope_mesh, stair_assembly->layers.front().material_id);
                }
                stair->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                stair->mesh = stair->envelope_geometry.mesh;
                stair->geometry_is_layered = false;
                stair->layered_geometry.dirty = stair_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    stair->envelope_geometry,
                    stair->mesh,
                    stair->geometry_is_layered,
                    stair_assembly
                );
            };
            if (!stair->envelope_geometry.dirty &&
                stair->envelope_geometry.assembly_revision != assembly_revision) {
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || stair->geometry_is_layered ||
                    stair->envelope_geometry.dirty) {
                    if (!needs_recompute && !stair->envelope_geometry.dirty &&
                        !stair->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        stair->mesh = stair->envelope_geometry.mesh;
                        stair->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (stair_assembly != nullptr &&
                       (needs_recompute || stair->layered_geometry.dirty ||
                        stair->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = detail::build_layered_stair_mesh(*stair, *stair_assembly);
                stair->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                stair->mesh = stair->layered_geometry.mesh;
                stair->geometry_is_layered = true;
            } else if (stair_assembly == nullptr && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                stair->generated_geometry_dirty = false;
            }
        }
    }
}

DependencyGraph Document::build_dependency_graph() const {
    DependencyGraph graph;

    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());

            for (const auto& join : wall->joins) {
                append_unique(graph.connected_walls_by_wall[element.id()], join.other_wall_id);
            }
            for (const auto& opening : wall->openings) {
                append_unique(graph.openings_by_wall[element.id()], opening.element_id);
                append_unique(graph.geometry_by_element[opening.element_id], element.id());
            }
        } else if (const auto* slab = element.slab()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[slab->level_id], element.id());
        } else if (const auto* roof = element.roof()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[roof->level_id], element.id());
            for (const auto wall_id : roof->source_wall_ids) {
                append_unique(graph.geometry_by_element[wall_id], element.id());
            }
        } else if (const auto* column = element.column()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[column->level_id], element.id());
        } else if (const auto* beam = element.beam()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[beam->level_id], element.id());
        } else if (const auto* stair = element.stair()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[stair->base_level_id], element.id());
            if (stair->top_level_id != 0) {
                append_unique(graph.geometry_by_element[stair->top_level_id], element.id());
            }
        } else if (const auto* room = element.room()) {
            for (const auto boundary_id : room->boundary_wall_ids) {
                append_unique(graph.rooms_by_wall[boundary_id], element.id());
                append_unique(graph.geometry_by_element[boundary_id], element.id());
            }
            for (const auto& [system_id, system] : floor_systems_) {
                if (system.room_id == element.id()) {
                    append_unique(graph.geometry_by_element[element.id()], system_id);
                }
            }
            for (const auto& [system_id, system] : ceiling_systems_) {
                if (system.room_id == element.id()) {
                    append_unique(graph.geometry_by_element[element.id()], system_id);
                }
            }
        }
    }

    return graph;
}

const DependencyGraph& Document::dependency_graph() const {
    if (dependency_graph_dirty_) {
        dependency_graph_cache_ = build_dependency_graph();
        dependency_graph_dirty_ = false;
        ++dependency_graph_version_;
    }
    return dependency_graph_cache_;
}

Revision Document::dependency_graph_version() const noexcept {
    return dependency_graph_version_;
}

const std::vector<Element>& Document::elements() const noexcept {
    return elements_;
}

const std::map<ElementId, MaterialDefinition>& Document::materials() const noexcept {
    return materials_;
}

const std::map<ElementId, WallTypeData>& Document::wall_types() const noexcept {
    return wall_types_;
}

const std::map<ElementId, LayeredAssemblyData>& Document::layered_assemblies() const noexcept {
    return layered_assemblies_;
}



std::optional<Element> Document::find(ElementId id) const {
    const auto found = std::find_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    });

    if (found == elements_.end()) {
        return std::nullopt;
    }

    return *found;
}

void Document::rebuild_element_index() noexcept {
    element_index_map_.clear();
    element_index_map_.reserve(elements_.size());
    for (std::size_t i = 0; i < elements_.size(); ++i) {
        element_index_map_[elements_[i].id()] = i;
    }
}

void Document::index_element(ElementId id) noexcept {
    element_index_map_[id] = elements_.size() - 1;
}

const Element* Document::find_ptr(ElementId id) const noexcept {
    if (id == 0) {
        return nullptr;
    }

    const auto it = element_index_map_.find(id);
    if (it != element_index_map_.end()) {
        const auto index = it->second;
        if (index < elements_.size() && elements_[index].id() == id) {
            return &elements_[index];
        }
    }

    const auto found = std::find_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    });

    if (found == elements_.end()) {
        return nullptr;
    }

    return &(*found);
}

Element* Document::find_ptr(ElementId id) noexcept {
    return const_cast<Element*>(std::as_const(*this).find_ptr(id));
}

void Document::restore_element(Element element) {
    if (auto* existing = find_ptr(element.id())) {
        const auto* incoming_level = element.level();
        const auto* existing_level = existing->level();
        const auto incoming_elevation = incoming_level == nullptr
            ? std::optional<double>{}
            : std::optional<double>{incoming_level->elevation_meters};
        if (incoming_elevation.has_value()) {
            ensure_level_elevation_available(*incoming_elevation, element.id());
        }
        if (existing_level != nullptr) {
            unindex_level(existing->id(), existing_level->elevation_meters);
        }
        *existing = std::move(element);
        if (incoming_elevation.has_value()) {
            index_level(existing->id(), *incoming_elevation);
        }
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* level = element.level()) {
        ensure_level_elevation_available(level->elevation_meters);
    }
    const auto level_id = element.id();
    const auto level_elevation = element.level() == nullptr ? 0.0 : element.level()->elevation_meters;
    const auto is_level = element.level() != nullptr;
    elements_.push_back(std::move(element));
    index_element(level_id);
    if (is_level) {
        index_level(level_id, level_elevation);
    }
    invalidate_dependency_graph_cache();
}

void Document::remove_element(ElementId id) {
    if (const auto* element = find_ptr(id); element != nullptr) {
        if (const auto* level = element->level(); level != nullptr) {
            unindex_level(id, level->elevation_meters);
        }
    }
    elements_.erase(std::remove_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    }), elements_.end());
    rebuild_element_index();
    invalidate_dependency_graph_cache();
}

ElementId Document::allocate_id() noexcept {
    return next_id_++;
}

void Document::ensure_level_elevation_available(double elevation_meters, ElementId ignored_level_id) const {
    const auto conflicts = [&](const auto iterator) {
        return iterator != level_ids_by_elevation_.end() &&
            iterator->second != ignored_level_id &&
            std::abs(iterator->first - elevation_meters) <= epsilon;
    };
    const auto next = level_ids_by_elevation_.lower_bound(elevation_meters);
    if (conflicts(next)) {
        throw std::invalid_argument("level elevations must be unique");
    }
    if (next != level_ids_by_elevation_.begin()) {
        const auto previous = std::prev(next);
        if (conflicts(previous)) {
            throw std::invalid_argument("level elevations must be unique");
        }
    }
}

void Document::index_level(ElementId level_id, double elevation_meters) {
    ensure_level_elevation_available(elevation_meters, level_id);
    const auto [iterator, inserted] = level_ids_by_elevation_.emplace(elevation_meters, level_id);
    if (!inserted && iterator->second != level_id) {
        throw std::invalid_argument("level elevations must be unique");
    }
}

void Document::unindex_level(ElementId level_id, double elevation_meters) noexcept {
    const auto iterator = level_ids_by_elevation_.find(elevation_meters);
    if (iterator != level_ids_by_elevation_.end() && iterator->second == level_id) {
        level_ids_by_elevation_.erase(iterator);
    }
}

Element& Document::require_level(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->level() == nullptr) {
        throw std::invalid_argument("level does not exist");
    }

    return *element;
}

Element& Document::require_wall(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->wall() == nullptr) {
        throw std::invalid_argument("host wall does not exist");
    }

    return *element;
}

const Element& Document::require_wall(ElementId id) const {
    const auto* element = find_ptr(id);
    if (element == nullptr || element->wall() == nullptr) {
        throw std::invalid_argument("host wall does not exist");
    }

    return *element;
}

const Element& Document::require_room(ElementId id) const {
    const auto* element = find_ptr(id);
    if (element == nullptr || element->room() == nullptr) {
        throw std::invalid_argument("room does not exist");
    }
    return *element;
}

Element& Document::require_room(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->room() == nullptr) {
        throw std::invalid_argument("room does not exist");
    }
    return *element;
}

Element& Document::require_door(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->door() == nullptr) {
        throw std::invalid_argument("door does not exist");
    }

    return *element;
}

Element& Document::require_window(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->window() == nullptr) {
        throw std::invalid_argument("window does not exist");
    }

    return *element;
}

const Element* Document::find_host_wall_for_opening(ElementId opening_id) const noexcept {
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall == nullptr) {
            continue;
        }
        const auto found = std::find_if(wall->openings.begin(), wall->openings.end(), [opening_id](const HostedOpening& opening) {
            return opening.element_id == opening_id;
        });
        if (found != wall->openings.end()) {
            return &element;
        }
    }
    return nullptr;
}

double Document::wall_thickness(const WallData& wall) const {
    if (wall.wall_type_id != 0) {
        if (const auto* wall_type = get_wall_type(wall.wall_type_id)) {
            return total_wall_type_thickness(*wall_type);
        }
    }
    return wall.thickness_meters;
}

std::string Document::wall_type_name(ElementId wall_type_id) const {
    if (const auto* wall_type = get_wall_type(wall_type_id)) {
        return wall_type->name;
    }
    return {};
}

double Document::total_wall_type_thickness(const WallTypeData& wall_type) const {
    auto total = 0.0;
    for (const auto& layer : wall_type.layers) {
        total += layer.thickness_meters;
    }
    return total;
}

bool Document::wall_type_uses_glass(const WallTypeData& wall_type) const {
    return std::any_of(wall_type.layers.begin(), wall_type.layers.end(), [&](const auto& layer) {
        const auto* material = get_material(layer.material_id);
        return material != nullptr && material->category == MaterialCategory::Glass;
    });
}

bool Document::layered_assembly_uses_glass(const LayeredAssemblyData& assembly) const {
    return std::any_of(assembly.layers.begin(), assembly.layers.end(), [&](const auto& layer) {
        const auto* material = get_material(layer.material_id);
        return material != nullptr && material->category == MaterialCategory::Glass;
    });
}

bool Document::wall_uses_glass(const WallData& wall) const {
    if (wall.wall_type_id != 0) {
        const auto* wall_type = get_wall_type(wall.wall_type_id);
        if (wall_type != nullptr && wall_type_uses_glass(*wall_type)) {
            return true;
        }
    }
    if (wall.assembly_id != 0) {
        const auto* assembly = get_layered_assembly(wall.assembly_id);
        if (assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall && layered_assembly_uses_glass(*assembly)) {
            return true;
        }
    }
    return false;
}

std::string Document::layered_assembly_name(ElementId assembly_id) const {
    if (const auto* assembly = get_layered_assembly(assembly_id)) {
        return assembly->name;
    }
    return {};
}



void Document::validate_wall_axis(Line2 axis, double thickness_meters, double height_meters) const {
    if (length(axis) <= epsilon || height_meters <= 0.0 || thickness_meters <= 0.0) {
        throw std::invalid_argument("wall dimensions must be positive");
    }
}





void Document::refresh_dependencies_for_wall(ElementId wall_id) {
    // Bulk imports/templates deliberately defer global joins.  Re-running the
    // O(n²) join scan for each level-bound wall makes a 6×9 template behave
    // like O(n³) work and can stall or crash a tablet before its first frame.
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    mark_rooms_dirty_for_wall(wall_id);
    if (automatic_wall_join_enabled_) {
        touch_related_rooms(wall_id);
    }
    invalidate_dependency_graph_cache();
}

void Document::add_issue(
    ValidationReport& report,
    ValidationSeverity severity,
    ValidationIssueCode code,
    ElementId element_id,
    std::string message
) const {
    report.issues.push_back(ValidationIssue{
        .severity = severity,
        .code = code,
        .element_id = element_id,
        .message = std::move(message),
    });
}

void Document::mark_wall_dirty(Element& wall) noexcept {
    auto* wall_data = wall.wall();
    if (wall_data == nullptr) {
        return;
    }

    wall_data->geometry.dirty = true;
    wall_data->layered_geometry.dirty = true;
    wall.touch();
    if (automatic_wall_join_enabled_) {
        touch_related_rooms(wall.id());
    }
}

void Document::replace_state(std::string name, std::vector<Element> elements, ElementId next_id) {
    if (name.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }
    if (next_id == 0) {
        throw std::invalid_argument("next element id must be positive");
    }

    // Build the derived level index before replacing live state so malformed
    // payloads cannot leave a partially updated document behind.
    const auto rebuilt_level_index = build_level_elevation_index(elements);

    name_ = std::move(name);
    elements_ = std::move(elements);
    rebuild_element_index();
    level_ids_by_elevation_ = std::move(rebuilt_level_index);
    next_id_ = next_id;
    invalidate_dependency_graph_cache();
}

void Document::invalidate_dependency_graph_cache() noexcept {
    dependency_graph_dirty_ = true;
}


} // namespace tbe::core
