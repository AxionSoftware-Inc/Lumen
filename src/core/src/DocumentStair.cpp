#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>
#include <vector>

namespace tbe::core {
namespace detail {

MeshBuffer build_straight_stair_mesh(const StairData& stair) {
    if (stair.width_meters <= 0.0 || stair.total_run_meters <= 0.0 || stair.total_rise_meters <= 0.0) {
        return {};
    }
    const auto direction_length = std::sqrt((stair.direction.x * stair.direction.x) + (stair.direction.y * stair.direction.y));
    if (direction_length <= epsilon) {
        return {};
    }
    const auto unit = Point2{.x = stair.direction.x / direction_length, .y = stair.direction.y / direction_length};
    // A staircase is one watertight stepped solid, rather than a stack of
    // overlapping boxes.  The old approach left coplanar internal faces in
    // Solid view (the visual "many boxes" effect) and spent O(n²) welding
    // them.  This emits only exterior tread/riser/side faces in O(n).
    MeshBuffer mesh;
    const auto step_count = std::max(1, stair.tread_count);
    const auto tread = stair.total_run_meters / static_cast<double>(step_count);
    const auto rise = stair.total_rise_meters / static_cast<double>(step_count);
    const auto normal = scale(perpendicular_left(unit), stair.width_meters / 2.0);
    const auto point_at = [&](double run, double side, double height) {
        const auto plan = add(add(stair.start, scale(unit, run)), scale(normal, side));
        return Point3{.x = plan.x, .y = plan.y, .z = height};
    };
    const auto add_quad = [&](Point3 a, Point3 b, Point3 c, Point3 d) {
        const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.insert(mesh.vertices.end(), {a, b, c, d});
        mesh.indices.insert(mesh.indices.end(), {base, base + 1, base + 2, base, base + 2, base + 3});
    };

    // Build one continuous stair-shaped side profile. The old implementation
    // emitted a full-height side panel for every tread, which looked like a
    // row of boxes. This profile is a single monolithic wedge with a sloped
    // underside and the stepped top contour.
    std::vector<Point3> side_profile;
    side_profile.reserve(static_cast<std::size_t>(step_count) + 3);
    side_profile.push_back(point_at(0.0, -1.0, 0.0));
    side_profile.push_back(point_at(stair.total_run_meters, -1.0, stair.total_rise_meters));
    for (int step = step_count - 1; step >= 0; --step) {
        const auto run = tread * static_cast<double>(step);
        const auto height = rise * static_cast<double>(step + 1);
        side_profile.push_back(point_at(run, -1.0, height));
    }
    const auto side_base = static_cast<std::uint32_t>(mesh.vertices.size());
    mesh.vertices.insert(mesh.vertices.end(), side_profile.begin(), side_profile.end());
    for (std::uint32_t index = 1; index + 1 < side_profile.size(); ++index) {
        mesh.indices.insert(mesh.indices.end(), {side_base, side_base + index, side_base + index + 1});
    }

    std::vector<Point3> opposite_profile;
    opposite_profile.reserve(side_profile.size());
    for (const auto& point : side_profile) {
        const auto run = ((point.x - stair.start.x) * unit.x) + ((point.y - stair.start.y) * unit.y);
        opposite_profile.push_back(point_at(run, 1.0, point.z));
    }
    const auto opposite_base = static_cast<std::uint32_t>(mesh.vertices.size());
    mesh.vertices.insert(mesh.vertices.end(), opposite_profile.begin(), opposite_profile.end());
    for (std::uint32_t index = 1; index + 1 < opposite_profile.size(); ++index) {
        mesh.indices.insert(mesh.indices.end(), {opposite_base, opposite_base + index + 1, opposite_base + index});
    }

    // One sloped underside closes the monolithic wedge.
    add_quad(point_at(0.0, 1.0, 0.0), point_at(stair.total_run_meters, 1.0, stair.total_rise_meters),
             point_at(stair.total_run_meters, -1.0, stair.total_rise_meters), point_at(0.0, -1.0, 0.0));
    add_quad(point_at(0.0, -1.0, 0.0), point_at(0.0, 1.0, 0.0),
             point_at(0.0, 1.0, rise), point_at(0.0, -1.0, rise));

    for (int step = 0; step < step_count; ++step) {
        const auto run_start = tread * static_cast<double>(step);
        const auto run_end = tread * static_cast<double>(step + 1);
        const auto lower = rise * static_cast<double>(step);
        const auto upper = rise * static_cast<double>(step + 1);
        // Tread and riser are the only horizontal/vertical exterior faces.
        add_quad(point_at(run_start, -1.0, upper), point_at(run_start, 1.0, upper),
                 point_at(run_end, 1.0, upper), point_at(run_end, -1.0, upper));
        if (step > 0) {
            add_quad(point_at(run_start, -1.0, lower), point_at(run_start, 1.0, lower),
                     point_at(run_start, 1.0, upper), point_at(run_start, -1.0, upper));
        }
    }
    return mesh;
}

void append_mesh_with_z_offset(MeshBuffer& target, const MeshBuffer& source, double z_offset) {
    const auto vertex_base = static_cast<std::uint32_t>(target.vertices.size());
    target.vertices.reserve(target.vertices.size() + source.vertices.size());
    for (const auto& vertex : source.vertices) {
        target.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z + z_offset});
    }
    target.indices.reserve(target.indices.size() + source.indices.size());
    for (const auto index : source.indices) {
        target.indices.push_back(vertex_base + index);
    }
}

