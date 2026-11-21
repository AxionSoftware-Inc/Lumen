#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

namespace {

bool is_horizontal(const Line2& line) {
    return near(line.start.y, line.end.y) && !near(line.start.x, line.end.x);
}

bool is_vertical(const Line2& line) {
    return near(line.start.x, line.end.x) && !near(line.start.y, line.end.y);
}

double min_x(const Line2& line) {
    return std::min(line.start.x, line.end.x);
}

double max_x(const Line2& line) {
    return std::max(line.start.x, line.end.x);
}

double min_y(const Line2& line) {
    return std::min(line.start.y, line.end.y);
}

double max_y(const Line2& line) {
    return std::max(line.start.y, line.end.y);
}

struct IntervalWallRef {
    ElementId wall_id{};
    double fixed{};
    double range_min{};
    double range_max{};
};

struct RoomCandidate {
    std::vector<ElementId> boundary_wall_ids{};
    // One wall id for every boundary edge in boundary_polygon. Keeping this
    // parallel array lets the interior offset use the curved wall's actual
    // thickness instead of guessing from its endpoint chord.
    std::vector<ElementId> boundary_edge_wall_ids{};
    std::vector<Point2> boundary_polygon{};
    double area_square_meters{};
    double perimeter_meters{};
    ElementId level_id{};
};

struct GraphWallRef {
    ElementId id{};
    const WallData* wall{};
};



std::vector<RoomCandidate> graph_room_candidates(
    const std::vector<GraphWallRef>& walls,
    ElementId level_id) {
    constexpr auto endpoint_tolerance = 0.35;
    if (walls.size() < 3) {
        return {};
    }

    struct Segment {
        Point2 start{};
        Point2 end{};
        ElementId wall_id{};
        std::size_t wall_index{};
        std::vector<double> split_params{0.0, 1.0};
    };
    std::vector<Segment> segments;
    segments.reserve(walls.size());
    for (std::size_t index = 0; index < walls.size(); ++index) {
        if (walls[index].wall == nullptr || length(walls[index].wall->axis) <= epsilon) {
            continue;
        }
        segments.push_back(Segment{
            .start = walls[index].wall->axis.start,
            .end = walls[index].wall->axis.end,
            .wall_id = walls[index].id,
            .wall_index = index,
        });
    }
    if (segments.size() < 3) {
        return {};
    }

    // T-junction projection and crossing intersection splits
    for (std::size_t i = 0; i < segments.size(); ++i) {
        auto& seg_i = segments[i];
        const auto ab = subtract(seg_i.end, seg_i.start);
        const auto len_sq = (ab.x * ab.x) + (ab.y * ab.y);
        if (len_sq < 1e-6) continue;

        for (std::size_t j = 0; j < segments.size(); ++j) {
            if (i == j) continue;
            auto& seg_j = segments[j];

            const auto check_endpoint = [&](Point2 p, bool is_start) {
                const auto t = (((p.x - seg_i.start.x) * ab.x) + ((p.y - seg_i.start.y) * ab.y)) / len_sq;
                if (t >= 0.01 && t <= 0.99) {
                    const auto proj = Point2{
                        .x = seg_i.start.x + (t * ab.x),
                        .y = seg_i.start.y + (t * ab.y),
                    };
                    const auto dist_sq = ((p.x - proj.x) * (p.x - proj.x)) + ((p.y - proj.y) * (p.y - proj.y));
                    if (dist_sq <= endpoint_tolerance * endpoint_tolerance) {
                        seg_i.split_params.push_back(t);
                        if (is_start) {
                            seg_j.start = proj;
                        } else {
                            seg_j.end = proj;
                        }
                    }
                }
            };
            check_endpoint(seg_j.start, true);
            check_endpoint(seg_j.end, false);

            if (i < j) {
                const auto cd = subtract(seg_j.end, seg_j.start);
                const auto cross = (ab.x * cd.y) - (ab.y * cd.x);
                if (std::abs(cross) > 1e-6) {
                    const auto qpx = seg_j.start.x - seg_i.start.x;
                    const auto qpy = seg_j.start.y - seg_i.start.y;
                    const auto t = ((qpx * cd.y) - (qpy * cd.x)) / cross;
                    const auto u = ((qpx * ab.y) - (qpy * ab.x)) / cross;
                    if (t > 0.01 && t < 0.99 && u > 0.01 && u < 0.99) {
                        seg_i.split_params.push_back(t);
                        seg_j.split_params.push_back(u);
                    }
                }
            }
        }
    }

    struct GraphNode {
        Point2 point{};
    };
    std::vector<GraphNode> nodes;
    const auto get_or_create_node = [&](Point2 p) -> std::size_t {
        for (std::size_t idx = 0; idx < nodes.size(); ++idx) {
            if (std::hypot(nodes[idx].point.x - p.x, nodes[idx].point.y - p.y) <= endpoint_tolerance) {
                return idx;
            }
        }
        nodes.push_back(GraphNode{.point = p});
        return nodes.size() - 1;
    };

    struct HalfEdge {
        std::size_t from{};
        std::size_t to{};
        std::size_t twin{};
        ElementId wall_id{};
        std::vector<Point2> path{};
    };
    std::vector<HalfEdge> half_edges;
    std::vector<std::vector<std::size_t>> outgoing;

    for (auto& seg : segments) {
        std::sort(seg.split_params.begin(), seg.split_params.end());
        std::vector<double> clean;
        for (const auto p : seg.split_params) {
            if (clean.empty() || std::abs(p - clean.back()) > 1e-4) {
                clean.push_back(p);
            }
        }
        const auto ab = subtract(seg.end, seg.start);
        for (std::size_t k = 0; k + 1 < clean.size(); ++k) {
            const auto t1 = clean[k];
            const auto t2 = clean[k + 1];
            const auto p1 = Point2{.x = seg.start.x + (ab.x * t1), .y = seg.start.y + (ab.y * t1)};
            const auto p2 = Point2{.x = seg.start.x + (ab.x * t2), .y = seg.start.y + (ab.y * t2)};
            if (std::hypot(p2.x - p1.x, p2.y - p1.y) < 0.03) continue;

            const auto from = get_or_create_node(p1);
            const auto to = get_or_create_node(p2);
            if (from == to) continue;

            if (outgoing.size() < nodes.size()) {
                outgoing.resize(nodes.size());
            }

            const auto forward = half_edges.size();
            std::vector<Point2> sub_path;
            if (walls[seg.wall_index].wall != nullptr && walls[seg.wall_index].wall->arc.has_value() && clean.size() == 2) {
                sub_path = wall_path_points(*walls[seg.wall_index].wall);
            } else {
                sub_path = {p1, p2};
            }
            half_edges.push_back(HalfEdge{
                .from = from,
                .to = to,
                .twin = forward + 1,
                .wall_id = seg.wall_id,
                .path = sub_path,
            });
            half_edges.push_back(HalfEdge{
                .from = to,
                .to = from,
                .twin = forward,
                .wall_id = seg.wall_id,
                .path = std::vector<Point2>(sub_path.rbegin(), sub_path.rend()),
            });
            outgoing[from].push_back(forward);
            outgoing[to].push_back(forward + 1);
        }
    }

    for (auto& edges : outgoing) {
        std::sort(edges.begin(), edges.end(), [&](std::size_t first, std::size_t second) {
            const auto& first_edge = half_edges[first];
            const auto& second_edge = half_edges[second];
            const auto first_direction = first_edge.path.size() >= 2
                ? subtract(first_edge.path[1], first_edge.path[0])
                : subtract(nodes[first_edge.to].point, nodes[first_edge.from].point);
            const auto second_direction = second_edge.path.size() >= 2
                ? subtract(second_edge.path[1], second_edge.path[0])
                : subtract(nodes[second_edge.to].point, nodes[second_edge.from].point);
            const auto first_angle = std::atan2(
                first_direction.y,
                first_direction.x);
            const auto second_angle = std::atan2(
                second_direction.y,
                second_direction.x);
            return first_angle < second_angle;
        });
    }

    std::vector<bool> visited(half_edges.size(), false);
    std::vector<RoomCandidate> candidates;
    for (std::size_t start_edge = 0; start_edge < half_edges.size(); ++start_edge) {
        if (visited[start_edge]) {
            continue;
        }
        std::vector<Point2> polygon;
        std::vector<ElementId> boundary_wall_ids;
        std::vector<ElementId> boundary_edge_wall_ids;
        auto current_edge = start_edge;
        auto closed = false;
        for (std::size_t guard = 0; guard <= half_edges.size() + 2; ++guard) {
            if (visited[current_edge]) {
                closed = current_edge == start_edge;
                break;
            }
            visited[current_edge] = true;
            const auto& edge = half_edges[current_edge];
            for (std::size_t path_index = 0; path_index < edge.path.size(); ++path_index) {
                const auto point = edge.path[path_index];
                if (polygon.empty() || !same_point(polygon.back(), point)) {
                    polygon.push_back(point);
                }
                if (path_index + 1 < edge.path.size()) {
                    boundary_edge_wall_ids.push_back(edge.wall_id);
                }
            }
            append_unique(boundary_wall_ids, edge.wall_id);

            const auto& next_edges = outgoing[edge.to];
            const auto reverse = edge.twin;
            const auto reverse_it = std::find(next_edges.begin(), next_edges.end(), reverse);
            if (reverse_it == next_edges.end() || next_edges.empty()) {
                break;
            }
            const auto reverse_index = static_cast<std::size_t>(std::distance(next_edges.begin(), reverse_it));
            current_edge = next_edges[(reverse_index + next_edges.size() - 1) % next_edges.size()];
        }
        if (!closed || polygon.size() < 3 || boundary_wall_ids.size() < 3) {
            continue;
        }
        if (polygon.size() > 1 && same_point(polygon.front(), polygon.back())) {
            polygon.pop_back();
        }
        if (boundary_edge_wall_ids.size() != polygon.size()) {
            continue;
        }
        const auto signed_area = polygon_signed_area(polygon);
        // With the clockwise predecessor walk, bounded faces are CCW and the
        // unbounded exterior face is CW. Keeping only positive faces prevents
        // the outer shell from becoming a Room.
        if (signed_area <= 1.0e-6) {
            continue;
        }
        auto perimeter = 0.0;
        for (std::size_t index = 0; index < polygon.size(); ++index) {
            const auto& first = polygon[index];
            const auto& second = polygon[(index + 1) % polygon.size()];
            perimeter += std::hypot(second.x - first.x, second.y - first.y);
        }
        candidates.push_back(RoomCandidate{
            .boundary_wall_ids = std::move(boundary_wall_ids),
            .boundary_edge_wall_ids = std::move(boundary_edge_wall_ids),
            .boundary_polygon = std::move(polygon),
            .area_square_meters = signed_area,
            .perimeter_meters = perimeter,
            .level_id = level_id,
        });
    }
    return candidates;
}

} // namespace

