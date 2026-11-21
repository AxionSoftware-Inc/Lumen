#include "EngineApiQueries.hpp"
#include "EngineApiInternal.hpp"

#include <algorithm>
#include <cmath>
#include <limits>
#include <map>
#include <set>
#include <vector>

namespace tbe::api::detail {

using tbe::core::Document;
using tbe::core::Element;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::Point2;

static double distance(Point2 left, Point2 right) {
    const auto dx = left.x - right.x;
    const auto dy = left.y - right.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

static double clamp(double value, double min_value, double max_value) {
    return std::max(min_value, std::min(value, max_value));
}

static double line_length(Line2 line) {
    return distance(line.start, line.end);
}

static bool near_zero(double value) {
    return std::abs(value) < 1.0e-9;
}

static double distance_point_to_segment(Point2 point, Line2 line, double* out_param = nullptr, Point2* out_projected = nullptr) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    const auto length_squared = (dx * dx) + (dy * dy);
    if (length_squared <= 1.0e-12) {
        if (out_param != nullptr) {
            *out_param = 0.0;
        }
        if (out_projected != nullptr) {
            *out_projected = line.start;
        }
        return distance(point, line.start);
    }
    const auto t = clamp((((point.x - line.start.x) * dx) + ((point.y - line.start.y) * dy)) / length_squared, 0.0, 1.0);
    const auto projected = Point2{.x = line.start.x + (dx * t), .y = line.start.y + (dy * t)};
    if (out_param != nullptr) {
        *out_param = t;
    }
    if (out_projected != nullptr) {
        *out_projected = projected;
    }
    return distance(point, projected);
}

static bool point_in_polygon(Point2 point, const std::vector<Point2>& polygon) {
    if (polygon.size() < 3) {
        return false;
    }
    auto inside = false;
    for (std::size_t i = 0, j = polygon.size() - 1; i < polygon.size(); j = i++) {
        const auto intersects = ((polygon[i].y > point.y) != (polygon[j].y > point.y)) &&
            (point.x < (polygon[j].x - polygon[i].x) * (point.y - polygon[i].y) / ((polygon[j].y - polygon[i].y) + 1.0e-12) + polygon[i].x);
        if (intersects) {
            inside = !inside;
        }
    }
    return inside;
}

static AABB2D bounds_from_points(const std::vector<Point2>& points) {
    AABB2D bounds{};
    if (points.empty()) {
        return bounds;
    }
    bounds.min_x = bounds.max_x = points.front().x;
    bounds.min_y = bounds.max_y = points.front().y;
    for (const auto& point : points) {
        bounds.min_x = std::min(bounds.min_x, point.x);
        bounds.min_y = std::min(bounds.min_y, point.y);
        bounds.max_x = std::max(bounds.max_x, point.x);
        bounds.max_y = std::max(bounds.max_y, point.y);
    }
    return bounds;
}

static std::vector<Point2> wall_body_polygon(Line2 axis, double thickness_meters) {
    const auto length_value = line_length(axis);
    if (length_value <= 1.0e-12) {
        return {};
    }
    const auto direction = Point2{.x = (axis.end.x - axis.start.x) / length_value, .y = (axis.end.y - axis.start.y) / length_value};
    const auto normal = Point2{.x = -direction.y * (thickness_meters / 2.0), .y = direction.x * (thickness_meters / 2.0)};
    return {
        Point2{.x = axis.start.x + normal.x, .y = axis.start.y + normal.y},
        Point2{.x = axis.end.x + normal.x, .y = axis.end.y + normal.y},
        Point2{.x = axis.end.x - normal.x, .y = axis.end.y - normal.y},
        Point2{.x = axis.start.x - normal.x, .y = axis.start.y - normal.y},
    };
}

static std::vector<Point2> curved_wall_body_polygon(const tbe::core::WallData& wall) {
    const auto centerline = wall_centerline_points(wall);
    if (centerline.size() < 2 || wall.thickness_meters <= 1.0e-12) {
        return wall_body_polygon(wall.axis, wall.thickness_meters);
    }

    const auto half_thickness = wall.thickness_meters * 0.5;
    std::vector<Point2> outside;
    std::vector<Point2> inside;
    outside.reserve(centerline.size());
    inside.reserve(centerline.size());
    for (std::size_t index = 0; index < centerline.size(); ++index) {
        const auto previous = index == 0 ? centerline[index] : centerline[index - 1];
        const auto next = index + 1 == centerline.size() ? centerline[index] : centerline[index + 1];
        const auto dx = next.x - previous.x;
        const auto dy = next.y - previous.y;
        const auto tangent_length = std::hypot(dx, dy);
        if (tangent_length <= 1.0e-12) {
            continue;
        }
        const auto normal = Point2{
            .x = -dy / tangent_length * half_thickness,
            .y = dx / tangent_length * half_thickness,
        };
        outside.push_back(Point2{
            .x = centerline[index].x + normal.x,
            .y = centerline[index].y + normal.y,
        });
        inside.push_back(Point2{
            .x = centerline[index].x - normal.x,
            .y = centerline[index].y - normal.y,
        });
    }
    if (outside.size() < 2 || inside.size() != outside.size()) {
        return wall_body_polygon(wall.axis, wall.thickness_meters);
    }

    std::vector<Point2> polygon;
    polygon.reserve(outside.size() + inside.size());
    polygon.insert(polygon.end(), outside.begin(), outside.end());
    polygon.insert(polygon.end(), inside.rbegin(), inside.rend());
    return polygon;
}

static std::vector<Point2> stair_plan_polygon(const tbe::core::StairData& stair) {
    std::vector<Point2> footprint_points;
    const auto append_segment = [&](Point2 start, Point2 end) {
        const auto segment = wall_body_polygon(
            Line2{.start = start, .end = end},
            stair.width_meters);
        footprint_points.insert(
            footprint_points.end(),
            segment.begin(),
            segment.end());
    };

    if (stair.path_points.size() >= 2) {
        for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
            append_segment(stair.path_points[index - 1], stair.path_points[index]);
        }
    } else {
        const auto direction_length = std::hypot(stair.direction.x, stair.direction.y);
        if (direction_length > 1.0e-12) {
            const auto unit = Point2{
                .x = stair.direction.x / direction_length,
                .y = stair.direction.y / direction_length,
            };
            append_segment(
                stair.start,
                Point2{
                    .x = stair.start.x + unit.x * stair.total_run_meters,
                    .y = stair.start.y + unit.y * stair.total_run_meters,
                });
        }
    }

