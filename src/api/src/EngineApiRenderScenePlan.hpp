#pragma once

#include "EngineApiRenderSceneObjects.hpp"

namespace tbe::api::detail {

inline std::string layer_profile(const std::vector<tbe::core::WallAssemblyLayer>& layers) {
    std::ostringstream profile;
    profile << std::setprecision(12);
    for (std::size_t index = 0; index < layers.size(); ++index) {
        if (index != 0) {
            profile << ';';
        }
        const auto& layer = layers[index];
        profile << layer.material_id << ':' << layer.thickness_meters;
    }
    return profile.str();
}

inline std::string wall_layer_profile(const Document& document, const tbe::core::WallData& wall) {
    if (wall.wall_type_id != 0) {
        const auto* wall_type = document.get_wall_type(wall.wall_type_id);
        if (wall_type != nullptr) return layer_profile(wall_type->layers);
    }
    // Compatibility fallback for a raw Document assembled by an older client.
    // Engine-owned projects normalize this path before a scene is built.
    if (wall.assembly_id != 0) {
        const auto* assembly = document.get_layered_assembly(wall.assembly_id);
        return assembly == nullptr ? std::string{} : layer_profile(assembly->layers);
    }
    return {};
}

inline std::string wall_centerline_points_string(const tbe::core::WallData& wall) {
    const auto points = wall_centerline_points(wall);
    std::ostringstream result;
    result << std::setprecision(12);
    for (std::size_t index = 0; index < points.size(); ++index) {
        if (index != 0) result << ';';
        result << points[index].x << ',' << points[index].y;
    }
    return result.str();
}

inline std::string polygon_points_string(const std::vector<Point2>& polygon) {
    std::ostringstream result;
    result << std::setprecision(12);
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        if (index != 0) result << ';';
        result << polygon[index].x << ',' << polygon[index].y;
    }
    return result.str();
}

// GeometryService has already resolved end-to-end mitres and T-junction
// trims by the time a render scene is built. Keep those final plan profile
// corners available to the tablet authoring layer so boundary snapping uses
// the same visible join geometry as the wall mesh.
inline std::string wall_profile_corners(const tbe::core::WallData& wall) {
    // Mesh generation, plan projection and feature-edge metadata must never
    // derive their own wall footprint.  In mixed curved/straight joins that
    // used to make one subsystem see the raw arc while another saw a mitered
    // cap, which produced both visible seams and unstable overlay depth.
    return polygon_points_string(
        tbe::core::GeometryService{}.build_wall_footprint(wall));
}

inline Vec3 wall_feature_point(
    const tbe::core::WallData& wall,
    double local_x,
    double local_y,
    double local_z,
    double base_elevation
) {
    const auto dx = wall.axis.end.x - wall.axis.start.x;
    const auto dy = wall.axis.end.y - wall.axis.start.y;
    const auto length = std::sqrt((dx * dx) + (dy * dy));
    if (length <= 1.0e-9) return {};
    const auto direction_x = dx / length;
    const auto direction_y = dy / length;
    const auto perpendicular_x = -direction_y;
    const auto perpendicular_y = direction_x;
    return Vec3{
        .x = wall.axis.start.x + (local_x * direction_x) + (local_y * perpendicular_x),
        .y = wall.axis.start.y + (local_x * direction_y) + (local_y * perpendicular_y),
        .z = base_elevation + local_z,
    };
}