void append_oriented_box(
    MeshBuffer& mesh,
    Point2 center,
    Point2 direction,
    double width,
    double depth,
    double z0,
    double z1
) {
    const auto direction_length = std::hypot(direction.x, direction.y);
    if (direction_length <= epsilon || width <= epsilon || depth <= epsilon || z1 <= z0 + epsilon) {
        return;
    }
    const auto unit = Point2{.x = direction.x / direction_length, .y = direction.y / direction_length};
    const auto normal = perpendicular_left(unit);
    const auto half_width = width / 2.0;
    const auto half_depth = depth / 2.0;
    const auto corner = [&](double along, double across, double z) {
        const auto plan = add(add(center, scale(unit, along)), scale(normal, across));
        return Point3{.x = plan.x, .y = plan.y, .z = z};
    };
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    mesh.vertices.insert(mesh.vertices.end(), {
        corner(-half_width, -half_depth, z0), corner(half_width, -half_depth, z0),
        corner(half_width, half_depth, z0), corner(-half_width, half_depth, z0),
        corner(-half_width, -half_depth, z1), corner(half_width, -half_depth, z1),
        corner(half_width, half_depth, z1), corner(-half_width, half_depth, z1),
    });
    mesh.indices.insert(mesh.indices.end(), {
        base + 0, base + 2, base + 1, base + 0, base + 3, base + 2,
        base + 4, base + 5, base + 6, base + 4, base + 6, base + 7,
        base + 0, base + 1, base + 5, base + 0, base + 5, base + 4,
        base + 1, base + 2, base + 6, base + 1, base + 6, base + 5,
        base + 2, base + 3, base + 7, base + 2, base + 7, base + 6,
        base + 3, base + 0, base + 4, base + 3, base + 4, base + 7,
    });
}

void append_adaptive_landing_prism(
    MeshBuffer& mesh,
    Point2 corner,
    Point2 dir_in,
    Point2 dir_out,
    double width,
    double landing_depth,
    double z0,
    double z1
) {
    const auto len_in = std::hypot(dir_in.x, dir_in.y);
    const auto len_out = std::hypot(dir_out.x, dir_out.y);
    if (len_in <= epsilon || len_out <= epsilon || width <= epsilon || z1 <= z0 + epsilon) {
        return;
    }
    const auto u_in = Point2{.x = dir_in.x / len_in, .y = dir_in.y / len_in};
    const auto u_out = Point2{.x = dir_out.x / len_out, .y = dir_out.y / len_out};
    const auto n_in = perpendicular_left(u_in);
    const auto n_out = perpendicular_left(u_out);
    const auto half_w = width * 0.5;
    const auto pad = std::max(half_w, landing_depth * 0.5);
    const auto trim_in = std::min(pad, len_in * 0.35);
    const auto trim_out = std::min(pad, len_out * 0.35);
    const auto e_in = Point2{.x = corner.x - u_in.x * trim_in, .y = corner.y - u_in.y * trim_in};
    const auto s_out = Point2{.x = corner.x + u_out.x * trim_out, .y = corner.y + u_out.y * trim_out};
    const auto cross = u_in.x * u_out.y - u_in.y * u_out.x;

    std::vector<Point2> poly;
    if (std::abs(cross) < 0.05) {
        poly = {
            add(e_in, scale(n_in, half_w)),
            add(s_out, scale(n_out, half_w)),
            add(s_out, scale(n_out, -half_w)),
            add(e_in, scale(n_in, -half_w)),
        };
    } else {
        const double sign = cross > 0.0 ? -1.0 : 1.0;
        const auto o1 = add(e_in, scale(n_in, half_w * sign));
        const auto o2 = add(s_out, scale(n_out, half_w * sign));
        const auto i1 = add(e_in, scale(n_in, -half_w * sign));
        const auto i2 = add(s_out, scale(n_out, -half_w * sign));
        Point2 outer_corner{
            .x = (o1.x + o2.x) * 0.5,
            .y = (o1.y + o2.y) * 0.5,
        };
        if (std::abs(cross) > 0.15) {
            const auto t = ((o2.x - o1.x) * u_out.y - (o2.y - o1.y) * u_out.x) / cross;
            const Point2 cand{.x = o1.x + u_in.x * t, .y = o1.y + u_in.y * t};
            if (std::hypot(cand.x - corner.x, cand.y - corner.y) <= half_w * 2.4) {
                outer_corner = cand;
            }
        }
        poly = {i1, o1, outer_corner, o2, i2};
    }

    // Ensure counter-clockwise winding for consistent outward normals.
    double signed_area = 0.0;
    for (std::size_t k = 0; k < poly.size(); ++k) {
        const auto& a = poly[k];
        const auto& b = poly[(k + 1) % poly.size()];
        signed_area += (a.x * b.y) - (b.x * a.y);
    }
    if (signed_area < 0.0) {
        std::reverse(poly.begin(), poly.end());
    }

    const auto n = static_cast<std::uint32_t>(poly.size());
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    for (const auto& p : poly) {
        mesh.vertices.push_back(Point3{.x = p.x, .y = p.y, .z = z0});
    }
    for (const auto& p : poly) {
        mesh.vertices.push_back(Point3{.x = p.x, .y = p.y, .z = z1});
    }
    for (std::uint32_t k = 1; k + 1 < n; ++k) {
        mesh.indices.insert(mesh.indices.end(), {base, base + k + 1, base + k});
        mesh.indices.insert(mesh.indices.end(), {base + n, base + n + k, base + n + k + 1});
    }
    for (std::uint32_t k = 0; k < n; ++k) {
        const auto next = (k + 1) % n;
        mesh.indices.insert(mesh.indices.end(), {
            base + k, base + next, base + n + next,
            base + k, base + n + next, base + n + k,
        });
    }
}