    if (stair.path_points.size() >= 3 && stair.landing_depth_meters > 0.0) {
        for (std::size_t index = 1; index + 1 < stair.path_points.size(); ++index) {
            const auto landing = stair.path_points[index];
            const auto next = stair.path_points[index + 1];
            const auto dx = next.x - landing.x;
            const auto dy = next.y - landing.y;
            const auto length_value = std::hypot(dx, dy);
            if (length_value <= 1.0e-12) {
                continue;
            }
            const auto unit = Point2{.x = dx / length_value, .y = dy / length_value};
            const auto half_width = stair.width_meters / 2.0;
            const auto half_depth = std::max(stair.landing_depth_meters, stair.width_meters) / 2.0;
            const auto normal = Point2{.x = -unit.y, .y = unit.x};
            for (const auto sign : {-1.0, 1.0}) {
                const auto side = Point2{.x = normal.x * half_width * sign, .y = normal.y * half_width * sign};
                const auto along = Point2{.x = unit.x * half_depth, .y = unit.y * half_depth};
                footprint_points.push_back(Point2{.x = landing.x + side.x - along.x, .y = landing.y + side.y - along.y});
                footprint_points.push_back(Point2{.x = landing.x + side.x + along.x, .y = landing.y + side.y + along.y});
            }
        }
    }

    if (footprint_points.empty()) {
        return {};
    }
    const auto bounds = bounds_from_points(footprint_points);
    return {
        Point2{.x = bounds.min_x, .y = bounds.min_y},
        Point2{.x = bounds.max_x, .y = bounds.min_y},
        Point2{.x = bounds.max_x, .y = bounds.max_y},
        Point2{.x = bounds.min_x, .y = bounds.max_y},
    };
}

static int hit_priority(HitKind kind) {
    switch (kind) {
    case HitKind::Opening: return 10;
    case HitKind::Column: return 15;
    case HitKind::Stair: return 16;
    case HitKind::WallBody: return 20;
    case HitKind::Beam: return 22;
    case HitKind::WallAxis: return 30;
    case HitKind::FloorSystem: return 40;
    case HitKind::CeilingSystem: return 41;
    case HitKind::Slab: return 42;
    case HitKind::Roof: return 45;
    case HitKind::RoomInterior: return 100;
    case HitKind::None: return 1000;
    }
    return 1000;
}