inline std::vector<RenderSceneFeatureEdgeDTO> wall_feature_edges(
    const tbe::core::WallData& wall,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    const auto& profile = wall.geometry.profile;
    if (wall.arc.has_value()) {
        const auto centerline = wall_centerline_points(wall);
        const auto& arc = *wall.arc;
        const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
        const auto half_thickness = wall.thickness_meters / 2.0;
        const auto footprint = tbe::core::GeometryService{}.build_wall_footprint(wall);
        const auto has_footprint = footprint.size() >= 4 && footprint.size() % 2 == 0;
        const auto point_at = [&](double distance, double side, double z) {
            const auto fraction = path_length <= 1.0e-9
                ? 0.0
                : std::clamp(distance / path_length, 0.0, 1.0);
            const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
            const auto radial_x = std::cos(angle);
            const auto radial_y = std::sin(angle);
            return Vec3{
                .x = arc.center.x + (radial_x * (arc.radius_meters + side)),
                .y = arc.center.y + (radial_y * (arc.radius_meters + side)),
                .z = base_elevation + z,
            };
        };
        const auto footprint_point = [&](const Point2& point, double elevation) {
            return Vec3{.x = point.x, .y = point.y, .z = base_elevation + elevation};
        };
        if (has_footprint) {
            // v0.2.15 curved-wall shimmer guard: the curved wall body already
            // owns its smooth top/bottom
            // silhouette through the mesh. Do not export every tessellation
            // station as a 3D edge: those dozens of coplanar ribbons are not
            // architectural corners and shimmer when the mobile camera is
            // zoomed repeatedly. Keep only the four true end-cap edges here;
            // hosted opening contours are appended below and remain explicit.
            const auto boundary_count = footprint.size() / 2;
            const auto inner_index = [&](std::size_t boundary_index) {
                return footprint.size() - 1 - boundary_index;
            };
            for (const auto boundary_index : {std::size_t{0}, boundary_count - 1}) {
                const auto inside_index = inner_index(boundary_index);
                edges.push_back({
                    .start = footprint_point(footprint[boundary_index], 0.0),
                    .end = footprint_point(footprint[boundary_index], wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
                edges.push_back({
                    .start = footprint_point(footprint[inside_index], 0.0),
                    .end = footprint_point(footprint[inside_index], wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        } else if (centerline.size() >= 2) {
            // Invalid/legacy arc snapshots may not have a footprint. The
            // fallback still emits only the two end-cap pairs, never a line
            // for each sampled centerline chord.
            for (const auto distance : {0.0, path_length}) {
                edges.push_back({
                    .start = point_at(distance, -half_thickness, 0.0),
                    .end = point_at(distance, -half_thickness, wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
                edges.push_back({
                    .start = point_at(distance, half_thickness, 0.0),
                    .end = point_at(distance, half_thickness, wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        }
        for (const auto& opening : profile.openings) {
            for (const auto side : {-half_thickness, half_thickness}) {
                const auto lower_left = point_at(opening.x_min, side, opening.z_min);
                const auto lower_right = point_at(opening.x_max, side, opening.z_min);
                const auto upper_right = point_at(opening.x_max, side, opening.z_max);
                const auto upper_left = point_at(opening.x_min, side, opening.z_max);
                edges.push_back({.start = lower_left, .end = lower_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = lower_right, .end = upper_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = upper_right, .end = upper_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = upper_left, .end = lower_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            }
        }
        return edges;
    }
    if (profile.polygon.size() >= 2) {
        edges.reserve(profile.polygon.size() * 2 + profile.openings.size() * 8);
        constexpr double kBottomContourLiftMeters = 0.002;

        const auto dx = wall.axis.end.x - wall.axis.start.x;
        const auto dy = wall.axis.end.y - wall.axis.start.y;
        const auto length = std::sqrt((dx * dx) + (dy * dy));
        bool has_start_join = false;
        bool has_end_join = false;
        if (length > 1.0e-9) {
            const auto dir_x = dx / length;
            const auto dir_y = dy / length;
            for (const auto& join : wall.joins) {
                const auto local_x = (join.point.x - wall.axis.start.x) * dir_x +
                                     (join.point.y - wall.axis.start.y) * dir_y;
                if (std::abs(local_x) <= 0.05) {
                    has_start_join = true;
                } else if (std::abs(local_x - length) <= 0.05) {
                    has_end_join = true;
                }
            }
        }

        for (std::size_t index = 0; index < profile.polygon.size(); ++index) {
            const auto& first = profile.polygon[index];
            const auto& second = profile.polygon[(index + 1) % profile.polygon.size()];

            // In Revit-style clean joins, touching wall ends form a single continuous
            // solid. Do not emit horizontal cap seam edges across joined end interfaces
            // (index 1 is the end cap, index 3 is the start cap on 4-point profiles).
            const bool is_end_cap_seam = (profile.polygon.size() == 4 && index == 1 && has_end_join);
            const bool is_start_cap_seam = (profile.polygon.size() == 4 && index == 3 && has_start_join);
            const bool skip_horizontal_contour = (is_end_cap_seam || is_start_cap_seam);

            if (!skip_horizontal_contour) {
                edges.push_back(RenderSceneFeatureEdgeDTO{
                    .start = wall_feature_point(wall, first.x, first.y, wall.height_meters, base_elevation),
                    .end = wall_feature_point(wall, second.x, second.y, wall.height_meters, base_elevation),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
                // Keep the lower wall contour explicit as well. A tiny lift avoids
                // z-fighting with a coincident floor/ground surface while keeping
                // the line visually attached to the wall base in 3D.
                edges.push_back(RenderSceneFeatureEdgeDTO{
                    .start = wall_feature_point(wall, first.x, first.y, kBottomContourLiftMeters, base_elevation),
                    .end = wall_feature_point(wall, second.x, second.y, kBottomContourLiftMeters, base_elevation),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = wall_feature_point(wall, first.x, first.y, 0.0, base_elevation),
                .end = wall_feature_point(wall, first.x, first.y, wall.height_meters, base_elevation),
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
        }
    }
    for (const auto& opening : profile.openings) {
        for (const auto y : {opening.y_min, opening.y_max}) {
            const auto lower_left = wall_feature_point(wall, opening.x_min, y, opening.z_min, base_elevation);
            const auto lower_right = wall_feature_point(wall, opening.x_max, y, opening.z_min, base_elevation);
            const auto upper_right = wall_feature_point(wall, opening.x_max, y, opening.z_max, base_elevation);
            const auto upper_left = wall_feature_point(wall, opening.x_min, y, opening.z_max, base_elevation);
            edges.push_back({.start = lower_left, .end = lower_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = lower_right, .end = upper_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = upper_right, .end = upper_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = upper_left, .end = lower_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        }
    }
    return edges;
}

inline std::vector<RenderSceneFeatureEdgeDTO> roof_feature_edges(
    const tbe::core::RoofData& roof,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    constexpr double kRoofLiftMeters = 0.008;
    if (roof.boundary_polygon.size() >= 3) {
        const double thickness = roof.thickness_meters > 0.0 ? roof.thickness_meters : 0.20;
        edges.reserve(roof.boundary_polygon.size() * 3);
        for (std::size_t i = 0; i < roof.boundary_polygon.size(); ++i) {
            const auto& p1 = roof.boundary_polygon[i];
            const auto& p2 = roof.boundary_polygon[(i + 1) % roof.boundary_polygon.size()];
            // Upper perimeter contour
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .end = Vec3{.x = p2.x, .y = p2.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            // Lower perimeter contour
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + kRoofLiftMeters * 0.5},
                .end = Vec3{.x = p2.x, .y = p2.y, .z = base_elevation + kRoofLiftMeters * 0.5},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            // Vertical corners
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation},
                .end = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
        }
    }
    // Pitched/Gable roof sharp feature edges from mesh
    if (roof.roof_type != tbe::core::RoofType::Flat && !roof.mesh.indices.empty() && !roof.mesh.vertices.empty()) {
        struct MeshEdgeKey {
            std::size_t v0;
            std::size_t v1;
            bool operator==(const MeshEdgeKey& o) const { return v0 == o.v0 && v1 == o.v1; }
        };
        struct MeshEdgeHash {
            std::size_t operator()(const MeshEdgeKey& k) const {
                return (k.v0 * 73856093) ^ (k.v1 * 19349663);
            }
        };
        std::unordered_map<MeshEdgeKey, std::size_t, MeshEdgeHash> edge_counts;
        for (std::size_t i = 0; i + 2 < roof.mesh.indices.size(); i += 3) {
            std::size_t idx[3] = {
                roof.mesh.indices[i],
                roof.mesh.indices[i + 1],
                roof.mesh.indices[i + 2],
            };
            for (int e = 0; e < 3; ++e) {
                auto a = idx[e];
                auto b = idx[(e + 1) % 3];
                if (a > b) std::swap(a, b);
                edge_counts[{a, b}]++;
            }
        }
        for (const auto& [edge, count] : edge_counts) {
            if (count == 1 && edge.v0 < roof.mesh.vertices.size() && edge.v1 < roof.mesh.vertices.size()) {
                const auto& v0 = roof.mesh.vertices[edge.v0];
                const auto& v1 = roof.mesh.vertices[edge.v1];
                edges.push_back(RenderSceneFeatureEdgeDTO{
                    .start = Vec3{.x = v0.x, .y = v0.y, .z = base_elevation + v0.z + kRoofLiftMeters},
                    .end = Vec3{.x = v1.x, .y = v1.y, .z = base_elevation + v1.z + kRoofLiftMeters},
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        }
    }
    return edges;
}

inline std::vector<RenderSceneFeatureEdgeDTO> stair_feature_edges(
    const tbe::core::StairData& stair,
    const tbe::core::LayeredAssemblyData* assembly,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    if (stair.width_meters <= 0.0 || stair.total_run_meters <= 0.0 || stair.total_rise_meters <= 0.0) {
        return edges;
    }
    const bool is_assembled = assembly != nullptr && (
        assembly->name.find("Assembled") != std::string::npos ||
        assembly->name.find("Timber") != std::string::npos ||
        assembly->name.find("Yig'ma") != std::string::npos
    );

    const auto add_edge = [&](Vec3 p0, Vec3 p1) {
        edges.push_back(RenderSceneFeatureEdgeDTO{
            .start = p0,
            .end = p1,
            .role = RenderSceneFeatureEdgeRole::Silhouette,
        });
    };

    struct FlightSegment {
        Point2 start;
        Point2 end;
        double run;
        double rise;
        int step_count;
        double start_elev;
    };
    std::vector<FlightSegment> flights;

    struct LandingSegment {
        Point2 center;
        Point2 u_in;
        Point2 u_out;
        double elevation;
    };
    std::vector<LandingSegment> intermediate_landings;

    if (stair.layout_kind == tbe::core::StairLayoutKind::Straight || stair.path_points.size() < 3) {
        const auto dir_len = std::hypot(stair.direction.x, stair.direction.y);
        if (dir_len > 1e-9) {
            const auto unit = Point2{.x = stair.direction.x / dir_len, .y = stair.direction.y / dir_len};
            flights.push_back(FlightSegment{
                .start = stair.start,
                .end = Point2{
                    .x = stair.start.x + unit.x * stair.total_run_meters,
                    .y = stair.start.y + unit.y * stair.total_run_meters,
                },
                .run = stair.total_run_meters,
                .rise = stair.total_rise_meters,
                .step_count = std::max(1, stair.tread_count),
                .start_elev = base_elevation,
            });
        }
    } else {
        double total_path = 0.0;
        for (std::size_t i = 1; i < stair.path_points.size(); ++i) {
            total_path += std::hypot(
                stair.path_points[i].x - stair.path_points[i - 1].x,
                stair.path_points[i].y - stair.path_points[i - 1].y
            );
        }
        if (total_path > 1e-9) {
            const auto half_w = stair.width_meters / 2.0;
            const auto total_steps = std::max(1, stair.tread_count);
            int steps_used = 0;
            double current_rise = 0.0;
            for (std::size_t i = 1; i < stair.path_points.size(); ++i) {
                const auto s_orig = stair.path_points[i - 1];
                const auto e_orig = stair.path_points[i];
                const auto seg_len = std::hypot(e_orig.x - s_orig.x, e_orig.y - s_orig.y);
                if (seg_len <= 1e-9) continue;
                const auto u_x = (e_orig.x - s_orig.x) / seg_len;
                const auto u_y = (e_orig.y - s_orig.y) / seg_len;

                // Stop at intermediate landings so flights do not overlap
                const auto s = i == 1
                    ? s_orig
                    : Point2{.x = s_orig.x + u_x * half_w, .y = s_orig.y + u_y * half_w};
                const auto e = i + 1 == stair.path_points.size()
                    ? e_orig
                    : Point2{.x = e_orig.x - u_x * half_w, .y = e_orig.y - u_y * half_w};
                const auto run = std::hypot(e.x - s.x, e.y - s.y);
                if (run <= 1e-9) continue;

                const auto remaining = static_cast<int>(stair.path_points.size() - i - 1);
                const auto prop_steps = static_cast<int>(std::lround(static_cast<double>(total_steps) * seg_len / total_path));
                const auto steps_left = total_steps - steps_used;
                const auto step_count = i + 1 == stair.path_points.size()
                    ? std::max(1, steps_left)
                    : std::max(1, std::min(prop_steps, steps_left - remaining));
                const auto flight_rise = stair.total_rise_meters * seg_len / total_path;
                flights.push_back(FlightSegment{
                    .start = s,
                    .end = e,
                    .run = run,
                    .rise = flight_rise,
                    .step_count = step_count,
                    .start_elev = base_elevation + current_rise,
                });
                current_rise += flight_rise;
                steps_used += step_count;

                if (i + 1 < stair.path_points.size()) {
                    const auto next = stair.path_points[i + 1];
                    const auto next_len = std::hypot(next.x - e_orig.x, next.y - e_orig.y);
                    if (next_len > 1e-9) {
                        intermediate_landings.push_back(LandingSegment{
                            .center = e_orig,
                            .u_in = Point2{.x = u_x, .y = u_y},
                            .u_out = Point2{.x = (next.x - e_orig.x) / next_len, .y = (next.y - e_orig.y) / next_len},
                            .elevation = base_elevation + current_rise,
                        });
                    }
                }
            }
        }
    }

    const auto half_width = stair.width_meters / 2.0;
    const double stringer_thickness = 0.045;
    const double stringer_depth = 0.22;
    const double tread_thickness = 0.035;
    const double nosing = 0.025;

    for (const auto& flight : flights) {
        if (flight.run <= 1e-9 || flight.step_count <= 0) continue;
        const auto unit = Point2{
            .x = (flight.end.x - flight.start.x) / flight.run,
            .y = (flight.end.y - flight.start.y) / flight.run,
        };
        const auto normal_x = -unit.y;
        const auto normal_y = unit.x;
        const auto tread_run = flight.run / static_cast<double>(flight.step_count);
        const auto step_rise = flight.rise / static_cast<double>(flight.step_count);

        const auto point_at = [&](double run_offset, double across_offset, double z) {
            return Vec3{
                .x = flight.start.x + unit.x * run_offset + normal_x * across_offset,
                .y = flight.start.y + unit.y * run_offset + normal_y * across_offset,
                .z = z,
            };
        };

        if (is_assembled) {
            const auto inner_across = half_width - stringer_thickness;

            // Stringer sloped edges (top and bottom borders)
            for (const auto side : {-1.0, 1.0}) {
                const auto outer = side * half_width;
                const auto inner = side * inner_across;
                add_edge(point_at(0.0, outer, flight.start_elev),
                         point_at(flight.run, outer, flight.start_elev + flight.rise));
                add_edge(point_at(0.0, inner, flight.start_elev),
                         point_at(flight.run, inner, flight.start_elev + flight.rise));
                add_edge(point_at(0.0, outer, flight.start_elev - stringer_depth),
                         point_at(flight.run, outer, flight.start_elev + flight.rise - stringer_depth));
            }

            // Tread edges
            for (int step = 0; step < flight.step_count; ++step) {
                const auto r_start = tread_run * static_cast<double>(step) - (step > 0 ? nosing : 0.0);
                const auto r_end = tread_run * static_cast<double>(step + 1);
                const auto z_top = flight.start_elev + step_rise * static_cast<double>(step + 1);
                const auto z_bot = z_top - tread_thickness;

                // Front nosing top line (horizontal)
                add_edge(point_at(r_start, -inner_across, z_top), point_at(r_start, inner_across, z_top));
                // Front nosing bottom line
                add_edge(point_at(r_start, -inner_across, z_bot), point_at(r_start, inner_across, z_bot));
                // Back line
                add_edge(point_at(r_end, -inner_across, z_top), point_at(r_end, inner_across, z_top));
                // Left & right edges along tread run
                add_edge(point_at(r_start, -inner_across, z_top), point_at(r_end, -inner_across, z_top));
                add_edge(point_at(r_start, inner_across, z_top), point_at(r_end, inner_across, z_top));
            }
        } else {
            // Monolithic Concrete Stair
            // Sloped underside left and right borders
            add_edge(point_at(0.0, -half_width, flight.start_elev),
                     point_at(flight.run, -half_width, flight.start_elev + flight.rise));
            add_edge(point_at(0.0, half_width, flight.start_elev),
                     point_at(flight.run, half_width, flight.start_elev + flight.rise));

            for (int step = 0; step < flight.step_count; ++step) {
                const auto r_start = tread_run * static_cast<double>(step);
                const auto r_end = tread_run * static_cast<double>(step + 1);
                const auto z_step = flight.start_elev + step_rise * static_cast<double>(step + 1);
                const auto z_prev = flight.start_elev + step_rise * static_cast<double>(step);

                // Step nosing front line (horizontal across width)
                add_edge(point_at(r_start, -half_width, z_step), point_at(r_start, half_width, z_step));
                // Inner crease line (horizontal across width)
                if (step > 0) {
                    add_edge(point_at(r_start, -half_width, z_prev), point_at(r_start, half_width, z_prev));
                }
                // Left zigzag profile
                add_edge(point_at(r_start, -half_width, z_step), point_at(r_end, -half_width, z_step));
                if (step > 0) {
                    add_edge(point_at(r_start, -half_width, z_prev), point_at(r_start, -half_width, z_step));
                }
                // Right zigzag profile
                add_edge(point_at(r_start, half_width, z_step), point_at(r_end, half_width, z_step));
                if (step > 0) {
                    add_edge(point_at(r_start, half_width, z_prev), point_at(r_start, half_width, z_step));
                }
            }
        }

        // Railing feature edges
        if (stair.railing_enabled) {
            const auto rail_h = 0.90;
            for (const auto side : {-1.0, 1.0}) {
                const auto rail_across = side * (half_width - (is_assembled ? stringer_thickness / 2.0 : 0.0));
                add_edge(point_at(0.0, rail_across, flight.start_elev + rail_h),
                         point_at(flight.run, rail_across, flight.start_elev + flight.rise + rail_h));
                add_edge(point_at(0.0, rail_across, flight.start_elev),
                         point_at(0.0, rail_across, flight.start_elev + rail_h));
                add_edge(point_at(flight.run, rail_across, flight.start_elev + flight.rise),
                         point_at(flight.run, rail_across, flight.start_elev + flight.rise + rail_h));
            }
        }
    }

    // Intermediate landing perimeter borders
    for (const auto& landing : intermediate_landings) {
        const auto n_in_x = -landing.u_in.y;
        const auto n_in_y = landing.u_in.x;
        const auto cross = landing.u_in.x * landing.u_out.y - landing.u_in.y * landing.u_out.x;
        const auto turns_left = cross > 0.0;
        const auto width = half_width * 2.0;

        Point2 p_inner, p1, p_outer, p2;
        if (!turns_left) {
            p_inner = Point2{
                .x = landing.center.x - landing.u_in.x * half_width - n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width - n_in_y * half_width,
            };
            p1 = Point2{
                .x = landing.center.x - landing.u_in.x * half_width + n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width + n_in_y * half_width,
            };
            p_outer = Point2{
                .x = p1.x + landing.u_in.x * width,
                .y = p1.y + landing.u_in.y * width,
            };
            p2 = Point2{
                .x = landing.center.x + landing.u_out.x * half_width + (-landing.u_out.y) * half_width,
                .y = landing.center.y + landing.u_out.y * half_width + landing.u_out.x * half_width,
            };
        } else {
            p_inner = Point2{
                .x = landing.center.x - landing.u_in.x * half_width + n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width + n_in_y * half_width,
            };
            p1 = Point2{
                .x = landing.center.x - landing.u_in.x * half_width - n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width - n_in_y * half_width,
            };
            p_outer = Point2{
                .x = p1.x + landing.u_in.x * width,
                .y = p1.y + landing.u_in.y * width,
            };
            p2 = Point2{
                .x = landing.center.x + landing.u_out.x * half_width - (-landing.u_out.y) * half_width,
                .y = landing.center.y + landing.u_out.y * half_width - landing.u_out.x * half_width,
            };
        }

        const auto z = landing.elevation;
        const auto z_bot = z - 0.15;
        const std::array<Point2, 4> pts{p_inner, p1, p_outer, p2};
        for (std::size_t k = 0; k < 4; ++k) {
            const auto& pt_a = pts[k];
            const auto& pt_b = pts[(k + 1) % 4];
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z}, Vec3{.x = pt_b.x, .y = pt_b.y, .z = z});
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z_bot}, Vec3{.x = pt_b.x, .y = pt_b.y, .z = z_bot});
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z_bot}, Vec3{.x = pt_a.x, .y = pt_a.y, .z = z});
        }
    }

    return edges;
}

inline std::string wall_type_category_name(tbe::core::WallTypeCategory category) {
    switch (category) {
    case tbe::core::WallTypeCategory::Interior: return "Interior";
    case tbe::core::WallTypeCategory::Exterior: return "Exterior";
    case tbe::core::WallTypeCategory::Generic: return "Generic";
    }
    return "Generic";
}


} // namespace tbe::api::detail
