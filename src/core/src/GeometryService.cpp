#include "tbe/core/GeometryService.hpp"

#include <algorithm>
#include <cmath>
#include <numeric>
#include <optional>
#include <stdexcept>
#include <utility>

#include "GeometryServiceCurved.hpp"

namespace tbe::core {

namespace {

using namespace geometry_internal;

void append_layer_face_with_openings(
    MeshBuffer& mesh,
    double y,
    double x_min,
    double x_max,
    double height,
    const std::vector<OpeningRectangle>& openings,
    ElementId material_id
) {
    // WALL OPENING CONTRACT: `openings` may overlap in X when vertically stacked
    // (e.g. a door below an upper beam StructuralVoid cut). Partition [x_min, x_max]
    // into disjoint vertical strips and sweep Z within each strip so every stacked
    // opening and lintel pier tessellates cleanly without coplanar overlap.
    if (x_max <= x_min + epsilon) {
        return;
    }

    std::vector<double> x_breaks;
    x_breaks.reserve((openings.size() * 2) + 2);
    x_breaks.push_back(x_min);
    x_breaks.push_back(x_max);
    for (const auto& opening : openings) {
        x_breaks.push_back(std::clamp(opening.x_min, x_min, x_max));
        x_breaks.push_back(std::clamp(opening.x_max, x_min, x_max));
    }
    std::sort(x_breaks.begin(), x_breaks.end());

    std::vector<double> unique_breaks;
    unique_breaks.reserve(x_breaks.size());
    for (const auto x : x_breaks) {
        if (unique_breaks.empty() || x - unique_breaks.back() > epsilon) {
            unique_breaks.push_back(x);
        }
    }

    std::vector<const OpeningRectangle*> strip_openings;
    for (std::size_t i = 0; i + 1 < unique_breaks.size(); ++i) {
        const auto sx0 = unique_breaks[i];
        const auto sx1 = unique_breaks[i + 1];
        if (sx1 - sx0 <= epsilon) continue;
        const auto mx = (sx0 + sx1) * 0.5;

        strip_openings.clear();
        for (const auto& opening : openings) {
            if (opening.x_min <= mx && mx <= opening.x_max) {
                strip_openings.push_back(&opening);
            }
        }
        std::sort(strip_openings.begin(), strip_openings.end(), [](const auto* a, const auto* b) {
            return a->z_min < b->z_min;
        });

        auto z_cursor = 0.0;
        for (const auto* opening : strip_openings) {
            const auto oz0 = std::clamp(opening->z_min, 0.0, height);
            const auto oz1 = std::clamp(opening->z_max, 0.0, height);
            if (oz0 > z_cursor + epsilon) {
                const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
                mesh.vertices.push_back(Point3{.x = sx0, .y = y, .z = z_cursor});
                mesh.vertices.push_back(Point3{.x = sx1, .y = y, .z = z_cursor});
                mesh.vertices.push_back(Point3{.x = sx1, .y = y, .z = oz0});
                mesh.vertices.push_back(Point3{.x = sx0, .y = y, .z = oz0});
                append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
            }
            z_cursor = std::max(z_cursor, oz1);
        }
        if (z_cursor < height - epsilon) {
            const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
            mesh.vertices.push_back(Point3{.x = sx0, .y = y, .z = z_cursor});
            mesh.vertices.push_back(Point3{.x = sx1, .y = y, .z = z_cursor});
            mesh.vertices.push_back(Point3{.x = sx1, .y = y, .z = height});
            mesh.vertices.push_back(Point3{.x = sx0, .y = y, .z = height});
            append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
        }
    }
}

void append_layer_prism(
    MeshBuffer& mesh,
    double x_min_at_y_min,
    double x_max_at_y_min,
    double x_min_at_y_max,
    double x_max_at_y_max,
    double y_min,
    double y_max,
    double height,
    const std::vector<OpeningRectangle>& openings,
    ElementId material_id,
    bool wraps_openings,
    bool wraps_ends
) {
    // Layered walls deliberately share the same analytical opening rectangles
    // as the envelope wall. `wraps_openings` controls only the reveal/jamb
    // faces for this physical layer; it must not disable the long-face cut
    // above. Keep this distinction when adding insulation, finish or core
    // layers, otherwise a decorative layer can silently cap a real opening.
    append_layer_face_with_openings(mesh, y_min, x_min_at_y_min, x_max_at_y_min, height, openings, material_id);
    append_layer_face_with_openings(mesh, y_max, x_min_at_y_max, x_max_at_y_max, height, openings, material_id);

    const auto append_rect = [&](Point3 a, Point3 b, Point3 c, Point3 d) {
        const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.push_back(a);
        mesh.vertices.push_back(b);
        mesh.vertices.push_back(c);
        mesh.vertices.push_back(d);
        append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
    };
    if (wraps_ends) {
        // End caps are only present on layers that wrap the wall endpoints.
        // The long y_min/y_max faces above already own the two wall faces;
        // duplicating either of them here creates coplanar polygons and
        // produces z-fighting bands while the camera orbits on mobile GPUs.
        append_rect(
            {x_min_at_y_min, y_min, 0.0}, {x_min_at_y_max, y_max, 0.0},
            {x_min_at_y_max, y_max, height}, {x_min_at_y_min, y_min, height}
        );
        append_rect(
            {x_max_at_y_min, y_min, 0.0}, {x_max_at_y_min, y_min, height},
            {x_max_at_y_max, y_max, height}, {x_max_at_y_max, y_max, 0.0}
        );
    }
    // Close the actual bottom and top of the layered prism. These used to be
    // emitted as a second copy of the y_min/y_max faces, which both sealed
    // hosted openings and left two coincident wall surfaces in every layer.
    append_rect(
        {x_min_at_y_min, y_min, 0.0}, {x_max_at_y_min, y_min, 0.0},
        {x_max_at_y_max, y_max, 0.0}, {x_min_at_y_max, y_max, 0.0}
    );
    append_rect(
        {x_min_at_y_min, y_min, height}, {x_min_at_y_max, y_max, height},
        {x_max_at_y_max, y_max, height}, {x_max_at_y_min, y_min, height}
    );

    // Only layers configured to wrap openings receive jamb/head/sill return
    // faces.  The analytical opening cut remains shared by every layer.
    if (wraps_openings) {
        for (const auto& opening : openings) {
            append_rect({opening.x_min, y_min, opening.z_min}, {opening.x_min, y_max, opening.z_min}, {opening.x_min, y_max, opening.z_max}, {opening.x_min, y_min, opening.z_max});
            append_rect({opening.x_max, y_min, opening.z_min}, {opening.x_max, y_min, opening.z_max}, {opening.x_max, y_max, opening.z_max}, {opening.x_max, y_max, opening.z_min});
            append_rect({opening.x_min, y_min, opening.z_min}, {opening.x_max, y_min, opening.z_min}, {opening.x_max, y_max, opening.z_min}, {opening.x_min, y_max, opening.z_min});
            append_rect({opening.x_min, y_min, opening.z_max}, {opening.x_min, y_max, opening.z_max}, {opening.x_max, y_max, opening.z_max}, {opening.x_max, y_min, opening.z_max});
        }
    }
}

MeshBuffer build_layered_wall_mesh(
    const std::vector<WallProfile2D>& layer_profiles,
    double height_meters,
    const std::vector<WallAssemblyLayer>& layers
) {
    MeshBuffer mesh;
    if (layers.empty() || layer_profiles.size() != layers.size()) {
        return mesh;
    }
    auto y = -std::accumulate(layers.begin(), layers.end(), 0.0, [](double total, const auto& layer) {
        return total + layer.thickness_meters;
    }) / 2.0;
    for (std::size_t index = 0; index < layers.size(); ++index) {
        const auto& layer = layers[index];
        const auto& profile = layer_profiles[index];
        if (profile.polygon.size() < 4) {
            return {};
        }
        const auto next_y = y + layer.thickness_meters;
        // Each layer receives its own solved plan profile.  This is what
        // makes a thin finish, an insulation layer and a structural core
        // clean up independently at a joined endpoint instead of inheriting
        // the envelope wall's mitre distance.
        append_layer_prism(
            mesh,
            profile.polygon[0].x, profile.polygon[1].x,
            profile.polygon[3].x, profile.polygon[2].x,
            y, next_y, height_meters, profile.openings, layer.material_id,
            layer.wraps_openings, layer.wraps_ends
        );
        y = next_y;
    }
    return mesh;
}

MeshBuffer extrude_profile(const WallProfile2D& profile, double height_meters) {
    MeshBuffer mesh;
    const auto vertex_count = profile.polygon.size();
    if (vertex_count < 3) {
        return mesh;
    }

    mesh.vertices.reserve((vertex_count * 2) + (profile.openings.size() * 8));
    mesh.indices.reserve(((vertex_count - 2) * 6) + (vertex_count * 6) + (profile.openings.size() * 24));

    for (const auto& point : profile.polygon) {
        mesh.vertices.push_back(Point3{.x = point.x, .y = point.y, .z = 0.0});
    }
    for (const auto& point : profile.polygon) {
        mesh.vertices.push_back(Point3{.x = point.x, .y = point.y, .z = height_meters});
    }

    for (std::uint32_t index = 1; index + 1 < vertex_count; ++index) {
        mesh.indices.push_back(0);
        mesh.indices.push_back(index + 1);
        mesh.indices.push_back(index);

        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count));
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + index));
        mesh.indices.push_back(static_cast<std::uint32_t>(vertex_count + index + 1));
    }

    // Hosted openings are real voids, not decorative reveal geometry. The two
    // long wall faces must be tessellated around them; otherwise an opaque
    // wall face remains behind every door/window and can depth-fight with the
    // hosted element in the viewport.
    append_layer_face_with_openings(
        mesh,
        profile.polygon[0].y,
        std::min(profile.polygon[0].x, profile.polygon[1].x),
        std::max(profile.polygon[0].x, profile.polygon[1].x),
        height_meters,
        profile.openings,
        0
    );
    append_layer_face_with_openings(
        mesh,
        profile.polygon[2].y,
        std::min(profile.polygon[2].x, profile.polygon[3].x),
        std::max(profile.polygon[2].x, profile.polygon[3].x),
        height_meters,
        profile.openings,
        0
    );
    // End caps and the top/bottom caps remain intact because hosted openings
    // are vertical cuts through the two long faces.
    for (const auto index : {std::uint32_t{1}, std::uint32_t{3}}) {
        const auto next = (index + 1) % static_cast<std::uint32_t>(vertex_count);
        append_quad(
            mesh,
            index,
            next,
            static_cast<std::uint32_t>(vertex_count + next),
            static_cast<std::uint32_t>(vertex_count + index)
        );
    }

    for (const auto& opening : profile.openings) {
        append_opening_reveal(mesh, opening);
    }

    return mesh;
}

} // namespace