static int snap_priority(SnapType type) {
    switch (type) {
    case SnapType::Endpoint: return 10;
    case SnapType::WallIntersection: return 11;
    case SnapType::RoomCorner: return 12;
    case SnapType::Midpoint: return 20;
    case SnapType::OrthogonalProjection: return 30;
    case SnapType::WallAxis: return 35;
    case SnapType::Grid: return 50;
    case SnapType::None: return 1000;
    }
    return 1000;
}

static AABB2D expanded_bounds(AABB2D bounds, double amount) {
    return AABB2D{
        .min_x = bounds.min_x - amount,
        .min_y = bounds.min_y - amount,
        .max_x = bounds.max_x + amount,
        .max_y = bounds.max_y + amount,
    };
}

static bool bounds_overlap(AABB2D left, AABB2D right) {
    return left.min_x <= right.max_x && left.max_x >= right.min_x &&
        left.min_y <= right.max_y && left.max_y >= right.min_y;
}

static double interval_length(double start, double end) {
    return std::max(0.0, end - start);
}

void rebuild_spatial_index_impl(EngineSession::Impl& impl) {
    impl.spatial_index_by_level.clear();

    const auto append_entry = [&](ElementId level_id, SpatialEntry entry) {
        auto& level_index = impl.spatial_index_by_level[level_id];
        level_index.entries.push_back(std::move(entry));
    };

    for (const auto& element : impl.document().elements()) {
        if (const auto* wall = element.wall()) {
            const auto polygon = wall->arc.has_value()
                ? curved_wall_body_polygon(*wall)
                : wall_body_polygon(wall->axis, wall->thickness_meters);
            append_entry(wall->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = wall->level_id,
                .kind = ApiElementKind::Wall,
                .preferred_hit_kind = HitKind::WallBody,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
                .axis = wall->axis,
                .thickness_meters = wall->thickness_meters,
                .curved_wall = wall->arc.has_value(),
            });
            const auto length_value = line_length(wall->axis);
            const auto direction = length_value <= 1.0e-12 ? Point2{} : Point2{.x = (wall->axis.end.x - wall->axis.start.x) / length_value, .y = (wall->axis.end.y - wall->axis.start.y) / length_value};
            for (const auto& opening : wall->openings) {
                const auto center = Point2{
                    .x = wall->axis.start.x + (direction.x * opening.offset_meters),
                    .y = wall->axis.start.y + (direction.y * opening.offset_meters),
                };
                const auto half_width = opening.width_meters / 2.0;
                const auto opening_axis = Line2{
                    .start = Point2{.x = center.x - (direction.x * half_width), .y = center.y - (direction.y * half_width)},
                    .end = Point2{.x = center.x + (direction.x * half_width), .y = center.y + (direction.y * half_width)},
                };
                const auto opening_polygon = wall_body_polygon(opening_axis, wall->thickness_meters);
                append_entry(wall->level_id, SpatialEntry{
                    .element_id = opening.element_id,
                    .level_id = wall->level_id,
                    .kind = opening.kind == tbe::core::OpeningKind::Door ? ApiElementKind::Door : ApiElementKind::Window,
                    .preferred_hit_kind = HitKind::Opening,
                    .bounds = bounds_from_points(opening_polygon),
                    .polygon = opening_polygon,
                    .axis = opening_axis,
                    .thickness_meters = wall->thickness_meters,
                });
            }
        } else if (const auto* room = element.room()) {
            append_entry(room->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = room->level_id,
                .kind = ApiElementKind::Room,
                .preferred_hit_kind = HitKind::RoomInterior,
                .bounds = bounds_from_points(room->interior_boundary_polygon.empty() ? room->centerline_boundary_polygon : room->interior_boundary_polygon),
                .polygon = room->interior_boundary_polygon.empty() ? room->centerline_boundary_polygon : room->interior_boundary_polygon,
            });
        } else if (const auto* slab = element.slab()) {
            append_entry(slab->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = slab->level_id,
                .kind = ApiElementKind::Slab,
                .preferred_hit_kind = HitKind::Slab,
                .bounds = bounds_from_points(slab->boundary_polygon),
                .polygon = slab->boundary_polygon,
            });
        } else if (const auto* roof = element.roof()) {
            append_entry(roof->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = roof->level_id,
                .kind = ApiElementKind::Roof,
                .preferred_hit_kind = HitKind::Roof,
                .bounds = bounds_from_points(roof->boundary_polygon),
                .polygon = roof->boundary_polygon,
            });
        } else if (const auto* column = element.column()) {
            const auto half_w = column->width_meters / 2.0;
            const auto half_d = column->depth_meters / 2.0;
            const auto polygon = std::vector<Point2>{
                {.x = column->position.x - half_w, .y = column->position.y - half_d},
                {.x = column->position.x + half_w, .y = column->position.y - half_d},
                {.x = column->position.x + half_w, .y = column->position.y + half_d},
                {.x = column->position.x - half_w, .y = column->position.y + half_d},
            };
            append_entry(column->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = column->level_id,
                .kind = ApiElementKind::Column,
                .preferred_hit_kind = HitKind::Column,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
            });
        } else if (const auto* beam = element.beam()) {
            const auto polygon = wall_body_polygon(Line2{.start = beam->start, .end = beam->end}, beam->width_meters);
            append_entry(beam->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = beam->level_id,
                .kind = ApiElementKind::Beam,
                .preferred_hit_kind = HitKind::Beam,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
                .axis = Line2{.start = beam->start, .end = beam->end},
                .thickness_meters = beam->width_meters,
            });
        } else if (const auto* stair = element.stair()) {
            const auto polygon = stair_plan_polygon(*stair);
            append_entry(stair->base_level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = stair->base_level_id,
                .kind = ApiElementKind::Stair,
                .preferred_hit_kind = HitKind::Stair,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
                .axis = Line2{
                    .start = stair->start,
                    .end = Point2{
                        .x = stair->start.x + (stair->direction.x * stair->total_run_meters),
                        .y = stair->start.y + (stair->direction.y * stair->total_run_meters),
                    },
                },
                .thickness_meters = stair->width_meters,
            });
        } else if (const auto* proxy = element.proxy()) {
            const auto polygon = std::vector<Point2>{
                Point2{.x = proxy->position.x - (proxy->width_meters / 2.0), .y = proxy->position.y - (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x + (proxy->width_meters / 2.0), .y = proxy->position.y - (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x + (proxy->width_meters / 2.0), .y = proxy->position.y + (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x - (proxy->width_meters / 2.0), .y = proxy->position.y + (proxy->depth_meters / 2.0)},
            };
            append_entry(proxy->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = proxy->level_id,
                .kind = ApiElementKind::Proxy,
                .preferred_hit_kind = HitKind::None,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
            });
        }
    }

    for (const auto& [system_id, system] : impl.document().floor_systems()) {
        append_entry(system.level_id, SpatialEntry{
            .element_id = system_id,
            .level_id = system.level_id,
            .kind = ApiElementKind::FloorSystem,
            .preferred_hit_kind = HitKind::FloorSystem,
            .bounds = bounds_from_points(system.boundary_polygon),
            .polygon = system.boundary_polygon,
        });
    }

    for (const auto& [system_id, system] : impl.document().ceiling_systems()) {
        append_entry(system.level_id, SpatialEntry{
            .element_id = system_id,
            .level_id = system.level_id,
            .kind = ApiElementKind::CeilingSystem,
            .preferred_hit_kind = HitKind::CeilingSystem,
            .bounds = bounds_from_points(system.boundary_polygon),
            .polygon = system.boundary_polygon,
        });
    }

    for (auto& [_, level_index] : impl.spatial_index_by_level) {
        for (std::size_t index = 0; index < level_index.entries.size(); ++index) {
            const auto& bounds = level_index.entries[index].bounds;
            const auto min_x = static_cast<int>(std::floor(bounds.min_x / level_index.cell_size_meters));
            const auto max_x = static_cast<int>(std::floor(bounds.max_x / level_index.cell_size_meters));
            const auto min_y = static_cast<int>(std::floor(bounds.min_y / level_index.cell_size_meters));
            const auto max_y = static_cast<int>(std::floor(bounds.max_y / level_index.cell_size_meters));
            for (int gx = min_x; gx <= max_x; ++gx) {
                for (int gy = min_y; gy <= max_y; ++gy) {
                    level_index.buckets[{gx, gy}].push_back(index);
                }
            }
        }
    }

    impl.spatial_index_dirty = false;
    ++impl.spatial_index_version;
}