MeshBuffer build_straight_assembled_stair_mesh(
    const StairData& stair,
    ElementId core_material_id,
    ElementId finish_material_id
) {
    if (stair.width_meters <= 0.0 || stair.total_run_meters <= 0.0 || stair.total_rise_meters <= 0.0) {
        return {};
    }
    const auto direction_length = std::hypot(stair.direction.x, stair.direction.y);
    if (direction_length <= epsilon) {
        return {};
    }
    const auto unit = Point2{.x = stair.direction.x / direction_length, .y = stair.direction.y / direction_length};
    const auto normal = perpendicular_left(unit);
    const auto step_count = std::max(1, stair.tread_count);
    const auto tread_run = stair.total_run_meters / static_cast<double>(step_count);
    const auto rise = stair.total_rise_meters / static_cast<double>(step_count);
    const auto half_width = stair.width_meters / 2.0;

    const double stringer_thickness = 0.045; // 45mm steel/timber side beam
    const double stringer_depth = 0.22;     // 220mm stringer height
    const double tread_thickness = 0.035;   // 35mm solid timber tread
    const double nosing = 0.025;            // 25mm nosing overhang

    MeshBuffer mesh;

    const auto append_quad_mat = [&](Point3 a, Point3 b, Point3 c, Point3 d, ElementId mat) {
        const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
        mesh.vertices.insert(mesh.vertices.end(), {a, b, c, d});
        mesh.indices.insert(mesh.indices.end(), {base, base + 1, base + 2, base, base + 2, base + 3});
        if (mat != 0) {
            mesh.triangle_material_ids.push_back(mat);
            mesh.triangle_material_ids.push_back(mat);
        }
    };

    const auto point_local = [&](double along, double across, double z) {
        const auto plan = add(add(stair.start, scale(unit, along)), scale(normal, across));
        return Point3{.x = plan.x, .y = plan.y, .z = z};
    };

    // 1. Two Structural Side Stringers (Left and Right along flight slope)
    for (const auto side_sign : {-1.0, 1.0}) {
        const auto outer_across = side_sign * half_width;
        const auto inner_across = side_sign * (half_width - stringer_thickness);
        const auto across_0 = std::min(outer_across, inner_across);
        const auto across_1 = std::max(outer_across, inner_across);

        const auto v0 = point_local(0.0, across_0, 0.0);
        const auto v1 = point_local(stair.total_run_meters, across_0, stair.total_rise_meters);
        const auto v2 = point_local(stair.total_run_meters, across_0, stair.total_rise_meters - stringer_depth);
        const auto v3 = point_local(0.0, across_0, -stringer_depth);

        const auto v4 = point_local(0.0, across_1, 0.0);
        const auto v5 = point_local(stair.total_run_meters, across_1, stair.total_rise_meters);
        const auto v6 = point_local(stair.total_run_meters, across_1, stair.total_rise_meters - stringer_depth);
        const auto v7 = point_local(0.0, across_1, -stringer_depth);

        // Side 0 (outer or inner)
        append_quad_mat(v0, v3, v2, v1, core_material_id);
        // Side 1
        append_quad_mat(v4, v5, v6, v7, core_material_id);
        // Top sloped surface
        append_quad_mat(v0, v1, v5, v4, core_material_id);
        // Bottom sloped surface
        append_quad_mat(v3, v7, v6, v2, core_material_id);
        // Start vertical end-cap
        append_quad_mat(v0, v4, v7, v3, core_material_id);
        // End vertical end-cap
        append_quad_mat(v1, v2, v6, v5, core_material_id);
    }

    // 2. Individual Architectural Wooden Treads (between stringers)
    const auto tread_across_0 = -(half_width - stringer_thickness);
    const auto tread_across_1 = (half_width - stringer_thickness);

    for (int step = 0; step < step_count; ++step) {
        const auto run_start = tread_run * static_cast<double>(step) - (step > 0 ? nosing : 0.0);
        const auto run_end = tread_run * static_cast<double>(step + 1);
        const auto z_top = rise * static_cast<double>(step + 1);
        const auto z_bot = z_top - tread_thickness;

        const auto p0 = point_local(run_start, tread_across_0, z_bot);
        const auto p1 = point_local(run_end, tread_across_0, z_bot);
        const auto p2 = point_local(run_end, tread_across_0, z_top);
        const auto p3 = point_local(run_start, tread_across_0, z_top);

        const auto p4 = point_local(run_start, tread_across_1, z_bot);
        const auto p5 = point_local(run_end, tread_across_1, z_bot);
        const auto p6 = point_local(run_end, tread_across_1, z_top);
        const auto p7 = point_local(run_start, tread_across_1, z_top);

        // Top horizontal face
        append_quad_mat(p3, p2, p6, p7, finish_material_id);
        // Bottom horizontal face
        append_quad_mat(p0, p4, p5, p1, finish_material_id);
        // Front vertical nosing face
        append_quad_mat(p0, p3, p7, p4, finish_material_id);
        // Rear vertical face
        append_quad_mat(p1, p5, p6, p2, finish_material_id);
        // Left side face
        append_quad_mat(p0, p1, p2, p3, finish_material_id);
        // Right side face
        append_quad_mat(p4, p7, p6, p5, finish_material_id);
    }

    // 3. Handrail & Posts (if railing_enabled)
    if (stair.railing_enabled) {
        const auto rail_height = 0.90;
        const auto post_size = 0.04;
        const auto rail_w = 0.05;
        const auto rail_h = 0.06;

        for (const auto side_sign : {-1.0, 1.0}) {
            const auto rail_across = side_sign * (half_width - stringer_thickness / 2.0);

            // Posts at start, middle (if > 7 steps), and end
            std::vector<double> post_runs = {0.0, stair.total_run_meters};
            if (step_count >= 8) {
                post_runs.insert(post_runs.begin() + 1, stair.total_run_meters * 0.5);
            }
            for (const auto prun : post_runs) {
                const auto pfrac = prun / stair.total_run_meters;
                const auto pz = stair.total_rise_meters * pfrac;
                const auto post_center = add(add(stair.start, scale(unit, prun)), scale(normal, rail_across));
                append_oriented_box(mesh, post_center, stair.direction, post_size, post_size, pz, pz + rail_height);
            }

            // Continuous handrail profile along slope
            const auto segments = std::max(1, step_count / 2);
            for (int seg = 0; seg < segments; ++seg) {
                const auto t0 = static_cast<double>(seg) / segments;
                const auto t1 = static_cast<double>(seg + 1) / segments;
                const auto mid_t = (t0 + t1) / 2.0;
                const auto mid_run = stair.total_run_meters * mid_t;
                const auto mid_z = stair.total_rise_meters * mid_t + rail_height;
                const auto mid_center = add(add(stair.start, scale(unit, mid_run)), scale(normal, rail_across));
                append_oriented_box(mesh, mid_center, stair.direction, stair.total_run_meters / segments + 0.02, rail_w, mid_z - rail_h / 2.0, mid_z + rail_h / 2.0);
            }
        }
    }

    return mesh;
}