std::string GeometryService::backend_name() const {
#if TBE_HAS_OCCT
    return "Open CASCADE";
#else
    return "Fallback mesh estimator";
#endif
}

WallProfile2D GeometryService::build_wall_profile(const WallData& wall) const {
    const auto length = wall.arc.has_value()
        ? std::abs(wall.arc->radius_meters * wall.arc->sweep_radians)
        : wall_length(wall.axis);
    if (length <= epsilon || wall.thickness_meters <= 0.0 || wall.height_meters <= 0.0) {
        throw std::invalid_argument("wall dimensions must be positive");
    }

    const auto half_thickness = wall.thickness_meters / 2.0;
    auto profile = WallProfile2D{
        .polygon = {
            Point2{.x = 0.0, .y = -half_thickness},
            Point2{.x = length, .y = -half_thickness},
            Point2{.x = length, .y = half_thickness},
            Point2{.x = 0.0, .y = half_thickness},
        },
    };

    // Curved walls use arc-length coordinates for hosted openings.  Their
    // endpoint joins are intentionally handled without straight-wall mitres;
    // the real circular strip is generated by build_curved_wall_mesh().
    if (wall.arc.has_value()) {
        for (const auto& opening : wall.openings) {
            const auto x_min = opening.offset_meters - (opening.width_meters / 2.0);
            const auto x_max = opening.offset_meters + (opening.width_meters / 2.0);
            const auto z_min = opening.vertical_offset_meters + opening.sill_height_meters;
            const auto z_max = opening.vertical_offset_meters + opening.sill_height_meters + opening.height_meters;
            profile.openings.push_back(OpeningRectangle{
                .element_id = opening.element_id,
                .kind = opening.kind,
                .x_min = x_min,
                .x_max = x_max,
                .y_min = -half_thickness,
                .y_max = half_thickness,
                .z_min = z_min,
                .z_max = z_max,
            });
        }
        std::sort(profile.openings.begin(), profile.openings.end(), [](const auto& left, const auto& right) {
            return left.x_min < right.x_min;
        });
        validate_opening_rectangles(profile.openings, length, wall.height_meters);
        return profile;
    }

    const auto direction = unit_direction(wall.axis);
    const auto normal = Point2{.x = -direction.y, .y = direction.x};
    constexpr double kJoinEndpointTolerance = 0.05;
    constexpr double kMiterLimitFactor = 6.0;

    auto start_right_x = 0.0;
    auto start_left_x = 0.0;
    auto end_right_x = length;
    auto end_left_x = length;

    std::vector<const WallJoin*> start_end_joins;
    std::vector<const WallJoin*> end_end_joins;

    auto is_join_at_start = [&](double join_x) {
        const auto dist_start = std::abs(join_x);
        const auto dist_end = std::abs(join_x - length);
        return std::min(dist_start, dist_end) <= kJoinEndpointTolerance && dist_start <= dist_end;
    };
    auto is_join_at_end = [&](double join_x) {
        const auto dist_start = std::abs(join_x);
        const auto dist_end = std::abs(join_x - length);
        return std::min(dist_start, dist_end) <= kJoinEndpointTolerance && dist_end < dist_start;
    };

    for (const auto& join : wall.joins) {
        if (join.kind == WallJoinKind::Cross) {
            ++profile.t_junction_placeholders;
            continue;
        }

        const auto join_x = local_x(join.point, wall.axis);
        const auto at_start = is_join_at_start(join_x);
        const auto at_end = is_join_at_end(join_x);
        if (!at_start && !at_end) {
            ++profile.t_junction_placeholders;
            continue;
        }

        if (join.kind == WallJoinKind::Tee) {
            ++profile.t_junction_placeholders;
            const auto away = at_start ? direction : Point2{.x = -direction.x, .y = -direction.y};
            const auto other_dir = unit_direction(join.other_axis);
            const auto other_normal = Point2{.x = -other_dir.y, .y = other_dir.x};
            const auto other_half = (join.other_thickness_meters > 0.0
                ? join.other_thickness_meters
                : wall.thickness_meters) * 0.5;
            const auto side_dot = dot(away, other_normal);
            const auto abs_sin = std::abs(side_dot);

            double rx = at_start ? other_half : (length - other_half);
            double lx = rx;
            if (abs_sin > 0.05) {
                const auto face_sign = side_dot > 0.0 ? 1.0 : -1.0;
                const auto host_face_pt = add(join.point, scale(other_normal, face_sign * other_half));
                const auto right_pt = add(join.point, scale(normal, -half_thickness));
                const auto left_pt = add(join.point, scale(normal, half_thickness));
                if (const auto r_hit = line_intersection(right_pt, direction, host_face_pt, other_dir)) {
                    rx = local_x(*r_hit, wall.axis);
                }
                if (const auto l_hit = line_intersection(left_pt, direction, host_face_pt, other_dir)) {
                    lx = local_x(*l_hit, wall.axis);
                }
                const auto max_trim = std::max(other_half, half_thickness) * kMiterLimitFactor;
                if (at_start) {
                    rx = std::clamp(rx, -max_trim, std::min(length * 0.49, max_trim));
                    lx = std::clamp(lx, -max_trim, std::min(length * 0.49, max_trim));
                } else {
                    rx = std::clamp(rx, std::max(length * 0.51, length - max_trim), length + max_trim);
                    lx = std::clamp(lx, std::max(length * 0.51, length - max_trim), length + max_trim);
                }
            }

            if (at_start) {
                start_right_x = std::max(start_right_x, rx);
                start_left_x = std::max(start_left_x, lx);
            } else {
                end_right_x = std::min(end_right_x, rx);
                end_left_x = std::min(end_left_x, lx);
            }
            continue;
        }

        if (at_start) {
            start_end_joins.push_back(&join);
        } else {
            end_end_joins.push_back(&join);
        }
    }

    auto resolve_end_miter = [&](const std::vector<const WallJoin*>& joins_at_end, bool at_end) {
        if (joins_at_end.empty()) {
            return;
        }
        const auto endpoint = at_end ? wall.axis.end : wall.axis.start;
        const auto away = at_end ? Point2{.x = -direction.x, .y = -direction.y} : direction;
        const auto away_left = Point2{.x = -away.y, .y = away.x};
        const auto away_right = Point2{.x = away.y, .y = -away.x};

        const WallJoin* left_neighbor = nullptr;
        const WallJoin* right_neighbor = nullptr;
        double best_left_angle = 10.0;
        double best_right_angle = -1.0;

        constexpr double two_pi = 2.0 * 3.14159265358979323846;
        for (const auto* join : joins_at_end) {
            const auto other_away = direction_away_from(join->point, join->other_axis);
            if (std::hypot(other_away.x, other_away.y) <= epsilon) {
                continue;
            }
            auto angle = std::atan2(cross(away, other_away), dot(away, other_away));
            if (angle < 0.0) {
                angle += two_pi;
            }
            if (angle <= 1.0e-4 || (two_pi - angle) <= 1.0e-4) {
                continue;
            }
            if (angle < best_left_angle) {
                best_left_angle = angle;
                left_neighbor = join;
            }
            if (angle > best_right_angle) {
                best_right_angle = angle;
                right_neighbor = join;
            }
        }

        auto intersect_face = [&](const WallJoin* neighbor, Point2 my_side_normal, bool use_neighbor_left) -> std::optional<double> {
            if (neighbor == nullptr) {
                return std::nullopt;
            }
            const auto other_away = direction_away_from(neighbor->point, neighbor->other_axis);
            const auto sin_angle = std::abs(cross(away, other_away));
            if (sin_angle <= 1.0e-4) {
                return std::nullopt;
            }
            const auto other_half = (neighbor->other_thickness_meters > 0.0
                ? neighbor->other_thickness_meters
                : wall.thickness_meters) * 0.5;
            const auto other_side_normal = use_neighbor_left
                ? Point2{.x = -other_away.y, .y = other_away.x}
                : Point2{.x = other_away.y, .y = -other_away.x};
            const auto my_face_pt = add(endpoint, scale(my_side_normal, half_thickness));
            const auto other_face_pt = add(endpoint, scale(other_side_normal, other_half));
            const auto hit = line_intersection(my_face_pt, away, other_face_pt, other_away);
            if (!hit.has_value() || !std::isfinite(hit->x) || !std::isfinite(hit->y)) {
                return std::nullopt;
            }
            const auto max_ext = std::max(half_thickness, other_half) * kMiterLimitFactor;
            const auto along_away = dot(subtract(*hit, endpoint), away);
            const auto clamped_along = std::clamp(along_away, -max_ext, max_ext);
            const auto clamped_hit = add(my_face_pt, scale(away, clamped_along));
            return local_x(clamped_hit, wall.axis);
        };

        // `away_left` touches neighbor's `right` face; `away_right` touches neighbor's `left` face.
        const auto left_x = intersect_face(left_neighbor, away_left, false);
        const auto right_x = intersect_face(right_neighbor, away_right, true);

        if (at_end) {
            // At end: away = -direction, so away_left = -normal (y = -h, polygon[1])
            // and away_right = +normal (y = +h, polygon[2]).
            if (left_x.has_value()) {
                end_right_x = *left_x;
                profile.has_miter_join = true;
            }
            if (right_x.has_value()) {
                end_left_x = *right_x;
                profile.has_miter_join = true;
            }
        } else {
            // At start: away = +direction, so away_left = +normal (y = +h, polygon[3])
            // and away_right = -normal (y = -h, polygon[0]).
            if (left_x.has_value()) {
                start_left_x = *left_x;
                profile.has_miter_join = true;
            }
            if (right_x.has_value()) {
                start_right_x = *right_x;
                profile.has_miter_join = true;
            }
        }
    };

    resolve_end_miter(start_end_joins, false);
    resolve_end_miter(end_end_joins, true);

    // Ensure non-inverted face intervals on very short walls with deep miters.
    if (start_right_x > end_right_x - 1.0e-4) {
        const auto mid = 0.5 * (start_right_x + end_right_x);
        start_right_x = mid - 0.5e-4;
        end_right_x = mid + 0.5e-4;
    }
    if (start_left_x > end_left_x - 1.0e-4) {
        const auto mid = 0.5 * (start_left_x + end_left_x);
        start_left_x = mid - 0.5e-4;
        end_left_x = mid + 0.5e-4;
    }

    profile.polygon[0].x = start_right_x;
    profile.polygon[1].x = end_right_x;
    profile.polygon[2].x = end_left_x;
    profile.polygon[3].x = start_left_x;

    for (const auto& opening : wall.openings) {
        const auto x_min = opening.offset_meters - (opening.width_meters / 2.0);
        const auto x_max = opening.offset_meters + (opening.width_meters / 2.0);
        const auto z_min = opening.vertical_offset_meters + opening.sill_height_meters;
        const auto z_max = opening.vertical_offset_meters + opening.sill_height_meters + opening.height_meters;
        profile.openings.push_back(OpeningRectangle{
            .element_id = opening.element_id,
            .kind = opening.kind,
            .x_min = x_min,
            .x_max = x_max,
            .y_min = -half_thickness,
            .y_max = half_thickness,
            .z_min = z_min,
            .z_max = z_max,
        });
    }

    std::sort(profile.openings.begin(), profile.openings.end(), [](const auto& left, const auto& right) {
        return left.x_min < right.x_min;
    });

    validate_opening_rectangles(profile.openings, length, wall.height_meters);
    return profile;
}

