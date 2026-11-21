#pragma once

#include "GeometryServiceInternal.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <vector>

namespace tbe::core::geometry_internal {

struct ArcEndCap {
    Point2 outer{};
    Point2 inner{};
};

inline std::optional<ArcEndCap> arc_end_cap(
    const WallData& wall,
    const WallJoin& join,
    bool at_start
) {
    if (!wall.arc.has_value()) {
        return std::nullopt;
    }

    const auto& arc = *wall.arc;
    const auto endpoint = at_start ? wall.axis.start : wall.axis.end;
    const auto radial_length = std::hypot(
        endpoint.x - arc.center.x,
        endpoint.y - arc.center.y);
    if (radial_length <= epsilon) {
        return std::nullopt;
    }
    const auto radial = Point2{
        .x = (endpoint.x - arc.center.x) / radial_length,
        .y = (endpoint.y - arc.center.y) / radial_length,
    };
    const auto tangent_forward = arc.sweep_radians >= 0.0
        ? Point2{.x = -radial.y, .y = radial.x}
        : Point2{.x = radial.y, .y = -radial.x};
    const auto away = at_start
        ? tangent_forward
        : Point2{.x = -tangent_forward.x, .y = -tangent_forward.y};
    const auto other = direction_away_from(join.point, join.other_axis);
    if (std::hypot(other.x, other.y) <= epsilon) {
        return std::nullopt;
    }

    // A tangent join already has the correct radial cap. Only a real turn
    // needs a miter; near-parallel lines otherwise create an unstable cap.
    const auto turn = cross(away, other);
    if (std::abs(turn) <= 1.0e-6) {
        return std::nullopt;
    }
    const auto arc_normal = Point2{.x = -away.y, .y = away.x};
    const auto other_normal = Point2{.x = -other.y, .y = other.x};
    const auto side_relation = turn > 0.0 ? 1.0 : -1.0;
    const auto half_thickness = wall.thickness_meters / 2.0;
    const auto other_half_thickness = (join.other_thickness_meters > 0.0 ? join.other_thickness_meters : wall.thickness_meters) / 2.0;
    std::optional<Point2> positive_side;
    std::optional<Point2> negative_side;
    for (const auto side : {-1.0, 1.0}) {
        const auto arc_side = add(endpoint, scale(arc_normal, half_thickness * side));
        // The two wall strips use opposite side faces on one turn and the
        // same side faces on the other. This is the same miter construction
        // used by straight walls, expressed in the arc tangent frame.
        const auto other_side = add(
            endpoint,
            scale(other_normal, other_half_thickness * side * side_relation));
        const auto cap = line_intersection(arc_side, away, other_side, other);
        if (!cap.has_value() || !std::isfinite(cap->x) || !std::isfinite(cap->y) ||
            point_distance(*cap, endpoint) > std::max(half_thickness, other_half_thickness) * 4.0) {
            return std::nullopt;
        }
        if (side > 0.0) {
            positive_side = cap;
        } else {
            negative_side = cap;
        }
    }
    if (!positive_side.has_value() || !negative_side.has_value()) {
        return std::nullopt;
    }

    const auto outer_side = dot(radial, arc_normal) >= 0.0
        ? positive_side.value()
        : negative_side.value();
    const auto inner_side = dot(radial, arc_normal) >= 0.0
        ? negative_side.value()
        : positive_side.value();
    return ArcEndCap{.outer = outer_side, .inner = inner_side};
}

struct ArcStation {
    double distance_meters{};
    Point2 centerline{};
    Point2 radial{};
};

inline std::vector<ArcStation> arc_stations(const WallData& wall, const WallProfile2D& profile) {
    if (!wall.arc.has_value()) return {};
    const auto& arc = *wall.arc;
    const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
    if (path_length <= epsilon || arc.radius_meters <= epsilon) return {};

    std::vector<double> distances{0.0, path_length};
    for (const auto& opening : profile.openings) {
        distances.push_back(std::clamp(opening.x_min, 0.0, path_length));
        distances.push_back(std::clamp(opening.x_max, 0.0, path_length));
    }
    const auto segment_count = std::clamp(static_cast<int>(std::ceil(path_length / 0.18)), 12, 96);
    for (int index = 1; index < segment_count; ++index) {
        distances.push_back(path_length * static_cast<double>(index) / static_cast<double>(segment_count));
    }
    std::sort(distances.begin(), distances.end());
    distances.erase(std::unique(distances.begin(), distances.end(), [](double left, double right) {
        return std::abs(left - right) <= 1.0e-8;
    }), distances.end());

    std::vector<ArcStation> stations;
    stations.reserve(distances.size());
    for (const auto distance : distances) {
        const auto fraction = distance / path_length;
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
        const auto radial = Point2{.x = std::cos(angle), .y = std::sin(angle)};
        stations.push_back(ArcStation{
            .distance_meters = distance,
            .centerline = Point2{
                .x = arc.center.x + (radial.x * arc.radius_meters),
                .y = arc.center.y + (radial.y * arc.radius_meters),
            },
            .radial = radial,
        });
    }
    return stations;
}

struct CurvedWallPlanBoundary {
    std::vector<ArcStation> stations{};
    std::vector<Point2> outer{};
    std::vector<Point2> inner{};
};

inline std::optional<CurvedWallPlanBoundary> curved_wall_plan_boundary(
    const WallData& wall,
    const WallProfile2D& profile
) {
    auto stations = arc_stations(wall, profile);
    if (stations.size() < 2) return std::nullopt;

    const auto half_thickness = wall.thickness_meters / 2.0;
    CurvedWallPlanBoundary boundary{
        .stations = std::move(stations),
    };
    boundary.outer.reserve(boundary.stations.size());
    boundary.inner.reserve(boundary.stations.size());
    for (const auto& station : boundary.stations) {
        boundary.outer.push_back(Point2{
            .x = station.centerline.x + (station.radial.x * half_thickness),
            .y = station.centerline.y + (station.radial.y * half_thickness),
        });
        boundary.inner.push_back(Point2{
            .x = station.centerline.x - (station.radial.x * half_thickness),
            .y = station.centerline.y - (station.radial.y * half_thickness),
        });
    }

    // Curved walls cannot use the straight-wall chord for a corner. Resolve
    // each end cap against the joined wall's tangent frame and keep these
    // exact points as the single plan boundary consumed by mesh, overlays,
    // snapping and native edge metadata.
    std::optional<ArcEndCap> start_cap;
    std::optional<ArcEndCap> end_cap;
    auto start_cap_span = 0.0;
    auto end_cap_span = 0.0;
    for (const auto& join : wall.joins) {
        const auto start_distance = point_distance(join.point, wall.axis.start);
        const auto end_distance = point_distance(join.point, wall.axis.end);
        const auto at_start = start_distance <= end_distance;
        if (std::min(start_distance, end_distance) > 0.35) {
            continue;
        }
        const auto cap = arc_end_cap(wall, join, at_start);
        if (!cap.has_value()) {
            continue;
        }
        const auto span = std::max(
            point_distance(cap->outer, at_start ? wall.axis.start : wall.axis.end),
            point_distance(cap->inner, at_start ? wall.axis.start : wall.axis.end));
        if (at_start && (!start_cap.has_value() || span > start_cap_span)) {
            start_cap = cap;
            start_cap_span = span;
        } else if (!at_start && (!end_cap.has_value() || span > end_cap_span)) {
            end_cap = cap;
            end_cap_span = span;
        }
    }
    if (start_cap.has_value()) {
        boundary.outer.front() = start_cap->outer;
        boundary.inner.front() = start_cap->inner;
    }
    if (end_cap.has_value()) {
        boundary.outer.back() = end_cap->outer;
        boundary.inner.back() = end_cap->inner;
    }
    return boundary;
}

inline bool opening_contains_distance(const OpeningRectangle& opening, double distance) {
    return distance > opening.x_min + epsilon && distance < opening.x_max - epsilon;
}

inline void append_curved_wall_band(
    MeshBuffer& mesh,
    Point2 outer,
    Point2 inner,
    double z_min,
    double z_max,
    double base_elevation,
    ElementId material_id
) {
    if (z_max <= z_min + epsilon) return;
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation + z_min});
    mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation + z_min});
    mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation + z_max});
    mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation + z_max});
    append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
}