MeshBuffer build_assembled_stair_mesh(
    const StairData& stair,
    ElementId core_material_id,
    ElementId finish_material_id
) {
    if (stair.layout_kind == StairLayoutKind::Straight || stair.path_points.size() < 3) {
        return build_straight_assembled_stair_mesh(stair, core_material_id, finish_material_id);
    }
    MeshBuffer mesh;
    double total_path = 0.0;
    for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
        total_path += std::hypot(
            stair.path_points[index].x - stair.path_points[index - 1].x,
            stair.path_points[index].y - stair.path_points[index - 1].y
        );
    }
    if (total_path <= epsilon || stair.total_rise_meters <= epsilon) {
        return {};
    }
    const auto total_steps = std::max(1, stair.tread_count);
    auto steps_used = 0;
    auto current_rise = 0.0;
    for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
        const auto start = stair.path_points[index - 1];
        const auto end = stair.path_points[index];
        const auto run = std::hypot(end.x - start.x, end.y - start.y);
        if (run <= epsilon) continue;
        const auto remaining_segments = static_cast<int>(stair.path_points.size() - index - 1);
        const auto proportional_steps = static_cast<int>(std::lround(
            static_cast<double>(total_steps) * run / total_path
        ));
        const auto steps_left = total_steps - steps_used;
        const auto step_count = index + 1 == stair.path_points.size()
            ? std::max(1, steps_left)
            : std::max(1, std::min(proportional_steps, steps_left - remaining_segments));
        StairData flight = stair;
        flight.layout_kind = StairLayoutKind::Straight;
        flight.path_points.clear();
        flight.start = start;
        flight.direction = Point2{.x = end.x - start.x, .y = end.y - start.y};
        flight.total_run_meters = run;
        flight.total_rise_meters = stair.total_rise_meters * run / total_path;
        flight.tread_count = step_count;
        flight.riser_count = step_count;
        append_mesh_with_z_offset(mesh, build_straight_assembled_stair_mesh(flight, core_material_id, finish_material_id), current_rise);
        current_rise += flight.total_rise_meters;
        steps_used += step_count;

        if (index + 1 < stair.path_points.size()) {
            const auto next = stair.path_points[index + 1];
            const auto landing_direction = Point2{.x = next.x - end.x, .y = next.y - end.y};
            const auto landing_depth = std::max(stair.landing_depth_meters, stair.width_meters);
            // Adaptive timber platform & perimeter steel support
            append_adaptive_landing_prism(
                mesh,
                end,
                flight.direction,
                landing_direction,
                stair.width_meters,
                landing_depth,
                current_rise - 0.04,
                current_rise
            );
            append_adaptive_landing_prism(
                mesh,
                end,
                flight.direction,
                landing_direction,
                stair.width_meters,
                landing_depth,
                current_rise - 0.22,
                current_rise - 0.04
            );
        }
    }
    return mesh;
}