void ensure_spatial_index(EngineSession::Impl& impl) {
    if (impl.spatial_index_dirty) {
        rebuild_spatial_index_impl(impl);
    }
}

const LevelSpatialIndex* find_level_spatial_index(EngineSession::Impl& impl, ElementId level_id) {
    ensure_spatial_index(impl);
    const auto found = impl.spatial_index_by_level.find(level_id);
    if (found == impl.spatial_index_by_level.end()) {
        return nullptr;
    }
    return &found->second;
}

std::vector<std::size_t> query_level_indices(const LevelSpatialIndex& level_index, AABB2D bounds) {
    std::set<std::size_t> unique_indices;
    const auto min_x = static_cast<int>(std::floor(bounds.min_x / level_index.cell_size_meters));
    const auto max_x = static_cast<int>(std::floor(bounds.max_x / level_index.cell_size_meters));
    const auto min_y = static_cast<int>(std::floor(bounds.min_y / level_index.cell_size_meters));
    const auto max_y = static_cast<int>(std::floor(bounds.max_y / level_index.cell_size_meters));
    for (int gx = min_x; gx <= max_x; ++gx) {
        for (int gy = min_y; gy <= max_y; ++gy) {
            const auto found = level_index.buckets.find({gx, gy});
            if (found == level_index.buckets.end()) {
                continue;
            }
            unique_indices.insert(found->second.begin(), found->second.end());
        }
    }

    std::vector<std::size_t> filtered;
    filtered.reserve(unique_indices.size());
    for (const auto index : unique_indices) {
        if (index < level_index.entries.size() && bounds_overlap(level_index.entries[index].bounds, bounds)) {
            filtered.push_back(index);
        }
    }
    return filtered;
}