ElementId Document::create_room(
    std::string name,
    ElementId level_id,
    std::vector<Point2> polygon,
    std::vector<ElementId> boundary_wall_ids
) {
    if (name.empty()) {
        name = "Room";
    }
    double area = 0.0;
    double perimeter = 0.0;
    if (polygon.size() >= 3) {
        for (std::size_t i = 0; i < polygon.size(); ++i) {
            const auto& p1 = polygon[i];
            const auto& p2 = polygon[(i + 1) % polygon.size()];
            area += (p1.x * p2.y - p2.x * p1.y);
            perimeter += std::hypot(p2.x - p1.x, p2.y - p1.y);
        }
        area = std::abs(area) * 0.5;
    }
    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Room, std::move(name), RoomData{
        .boundary_wall_ids = std::move(boundary_wall_ids),
        .level_id = level_id,
        .preferred_boundary_mode = RoomBoundaryMode::InteriorFinishFace,
        .centerline_boundary_polygon = polygon,
        .interior_boundary_polygon = polygon,
        .centerline_area_square_meters = area,
        .interior_area_square_meters = area,
        .centerline_perimeter_meters = perimeter,
        .interior_perimeter_meters = perimeter,
        .floor_finish_area_square_meters = area,
        .ceiling_area_square_meters = area,
        .baseboard_length_meters = perimeter,
        .interior_wall_finish_area_square_meters = perimeter * 3.0,
    });
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}

void Document::update_room(
    ElementId room_id,
    std::optional<std::string> name,
    std::optional<std::string> number
) {
    auto* element = find_ptr(room_id);
    if (element == nullptr || element->kind() != ElementKind::Room) {
        throw std::invalid_argument("Element is not a room or does not exist: " + std::to_string(room_id));
    }
    if (name.has_value() && !name->empty()) {
        element->set_name(std::move(*name));
    }
    if (number.has_value()) {
        element->metadata()["room_number"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(*number),
        };
    }
    element->touch();
    invalidate_dependency_graph_cache();
}