std::vector<Point2> GeometryService::build_wall_footprint(const WallData& wall) const {
    WallProfile2D profile;
    try {
        profile = build_wall_profile(wall);
    } catch (const std::invalid_argument&) {
        // Rendering must remain available while an authored opening is being
        // repaired or its level constraint is in flight.  Reuse the last
        // validated generated profile in that narrow case instead of making a
        // metadata/overlay query fail the entire render scene.
        profile = wall.geometry.profile;
    }
    if (!wall.arc.has_value()) {
        std::vector<Point2> footprint;
        footprint.reserve(profile.polygon.size());
        for (const auto& point : profile.polygon) {
            const auto world = to_world_point(
                Point3{.x = point.x, .y = point.y, .z = 0.0},
                wall.axis);
            footprint.push_back(Point2{.x = world.x, .y = world.y});
        }
        return footprint;
    }

    const auto boundary = curved_wall_plan_boundary(wall, profile);
    if (!boundary.has_value()) return {};
    std::vector<Point2> footprint = boundary->outer;
    footprint.insert(footprint.end(), boundary->inner.rbegin(), boundary->inner.rend());
    return footprint;
}

GeneratedGeometry GeometryService::build_wall_geometry(
    const WallData& wall,
    Revision source_revision,
    const std::vector<WallAssemblyLayer>& layers
) const {
    auto profile = build_wall_profile(wall);
    const auto arc_thickness = layers.empty()
        ? wall.thickness_meters
        : std::accumulate(layers.begin(), layers.end(), 0.0, [](double total, const auto& layer) {
            return total + layer.thickness_meters;
        });
    if (wall.arc.has_value()) {
        const auto material_id = layers.empty() ? ElementId{0} : layers.front().material_id;
        auto mesh = build_curved_wall_mesh(
            wall,
            profile,
            wall.height_meters,
            0.0,
            material_id
        );
        auto opening_volume = 0.0;
        for (const auto& opening : profile.openings) {
            opening_volume += (opening.x_max - opening.x_min) *
                (opening.z_max - opening.z_min) * arc_thickness;
        }
        const auto gross_volume = std::abs(wall.arc->radius_meters * wall.arc->sweep_radians) *
            wall.height_meters * arc_thickness;
        return GeneratedGeometry{
            .dirty = false,
            .source_revision = source_revision,
            .vertices = static_cast<int>(mesh.vertices.size()),
            .triangles = static_cast<int>(mesh.indices.size() / 3),
            .openings_cut = static_cast<int>(profile.openings.size()),
            .solid_volume_cubic_meters = std::max(0.0, gross_volume - opening_volume),
            .profile = std::move(profile),
            .mesh = std::move(mesh),
        };
    }
    const auto layer_thickness = std::accumulate(layers.begin(), layers.end(), 0.0, [](double total, const auto& layer) {
        return total + layer.thickness_meters;
    });
    std::vector<WallProfile2D> layer_profiles;
    if (layers.size() == 1 && layer_thickness > epsilon) {
        layer_profiles.push_back(profile);
    } else if (!layers.empty() && layer_thickness > epsilon) {
        layer_profiles.reserve(layers.size());
        for (const auto& layer : layers) {
            auto layer_wall = wall;
            // A layer is extruded between its two assembly faces below, so
            // the profile solver must use the full face-to-face offset when
            // resolving an endpoint mitre.  Passing the layer thickness as
            // the wall thickness would halve the mitre extension again.
            layer_wall.thickness_meters = layer.thickness_meters * 2.0;
            if (wall.thickness_meters > epsilon) {
                const auto ratio = layer_wall.thickness_meters / wall.thickness_meters;
                for (auto& join : layer_wall.joins) {
                    if (join.other_thickness_meters > 0.0) {
                        join.other_thickness_meters *= ratio;
                    }
                }
            }
            layer_profiles.push_back(build_wall_profile(layer_wall));
        }
    }
    auto mesh = layer_profiles.empty()
        ? extrude_profile(profile, wall.height_meters)
        : build_layered_wall_mesh(layer_profiles, wall.height_meters, layers);

    for (auto& vertex : mesh.vertices) {
        vertex = to_world_point(vertex, wall.axis);
    }

    const auto resolved_thickness = layer_thickness > epsilon ? layer_thickness : wall.thickness_meters;
    const auto gross_volume = wall_length(wall.axis) * wall.height_meters * resolved_thickness;

    auto opening_volume = 0.0;
    for (const auto& opening : profile.openings) {
        opening_volume += (opening.x_max - opening.x_min) * (opening.z_max - opening.z_min) * resolved_thickness;
    }

    return GeneratedGeometry{
        .dirty = false,
        .source_revision = source_revision,
        .vertices = static_cast<int>(mesh.vertices.size()),
        .triangles = static_cast<int>(mesh.indices.size() / 3),
        .openings_cut = static_cast<int>(profile.openings.size()),
        .solid_volume_cubic_meters = std::max(0.0, gross_volume - opening_volume),
        .profile = std::move(profile),
        .mesh = std::move(mesh),
    };
}

} // namespace tbe::core