std::vector<WallFreeIntervalDTO> compute_wall_free_intervals_for_entry(const Element& wall_element, double requested_width_meters, double clearance_meters) {
    const auto* wall = wall_element.wall();
    if (wall == nullptr) {
        throw std::invalid_argument("element is not a wall");
    }

    const auto wall_length = line_length(wall->axis);
    const auto edge_margin = std::max(0.0, (requested_width_meters / 2.0) + clearance_meters);
    if (wall_length <= (2.0 * edge_margin)) {
        return {};
    }

    std::vector<std::pair<double, double>> blocked;
    blocked.push_back({0.0, edge_margin});
    blocked.push_back({wall_length - edge_margin, wall_length});
    for (const auto& opening : wall->openings) {
        const auto half_width = (opening.width_meters / 2.0) + clearance_meters + (requested_width_meters / 2.0);
        blocked.push_back({
            clamp(opening.offset_meters - half_width, 0.0, wall_length),
            clamp(opening.offset_meters + half_width, 0.0, wall_length),
        });
    }

    std::sort(blocked.begin(), blocked.end(), [](const auto& left, const auto& right) {
        if (std::abs(left.first - right.first) > 1.0e-9) {
            return left.first < right.first;
        }
        return left.second < right.second;
    });

    std::vector<std::pair<double, double>> merged;
    for (const auto& interval : blocked) {
        if (merged.empty() || interval.first > merged.back().second + 1.0e-9) {
            merged.push_back(interval);
            continue;
        }
        merged.back().second = std::max(merged.back().second, interval.second);
    }

    std::vector<WallFreeIntervalDTO> free_intervals;
    double cursor = 0.0;
    for (const auto& interval : merged) {
        if (interval.first > cursor + 1.0e-9) {
            free_intervals.push_back(WallFreeIntervalDTO{
                .start_offset_meters = cursor,
                .end_offset_meters = interval.first,
                .length_meters = interval_length(cursor, interval.first),
            });
        }
        cursor = std::max(cursor, interval.second);
    }
    if (cursor < wall_length - 1.0e-9) {
        free_intervals.push_back(WallFreeIntervalDTO{
            .start_offset_meters = cursor,
            .end_offset_meters = wall_length,
            .length_meters = interval_length(cursor, wall_length),
        });
    }

    free_intervals.erase(std::remove_if(free_intervals.begin(), free_intervals.end(), [](const auto& interval) {
        return interval.length_meters <= 1.0e-9;
    }), free_intervals.end());
    return free_intervals;
}

} // namespace tbe::api::detail