MeshBuffer build_stair_mesh(const StairData& stair) {
    if (stair.layout_kind == StairLayoutKind::Straight || stair.path_points.size() < 3) {
        auto straight_mesh = build_straight_stair_mesh(stair);
        if (stair.railing_enabled && stair.total_run_meters > epsilon) {
            const auto direction_length = std::hypot(stair.direction.x, stair.direction.y);
            if (direction_length > epsilon) {
                const auto unit = Point2{.x = stair.direction.x / direction_length, .y = stair.direction.y / direction_length};
                const auto normal = perpendicular_left(unit);
                const auto rail_offset = stair.width_meters / 2.0 + 0.04;
                const auto run = stair.total_run_meters;
                const auto post_count = std::max(2, static_cast<int>(std::ceil(run / 1.5)) + 1);
                for (int post = 0; post < post_count; ++post) {
                    const auto t = static_cast<double>(post) / static_cast<double>(post_count - 1);
                    const auto position = Point2{
                        .x = stair.start.x + (unit.x * run) * t,
                        .y = stair.start.y + (unit.y * run) * t,
                    };
                    const auto z = stair.total_rise_meters * t;
                    for (const auto side : {-1.0, 1.0}) {
                        append_oriented_box(straight_mesh, add(position, scale(normal, rail_offset * side)), stair.direction, 0.05, 0.05, z, z + 0.90);
                    }
                }
                const auto rail_segments = std::max(1, static_cast<int>(std::ceil(run / 0.8)));
                for (int rail = 0; rail < rail_segments; ++rail) {
                    const auto t0 = static_cast<double>(rail) / rail_segments;
                    const auto t1 = static_cast<double>(rail + 1) / rail_segments;
                    const auto mid = (t0 + t1) / 2.0;
                    const auto position = Point2{
                        .x = stair.start.x + (unit.x * run) * mid,
                        .y = stair.start.y + (unit.y * run) * mid,
                    };
                    const auto z = stair.total_rise_meters * mid + 0.90;
                    for (const auto side : {-1.0, 1.0}) {
                        append_oriented_box(straight_mesh, add(position, scale(normal, rail_offset * side)), stair.direction, run / rail_segments + 0.04, 0.06, z - 0.03, z + 0.03);
                    }
                }
            }
        }
        return straight_mesh;
    }
    MeshBuffer mesh;
    double total_path = 0.0;
    for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
        total_path += std::hypot(
            stair.path_points[index].x - stair.path_points[index - 1].x,
            stair.path_points[index].y - stair.path_points[index - 1].y
        );
    }
    if (total_path <= epsilon || stair.total_rise_meters <= epsilon) {
        return {};
    }
    const auto total_steps = std::max(1, stair.tread_count);
    auto steps_used = 0;
    auto current_rise = 0.0;
    for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
        const auto start = stair.path_points[index - 1];
        const auto end = stair.path_points[index];
        const auto run = std::hypot(end.x - start.x, end.y - start.y);
        if (run <= epsilon) continue;
        const auto remaining_segments = static_cast<int>(stair.path_points.size() - index - 1);
        const auto proportional_steps = static_cast<int>(std::lround(
            static_cast<double>(total_steps) * run / total_path
        ));
        const auto steps_left = total_steps - steps_used;
        const auto step_count = index + 1 == stair.path_points.size()
            ? std::max(1, steps_left)
            : std::max(1, std::min(proportional_steps, steps_left - remaining_segments));
        StairData flight = stair;
        flight.layout_kind = StairLayoutKind::Straight;
        flight.path_points.clear();
        flight.start = start;
        flight.direction = Point2{.x = end.x - start.x, .y = end.y - start.y};
        flight.total_run_meters = run;
        flight.total_rise_meters = stair.total_rise_meters * run / total_path;
        flight.tread_count = step_count;
        flight.riser_count = step_count;
        append_mesh_with_z_offset(mesh, build_straight_stair_mesh(flight), current_rise);
        current_rise += flight.total_rise_meters;
        steps_used += step_count;

        if (index + 1 < stair.path_points.size()) {
            const auto next = stair.path_points[index + 1];
            const auto landing_direction = Point2{.x = next.x - end.x, .y = next.y - end.y};
            append_adaptive_landing_prism(
                mesh,
                end,
                flight.direction,
                landing_direction,
                stair.width_meters,
                std::max(stair.landing_depth_meters, stair.width_meters),
                current_rise - 0.08,
                current_rise
            );
        }
    }

    if (stair.railing_enabled) {
        // Lightweight architectural railing: posts and segmented top rails
        // follow every flight, avoiding a second semantic object per post.
        current_rise = 0.0;
        for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
            const auto start = stair.path_points[index - 1];
            const auto end = stair.path_points[index];
            const auto run = std::hypot(end.x - start.x, end.y - start.y);
            if (run <= epsilon) continue;
            const auto direction = Point2{.x = (end.x - start.x) / run, .y = (end.y - start.y) / run};
            const auto normal = perpendicular_left(direction);
            const auto flight_rise = stair.total_rise_meters * run / total_path;
            const auto rail_offset = stair.width_meters / 2.0 + 0.06;
            const auto post_count = std::max(2, static_cast<int>(std::ceil(run / 1.5)) + 1);
            for (int post = 0; post < post_count; ++post) {
                const auto t = static_cast<double>(post) / static_cast<double>(post_count - 1);
                const auto position = Point2{
                    .x = start.x + (end.x - start.x) * t,
                    .y = start.y + (end.y - start.y) * t,
                };
                const auto z = current_rise + flight_rise * t;
                for (const auto side : {-1.0, 1.0}) {
                    append_oriented_box(
                        mesh,
                        add(position, scale(normal, rail_offset * side)),
                        direction,
                        0.06,
                        0.06,
                        z,
                        z + 0.92
                    );
                }
            }
            const auto rail_segments = std::max(1, static_cast<int>(std::ceil(run / 0.8)));
            for (int rail = 0; rail < rail_segments; ++rail) {
                const auto t0 = static_cast<double>(rail) / rail_segments;
                const auto t1 = static_cast<double>(rail + 1) / rail_segments;
                const auto mid = (t0 + t1) / 2.0;
                const auto position = Point2{
                    .x = start.x + (end.x - start.x) * mid,
                    .y = start.y + (end.y - start.y) * mid,
                };
                const auto z = current_rise + flight_rise * mid + 0.92;
                for (const auto side : {-1.0, 1.0}) {
                    append_oriented_box(mesh, add(position, scale(normal, rail_offset * side)), direction, run / rail_segments + 0.04, 0.07, z - 0.035, z + 0.035);
                }
            }
            current_rise += flight_rise;
        }
    }
    return mesh;
}

