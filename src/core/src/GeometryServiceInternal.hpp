#pragma once

#include "tbe/core/Element.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <stdexcept>
#include <vector>

namespace tbe::core::geometry_internal {

constexpr auto epsilon = 1.0e-9;

inline double wall_length(const Line2& axis) {
    const auto dx = axis.end.x - axis.start.x;
    const auto dy = axis.end.y - axis.start.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

inline Point2 subtract(Point2 left, Point2 right) {
    return Point2{.x = left.x - right.x, .y = left.y - right.y};
}

inline double dot(Point2 left, Point2 right) {
    return (left.x * right.x) + (left.y * right.y);
}

inline double cross(Point2 left, Point2 right) {
    return (left.x * right.y) - (left.y * right.x);
}

// The distance from an endpoint to a true mitre intersection. Two walls meeting
// at an angle theta with half-thicknesses h1 and h2 meet at:
//   (h2 - h1 * cos(theta)) / sin(theta)
// When h1 == h2, this reduces to h * sin(theta) / (1 + cos(theta)) = h * tan(theta / 2).
// Keeping a finite limit prevents an almost reversed pair of lines from generating
// a kilometre-long spike while the user is still sketching a wall.
inline std::optional<double> miter_extension(
    double half_thickness,
    double other_half_thickness,
    Point2 first,
    Point2 second
) {
    const auto sine = cross(first, second);
    const auto cosine = dot(first, second);
    const auto abs_sine = std::abs(sine);
    if (abs_sine <= epsilon) {
        return std::nullopt;
    }

    const auto effective_other = other_half_thickness > 0.0 ? other_half_thickness : half_thickness;
    const auto extension = (effective_other - (half_thickness * cosine)) / abs_sine;
    constexpr auto miter_limit = 4.0;
    const auto max_h = std::max(half_thickness, effective_other);
    if (!std::isfinite(extension) || extension < 0.0 || extension > max_h * miter_limit) {
        return std::nullopt;
    }
    return extension;
}

inline Point2 unit_direction(const Line2& axis) {
    const auto length = wall_length(axis);
    if (length <= epsilon) {
        throw std::invalid_argument("wall axis length must be positive");
    }

    return Point2{
        .x = (axis.end.x - axis.start.x) / length,
        .y = (axis.end.y - axis.start.y) / length,
    };
}

inline Point2 direction_away_from(Point2 point, Line2 axis) {
    const auto start_distance = wall_length(Line2{.start = point, .end = axis.start});
    const auto end_distance = wall_length(Line2{.start = point, .end = axis.end});
    const auto away = start_distance < end_distance
        ? subtract(axis.end, axis.start)
        : subtract(axis.start, axis.end);
    const auto length = std::sqrt((away.x * away.x) + (away.y * away.y));
    if (length <= epsilon) {
        return Point2{};
    }

    return Point2{.x = away.x / length, .y = away.y / length};
}

inline Point2 add(Point2 left, Point2 right) {
    return Point2{.x = left.x + right.x, .y = left.y + right.y};
}

inline Point2 scale(Point2 value, double factor) {
    return Point2{.x = value.x * factor, .y = value.y * factor};
}

inline std::optional<Point2> line_intersection(
    Point2 first_point,
    Point2 first_direction,
    Point2 second_point,
    Point2 second_direction
) {
    const auto denominator = cross(first_direction, second_direction);
    if (std::abs(denominator) <= epsilon) {
        return std::nullopt;
    }
    const auto delta = subtract(second_point, first_point);
    const auto distance = cross(delta, second_direction) / denominator;
    return add(first_point, scale(first_direction, distance));
}

inline double point_distance(Point2 first, Point2 second) {
    return std::hypot(first.x - second.x, first.y - second.y);
}

inline double local_x(Point2 point, const Line2& axis) {
    const auto direction = unit_direction(axis);
    return dot(subtract(point, axis.start), direction);
}

inline bool intervals_overlap(double first_start, double first_end, double second_start, double second_end) {
    return std::max(first_start, second_start) < (std::min(first_end, second_end) - epsilon);
}

inline void validate_opening_rectangles(const std::vector<OpeningRectangle>& openings, double wall_length, double wall_height) {
    for (std::size_t index = 0; index < openings.size(); ++index) {
        const auto& opening = openings[index];
        if (!std::isfinite(opening.x_min) || !std::isfinite(opening.x_max) ||
            !std::isfinite(opening.y_min) || !std::isfinite(opening.y_max) ||
            !std::isfinite(opening.z_min) || !std::isfinite(opening.z_max) ||
            opening.x_min < -epsilon || opening.x_max > wall_length + epsilon || opening.x_min >= opening.x_max) {
            throw std::invalid_argument("opening must stay inside host wall length");
        }
        if (opening.z_min < -epsilon || opening.z_max > wall_height + epsilon || opening.z_min >= opening.z_max) {
            throw std::invalid_argument("opening must stay inside host wall height");
        }

        for (std::size_t other = index + 1; other < openings.size(); ++other) {
            const auto& candidate = openings[other];
            if (intervals_overlap(opening.x_min, opening.x_max, candidate.x_min, candidate.x_max) &&
                intervals_overlap(opening.z_min, opening.z_max, candidate.z_min, candidate.z_max)) {
                throw std::invalid_argument("opening overlaps an existing hosted opening");
            }
        }
    }
}

inline void append_triangle(MeshBuffer& mesh, std::uint32_t a, std::uint32_t b, std::uint32_t c, ElementId material_id = 0) {
    mesh.indices.push_back(a);
    mesh.indices.push_back(b);
    mesh.indices.push_back(c);
    if (!mesh.triangle_material_ids.empty() || material_id != 0) {
        mesh.triangle_material_ids.push_back(material_id);
    }
}

inline void append_quad(MeshBuffer& mesh, std::uint32_t a, std::uint32_t b, std::uint32_t c, std::uint32_t d, ElementId material_id = 0) {
    append_triangle(mesh, a, b, c, material_id);
    append_triangle(mesh, a, c, d, material_id);
}

inline void ensure_material_tracking(MeshBuffer& mesh) {
    if (mesh.triangle_material_ids.empty() && !mesh.indices.empty()) {
        mesh.triangle_material_ids.assign(mesh.indices.size() / 3, 0);
    }
}

inline void append_opening_reveal(MeshBuffer& mesh, const OpeningRectangle& opening, ElementId material_id = 0) {
    ensure_material_tracking(mesh);
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    mesh.vertices.push_back(Point3{.x = opening.x_min, .y = opening.y_min, .z = opening.z_min});
    mesh.vertices.push_back(Point3{.x = opening.x_max, .y = opening.y_min, .z = opening.z_min});
    mesh.vertices.push_back(Point3{.x = opening.x_max, .y = opening.y_min, .z = opening.z_max});
    mesh.vertices.push_back(Point3{.x = opening.x_min, .y = opening.y_min, .z = opening.z_max});
    mesh.vertices.push_back(Point3{.x = opening.x_min, .y = opening.y_max, .z = opening.z_min});
    mesh.vertices.push_back(Point3{.x = opening.x_max, .y = opening.y_max, .z = opening.z_min});
    mesh.vertices.push_back(Point3{.x = opening.x_max, .y = opening.y_max, .z = opening.z_max});
    mesh.vertices.push_back(Point3{.x = opening.x_min, .y = opening.y_max, .z = opening.z_max});

    append_quad(mesh, base + 0, base + 4, base + 7, base + 3, material_id);
    append_quad(mesh, base + 1, base + 2, base + 6, base + 5, material_id);
    append_quad(mesh, base + 3, base + 7, base + 6, base + 2, material_id);
    append_quad(mesh, base + 0, base + 1, base + 5, base + 4, material_id);
}

inline Point3 to_world_point(const Point3& local_point, const Line2& axis) {
    const auto direction = unit_direction(axis);
    const Point2 perpendicular{
        .x = -direction.y,
        .y = direction.x,
    };

    return Point3{
        .x = axis.start.x + (local_point.x * direction.x) + (local_point.y * perpendicular.x),
        .y = axis.start.y + (local_point.x * direction.y) + (local_point.y * perpendicular.y),
        .z = local_point.z,
    };
}

} // namespace tbe::core::geometry_internal