namespace tbe::api {

using namespace tbe::api::detail;

ApiResult<std::vector<HitTestCandidateDTO>> EngineSession::hit_test_point(HitTestPoint query) const {
    ensure_spatial_index(*impl_);
    return query_result<std::vector<HitTestCandidateDTO>>([&]() {
        std::vector<HitTestCandidateDTO> candidates;
        const auto* level_index = find_level_spatial_index(*impl_, query.level_id.value);
        if (level_index == nullptr) {
            return candidates;
        }
        const auto point = to_point(query.point);
        const auto query_bounds = AABB2D{
            .min_x = point.x - query.tolerance_meters,
            .min_y = point.y - query.tolerance_meters,
            .max_x = point.x + query.tolerance_meters,
            .max_y = point.y + query.tolerance_meters,
        };
        for (const auto entry_index : query_level_indices(*level_index, query_bounds)) {
            const auto& entry = level_index->entries[entry_index];

            auto push_candidate = [&](HitKind hit_kind, double distance_meters) {
                candidates.push_back(HitTestCandidateDTO{
                    .element_id = to_id(entry.element_id),
                    .element_kind = entry.kind,
                    .hit_kind = hit_kind,
                    .distance_meters = distance_meters,
                    .priority = hit_priority(hit_kind),
                });
            };

            switch (entry.kind) {
            case ApiElementKind::Wall: {
                const auto axis_distance = distance_point_to_segment(point, entry.axis);
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::WallBody, axis_distance);
                }
                if (!entry.curved_wall && axis_distance <= query.tolerance_meters) {
                    push_candidate(HitKind::WallAxis, axis_distance);
                }
                break;
            }
            case ApiElementKind::Door:
            case ApiElementKind::Window:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Opening, 0.0);
                }
                break;
            case ApiElementKind::Room:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::RoomInterior, 0.0);
                }
                break;
            case ApiElementKind::Slab:
            case ApiElementKind::FloorSystem:
            case ApiElementKind::CeilingSystem:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(entry.preferred_hit_kind, 0.0);
                }
                break;
            case ApiElementKind::Roof:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Roof, 0.0);
                }
                break;
            case ApiElementKind::Column:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Column, 0.0);
                }
                break;
            case ApiElementKind::Beam: {
                const auto beam_distance = distance_point_to_segment(point, entry.axis);
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Beam, beam_distance);
                }
                break;
            }
            case ApiElementKind::Stair:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Stair, 0.0);
                }
                break;
            case ApiElementKind::Proxy:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::None, 0.0);
                }
                break;
            default:
                break;
            }
        }

        std::sort(candidates.begin(), candidates.end(), [](const auto& left, const auto& right) {
            if (left.priority != right.priority) {
                return left.priority < right.priority;
            }
            if (std::abs(left.distance_meters - right.distance_meters) > 1.0e-9) {
                return left.distance_meters < right.distance_meters;
            }
            return left.element_id.value < right.element_id.value;
        });
        return candidates;
    });
}

ApiResult<std::vector<SnapCandidateDTO>> EngineSession::get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap) const {
    return get_snap_candidates(level_id, point, tolerance_meters, SnapOptionsDTO{.enable_grid = include_grid_snap});
}