MeshBuffer build_layered_stair_mesh(
    const StairData& stair,
    const LayeredAssemblyData& assembly
) {
    const bool is_assembled = (assembly.name.find("Assembled") != std::string::npos ||
                               assembly.name.find("Timber") != std::string::npos ||
                               assembly.name.find("Yig'ma") != std::string::npos);
    if (is_assembled) {
        ElementId core_mat = 0;
        ElementId finish_mat = 0;
        for (const auto& layer : assembly.layers) {
            if (layer.function == WallLayerFunction::Core) {
                core_mat = layer.material_id;
            } else if (layer.function == WallLayerFunction::InteriorFinish || layer.function == WallLayerFunction::ExteriorFinish) {
                finish_mat = layer.material_id;
            }
        }
        if (core_mat == 0 && !assembly.layers.empty()) core_mat = assembly.layers.front().material_id;
        if (finish_mat == 0) finish_mat = core_mat;
        return build_assembled_stair_mesh(stair, core_mat, finish_mat);
    }
    // Stair layer thickness is a material build-up property; it must not be
    // interpreted as extra rise, which would duplicate the whole staircase
    // vertically. Keep one watertight stair solid and expose the assembly's
    // core material on its triangles. The semantic layer list remains
    // available to quantity/documentation consumers.
    auto mesh = build_stair_mesh(stair);
    if (mesh.indices.empty() || assembly.layers.empty()) {
        return mesh;
    }
    auto material_id = assembly.layers.front().material_id;
    if (assembly.core_start_layer >= 0 &&
        assembly.core_start_layer < static_cast<int>(assembly.layers.size())) {
        material_id = assembly.layers[static_cast<std::size_t>(assembly.core_start_layer)].material_id;
    }
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
    return mesh;
}


} // namespace detail