ElementId Document::create_floor_system_for_room(ElementId room_id, ElementId assembly_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("floor assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("assembly kind must be floor");
    }
    for (auto& [system_id, system] : floor_systems_) {
        if (system.room_id == room_id) {
            system.assembly_id = assembly_id;
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
            return system_id;
        }
    }
    const auto system_id = allocate_id();
    floor_systems_[system_id] = FloorSystemData{
        .system_id = system_id,
        .room_id = room_id,
        .level_id = room->level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = room->interior_boundary_polygon,
        .area_square_meters = room->interior_area_square_meters,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_ceiling_system_for_room(ElementId room_id, ElementId assembly_id, double height_offset_meters) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("ceiling assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Ceiling) {
        throw std::invalid_argument("assembly kind must be ceiling");
    }
    height_offset_meters = normalized_ceiling_height_offset(height_offset_meters);
    for (auto& [system_id, system] : ceiling_systems_) {
        if (system.room_id == room_id) {
            system.assembly_id = assembly_id;
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.height_offset_meters = height_offset_meters;
            system.dirty = false;
            return system_id;
        }
    }
    const auto system_id = allocate_id();
    ceiling_systems_[system_id] = CeilingSystemData{
        .system_id = system_id,
        .room_id = room_id,
        .level_id = room->level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = room->interior_boundary_polygon,
        .area_square_meters = room->interior_area_square_meters,
        .height_offset_meters = height_offset_meters,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_floor_system_from_profile(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    ElementId assembly_id,
    double thickness_meters
) {
    (void)thickness_meters;
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("floor assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("assembly kind must be floor");
    }
    boundary_polygon = simplify_polygon(std::move(boundary_polygon));
    if (boundary_polygon.size() < 3 || polygon_area(boundary_polygon) <= epsilon) {
        throw std::invalid_argument("floor profile must be a valid closed polygon");
    }
    for (const auto& [existing_id, system] : floor_systems_) {
        if (system.level_id == level_id &&
            cyclic_polygon_equal(system.boundary_polygon, boundary_polygon)) {
            throw std::invalid_argument("a floor already exists for this boundary on the selected level");
        }
        (void)existing_id;
    }
    const auto area = polygon_area(boundary_polygon);
    const auto system_id = allocate_id();
    floor_systems_[system_id] = FloorSystemData{
        .system_id = system_id,
        .room_id = 0,
        .level_id = level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = std::move(boundary_polygon),
        .area_square_meters = area,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_ceiling_system_from_profile(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    ElementId assembly_id,
    double height_offset_meters
) {
    height_offset_meters = normalized_ceiling_height_offset(height_offset_meters);
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("ceiling assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Ceiling) {
        throw std::invalid_argument("assembly kind must be ceiling");
    }
    boundary_polygon = simplify_polygon(std::move(boundary_polygon));
    if (boundary_polygon.size() < 3 || polygon_area(boundary_polygon) <= epsilon) {
        throw std::invalid_argument("ceiling profile must be a valid closed polygon");
    }
    for (const auto& [existing_id, system] : ceiling_systems_) {
        if (system.level_id == level_id &&
            std::abs(system.height_offset_meters - height_offset_meters) <= epsilon &&
            cyclic_polygon_equal(system.boundary_polygon, boundary_polygon)) {
            throw std::invalid_argument("a ceiling already exists for this boundary on the selected level");
        }
        (void)existing_id;
    }
    const auto area = polygon_area(boundary_polygon);
    const auto system_id = allocate_id();
    ceiling_systems_[system_id] = CeilingSystemData{
        .system_id = system_id,
        .room_id = 0,
        .level_id = level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = std::move(boundary_polygon),
        .area_square_meters = area,
        .height_offset_meters = height_offset_meters,
        .manual_profile = true,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

std::vector<ElementId> Document::generate_floor_systems_for_all_rooms(ElementId default_assembly_id) {
    std::vector<ElementId> ids;
    for (const auto& element : elements_) {
        if (element.room() != nullptr) {
            ids.push_back(create_floor_system_for_room(element.id(), default_assembly_id));
        }
    }
    return ids;
}

std::vector<ElementId> Document::generate_ceiling_systems_for_all_rooms(ElementId default_assembly_id, double height_offset_meters) {
    std::vector<ElementId> ids;
    for (const auto& element : elements_) {
        if (element.room() != nullptr) {
            ids.push_back(create_ceiling_system_for_room(element.id(), default_assembly_id, height_offset_meters));
        }
    }
    return ids;
}

void Document::update_floor_system_from_room(ElementId room_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    for (auto& [_, system] : floor_systems_) {
        if (system.room_id == room_id) {
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
        }
    }
    invalidate_dependency_graph_cache();
}

void Document::update_ceiling_system_from_room(ElementId room_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    for (auto& [_, system] : ceiling_systems_) {
        if (system.room_id == room_id) {
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
        }
    }
    invalidate_dependency_graph_cache();
}

std::vector<ElementId> Document::detect_rooms() {
    return recompute_all_rooms();
}

std::vector<ElementId> Document::detect_rooms_for_levels(const std::vector<ElementId>& requested_level_ids) {
    std::set<ElementId> target_levels(requested_level_ids.begin(), requested_level_ids.end());
    struct PreservedRoomInfo {
        ElementId id{};
        std::string name{"Room"};
        MetadataMap metadata{};
        ElementId level_id{};
        Point2 centroid{};
    };
    std::map<std::string, PreservedRoomInfo> previous_rooms_by_key;
    std::vector<PreservedRoomInfo> previous_rooms_list;
    for (const auto& element : elements_) {
        const auto* room = element.room();
        if (room == nullptr) {
            continue;
        }
        if (!target_levels.empty() && target_levels.find(room->level_id) == target_levels.end()) {
            continue;
        }

        std::ostringstream key;
        auto sorted_ids = room->boundary_wall_ids;
        std::sort(sorted_ids.begin(), sorted_ids.end());
        for (const auto wall_id : sorted_ids) {
            key << wall_id << '-';
        }

        Point2 centroid{};
        const auto& poly = !room->centerline_boundary_polygon.empty()
            ? room->centerline_boundary_polygon
            : room->interior_boundary_polygon;
        if (!poly.empty()) {
            double cx = 0.0;
            double cy = 0.0;
            for (const auto& pt : poly) {
                cx += pt.x;
                cy += pt.y;
            }
            centroid = Point2{.x = cx / poly.size(), .y = cy / poly.size()};
        }

        PreservedRoomInfo info{
            .id = element.id(),
            .name = std::string(element.name()),
            .metadata = element.metadata(),
            .level_id = room->level_id,
            .centroid = centroid,
        };
        previous_rooms_by_key[key.str()] = info;
        previous_rooms_list.push_back(std::move(info));
    }

    elements_.erase(std::remove_if(elements_.begin(), elements_.end(), [&target_levels](const Element& element) {
        return element.kind() == ElementKind::Room && (target_levels.empty() ||
            target_levels.find(element.room()->level_id) != target_levels.end());
    }), elements_.end());
    rebuild_element_index();

    struct WallRef {
        ElementId id{};
        const WallData* wall{};
    };

    std::map<ElementId, std::vector<WallRef>> walls_by_level;
    std::vector<double> all_xs;
    std::vector<double> all_ys;

    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            walls_by_level[wall->level_id].push_back(WallRef{.id = element.id(), .wall = wall});
            all_xs.push_back(wall->axis.start.x);
            all_xs.push_back(wall->axis.end.x);
            all_ys.push_back(wall->axis.start.y);
            all_ys.push_back(wall->axis.end.y);
        }
    }

    if (all_xs.empty() || all_ys.empty()) {
        invalidate_dependency_graph_cache();
        return {};
    }

    std::vector<ElementId> room_ids;
    // Room detection reads wall pointers from elements_.  Appending a room to
    // that vector while the sweep is still running can reallocate it and
    // invalidate every WallRef above.  Keep the discovered semantic rooms
    // separate until all wall-derived work is complete, then publish them in
    // one pass.  This is particularly important for multi-storey templates,
    // where one level can discover many rooms.
    struct PendingRoom {
        ElementId id{};
        std::string name{"Room"};
        MetadataMap metadata{};
        RoomData data{};
    };
    std::vector<PendingRoom> pending_rooms;
    std::set<ElementId> graph_detected_levels;

    // The original sweep below is very fast for orthogonal plans. A wall
    // graph is needed for diagonal/non-rectangular footprints, where a grid
    // made only from X/Y barriers would silently leave the room open. Use the
    // graph path for any level that has a usable non-cardinal face and keep
    // the established sweep for purely orthogonal levels.
    for (const auto& [level_id, walls] : walls_by_level) {
        if (!target_levels.empty() && target_levels.find(level_id) == target_levels.end()) {
            continue;
        }
        std::vector<GraphWallRef> graph_walls;
        auto has_non_orthogonal_wall = false;
        for (const auto& wall : walls) {
            if (wall.wall == nullptr) {
                continue;
            }
            graph_walls.push_back(GraphWallRef{.id = wall.id, .wall = wall.wall});
            has_non_orthogonal_wall = has_non_orthogonal_wall || wall.wall->arc.has_value() ||
                (!is_horizontal(wall.wall->axis) && !is_vertical(wall.wall->axis));
        }
        if (!has_non_orthogonal_wall) {
            continue;
        }

        const auto candidates = graph_room_candidates(graph_walls, level_id);
        if (candidates.empty()) {
            continue;
        }
        graph_detected_levels.insert(level_id);
        for (const auto& candidate : candidates) {
            const auto polygon = candidate.boundary_polygon;
            if (polygon.size() < 3 || candidate.area_square_meters <= 1.0e-6) {
                continue;
            }

            const auto wall_thickness_for_edge = [&](std::size_t edge_index) {
                if (edge_index >= candidate.boundary_edge_wall_ids.size()) {
                    return 0.15;
                }
                const auto* boundary = find_ptr(candidate.boundary_edge_wall_ids[edge_index]);
                const auto* boundary_wall = boundary == nullptr ? nullptr : boundary->wall();
                return boundary_wall == nullptr ? 0.15 : boundary_wall->thickness_meters / 2.0;
            };

            const auto build_interior = [&](bool invert) {
                std::vector<Line2> shifted_lines;
                shifted_lines.reserve(polygon.size());
                for (std::size_t index = 0; index < polygon.size(); ++index) {
                    const auto current = polygon[index];
                    const auto next = polygon[(index + 1) % polygon.size()];
                    const auto direction = subtract(next, current);
                    const auto edge_length = std::hypot(direction.x, direction.y);
                    if (edge_length <= epsilon) {
                        continue;
                    }
                    const auto normal = Point2{
                        .x = -direction.y / edge_length,
                        .y = direction.x / edge_length,
                    };
                    auto inward = invert ? -1.0 : 1.0;
                    const auto offset = wall_thickness_for_edge(index) * inward;
                    const auto shift = scale(normal, offset);
                    shifted_lines.push_back(Line2{
                        .start = add(current, shift),
                        .end = add(next, shift),
                    });
                }

                std::vector<Point2> interior_polygon;
                if (shifted_lines.size() == polygon.size()) {
                    interior_polygon.reserve(shifted_lines.size());
                    for (std::size_t index = 0; index < shifted_lines.size(); ++index) {
                        const auto& previous = shifted_lines[(index + shifted_lines.size() - 1) % shifted_lines.size()];
                        const auto& current = shifted_lines[index];
                        interior_polygon.push_back(
                            line_intersection(previous, current).value_or(polygon[index]));
                    }
                }
                interior_polygon = simplify_polygon(std::move(interior_polygon));
                auto interior_area = polygon_area(interior_polygon);
                auto interior_perimeter = 0.0;
                for (std::size_t index = 0; index < interior_polygon.size(); ++index) {
                    const auto& first = interior_polygon[index];
                    const auto& second = interior_polygon[(index + 1) % interior_polygon.size()];
                    interior_perimeter += std::hypot(second.x - first.x, second.y - first.y);
                }
                return std::tuple<std::vector<Point2>, double, double>{
                    std::move(interior_polygon), interior_area, interior_perimeter};
            };

            auto [interior_polygon, interior_area, interior_perimeter] = build_interior(false);
            if (interior_area > candidate.area_square_meters || polygon_has_self_intersection(interior_polygon)) {
                auto [alternate_polygon, alternate_area, alternate_perimeter] = build_interior(true);
                if (alternate_area < interior_area && !polygon_has_self_intersection(alternate_polygon)) {
                    interior_polygon = std::move(alternate_polygon);
                    interior_area = alternate_area;
                    interior_perimeter = alternate_perimeter;
                }
            }
            if (interior_polygon.size() < 3 || interior_area <= 0.0 || interior_area > candidate.area_square_meters || polygon_has_self_intersection(interior_polygon)) {
                interior_polygon = polygon;
                interior_area = candidate.area_square_meters;
                interior_perimeter = candidate.perimeter_meters;
            }

            auto boundary_wall_ids = candidate.boundary_wall_ids;
            std::sort(boundary_wall_ids.begin(), boundary_wall_ids.end());
            auto opening_area_on_boundary = 0.0;
            for (const auto wall_id : boundary_wall_ids) {
                const auto* boundary = find_ptr(wall_id);
                const auto* boundary_wall = boundary == nullptr ? nullptr : boundary->wall();
                if (boundary_wall == nullptr) {
                    continue;
                }
                for (const auto& opening : boundary_wall->openings) {
                    opening_area_on_boundary += opening.width_meters * opening.height_meters;
                }
            }
            std::ostringstream room_key;
            for (const auto wall_id : boundary_wall_ids) {
                room_key << wall_id << '-';
            }
            const auto reused_it = previous_rooms_by_key.find(room_key.str());
            ElementId room_id = 0;
            std::string room_name = "Room";
            MetadataMap room_meta{};
            if (reused_it != previous_rooms_by_key.end()) {
                room_id = reused_it->second.id;
                room_name = reused_it->second.name;
                room_meta = reused_it->second.metadata;
            } else {
                for (const auto& prev : previous_rooms_list) {
                    if (prev.level_id == level_id && detail::point_in_polygon(prev.centroid, polygon)) {
                        room_id = prev.id;
                        room_name = prev.name;
                        room_meta = prev.metadata;
                        break;
                    }
                }
                if (room_id == 0) {
                    room_id = allocate_id();
                }
            }
            if (room_name.empty()) {
                room_name = "Room";
            }
            const auto wall_height = walls.empty() || walls.front().wall == nullptr
                ? 3.0
                : resolved_wall_height(*walls.front().wall);
            pending_rooms.push_back(PendingRoom{
                .id = room_id,
                .name = std::move(room_name),
                .metadata = std::move(room_meta),
                .data = RoomData{
                    .boundary_wall_ids = std::move(boundary_wall_ids),
                    .level_id = level_id,
                    .preferred_boundary_mode = RoomBoundaryMode::InteriorFinishFace,
                    .centerline_boundary_polygon = polygon,
                    .interior_boundary_polygon = interior_polygon,
                    .centerline_area_square_meters = candidate.area_square_meters,
                    .interior_area_square_meters = interior_area,
                    .centerline_perimeter_meters = candidate.perimeter_meters,
                    .interior_perimeter_meters = interior_perimeter,
                    .floor_finish_area_square_meters = interior_area,
                    .ceiling_area_square_meters = interior_area,
                    .baseboard_length_meters = interior_perimeter,
                    .interior_wall_finish_area_square_meters = std::max(
                        0.0,
                        (interior_perimeter * wall_height) - opening_area_on_boundary),
                },
            });
            room_ids.push_back(room_id);
        }
    }

    for (const auto& [level_id, walls] : walls_by_level) {
        if (graph_detected_levels.find(level_id) != graph_detected_levels.end()) {
            continue;
        }
        if (!target_levels.empty() && target_levels.find(level_id) == target_levels.end()) {
            continue;
        }
        // Cluster walls on this level into connected spatial groups
        // (e.g. separate buildings on a campus).
        std::vector<std::vector<WallRef>> wall_clusters;
        std::vector<bool> wall_assigned(walls.size(), false);
        for (std::size_t i = 0; i < walls.size(); ++i) {
            if (wall_assigned[i]) continue;
            std::vector<WallRef> cluster;
            std::vector<std::size_t> queue{i};
            wall_assigned[i] = true;
            for (std::size_t c = 0; c < queue.size(); ++c) {
                const auto curr_idx = queue[c];
                cluster.push_back(walls[curr_idx]);
                const auto& w1 = *walls[curr_idx].wall;
                const auto min_x1 = min_x(w1.axis) - 0.5;
                const auto max_x1 = max_x(w1.axis) + 0.5;
                const auto min_y1 = min_y(w1.axis) - 0.5;
                const auto max_y1 = max_y(w1.axis) + 0.5;
                for (std::size_t j = 0; j < walls.size(); ++j) {
                    if (wall_assigned[j]) continue;
                    const auto& w2 = *walls[j].wall;
                    if (max_x(w2.axis) >= min_x1 && min_x(w2.axis) <= max_x1 &&
                        max_y(w2.axis) >= min_y1 && min_y(w2.axis) <= max_y1) {
                        wall_assigned[j] = true;
                        queue.push_back(j);
                    }
                }
            }
            wall_clusters.push_back(std::move(cluster));
        }

        for (const auto& cluster_walls : wall_clusters) {
            double cluster_min_x = std::numeric_limits<double>::max();
            double cluster_max_x = std::numeric_limits<double>::lowest();
            double cluster_min_y = std::numeric_limits<double>::max();
            double cluster_max_y = std::numeric_limits<double>::lowest();
            for (const auto& w : cluster_walls) {
                cluster_min_x = std::min({cluster_min_x, w.wall->axis.start.x, w.wall->axis.end.x});
                cluster_max_x = std::max({cluster_max_x, w.wall->axis.start.x, w.wall->axis.end.x});
                cluster_min_y = std::min({cluster_min_y, w.wall->axis.start.y, w.wall->axis.end.y});
                cluster_max_y = std::max({cluster_max_y, w.wall->axis.start.y, w.wall->axis.end.y});
            }

            std::vector<double> xs{cluster_min_x - 1.0, cluster_max_x + 1.0};
            std::vector<double> ys{cluster_min_y - 1.0, cluster_max_y + 1.0};
            std::vector<IntervalWallRef> vertical_walls;
            std::vector<IntervalWallRef> horizontal_walls;

            for (const auto& wall_ref : cluster_walls) {
                xs.push_back(wall_ref.wall->axis.start.x);
                xs.push_back(wall_ref.wall->axis.end.x);
                ys.push_back(wall_ref.wall->axis.start.y);
                ys.push_back(wall_ref.wall->axis.end.y);

                if (is_vertical(wall_ref.wall->axis)) {
                    vertical_walls.push_back(IntervalWallRef{
                        .wall_id = wall_ref.id,
                        .fixed = wall_ref.wall->axis.start.x,
                        .range_min = min_y(wall_ref.wall->axis),
                        .range_max = max_y(wall_ref.wall->axis),
                    });
                } else if (is_horizontal(wall_ref.wall->axis)) {
                    horizontal_walls.push_back(IntervalWallRef{
                        .wall_id = wall_ref.id,
                        .fixed = wall_ref.wall->axis.start.y,
                        .range_min = min_x(wall_ref.wall->axis),
                        .range_max = max_x(wall_ref.wall->axis),
                    });
                }
            }

            std::sort(xs.begin(), xs.end());
            xs.erase(std::unique(xs.begin(), xs.end(), [](double left, double right) {
                return near(left, right);
            }), xs.end());
            std::sort(ys.begin(), ys.end());
            ys.erase(std::unique(ys.begin(), ys.end(), [](double left, double right) {
                return near(left, right);
            }), ys.end());

            if (xs.size() < 2 || ys.size() < 2) {
                continue;
            }

        const auto width = xs.size() - 1;
        const auto height = ys.size() - 1;
        const auto cell_index = [width](std::size_t x, std::size_t y) {
            return (y * width) + x;
        };
        const auto total_cells = width * height;
        std::vector<bool> visited(total_cells, false);

        const auto vertical_barrier = [&](double x, double y0, double y1, std::vector<ElementId>* wall_ids = nullptr) {
            auto blocked = false;
            for (const auto& wall : vertical_walls) {
                if (near(wall.fixed, x) && interval_covered(y0, y1, wall.range_min, wall.range_max)) {
                    blocked = true;
                    if (wall_ids != nullptr) {
                        append_unique(*wall_ids, wall.wall_id);
                    }
                }
            }
            return blocked;
        };
        const auto horizontal_barrier = [&](double y, double x0, double x1, std::vector<ElementId>* wall_ids = nullptr) {
            auto blocked = false;
            for (const auto& wall : horizontal_walls) {
                if (near(wall.fixed, y) && interval_covered(x0, x1, wall.range_min, wall.range_max)) {
                    blocked = true;
                    if (wall_ids != nullptr) {
                        append_unique(*wall_ids, wall.wall_id);
                    }
                }
            }
            return blocked;
        };

        for (std::size_t start_y = 0; start_y < height; ++start_y) {
            for (std::size_t start_x = 0; start_x < width; ++start_x) {
                const auto start_index = cell_index(start_x, start_y);
                if (visited[start_index]) {
                    continue;
                }

                std::vector<std::pair<std::size_t, std::size_t>> component_cells;
                std::vector<std::pair<Point2, Point2>> boundary_edges;
                std::vector<ElementId> boundary_wall_ids;
                auto touches_outside = false;

                std::vector<std::pair<std::size_t, std::size_t>> queue{{start_x, start_y}};
                visited[start_index] = true;

                for (std::size_t cursor = 0; cursor < queue.size(); ++cursor) {
                    const auto [cell_x, cell_y] = queue[cursor];
                    component_cells.push_back({cell_x, cell_y});

                    if (cell_x == 0 || cell_y == 0 || cell_x + 1 == width || cell_y + 1 == height) {
                        touches_outside = true;
                    }

                    const auto x0 = xs[cell_x];
                    const auto x1 = xs[cell_x + 1];
                    const auto y0 = ys[cell_y];
                    const auto y1 = ys[cell_y + 1];

                    const auto try_visit = [&](std::size_t next_x, std::size_t next_y) {
                        const auto index = cell_index(next_x, next_y);
                        if (!visited[index]) {
                            visited[index] = true;
                            queue.push_back({next_x, next_y});
                        }
                    };

                    std::vector<ElementId> edge_walls;
                    if (!vertical_barrier(x0, y0, y1, &edge_walls)) {
                        if (cell_x > 0) {
                            try_visit(cell_x - 1, cell_y);
                        }
                    } else {
                        boundary_edges.push_back({Point2{.x = x0, .y = y1}, Point2{.x = x0, .y = y0}});
                        for (const auto wall_id : edge_walls) {
                            append_unique(boundary_wall_ids, wall_id);
                        }
                    }

                    edge_walls.clear();
                    if (!vertical_barrier(x1, y0, y1, &edge_walls)) {
                        if (cell_x + 1 < width) {
                            try_visit(cell_x + 1, cell_y);
                        }
                    } else {
                        boundary_edges.push_back({Point2{.x = x1, .y = y0}, Point2{.x = x1, .y = y1}});
                        for (const auto wall_id : edge_walls) {
                            append_unique(boundary_wall_ids, wall_id);
                        }
                    }

                    edge_walls.clear();
                    if (!horizontal_barrier(y0, x0, x1, &edge_walls)) {
                        if (cell_y > 0) {
                            try_visit(cell_x, cell_y - 1);
                        }
                    } else {
                        boundary_edges.push_back({Point2{.x = x0, .y = y0}, Point2{.x = x1, .y = y0}});
                        for (const auto wall_id : edge_walls) {
                            append_unique(boundary_wall_ids, wall_id);
                        }
                    }

                    edge_walls.clear();
                    if (!horizontal_barrier(y1, x0, x1, &edge_walls)) {
                        if (cell_y + 1 < height) {
                            try_visit(cell_x, cell_y + 1);
                        }
                    } else {
                        boundary_edges.push_back({Point2{.x = x1, .y = y1}, Point2{.x = x0, .y = y1}});
                        for (const auto wall_id : edge_walls) {
                            append_unique(boundary_wall_ids, wall_id);
                        }
                    }
                }

                if (touches_outside || boundary_edges.empty()) {
                    continue;
                }

                std::map<std::string, std::pair<Point2, Point2>> edges_by_start;
                for (const auto& edge : boundary_edges) {
                    std::ostringstream key;
                    key << edge.first.x << ':' << edge.first.y << ':' << edge.second.x << ':' << edge.second.y;
                    edges_by_start[key.str()] = edge;
                }

                std::vector<Point2> polygon;
                auto current_edge = boundary_edges.front();
                polygon.push_back(current_edge.first);
                auto guard = 0U;

                while (guard++ < boundary_edges.size() + 4) {
                    polygon.push_back(current_edge.second);
                    if (same_point(current_edge.second, polygon.front())) {
                        break;
                    }

                    auto found_next = false;
                    for (const auto& candidate : boundary_edges) {
                        if (same_point(candidate.first, current_edge.second)) {
                            current_edge = candidate;
                            found_next = true;
                            break;
                        }
                    }
                    if (!found_next) {
                        break;
                    }
                }

                if (!polygon.empty() && same_point(polygon.front(), polygon.back())) {
                    polygon.pop_back();
                }
                polygon = simplify_polygon(std::move(polygon));

                auto centerline_area = 0.0;
                for (const auto& [cell_x, cell_y] : component_cells) {
                    centerline_area += (xs[cell_x + 1] - xs[cell_x]) * (ys[cell_y + 1] - ys[cell_y]);
                }

                auto centerline_perimeter = 0.0;
                for (const auto& edge : boundary_edges) {
                    centerline_perimeter += std::abs(edge.first.x - edge.second.x) + std::abs(edge.first.y - edge.second.y);
                }

                const auto signed_area = [&]() {
                    auto value = 0.0;
                    for (std::size_t index = 0; index < polygon.size(); ++index) {
                        const auto& current = polygon[index];
                        const auto& next = polygon[(index + 1) % polygon.size()];
                        value += (current.x * next.y) - (next.x * current.y);
                    }
                    return value / 2.0;
                }();
                const auto clockwise = signed_area < 0.0;

                const auto build_interior = [&](bool invert) {
                    std::vector<std::pair<bool, double>> shifted_lines;
                    shifted_lines.reserve(polygon.size());
                    for (std::size_t index = 0; index < polygon.size(); ++index) {
                        const auto& current = polygon[index];
                        const auto& next = polygon[(index + 1) % polygon.size()];
                        const auto vertical = near(current.x, next.x);
                        auto offset = 0.0;
                        for (const auto wall_id : boundary_wall_ids) {
                            const auto* boundary = find_ptr(wall_id);
                            const auto* boundary_wall = boundary == nullptr ? nullptr : boundary->wall();
                            if (boundary_wall == nullptr) {
                                continue;
                            }
                            if (vertical && is_vertical(boundary_wall->axis) &&
                                near(boundary_wall->axis.start.x, current.x) &&
                                interval_covered(std::min(current.y, next.y), std::max(current.y, next.y), min_y(boundary_wall->axis), max_y(boundary_wall->axis))) {
                                offset = boundary_wall->thickness_meters / 2.0;
                                break;
                            }
                            if (!vertical && is_horizontal(boundary_wall->axis) &&
                                near(boundary_wall->axis.start.y, current.y) &&
                                interval_covered(std::min(current.x, next.x), std::max(current.x, next.x), min_x(boundary_wall->axis), max_x(boundary_wall->axis))) {
                                offset = boundary_wall->thickness_meters / 2.0;
                                break;
                            }
                        }

                        if (vertical) {
                            const auto moving_up = next.y > current.y;
                            auto inward = clockwise ? (moving_up ? -1.0 : 1.0) : (moving_up ? 1.0 : -1.0);
                            if (invert) {
                                inward *= -1.0;
                            }
                            shifted_lines.push_back({true, current.x + (inward * offset)});
                        } else {
                            const auto moving_right = next.x > current.x;
                            auto inward = clockwise ? (moving_right ? 1.0 : -1.0) : (moving_right ? -1.0 : 1.0);
                            if (invert) {
                                inward *= -1.0;
                            }
                            shifted_lines.push_back({false, current.y + (inward * offset)});
                        }
                    }

                    std::vector<Point2> candidate_polygon;
                    candidate_polygon.reserve(polygon.size());
                    for (std::size_t index = 0; index < polygon.size(); ++index) {
                        const auto previous_line = shifted_lines[(index + shifted_lines.size() - 1) % shifted_lines.size()];
                        const auto current_line = shifted_lines[index];
                        if (previous_line.first) {
                            candidate_polygon.push_back(Point2{.x = previous_line.second, .y = current_line.second});
                        } else {
                            candidate_polygon.push_back(Point2{.x = current_line.second, .y = previous_line.second});
                        }
                    }
                    candidate_polygon = simplify_polygon(std::move(candidate_polygon));

                    auto candidate_area = 0.0;
                    auto candidate_perimeter = 0.0;
                    if (candidate_polygon.size() >= 3) {
                        for (std::size_t index = 0; index < candidate_polygon.size(); ++index) {
                            const auto& current = candidate_polygon[index];
                            const auto& next = candidate_polygon[(index + 1) % candidate_polygon.size()];
                            candidate_area += (current.x * next.y) - (next.x * current.y);
                            candidate_perimeter += std::abs(current.x - next.x) + std::abs(current.y - next.y);
                        }
                        candidate_area = std::abs(candidate_area) / 2.0;
                    }
                    return std::tuple<std::vector<Point2>, double, double>{candidate_polygon, candidate_area, candidate_perimeter};
                };

                auto [interior_polygon, interior_area, interior_perimeter] = build_interior(false);
                if (interior_area > centerline_area || polygon_has_self_intersection(interior_polygon)) {
                    auto [alt_polygon, alt_area, alt_perimeter] = build_interior(true);
                    if (alt_area < interior_area && !polygon_has_self_intersection(alt_polygon)) {
                        interior_polygon = std::move(alt_polygon);
                        interior_area = alt_area;
                        interior_perimeter = alt_perimeter;
                    }
                }
                if (interior_polygon.size() < 3 || interior_area <= 0.0 || interior_area > centerline_area || polygon_has_self_intersection(interior_polygon)) {
                    interior_polygon = polygon;
                    interior_area = centerline_area;
                    interior_perimeter = centerline_perimeter;
                }

                std::sort(boundary_wall_ids.begin(), boundary_wall_ids.end());
                auto opening_area_on_boundary = 0.0;
                for (const auto wall_id : boundary_wall_ids) {
                    const auto* boundary = find_ptr(wall_id);
                    const auto* boundary_wall = boundary == nullptr ? nullptr : boundary->wall();
                    if (boundary_wall == nullptr) {
                        continue;
                    }
                    for (const auto& opening : boundary_wall->openings) {
                        opening_area_on_boundary += opening.width_meters * opening.height_meters;
                    }
                }
                std::ostringstream room_key;
                for (const auto wall_id : boundary_wall_ids) {
                    room_key << wall_id << '-';
                }

                const auto reused_it = previous_rooms_by_key.find(room_key.str());
                ElementId room_id = 0;
                std::string room_name = "Room";
                MetadataMap room_meta{};
                if (reused_it != previous_rooms_by_key.end()) {
                    room_id = reused_it->second.id;
                    room_name = reused_it->second.name;
                    room_meta = reused_it->second.metadata;
                } else {
                    for (const auto& prev : previous_rooms_list) {
                        if (prev.level_id == level_id && detail::point_in_polygon(prev.centroid, polygon)) {
                            room_id = prev.id;
                            room_name = prev.name;
                            room_meta = prev.metadata;
                            break;
                        }
                    }
                    if (room_id == 0) {
                        room_id = allocate_id();
                    }
                }
                if (room_name.empty()) {
                    room_name = "Room";
                }
                pending_rooms.push_back(PendingRoom{
                    .id = room_id,
                    .name = std::move(room_name),
                    .metadata = std::move(room_meta),
                    .data = RoomData{
                        .boundary_wall_ids = boundary_wall_ids,
                        .level_id = level_id,
                        .preferred_boundary_mode = RoomBoundaryMode::InteriorFinishFace,
                        .centerline_boundary_polygon = polygon,
                        .interior_boundary_polygon = interior_polygon,
                        .centerline_area_square_meters = centerline_area,
                        .interior_area_square_meters = interior_area,
                        .centerline_perimeter_meters = centerline_perimeter,
                        .interior_perimeter_meters = interior_perimeter,
                        .floor_finish_area_square_meters = interior_area,
                        .ceiling_area_square_meters = interior_area,
                        .baseboard_length_meters = interior_perimeter,
                        .interior_wall_finish_area_square_meters = std::max(0.0, (interior_perimeter * resolved_wall_height(*walls.front().wall)) - opening_area_on_boundary),
                    },
                });
                room_ids.push_back(room_id);
            }
        }
        }
    }

    // See pending_rooms above: only now is it safe to grow elements_.
    for (auto& pending : pending_rooms) {
        elements_.emplace_back(pending.id, ElementKind::Room, std::move(pending.name), std::move(pending.data), 1, std::move(pending.metadata));
        index_element(pending.id);
    }

    for (auto it = floor_systems_.begin(); it != floor_systems_.end();) {
        if (it->second.room_id == 0) {
            ++it;
            continue;
        }
        const auto* room = find_ptr(it->second.room_id);
        if (room == nullptr || room->room() == nullptr) {
            it = floor_systems_.erase(it);
            continue;
        }
        update_floor_system_from_room(it->second.room_id);
        ++it;
    }

    for (auto it = ceiling_systems_.begin(); it != ceiling_systems_.end();) {
        if (it->second.room_id == 0) {
            ++it;
            continue;
        }
        const auto* room = find_ptr(it->second.room_id);
        if (room == nullptr || room->room() == nullptr) {
            it = ceiling_systems_.erase(it);
            continue;
        }
        update_ceiling_system_from_room(it->second.room_id);
        ++it;
    }

    invalidate_dependency_graph_cache();
    return room_ids;
}

void Document::mark_rooms_dirty_for_wall(ElementId wall_id) {
    const auto* wall_element = find_ptr(wall_id);
    const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
    const auto level_id = wall == nullptr ? 0 : wall->level_id;
    if (level_id != 0 && std::find(dirty_room_level_ids_.begin(), dirty_room_level_ids_.end(), level_id) == dirty_room_level_ids_.end()) {
        dirty_room_level_ids_.push_back(level_id);
    }

    // Template/import authorship disables automatic joins until the whole
    // batch exists. Room dependencies are likewise resolved at the batch
    // boundary; rebuilding the graph once per wall makes large templates
    // quadratic before the first frame can be shown.
    if (!automatic_wall_join_enabled_) {
        return;
    }

    const auto dependent_rooms = dependency_graph().dependent_rooms(wall_id);
    for (const auto room_id : dependent_rooms) {
        if (std::find(dirty_room_ids_.begin(), dirty_room_ids_.end(), room_id) == dirty_room_ids_.end()) {
            dirty_room_ids_.push_back(room_id);
        }
        for (auto& [_, system] : floor_systems_) {
            if (system.room_id == room_id) {
                system.dirty = true;
            }
        }
        for (auto& [_, system] : ceiling_systems_) {
            if (system.room_id == room_id) {
                system.dirty = true;
            }
        }
    }
}

std::vector<ElementId> Document::recompute_dirty_rooms() {
    if (dirty_room_ids_.empty() && dirty_room_level_ids_.empty()) {
        return {};
    }

    auto level_ids = dirty_room_level_ids_;
    for (const auto room_id : dirty_room_ids_) {
        const auto* room_element = find_ptr(room_id);
        const auto* room = room_element == nullptr ? nullptr : room_element->room();
        if (room != nullptr && std::find(level_ids.begin(), level_ids.end(), room->level_id) == level_ids.end()) {
            level_ids.push_back(room->level_id);
        }
    }
    dirty_room_ids_.clear();
    dirty_room_level_ids_.clear();
    return detect_rooms_for_levels(level_ids);
}

std::vector<ElementId> Document::recompute_all_rooms() {
    std::vector<ElementId> level_ids;
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall != nullptr && std::find(level_ids.begin(), level_ids.end(), wall->level_id) == level_ids.end()) {
            level_ids.push_back(wall->level_id);
        }
    }
    return detect_rooms_for_levels(level_ids);
}

const std::vector<ElementId>& Document::dirty_room_ids() const noexcept {
    return dirty_room_ids_;
}

void Document::clear_dirty_room_requests() noexcept {
    dirty_room_ids_.clear();
    dirty_room_level_ids_.clear();
}

const std::map<ElementId, FloorSystemData>& Document::floor_systems() const noexcept {
    return floor_systems_;
}

const std::map<ElementId, CeilingSystemData>& Document::ceiling_systems() const noexcept {
    return ceiling_systems_;
}

void Document::touch_related_rooms(ElementId wall_id) noexcept {
    for (auto& element : elements_) {
        auto* room = element.room();
        if (room == nullptr) {
            continue;
        }
        if (std::find(room->boundary_wall_ids.begin(), room->boundary_wall_ids.end(), wall_id) != room->boundary_wall_ids.end()) {
            element.touch();
        }
    }
}

} // namespace tbe::core