ApiResult<std::vector<SnapCandidateDTO>> EngineSession::get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const {
    ensure_spatial_index(*impl_);
    return query_result<std::vector<SnapCandidateDTO>>([&]() {
        std::vector<SnapCandidateDTO> candidates;
        const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
        if (level_index == nullptr) {
            return candidates;
        }
        const auto query_point = to_point(point);
        const auto query_bounds = AABB2D{
            .min_x = query_point.x - tolerance_meters,
            .min_y = query_point.y - tolerance_meters,
            .max_x = query_point.x + tolerance_meters,
            .max_y = query_point.y + tolerance_meters,
        };
        auto push_snap = [&](Point2 candidate_point, SnapType type, std::optional<ElementId> source) {
            const auto dist = distance(query_point, candidate_point);
            if (dist > tolerance_meters && type != SnapType::Grid) {
                return;
            }
            candidates.push_back(SnapCandidateDTO{
                .point = to_vec2(candidate_point),
                .type = type,
                .source_element_id = source.has_value() ? std::optional<ElementIdDTO>{to_id(*source)} : std::nullopt,
                .distance_meters = dist,
                .priority = snap_priority(type),
            });
        };

        for (const auto entry_index : query_level_indices(*level_index, expanded_bounds(query_bounds, tolerance_meters))) {
            const auto& entry = level_index->entries[entry_index];
            if (entry.kind == ApiElementKind::Wall || entry.kind == ApiElementKind::Beam) {
                if (options.enable_endpoints) {
                    push_snap(entry.axis.start, SnapType::Endpoint, entry.element_id);
                    push_snap(entry.axis.end, SnapType::Endpoint, entry.element_id);
                }
                if (options.enable_midpoints) {
                    push_snap(Point2{
                        .x = (entry.axis.start.x + entry.axis.end.x) / 2.0,
                        .y = (entry.axis.start.y + entry.axis.end.y) / 2.0,
                    }, SnapType::Midpoint, entry.element_id);
                }
                Point2 projected{};
                const auto axis_distance = distance_point_to_segment(query_point, entry.axis, nullptr, &projected);
                if (axis_distance <= tolerance_meters) {
                    if (options.enable_orthogonal_projection) {
                        push_snap(projected, SnapType::OrthogonalProjection, entry.element_id);
                    }
                    if (options.enable_wall_axis) {
                        push_snap(projected, SnapType::WallAxis, entry.element_id);
                    }
                }
            }
            if (options.enable_room_corners &&
                (entry.kind == ApiElementKind::Room || entry.kind == ApiElementKind::Slab || entry.kind == ApiElementKind::FloorSystem ||
                    entry.kind == ApiElementKind::CeilingSystem || entry.kind == ApiElementKind::Roof || entry.kind == ApiElementKind::Stair) &&
                !entry.polygon.empty()) {
                for (const auto& polygon_point : entry.polygon) {
                    push_snap(polygon_point, SnapType::RoomCorner, entry.element_id);
                }
            }
        }

        if (options.enable_intersections) {
            for (const auto& first : level_index->entries) {
                if (!(first.kind == ApiElementKind::Wall || first.kind == ApiElementKind::Beam)) {
                    continue;
                }
                for (const auto& second : level_index->entries) {
                    if (first.element_id >= second.element_id || !(second.kind == ApiElementKind::Wall || second.kind == ApiElementKind::Beam)) {
                        continue;
                    }
                    const auto denominator = ((first.axis.start.x - first.axis.end.x) * (second.axis.start.y - second.axis.end.y)) -
                        ((first.axis.start.y - first.axis.end.y) * (second.axis.start.x - second.axis.end.x));
                    if (near_zero(denominator)) {
                        continue;
                    }
                    const auto x1 = first.axis.start.x;
                    const auto y1 = first.axis.start.y;
                    const auto x2 = first.axis.end.x;
                    const auto y2 = first.axis.end.y;
                    const auto x3 = second.axis.start.x;
                    const auto y3 = second.axis.start.y;
                    const auto x4 = second.axis.end.x;
                    const auto y4 = second.axis.end.y;
                    const auto px = (((x1 * y2) - (y1 * x2)) * (x3 - x4) - (x1 - x2) * ((x3 * y4) - (y3 * x4))) / denominator;
                    const auto py = (((x1 * y2) - (y1 * x2)) * (y3 - y4) - (y1 - y2) * ((x3 * y4) - (y3 * x4))) / denominator;
                    push_snap(Point2{.x = px, .y = py}, SnapType::WallIntersection, first.element_id);
                }
            }
        }

        if (options.enable_grid) {
            const auto grid_size = options.grid_size_meters > 1.0e-9 ? options.grid_size_meters : 1.0;
            push_snap(Point2{
                .x = std::round(query_point.x / grid_size) * grid_size,
                .y = std::round(query_point.y / grid_size) * grid_size,
            }, SnapType::Grid, std::nullopt);
        }

        std::sort(candidates.begin(), candidates.end(), [](const auto& left, const auto& right) {
            if (left.priority != right.priority) {
                return left.priority < right.priority;
            }
            if (std::abs(left.distance_meters - right.distance_meters) > 1.0e-9) {
                return left.distance_meters < right.distance_meters;
            }
            return left.source_element_id.value_or(ElementIdDTO{}).value < right.source_element_id.value_or(ElementIdDTO{}).value;
        });
        return candidates;
    });
}

ApiResult<SnapCandidateDTO> EngineSession::best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap) const {
    return best_snap(level_id, point, tolerance_meters, SnapOptionsDTO{.enable_grid = include_grid_snap});
}

ApiResult<SnapCandidateDTO> EngineSession::best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const {
    const auto candidates = get_snap_candidates(level_id, point, tolerance_meters, options);
    if (!candidates.ok()) {
        return error_result<SnapCandidateDTO>(candidates.status, candidates.message);
    }
    if (!candidates.value.has_value() || candidates.value->empty()) {
        return error_result<SnapCandidateDTO>(ApiStatus::NotFound, "no snap candidate available");
    }
    auto result = success_result(candidates.value->front());
    result.freshness = candidates.freshness;
    return result;
}