using namespace detail;

ElementId Document::create_stair(
    ElementId base_level_id,
    ElementId top_level_id,
    Point2 start,
    Point2 direction,
    double width_meters,
    double total_rise_meters,
    double total_run_meters,
    int riser_count,
    int tread_count,
    ElementId material_id,
    ElementId assembly_id
) {
    (void)require_level(base_level_id);
    if (top_level_id != 0) {
        (void)require_level(top_level_id);
    }
    if (top_level_id != 0 && top_level_id != base_level_id &&
        level_elevation(top_level_id) <= level_elevation(base_level_id) + epsilon) {
        throw std::invalid_argument("stair top level must be above base level");
    }
    if (width_meters <= 0.0 || total_rise_meters <= 0.0 || total_run_meters <= 0.0 || riser_count <= 0 || tread_count <= 0) {
        throw std::invalid_argument("stair dimensions and counts must be positive");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("stair material does not exist");
    }
    if (assembly_id != 0) {
        const auto* assembly = get_layered_assembly(assembly_id);
        if (assembly == nullptr || assembly->kind != LayeredAssemblyKind::Stair) {
            throw std::invalid_argument("stair assembly must exist and have Stair kind");
        }
    }
    const auto direction_length = std::hypot(direction.x, direction.y);
    if (direction_length <= epsilon) {
        throw std::invalid_argument("stair direction must be non-zero");
    }
    return create_stair_layout(
        base_level_id,
        top_level_id,
        {start, add(start, scale(direction, total_run_meters / direction_length))},
        width_meters,
        total_rise_meters,
        riser_count,
        tread_count,
        0.0,
        StairLayoutKind::Straight,
        false,
        material_id,
        assembly_id
    );
}

ElementId Document::create_stair_layout(
    ElementId base_level_id,
    ElementId top_level_id,
    std::vector<Point2> path_points,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    StairLayoutKind layout_kind,
    bool railing_enabled,
    ElementId material_id,
    ElementId assembly_id
) {
    (void)require_level(base_level_id);
    if (top_level_id != 0) {
        (void)require_level(top_level_id);
    }
    if (top_level_id != 0 && top_level_id != base_level_id &&
        level_elevation(top_level_id) <= level_elevation(base_level_id) + epsilon) {
        throw std::invalid_argument("stair top level must be above base level");
    }
    if (layout_kind != StairLayoutKind::Straight &&
        layout_kind != StairLayoutKind::LShape &&
        layout_kind != StairLayoutKind::UShape &&
        layout_kind != StairLayoutKind::CustomPath) {
        throw std::invalid_argument("stair layout kind is invalid");
    }
    const auto minimum_points = layout_kind == StairLayoutKind::Straight ? 2U :
        layout_kind == StairLayoutKind::LShape ? 3U :
        layout_kind == StairLayoutKind::UShape ? 4U : 2U;
    if (path_points.size() < minimum_points) {
        throw std::invalid_argument("stair path does not match its layout kind");
    }
    if (width_meters <= 0.0 || total_rise_meters <= 0.0 || riser_count <= 0 || tread_count <= 0 ||
        landing_depth_meters < 0.0) {
        throw std::invalid_argument("stair dimensions and counts must be positive");
    }
    double total_run_meters = 0.0;
    for (std::size_t index = 0; index < path_points.size(); ++index) {
        if (!std::isfinite(path_points[index].x) || !std::isfinite(path_points[index].y)) {
            throw std::invalid_argument("stair path points must be finite");
        }
        if (index > 0) {
            const auto segment = std::hypot(
                path_points[index].x - path_points[index - 1].x,
                path_points[index].y - path_points[index - 1].y
            );
            if (segment <= epsilon) {
                throw std::invalid_argument("stair path segments must be non-zero");
            }
            total_run_meters += segment;
        }
    }
    if (total_run_meters <= epsilon) {
        throw std::invalid_argument("stair path must have a positive run");
    }
    if (layout_kind == StairLayoutKind::Straight && path_points.size() != 2) {
        throw std::invalid_argument("straight stair must have exactly two path points");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("stair material does not exist");
    }
    if (assembly_id != 0) {
        const auto* assembly = get_layered_assembly(assembly_id);
        if (assembly == nullptr || assembly->kind != LayeredAssemblyKind::Stair) {
            throw std::invalid_argument("stair assembly must exist and have Stair kind");
        }
    }
    const auto direction = Point2{
        .x = path_points[1].x - path_points[0].x,
        .y = path_points[1].y - path_points[0].y,
    };
    const auto landing_count = static_cast<double>(path_points.size() - 2);
    const auto footprint_area = width_meters * total_run_meters +
        width_meters * landing_depth_meters * landing_count;
    const auto id = allocate_id();
    StairData stair{
        .base_level_id = base_level_id,
        .top_level_id = top_level_id,
        .start = path_points.front(),
        .direction = direction,
        .width_meters = width_meters,
        .total_rise_meters = total_rise_meters,
        .total_run_meters = total_run_meters,
        .riser_count = riser_count,
        .tread_count = tread_count,
        .material_id = material_id,
        .assembly_id = assembly_id,
        .generated_geometry_dirty = false,
        .mesh = {},
        .footprint_area_square_meters = footprint_area,
        .volume_cubic_meters = footprint_area * (total_rise_meters / 2.0),
        .layout_kind = layout_kind,
        .path_points = std::move(path_points),
        .landing_depth_meters = landing_depth_meters,
        .railing_enabled = railing_enabled,
    };
    stair.mesh = build_stair_mesh(stair);
    stair.envelope_geometry.dirty = false;
    stair.envelope_geometry.assembly_revision = cache_assembly_revision(
        assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id)
    );
    elements_.emplace_back(id, ElementKind::Stair, "Stair", stair);
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}

