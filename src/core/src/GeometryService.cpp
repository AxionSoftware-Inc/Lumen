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
    // WALL OPENING CONTRACT: `openings` is already sorted along the local
    // wall axis by build_wall_profile(). Its x coordinates are measured from
    // the wall axis start and its z coordinates are measured from the wall's
    // base. This routine is the authoritative filled-face cut; a later
    // renderer overlay may decorate the face, but it must never reconstruct a
    // solid quad across one of these intervals. If a new wall layer or
    // material pass bypasses this helper, doors/windows can look correct in
    // metadata while an opaque face remains behind them in Solid.
    auto cursor = x_min;
    for (const auto& opening : openings) {
        if (opening.x_min > cursor + epsilon) {
            const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
            mesh.vertices.push_back(Point3{.x = cursor, .y = y, .z = 0.0});
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = 0.0});
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = height});
            mesh.vertices.push_back(Point3{.x = cursor, .y = y, .z = height});
            append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
        }
        if (opening.z_min > epsilon) {
            const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = 0.0});
            mesh.vertices.push_back(Point3{.x = opening.x_max, .y = y, .z = 0.0});
            mesh.vertices.push_back(Point3{.x = opening.x_max, .y = y, .z = opening.z_min});
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = opening.z_min});
            append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
        }
        if (opening.z_max < height - epsilon) {
            const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = opening.z_max});
            mesh.vertices.push_back(Point3{.x = opening.x_max, .y = y, .z = opening.z_max});
            mesh.vertices.push_back(Point3{.x = opening.x_max, .y = y, .z = height});
            mesh.vertices.push_back(Point3{.x = opening.x_min, .y = y, .z = height});
            append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
        }
        cursor = std::max(cursor, opening.x_max);
    }
    if (cursor < x_max - epsilon) {
        const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.push_back(Point3{.x = cursor, .y = y, .z = 0.0});
        mesh.vertices.push_back(Point3{.x = x_max, .y = y, .z = 0.0});
        mesh.vertices.push_back(Point3{.x = x_max, .y = y, .z = height});
        mesh.vertices.push_back(Point3{.x = cursor, .y = y, .z = height});
        append_quad(mesh, base + 0, base + 1, base + 2, base + 3, material_id);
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
    struct EndpointMiter {
        double extension{};
        double turn{};
    };
    std::optional<EndpointMiter> start_miter;
    std::optional<EndpointMiter> end_miter;

    struct TeeTrim {
        double trim_y_neg{0.0};
        double trim_y_pos{0.0};
    };
    std::optional<TeeTrim> tee_start_trim;
    std::optional<TeeTrim> tee_end_trim;

    for (const auto& join : wall.joins) {
        if (join.kind == WallJoinKind::Tee || join.kind == WallJoinKind::Cross) {
            ++profile.t_junction_placeholders;
            if (join.kind == WallJoinKind::Tee) {
                const auto join_x = local_x(join.point, wall.axis);
                const auto other_half = (join.other_thickness_meters > 0.0 ? join.other_thickness_meters : wall.thickness_meters) * 0.5;
                const auto other_dir = unit_direction(join.other_axis);
                const auto cross_val = cross(direction, other_dir);
                const auto sin_theta = std::abs(cross_val);
                const auto cos_theta = dot(direction, other_dir);
                const auto sign = (cross_val > 0.0) ? -1.0 : 1.0;

                const auto calc_trim = [&](double y) {
                    if (sin_theta > 0.05) {
                        const auto raw = (other_half - (y * sign * cos_theta)) / sin_theta;
                        return std::clamp(raw, other_half * 0.25, other_half * 4.0);
                    }
                    return other_half;
                };

                const auto trim_neg = calc_trim(-half_thickness);
                const auto trim_pos = calc_trim(half_thickness);

                if (std::abs(join_x) <= 1.0e-6) {
                    if (!tee_start_trim.has_value()) {
                        tee_start_trim = TeeTrim{.trim_y_neg = trim_neg, .trim_y_pos = trim_pos};
                    } else {
                        tee_start_trim->trim_y_neg = std::max(tee_start_trim->trim_y_neg, trim_neg);
                        tee_start_trim->trim_y_pos = std::max(tee_start_trim->trim_y_pos, trim_pos);
                    }
                } else if (std::abs(join_x - length) <= 1.0e-6) {
                    if (!tee_end_trim.has_value()) {
                        tee_end_trim = TeeTrim{.trim_y_neg = trim_neg, .trim_y_pos = trim_pos};
                    } else {
                        tee_end_trim->trim_y_neg = std::max(tee_end_trim->trim_y_neg, trim_neg);
                        tee_end_trim->trim_y_pos = std::max(tee_end_trim->trim_y_pos, trim_pos);
                    }
                }
            }
            continue;
        }

        const auto join_x = local_x(join.point, wall.axis);
        const auto at_start = std::abs(join_x) <= 1.0e-6;
        const auto at_end = std::abs(join_x - length) <= 1.0e-6;
        if (!at_start && !at_end) {
            ++profile.t_junction_placeholders;
            continue;
        }

        const auto other_direction = direction_away_from(join.point, join.other_axis);
        const auto turn = cross(direction, other_direction);
        const auto other_half = (join.other_thickness_meters > 0.0 ? join.other_thickness_meters : wall.thickness_meters) * 0.5;
        const auto extension = miter_extension(half_thickness, other_half, direction, other_direction);
        if (!extension.has_value()) {
            continue;
        }

        auto& target = at_end ? end_miter : start_miter;
        // A fan of walls can share one endpoint.  A wall can only have one
        // cap there, so retain the widest valid mitre instead of summing all
        // joins into a visibly exploded corner.
        if (!target.has_value() || extension.value() > target->extension) {
            target = EndpointMiter{.extension = extension.value(), .turn = turn};
        }
    }

    const auto apply_miter = [&](const EndpointMiter& miter, bool at_end) {
        profile.has_miter_join = true;
        const auto signed_extension = miter.turn > 0.0 ? miter.extension : -miter.extension;
        if (at_end) {
            // A mitre is a shared cap, not a one-sided overhang.  Moving both
            // faces in opposite directions gives the neighbouring wall the
            // exact same cap line and removes the overlap seam in plan.
            profile.polygon[1].x += signed_extension;
            profile.polygon[2].x -= signed_extension;
        } else {
            profile.polygon[0].x -= signed_extension;
            profile.polygon[3].x += signed_extension;
        }
    };
    if (start_miter.has_value()) apply_miter(*start_miter, false);
    if (end_miter.has_value()) apply_miter(*end_miter, true);

    // A Tee is different from an end-to-end corner: the branch wall must stop
    // at the face of the continuous wall, not run through its centreline.
    // Retract the endpoint by the host wall's face accounting for angle and bevel cut.
    if (tee_start_trim.has_value()) {
        profile.polygon[0].x = std::max(profile.polygon[0].x, tee_start_trim->trim_y_neg);
        profile.polygon[3].x = std::max(profile.polygon[3].x, tee_start_trim->trim_y_pos);
    }
    if (tee_end_trim.has_value()) {
        profile.polygon[1].x = std::min(profile.polygon[1].x, length - tee_end_trim->trim_y_neg);
        profile.polygon[2].x = std::min(profile.polygon[2].x, length - tee_end_trim->trim_y_pos);
    }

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
    if (!layers.empty() && layer_thickness > epsilon) {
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