ApiResult<std::vector<WallFreeIntervalDTO>> EngineSession::compute_wall_free_intervals(std::uint64_t wall_id, double requested_width_meters, double clearance_meters) const {
    return query_result<std::vector<WallFreeIntervalDTO>>([&]() {
        const auto* wall_element = impl_->document().find_ptr(wall_id);
        if (wall_element == nullptr) {
            throw std::invalid_argument("wall does not exist");
        }
        return compute_wall_free_intervals_for_entry(*wall_element, requested_width_meters, clearance_meters);
    });
}

ApiResult<WallHostPlacementDTO> EngineSession::find_wall_host_at_point(
    ElementIdDTO level_id,
    Vec2 point,
    double tolerance_meters,
    double requested_width_meters,
    double clearance_meters
) const {
    ensure_spatial_index(*impl_);
    return query_result<WallHostPlacementDTO>([&]() {
        const auto query_point = to_point(point);
        const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
        if (level_index == nullptr) {
            throw std::invalid_argument("level has no spatial entries");
        }

        const SpatialEntry* best_wall = nullptr;
        double best_distance = tolerance_meters;
        double best_param = 0.0;
        const auto query_bounds = AABB2D{
            .min_x = query_point.x - tolerance_meters,
            .min_y = query_point.y - tolerance_meters,
            .max_x = query_point.x + tolerance_meters,
            .max_y = query_point.y + tolerance_meters,
        };
        for (const auto entry_index : query_level_indices(*level_index, expanded_bounds(query_bounds, tolerance_meters))) {
            const auto& entry = level_index->entries[entry_index];
            if (entry.kind != ApiElementKind::Wall) {
                continue;
            }
            double param = 0.0;
            const auto axis_distance = distance_point_to_segment(query_point, entry.axis, &param, nullptr);
            if (axis_distance <= best_distance) {
                best_distance = axis_distance;
                best_param = param;
                best_wall = &entry;
            }
        }
        if (best_wall == nullptr) {
            throw std::invalid_argument("no wall host found at point");
        }

        const auto* wall_element = impl_->document().find_ptr(best_wall->element_id);
        const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
        if (wall == nullptr) {
            throw std::invalid_argument("wall host entry is invalid");
        }

        const auto length_value = line_length(best_wall->axis);
        const auto requested_offset = best_param * length_value;
        const auto direction = length_value <= 1.0e-12 ? Point2{} : Point2{.x = (best_wall->axis.end.x - best_wall->axis.start.x) / length_value, .y = (best_wall->axis.end.y - best_wall->axis.start.y) / length_value};
        const auto cross = ((query_point.x - best_wall->axis.start.x) * direction.y) - ((query_point.y - best_wall->axis.start.y) * direction.x);
        const auto free_intervals = compute_wall_free_intervals_for_entry(*wall_element, requested_width_meters, clearance_meters);
        WallHostPlacementDTO result{
            .wall_id = to_id(best_wall->element_id),
            .requested_offset_meters = requested_offset,
            .wall_local_offset_meters = requested_offset,
            .adjusted_valid_offset_meters = requested_offset,
            .side = cross >= 0.0 ? "left" : "right",
            .valid = false,
            .free_intervals = free_intervals,
        };

        for (const auto& interval : free_intervals) {
            if (requested_offset >= interval.start_offset_meters - 1.0e-9 && requested_offset <= interval.end_offset_meters + 1.0e-9) {
                result.valid = true;
                result.adjusted_valid_offset_meters = clamp(requested_offset, interval.start_offset_meters, interval.end_offset_meters);
                break;
            }
        }

        if (!result.valid && !free_intervals.empty()) {
            double best_adjusted = free_intervals.front().start_offset_meters;
            double best_delta = std::abs(best_adjusted - requested_offset);
            for (const auto& interval : free_intervals) {
                const auto candidate = clamp(requested_offset, interval.start_offset_meters, interval.end_offset_meters);
                const auto delta = std::abs(candidate - requested_offset);
                if (delta < best_delta) {
                    best_delta = delta;
                    best_adjusted = candidate;
                }
            }
            result.adjusted_valid_offset_meters = best_adjusted;
            result.warnings.push_back("requested offset adjusted to nearest valid interval");
        }

        for (const auto& opening : wall->openings) {
            if (std::abs(opening.offset_meters - requested_offset) <= std::max(tolerance_meters, clearance_meters)) {
                result.warnings.push_back("near existing opening");
            }
        }
        if (free_intervals.empty()) {
            result.warnings.push_back("no valid wall placement interval available");
        }
        return result;
    });
}

} // namespace tbe::api