void Document::update_stair_layout(
    ElementId stair_id,
    std::vector<Point2> path_points,
    double width_meters,
    double landing_depth_meters,
    StairLayoutKind layout_kind,
    bool railing_enabled
) {
    auto* element = find_ptr(stair_id);
    auto* stair = element == nullptr ? nullptr : element->stair();
    if (stair == nullptr) {
        throw std::invalid_argument("stair does not exist");
    }
    if (width_meters <= 0.0 || !std::isfinite(width_meters) ||
        landing_depth_meters < 0.0 || !std::isfinite(landing_depth_meters)) {
        throw std::invalid_argument("stair width and landing must be finite and positive");
    }
    if (layout_kind != StairLayoutKind::Straight &&
        layout_kind != StairLayoutKind::LShape &&
        layout_kind != StairLayoutKind::UShape &&
        layout_kind != StairLayoutKind::CustomPath) {
        throw std::invalid_argument("stair layout kind is invalid");
    }

    // Old straight stairs did not persist a centerline. Reconstruct it from
    // the legacy start/direction/run fields so editing remains safe for v1/v2
    // files instead of silently replacing the stair with a zero-length path.
    if (path_points.empty() && layout_kind == StairLayoutKind::Straight) {
        const auto direction_length = std::hypot(stair->direction.x, stair->direction.y);
        if (direction_length > epsilon && stair->total_run_meters > epsilon) {
            path_points = {
                stair->start,
                add(stair->start, scale(stair->direction, stair->total_run_meters / direction_length)),
            };
        }
    }

    const auto minimum_points = layout_kind == StairLayoutKind::Straight ? 2U :
        layout_kind == StairLayoutKind::LShape ? 3U :
        layout_kind == StairLayoutKind::UShape ? 4U : 2U;
    if (path_points.size() < minimum_points ||
        (layout_kind == StairLayoutKind::Straight && path_points.size() != 2)) {
        throw std::invalid_argument("stair path does not match its layout kind");
    }
    double total_run_meters = 0.0;
    for (std::size_t index = 0; index < path_points.size(); ++index) {
        if (!std::isfinite(path_points[index].x) || !std::isfinite(path_points[index].y)) {
            throw std::invalid_argument("stair path points must be finite");
        }
        if (index > 0) {
            const auto segment = std::hypot(
                path_points[index].x - path_points[index - 1].x,
                path_points[index].y - path_points[index - 1].y
            );
            if (segment <= epsilon) {
                throw std::invalid_argument("stair path segments must be non-zero");
            }
            total_run_meters += segment;
        }
    }
    if (total_run_meters <= epsilon) {
        throw std::invalid_argument("stair path must have a positive run");
    }

    stair->start = path_points.front();
    stair->direction = Point2{
        .x = path_points[1].x - path_points[0].x,
        .y = path_points[1].y - path_points[0].y,
    };
    stair->width_meters = width_meters;
    stair->total_run_meters = total_run_meters;
    stair->footprint_area_square_meters = width_meters * total_run_meters +
        width_meters * landing_depth_meters * static_cast<double>(path_points.size() - 2);
    stair->volume_cubic_meters = stair->footprint_area_square_meters *
        (stair->total_rise_meters / 2.0);
    stair->layout_kind = layout_kind;
    stair->path_points = std::move(path_points);
    stair->landing_depth_meters = landing_depth_meters;
    stair->railing_enabled = railing_enabled;
    stair->generated_geometry_dirty = true;
    stair->envelope_geometry.dirty = true;
    stair->layered_geometry.dirty = true;
    element->touch();
    invalidate_dependency_graph_cache();
}


} // namespace tbe::core