inline MeshBuffer build_curved_wall_mesh(
    const WallData& wall,
    const WallProfile2D& profile,
    double height_meters,
    double base_elevation,
    ElementId material_id
) {
    MeshBuffer mesh;
    const auto boundary = curved_wall_plan_boundary(wall, profile);
    if (!boundary.has_value()) return mesh;
    const auto& stations = boundary->stations;

    struct StationVertices {
        std::uint32_t outer_bottom{};
        std::uint32_t inner_bottom{};
        std::uint32_t outer_top{};
        std::uint32_t inner_top{};
    };
    std::vector<StationVertices> vertices;
    vertices.reserve(stations.size());
    for (std::size_t index = 0; index < stations.size(); ++index) {
        const auto& outer = boundary->outer[index];
        const auto& inner = boundary->inner[index];
        const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation});
        mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation});
        mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation + height_meters});
        mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation + height_meters});
        vertices.push_back(StationVertices{
            .outer_bottom = base,
            .inner_bottom = base + 1,
            .outer_top = base + 2,
            .inner_top = base + 3,
        });
    }

    for (std::size_t index = 0; index + 1 < stations.size(); ++index) {
        const auto& first = stations[index];
        const auto& second = stations[index + 1];
        const auto midpoint = (first.distance_meters + second.distance_meters) * 0.5;
        const auto opening = std::find_if(profile.openings.begin(), profile.openings.end(), [&](const auto& candidate) {
            return opening_contains_distance(candidate, midpoint);
        });
        const auto& a = vertices[index];
        const auto& b = vertices[index + 1];
        // Top and bottom remain continuous; a hosted opening removes only the
        // vertical wall faces between its sill and head.
        append_quad(mesh, a.outer_bottom, b.outer_bottom, b.inner_bottom, a.inner_bottom, material_id);
        append_quad(mesh, a.outer_top, a.inner_top, b.inner_top, b.outer_top, material_id);
        const auto append_side_bands = [&](std::uint32_t first_bottom, std::uint32_t second_bottom,
                                           std::uint32_t second_top, std::uint32_t first_top) {
            if (opening == profile.openings.end()) {
                append_quad(mesh, first_bottom, second_bottom, second_top, first_top, material_id);
                return;
            }
            append_curved_wall_band(mesh,
                Point2{.x = mesh.vertices[first_bottom].x, .y = mesh.vertices[first_bottom].y},
                Point2{.x = mesh.vertices[second_bottom].x, .y = mesh.vertices[second_bottom].y},
                0.0, opening->z_min, base_elevation, material_id);
            append_curved_wall_band(mesh,
                Point2{.x = mesh.vertices[first_top].x, .y = mesh.vertices[first_top].y},
                Point2{.x = mesh.vertices[second_top].x, .y = mesh.vertices[second_top].y},
                opening->z_max, height_meters, base_elevation, material_id);
        };
        append_side_bands(a.outer_bottom, b.outer_bottom, b.outer_top, a.outer_top);
        append_side_bands(a.inner_bottom, b.inner_bottom, b.inner_top, a.inner_top);
    }

    const auto append_end_cap = [&](const StationVertices& station) {
        append_quad(mesh, station.outer_bottom, station.inner_bottom, station.inner_top, station.outer_top, material_id);
    };
    append_end_cap(vertices.front());
    append_end_cap(vertices.back());

    // Add the four reveal faces at every opening boundary.  The main wall
    // faces above are split at these exact stations, so the opening remains a
    // real void instead of a panel painted over a solid curved wall.
    for (const auto& opening : profile.openings) {
        for (const auto distance : {opening.x_min, opening.x_max}) {
            const auto station = std::find_if(stations.begin(), stations.end(), [&](const auto& candidate) {
                return std::abs(candidate.distance_meters - distance) <= 1.0e-8;
            });
            if (station == stations.end()) continue;
            const auto station_index = static_cast<std::size_t>(
                std::distance(stations.begin(), station));
            const auto& outer = boundary->outer[station_index];
            const auto& inner = boundary->inner[station_index];
            const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
            mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation + opening.z_min});
            mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation + opening.z_min});
            mesh.vertices.push_back(Point3{.x = inner.x, .y = inner.y, .z = base_elevation + opening.z_max});
            mesh.vertices.push_back(Point3{.x = outer.x, .y = outer.y, .z = base_elevation + opening.z_max});
            append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
        }
    }
    return mesh;
}

} // namespace tbe::core::geometry_internal
