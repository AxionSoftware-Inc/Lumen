#pragma once

#include "IfcImportPipelineV2Step.hpp"

namespace tbe::core {

inline void append_mesh_transformed(const MeshBuffer& source, const Transform3& transform, double unit_scale, MeshBuffer& output) {
    if (source.vertices.empty() || source.indices.empty()) return;
    const auto base = static_cast<std::uint32_t>(output.vertices.size());
    output.vertices.reserve(output.vertices.size() + source.vertices.size());
    for (const auto& p : source.vertices) output.vertices.push_back(scale(transform_point(transform, p), unit_scale));
    output.indices.reserve(output.indices.size() + source.indices.size());
    for (const auto index : source.indices) output.indices.push_back(base + index);
}

inline void append_polygon(const std::vector<Point3>& polygon, const Transform3& transform, double unit_scale, MeshBuffer& output, bool reverse = false) {
    if (polygon.size() < 3) return;
    const auto base = static_cast<std::uint32_t>(output.vertices.size());
    for (const auto& p : polygon) output.vertices.push_back(scale(transform_point(transform, p), unit_scale));
    for (std::size_t i = 1; i + 1 < polygon.size(); ++i) {
        if (!reverse) output.indices.insert(output.indices.end(), {base, base + static_cast<std::uint32_t>(i), base + static_cast<std::uint32_t>(i + 1)});
        else output.indices.insert(output.indices.end(), {base, base + static_cast<std::uint32_t>(i + 1), base + static_cast<std::uint32_t>(i)});
    }
}

inline void append_indexed_faces(const std::vector<Point3>& points, const std::vector<std::vector<int>>& faces, const Transform3& transform, double unit_scale, MeshBuffer& output) {
    if (points.empty() || faces.empty()) return;
    std::vector<int> remapped(points.size(), -1);
    auto get_or_add = [&](int pt_idx) -> std::uint32_t {
        if (remapped[static_cast<std::size_t>(pt_idx)] != -1) {
            return static_cast<std::uint32_t>(remapped[static_cast<std::size_t>(pt_idx)]);
        }
        const auto new_idx = static_cast<std::uint32_t>(output.vertices.size());
        output.vertices.push_back(scale(transform_point(transform, points[static_cast<std::size_t>(pt_idx)]), unit_scale));
        remapped[static_cast<std::size_t>(pt_idx)] = static_cast<int>(new_idx);
        return new_idx;
    };
    for (const auto& face : faces) {
        if (face.size() < 3) continue;
        const auto first = face.front() - 1;
        if (first < 0 || static_cast<std::size_t>(first) >= points.size()) continue;
        for (std::size_t i = 1; i + 1 < face.size(); ++i) {
            const auto b = face[i] - 1;
            const auto c = face[i + 1] - 1;
            if (b < 0 || c < 0 || static_cast<std::size_t>(b) >= points.size() || static_cast<std::size_t>(c) >= points.size()) continue;
            const auto idx_a = get_or_add(first);
            const auto idx_b = get_or_add(b);
            const auto idx_c = get_or_add(c);
            output.indices.insert(output.indices.end(), {idx_a, idx_b, idx_c});
        }
    }
}

inline std::vector<Point3> curve_points(int curve_id, const EntityIndex& entities) {
    const auto found = entities.find(curve_id);
    if (found == entities.end() || found->second.arguments.empty()) return {};
    const auto& curve = found->second;
    std::vector<Point3> result;
    if (curve.type == "IFCPOLYLINE") {
        for (const auto id : references_in(curve.arguments[0])) {
            if (const auto p = cartesian_point(id, entities); p.has_value()) result.push_back(*p);
        }
    } else if (curve.type == "IFCINDEXEDPOLYCURVE") {
        const auto refs = references_in(curve.arguments[0]);
        if (!refs.empty()) result = point_list(refs.front(), entities);
    } else if (curve.type == "IFCCOMPOSITECURVE") {
        for (const auto seg_id : references_in(curve.arguments[0])) {
            const auto seg = entities.find(seg_id);
            if (seg == entities.end() || seg->second.arguments.size() < 3) continue;
            if (const auto parent_ref = step_reference(seg->second.arguments[2]); parent_ref.has_value()) {
                auto pts = curve_points(*parent_ref, entities);
                if (seg->second.arguments[1].find(".F.") != std::string::npos) {
                    std::reverse(pts.begin(), pts.end());
                }
                for (const auto& pt : pts) {
                    if (result.empty() || std::hypot(result.back().x - pt.x, result.back().y - pt.y, result.back().z - pt.z) > 1.0e-5) {
                        result.push_back(pt);
                    }
                }
            }
        }
    } else if (curve.type == "IFCTRIMMEDCURVE") {
        if (curve.arguments.size() >= 3) {
            Point3 p1{}, p2{};
            bool has_p1 = false, has_p2 = false;
            for (const auto r : references_in(curve.arguments[1])) {
                if (const auto pt = cartesian_point(r, entities); pt.has_value()) { p1 = *pt; has_p1 = true; break; }
            }
            for (const auto r : references_in(curve.arguments[2])) {
                if (const auto pt = cartesian_point(r, entities); pt.has_value()) { p2 = *pt; has_p2 = true; break; }
            }
            if (const auto basis_ref = step_reference(curve.arguments[0]); basis_ref.has_value()) {
                const auto basis = entities.find(*basis_ref);
                if (basis != entities.end() && basis->second.type == "IFCCIRCLE" && basis->second.arguments.size() >= 2) {
                    Transform3 circle_t{};
                    PlacementCache local_cache;
                    if (const auto pos_ref = step_reference(basis->second.arguments[0]); pos_ref.has_value()) {
                        std::unordered_set<int> guard;
                        circle_t = placement_transform(*pos_ref, entities, local_cache, guard);
                    }
                    const double radius = step_number(basis->second.arguments[1]).value_or(1.0);
                    if (has_p1 && has_p2) {
                        const auto inv_t = inverse(circle_t).value_or(Transform3{});
                        const auto lp1 = transform_point(inv_t, p1);
                        const auto lp2 = transform_point(inv_t, p2);
                        double a1 = std::atan2(lp1.y, lp1.x);
                        double a2 = std::atan2(lp2.y, lp2.x);
                        bool same_sense = curve.arguments.size() <= 3 || curve.arguments[3].find(".F.") == std::string::npos;
                        if (same_sense && a2 <= a1) a2 += 2.0 * 3.14159265358979323846;
                        if (!same_sense && a1 <= a2) a1 += 2.0 * 3.14159265358979323846;
                        constexpr int segs = 16;
                        for (int i = 0; i <= segs; ++i) {
                            double t = static_cast<double>(i) / segs;
                            double angle = a1 + (a2 - a1) * t;
                            result.push_back(transform_point(circle_t, {radius * std::cos(angle), radius * std::sin(angle), 0.0}));
                        }
                    } else {
                        constexpr int segs = 24;
                        for (int i = 0; i < segs; ++i) {
                            double angle = 2.0 * 3.14159265358979323846 * i / segs;
                            result.push_back(transform_point(circle_t, {radius * std::cos(angle), radius * std::sin(angle), 0.0}));
                        }
                    }
                } else if (has_p1 && has_p2) {
                    result.push_back(p1);
                    result.push_back(p2);
                }
            } else if (has_p1 && has_p2) {
                result.push_back(p1);
                result.push_back(p2);
            }
        }
    } else if (curve.type == "IFCCIRCLE") {
        Transform3 circle_t{};
        PlacementCache local_cache;
        if (const auto pos_ref = step_reference(curve.arguments[0]); pos_ref.has_value()) {
            std::unordered_set<int> guard;
            circle_t = placement_transform(*pos_ref, entities, local_cache, guard);
        }
        const double radius = curve.arguments.size() > 1 ? step_number(curve.arguments[1]).value_or(1.0) : 1.0;
        constexpr int segs = 24;
        for (int i = 0; i < segs; ++i) {
            double angle = 2.0 * 3.14159265358979323846 * i / segs;
            result.push_back(transform_point(circle_t, {radius * std::cos(angle), radius * std::sin(angle), 0.0}));
        }
    }
    if (result.size() > 1 && dot(subtract(result.front(), result.back()), subtract(result.front(), result.back())) <= 1.0e-12) result.pop_back();
    return result;
}

inline void append_box(const Point3& min_pt, const Point3& max_pt, const Transform3& transform, double unit_scale, MeshBuffer& mesh) {
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    std::array<Point3, 8> pts = {{
        {min_pt.x, min_pt.y, min_pt.z},
        {max_pt.x, min_pt.y, min_pt.z},
        {max_pt.x, max_pt.y, min_pt.z},
        {min_pt.x, max_pt.y, min_pt.z},
        {min_pt.x, min_pt.y, max_pt.z},
        {max_pt.x, min_pt.y, max_pt.z},
        {max_pt.x, max_pt.y, max_pt.z},
        {min_pt.x, max_pt.y, max_pt.z},
    }};
    for (const auto& p : pts) {
        mesh.vertices.push_back(scale(transform_point(transform, p), unit_scale));
    }
    const std::uint32_t indices[] = {
        // bottom (-Z)
        base + 0, base + 2, base + 1, base + 0, base + 3, base + 2,
        // top (+Z)
        base + 4, base + 5, base + 6, base + 4, base + 6, base + 7,
        // front (-Y)
        base + 0, base + 1, base + 5, base + 0, base + 5, base + 4,
        // back (+Y)
        base + 2, base + 3, base + 7, base + 2, base + 7, base + 6,
        // left (-X)
        base + 3, base + 0, base + 4, base + 3, base + 4, base + 7,
        // right (+X)
        base + 1, base + 2, base + 6, base + 1, base + 6, base + 5,
    };
    mesh.indices.insert(mesh.indices.end(), std::begin(indices), std::end(indices));
}

inline void append_cylinder(double radius, double height, const Transform3& transform, double unit_scale, MeshBuffer& mesh, int segments = 16) {
    if (radius <= 0.0 || height <= 0.0) return;
    const auto base = static_cast<std::uint32_t>(mesh.vertices.size());
    for (int i = 0; i < segments; ++i) {
        const auto angle = 2.0 * 3.14159265358979323846 * static_cast<double>(i) / segments;
        mesh.vertices.push_back(scale(transform_point(transform, {radius * std::cos(angle), radius * std::sin(angle), 0.0}), unit_scale));
    }
    for (int i = 0; i < segments; ++i) {
        const auto angle = 2.0 * 3.14159265358979323846 * static_cast<double>(i) / segments;
        mesh.vertices.push_back(scale(transform_point(transform, {radius * std::cos(angle), radius * std::sin(angle), height}), unit_scale));
    }
    const auto seg = static_cast<std::uint32_t>(segments);
    for (std::uint32_t i = 1; i + 1 < seg; ++i) {
        mesh.indices.insert(mesh.indices.end(), {base, base + i + 1, base + i});
        mesh.indices.insert(mesh.indices.end(), {base + seg, base + seg + i, base + seg + i + 1});
    }
    for (std::uint32_t i = 0; i < seg; ++i) {
        const auto next = (i + 1) % seg;
        mesh.indices.insert(mesh.indices.end(), {
            base + i, base + next, base + seg + next,
            base + i, base + seg + next, base + seg + i,
        });
    }
}

inline std::vector<Point3> profile_polygon(int profile_id, const EntityIndex& entities, PlacementCache& placement_cache, bool& exact) {
    const auto found = entities.find(profile_id);
    if (found == entities.end()) return {};
    const auto& profile = found->second;
    std::vector<Point3> polygon;
    if (profile.type == "IFCRECTANGLEPROFILEDEF" && profile.arguments.size() > 3) {
        const auto x = step_number(profile.arguments[2]).value_or(0.0) * 0.5;
        const auto y = step_number(profile.arguments[3]).value_or(0.0) * 0.5;
        polygon = {{-x, -y, 0.0}, {x, -y, 0.0}, {x, y, 0.0}, {-x, y, 0.0}};
    } else if (profile.type == "IFCROUNDEDRECTANGLEPROFILEDEF" && profile.arguments.size() > 3) {
        const auto x = step_number(profile.arguments[2]).value_or(0.0) * 0.5;
        const auto y = step_number(profile.arguments[3]).value_or(0.0) * 0.5;
        polygon = {{-x, -y, 0.0}, {x, -y, 0.0}, {x, y, 0.0}, {-x, y, 0.0}};
    } else if (profile.type == "IFCCIRCLEPROFILEDEF" && profile.arguments.size() > 2) {
        const auto radius = step_number(profile.arguments[2]).value_or(0.0);
        constexpr int segments = 32;
        for (int i = 0; i < segments; ++i) {
            const auto angle = 2.0 * 3.14159265358979323846 * static_cast<double>(i) / static_cast<double>(segments);
            polygon.push_back({radius * std::cos(angle), radius * std::sin(angle), 0.0});
        }
    } else if (profile.type == "IFCCIRCLEHOLEPROFILEDEF" && profile.arguments.size() > 2) {
        const auto radius = step_number(profile.arguments[2]).value_or(0.0);
        constexpr int segments = 32;
        for (int i = 0; i < segments; ++i) {
            const auto angle = 2.0 * 3.14159265358979323846 * static_cast<double>(i) / static_cast<double>(segments);
            polygon.push_back({radius * std::cos(angle), radius * std::sin(angle), 0.0});
        }
        exact = false;
    } else if (profile.type == "IFCISHAPEPROFILEDEF" && profile.arguments.size() > 5) {
        const auto overall_w = step_number(profile.arguments[2]).value_or(0.0);
        const auto overall_d = step_number(profile.arguments[3]).value_or(0.0);
        const auto web_t = step_number(profile.arguments[4]).value_or(0.0);
        const auto flange_t = step_number(profile.arguments[5]).value_or(0.0);
        const auto w2 = overall_w * 0.5;
        const auto d2 = overall_d * 0.5;
        const auto tw2 = web_t * 0.5;
        polygon = {
            {-w2, d2, 0.0}, {w2, d2, 0.0}, {w2, d2 - flange_t, 0.0}, {tw2, d2 - flange_t, 0.0},
            {tw2, -d2 + flange_t, 0.0}, {w2, -d2 + flange_t, 0.0}, {w2, -d2, 0.0}, {-w2, -d2, 0.0},
            {-w2, -d2 + flange_t, 0.0}, {-tw2, -d2 + flange_t, 0.0}, {-tw2, d2 - flange_t, 0.0}, {-w2, d2 - flange_t, 0.0}
        };
    } else if (profile.type == "IFCLSHAPEPROFILEDEF" && profile.arguments.size() > 4) {
        const auto depth = step_number(profile.arguments[2]).value_or(0.0);
        const auto width = step_number(profile.arguments[3]).value_or(depth);
        const auto thickness = step_number(profile.arguments[4]).value_or(0.0);
        polygon = {
            {0.0, 0.0, 0.0}, {width, 0.0, 0.0}, {width, thickness, 0.0},
            {thickness, thickness, 0.0}, {thickness, depth, 0.0}, {0.0, depth, 0.0}
        };
    } else if (profile.type == "IFCTSHAPEPROFILEDEF" && profile.arguments.size() > 5) {
        const auto depth = step_number(profile.arguments[2]).value_or(0.0);
        const auto flange_w = step_number(profile.arguments[3]).value_or(0.0);
        const auto web_t = step_number(profile.arguments[4]).value_or(0.0);
        const auto flange_t = step_number(profile.arguments[5]).value_or(0.0);
        const auto fw2 = flange_w * 0.5;
        const auto wt2 = web_t * 0.5;
        polygon = {
            {-fw2, depth, 0.0}, {fw2, depth, 0.0}, {fw2, depth - flange_t, 0.0}, {wt2, depth - flange_t, 0.0},
            {wt2, 0.0, 0.0}, {-wt2, 0.0, 0.0}, {-wt2, depth - flange_t, 0.0}, {-fw2, depth - flange_t, 0.0}
        };
    } else if (profile.type == "IFCUSHAPEPROFILEDEF" && profile.arguments.size() > 5) {
        const auto depth = step_number(profile.arguments[2]).value_or(0.0);
        const auto flange_w = step_number(profile.arguments[3]).value_or(0.0);
        const auto web_t = step_number(profile.arguments[4]).value_or(0.0);
        const auto flange_t = step_number(profile.arguments[5]).value_or(0.0);
        polygon = {
            {0.0, 0.0, 0.0}, {flange_w, 0.0, 0.0}, {flange_w, flange_t, 0.0},
            {web_t, flange_t, 0.0}, {web_t, depth - flange_t, 0.0}, {flange_w, depth - flange_t, 0.0},
            {flange_w, depth, 0.0}, {0.0, depth, 0.0}
        };
    } else if (profile.type == "IFCCSHAPEPROFILEDEF" && profile.arguments.size() > 5) {
        const auto depth = step_number(profile.arguments[2]).value_or(0.0);
        const auto width = step_number(profile.arguments[3]).value_or(0.0);
        const auto wall_t = step_number(profile.arguments[4]).value_or(0.0);
        const auto girth = step_number(profile.arguments[5]).value_or(0.0);
        polygon = {
            {0.0, 0.0, 0.0}, {width, 0.0, 0.0}, {width, girth, 0.0}, {width - wall_t, girth, 0.0},
            {width - wall_t, wall_t, 0.0}, {wall_t, wall_t, 0.0}, {wall_t, depth - wall_t, 0.0},
            {width - wall_t, depth - wall_t, 0.0}, {width - wall_t, depth - girth, 0.0},
            {width, depth - girth, 0.0}, {width, depth, 0.0}, {0.0, depth, 0.0}
        };
    } else if (profile.type == "IFCTRAPEZIUMPROFILEDEF" && profile.arguments.size() > 4) {
        const auto bottom_x = step_number(profile.arguments[2]).value_or(0.0) * 0.5;
        const auto top_x = step_number(profile.arguments[3]).value_or(0.0) * 0.5;
        const auto y = step_number(profile.arguments[4]).value_or(0.0) * 0.5;
        polygon = {{-bottom_x, -y, 0.0}, {bottom_x, -y, 0.0}, {top_x, y, 0.0}, {-top_x, y, 0.0}};
    } else if (profile.type == "IFCDERIVEDPROFILEDEF" && profile.arguments.size() > 2) {
        if (const auto parent_id = step_reference(profile.arguments[0]); parent_id.has_value()) {
            polygon = profile_polygon(*parent_id, entities, placement_cache, exact);
        }
    } else if ((profile.type == "IFCARBITRARYCLOSEDPROFILEDEF" || profile.type == "IFCARBITRARYPROFILEDEFWITHVOIDS") && profile.arguments.size() > 2) {
        const auto refs = references_in(profile.arguments[2]);
        if (!refs.empty()) polygon = curve_points(refs.front(), entities);
        if (profile.type == "IFCARBITRARYPROFILEDEFWITHVOIDS") exact = false;
    }
    if (polygon.empty()) return polygon;
    if (profile.arguments.size() > 1) {
        if (const auto position_id = step_reference(profile.arguments[1]); position_id.has_value()) {
            std::unordered_set<int> guard;
            const auto t = placement_transform(*position_id, entities, placement_cache, guard);
            for (auto& p : polygon) p = transform_point(t, p);
        }
    }
    return polygon;
}

inline void append_extruded_area_solid(const StepEntity& solid, const EntityIndex& entities, const Transform3& parent, double unit_scale, RecoveredMesh& output) {
    if (solid.arguments.size() < 4) return;
    const auto profile_refs = references_in(solid.arguments[0]);
    if (profile_refs.empty()) return;
    PlacementCache local_cache;
    bool profile_exact = true;
    auto polygon = profile_polygon(profile_refs.front(), entities, local_cache, profile_exact);
    if (polygon.size() < 3) return;
    auto solid_transform = Transform3{};
    if (const auto position = step_reference(solid.arguments[1]); position.has_value()) {
        std::unordered_set<int> guard;
        solid_transform = placement_transform(*position, entities, local_cache, guard);
    }
    const auto transform = compose(parent, solid_transform);
    const auto direction_refs = references_in(solid.arguments[2]);
    auto sweep = direction_refs.empty() ? Point3{0.0, 0.0, 1.0} : direction(direction_refs.front(), entities).value_or(Point3{0.0, 0.0, 1.0});
    sweep = normalize(sweep, {0.0, 0.0, 1.0});
    const auto depth = step_number(solid.arguments[3]).value_or(0.0);
    if (depth <= 0.0) return;
    const auto base = static_cast<std::uint32_t>(output.mesh.vertices.size());
    for (const auto& p : polygon) output.mesh.vertices.push_back(scale(transform_point(transform, p), unit_scale));
    for (const auto& p : polygon) output.mesh.vertices.push_back(scale(transform_point(transform, add(p, scale(sweep, depth))), unit_scale));
    const auto count = static_cast<std::uint32_t>(polygon.size());
    for (std::uint32_t i = 1; i + 1 < count; ++i) {
        output.mesh.indices.insert(output.mesh.indices.end(), {base, base + i + 1, base + i});
        output.mesh.indices.insert(output.mesh.indices.end(), {base + count, base + count + i, base + count + i + 1});
    }
    for (std::uint32_t i = 0; i < count; ++i) {
        const auto next = (i + 1) % count;
        output.mesh.indices.insert(output.mesh.indices.end(), {
            base + i, base + next, base + count + next,
            base + i, base + count + next, base + count + i,
        });
    }
    if (!profile_exact) {
        output.exact = false;
        output.stage = "extruded-profile-with-voids";
    } else if (output.stage == "source-mesh") {
        output.stage = "extruded-area-solid";
    }
}

inline void append_geometry_item(
    int id,
    const EntityIndex& entities,
    const Transform3& transform,
    double unit_scale,
    RecoveredMesh& output,
    PlacementCache& placement_cache,
    MappingCache& mapping_cache,
    std::unordered_set<int>& guard
);

inline void append_representation(
    int id,
    const EntityIndex& entities,
    const Transform3& transform,
    double unit_scale,
    RecoveredMesh& output,
    PlacementCache& placement_cache,
    MappingCache& mapping_cache,
    std::unordered_set<int>& guard
) {
    const auto found = entities.find(id);
    if (found == entities.end() || found->second.arguments.size() <= 3) return;
    for (const auto item_id : references_in(found->second.arguments[3])) {
        append_geometry_item(item_id, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
    }
}

inline void append_geometry_item(
    int id,
    const EntityIndex& entities,
    const Transform3& transform,
    double unit_scale,
    RecoveredMesh& output,
    PlacementCache& placement_cache,
    MappingCache& mapping_cache,
    std::unordered_set<int>& guard
) {
    if (!guard.insert(id).second) return;
    const auto found = entities.find(id);
    if (found == entities.end()) { guard.erase(id); return; }
    const auto& entity = found->second;

    if (entity.type == "IFCTRIANGULATEDFACESET" && entity.arguments.size() > 3) {
        const auto refs = references_in(entity.arguments[0]);
        if (!refs.empty()) append_indexed_faces(point_list(refs.front(), entities), nested_integer_tuples(entity.arguments[3]), transform, unit_scale, output.mesh);
        if (output.stage == "source-mesh") output.stage = "triangulated-face-set";
    } else if (entity.type == "IFCPOLYGONALFACESET" && entity.arguments.size() > 2) {
        const auto refs = references_in(entity.arguments[0]);
        std::vector<std::vector<int>> faces;
        for (const auto face_id : references_in(entity.arguments[2])) {
            const auto face = entities.find(face_id);
            if (face == entities.end() || face->second.arguments.empty()) continue;
            if (face->second.type == "IFCINDEXEDPOLYGONALFACE" || face->second.type == "IFCINDEXEDPOLYGONALFACEWITHVOIDS") {
                auto indices = integer_list(face->second.arguments[0]);
                if (indices.size() >= 3) faces.push_back(std::move(indices));
                if (face->second.type == "IFCINDEXEDPOLYGONALFACEWITHVOIDS") {
                    output.exact = false;
                    output.stage = "polygonal-face-set-with-voids";
                }
            }
        }
        if (!refs.empty()) append_indexed_faces(point_list(refs.front(), entities), faces, transform, unit_scale, output.mesh);
        if (output.stage == "source-mesh") output.stage = "polygonal-face-set";
    } else if (entity.type == "IFCEXTRUDEDAREASOLID") {
        append_extruded_area_solid(entity, entities, transform, unit_scale, output);
    } else if (entity.type == "IFCFACETEDBREP" || entity.type == "IFCMANIFOLDSOLIDBREP" || entity.type == "IFCADVANCEDBREP" || entity.type == "IFCBREPWITHVOIDS") {
        if (entity.type == "IFCADVANCEDBREP") {
            output.exact = false;
            output.stage = "advanced-brep-boundary";
        } else if (entity.type == "IFCBREPWITHVOIDS") {
            output.stage = "brep-with-voids";
        } else if (output.stage == "source-mesh") output.stage = "faceted-brep";
        if (!entity.arguments.empty()) {
            for (const auto child : references_in(entity.arguments[0])) append_geometry_item(child, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
        }
    } else if (entity.type == "IFCCLOSEDSHELL" || entity.type == "IFCOPENSHELL" || entity.type == "IFCCONNECTEDFACESET" || entity.type == "IFCSHELLBASEDSURFACEMODEL" || entity.type == "IFCFACEBASEDSURFACEMODEL") {
        for (const auto& argument : entity.arguments) {
            for (const auto child : references_in(argument)) append_geometry_item(child, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
        }
    } else if (entity.type == "IFCFACE" || entity.type == "IFCADVANCEDFACE") {
        if (entity.type == "IFCADVANCEDFACE") { output.exact = false; output.stage = "advanced-face-boundary"; }
        if (!entity.arguments.empty()) {
            bool emitted = false;
            for (const auto bound_id : references_in(entity.arguments[0])) {
                const auto bound = entities.find(bound_id);
                if (bound == entities.end() || bound->second.arguments.empty()) continue;
                if (bound->second.type != "IFCFACEOUTERBOUND" && bound->second.type != "IFCFACEBOUND") continue;
                if (bound->second.type == "IFCFACEBOUND" && emitted) {
                    output.exact = false;
                    output.stage = "brep-face-with-inner-bound";
                    continue;
                }
                const auto loop_ref = step_reference(bound->second.arguments[0]);
                if (!loop_ref.has_value()) continue;
                const auto loop = entities.find(*loop_ref);
                if (loop == entities.end() || loop->second.type != "IFCPOLYLOOP" || loop->second.arguments.empty()) continue;
                std::vector<Point3> polygon;
                for (const auto point_id : references_in(loop->second.arguments[0])) {
                    if (const auto p = cartesian_point(point_id, entities); p.has_value()) polygon.push_back(*p);
                }
                const bool reverse = bound->second.arguments.size() > 1 && bound->second.arguments[1].find(".F.") != std::string::npos;
                if (polygon.size() >= 3) { append_polygon(polygon, transform, unit_scale, output.mesh, reverse); emitted = true; }
            }
        }
    } else if (entity.type == "IFCMAPPEDITEM" && !entity.arguments.empty()) {
        const auto map_refs = references_in(entity.arguments[0]);
        if (!map_refs.empty()) {
            const auto map_id = map_refs.front();
            const auto map = entities.find(map_id);
            if (map != entities.end() && map->second.type == "IFCREPRESENTATIONMAP" && map->second.arguments.size() > 1) {
                RecoveredMesh local;
                if (const auto cached = mapping_cache.find(map_id); cached != mapping_cache.end()) {
                    local = cached->second;
                } else {
                    const auto representation_refs = references_in(map->second.arguments[1]);
                    if (!representation_refs.empty()) {
                        std::unordered_set<int> local_guard;
                        append_representation(representation_refs.front(), entities, Transform3{}, 1.0, local, placement_cache, mapping_cache, local_guard);
                    }
                    mapping_cache[map_id] = local;
                }
                auto source_origin = Transform3{};
                const auto source_refs = references_in(map->second.arguments[0]);
                if (!source_refs.empty()) {
                    std::unordered_set<int> placement_guard;
                    source_origin = placement_transform(source_refs.front(), entities, placement_cache, placement_guard);
                }
                auto target = Transform3{};
                if (entity.arguments.size() > 1) {
                    const auto target_refs = references_in(entity.arguments[1]);
                    if (!target_refs.empty()) target = cartesian_operator_transform(target_refs.front(), entities);
                }
                const auto mapped = compose(transform, compose(target, inverse(source_origin).value_or(Transform3{})));
                append_mesh_transformed(local.mesh, mapped, unit_scale, output.mesh);
                output.exact = output.exact && local.exact;
                if (!local.exact) output.stage = local.stage;
                else output.stage = "mapped-item";
                output.mapping_source_step_id = map_id;
            }
        }
    } else if (entity.type == "IFCREPRESENTATIONMAP" && entity.arguments.size() > 1) {
        const auto reps = references_in(entity.arguments[1]);
        if (!reps.empty()) append_representation(reps.front(), entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
    } else if (entity.type == "IFCBOOLEANRESULT" || entity.type == "IFCBOOLEANCLIPPINGRESULT") {
        if (entity.arguments.size() > 1) {
            output.exact = false;
            output.stage = "boolean-first-operand";
            for (const auto child : references_in(entity.arguments[1])) append_geometry_item(child, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
        }
    } else if (entity.type == "IFCCSGSOLID" && !entity.arguments.empty()) {
        output.exact = false;
        output.stage = "csg-tree-fallback";
        for (const auto child : references_in(entity.arguments[0])) append_geometry_item(child, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
    } else if (entity.type == "IFCBOUNDINGBOX" && entity.arguments.size() >= 4) {
        Point3 corner{};
        if (const auto pt_ref = step_reference(entity.arguments[0]); pt_ref.has_value()) {
            corner = cartesian_point(*pt_ref, entities).value_or(Point3{});
        }
        const auto x_dim = step_number(entity.arguments[1]).value_or(1.0);
        const auto y_dim = step_number(entity.arguments[2]).value_or(1.0);
        const auto z_dim = step_number(entity.arguments[3]).value_or(1.0);
        const Point3 max_pt{corner.x + x_dim, corner.y + y_dim, corner.z + z_dim};
        append_box(corner, max_pt, transform, unit_scale, output.mesh);
        output.exact = false;
        output.stage = "bounding-box";
    } else if (entity.type == "IFCBLOCK" && entity.arguments.size() >= 4) {
        auto block_t = Transform3{};
        if (const auto pos_ref = step_reference(entity.arguments[0]); pos_ref.has_value()) {
            std::unordered_set<int> local_guard;
            block_t = placement_transform(*pos_ref, entities, placement_cache, local_guard);
        }
        const auto x_len = step_number(entity.arguments[1]).value_or(1.0);
        const auto y_len = step_number(entity.arguments[2]).value_or(1.0);
        const auto z_len = step_number(entity.arguments[3]).value_or(1.0);
        append_box({0.0, 0.0, 0.0}, {x_len, y_len, z_len}, compose(transform, block_t), unit_scale, output.mesh);
        output.stage = "block-solid";
    } else if (entity.type == "IFCRIGHTCIRCULARCYLINDER" && entity.arguments.size() >= 3) {
        auto cyl_t = Transform3{};
        if (const auto pos_ref = step_reference(entity.arguments[0]); pos_ref.has_value()) {
            std::unordered_set<int> local_guard;
            cyl_t = placement_transform(*pos_ref, entities, placement_cache, local_guard);
        }
        const auto height = step_number(entity.arguments[1]).value_or(1.0);
        const auto radius = step_number(entity.arguments[2]).value_or(0.5);
        append_cylinder(radius, height, compose(transform, cyl_t), unit_scale, output.mesh);
        output.stage = "cylinder-solid";
    } else if (entity.type == "IFCSWEPTDISKSOLID" && entity.arguments.size() >= 2) {
        std::vector<Point3> curve;
        if (const auto c_ref = step_reference(entity.arguments[0]); c_ref.has_value()) {
            curve = curve_points(*c_ref, entities);
        }
        const auto radius = step_number(entity.arguments[1]).value_or(0.05);
        if (curve.size() >= 2) {
            for (std::size_t i = 0; i + 1 < curve.size(); ++i) {
                const auto& p0 = curve[i];
                const auto& p1 = curve[i + 1];
                const auto diff = subtract(p1, p0);
                const auto len = std::sqrt(dot(diff, diff));
                if (len <= 1.0e-6) continue;
                const auto dir = scale(diff, 1.0 / len);
                Transform3 seg_t;
                seg_t.origin = p0;
                const auto ax_z = dir;
                const auto ax_x = std::abs(dir.z) < 0.9 ? normalize(cross({0.0, 0.0, 1.0}, dir), {1.0, 0.0, 0.0}) : normalize(cross({0.0, 1.0, 0.0}, dir), {1.0, 0.0, 0.0});
                const auto ax_y = cross(ax_z, ax_x);
                seg_t.basis[0] = {{ax_x.x, ax_y.x, ax_z.x}};
                seg_t.basis[1] = {{ax_x.y, ax_y.y, ax_z.y}};
                seg_t.basis[2] = {{ax_x.z, ax_y.z, ax_z.z}};
                append_cylinder(radius, len, compose(transform, seg_t), unit_scale, output.mesh, 8);
            }
            output.stage = "swept-disk-solid";
        }
    } else if (entity.type == "IFCCURVEBOUNDEDPLANE" || entity.type == "IFCCURVEBOUNDEDSURFACE") {
        if (entity.arguments.size() > 1) {
            for (const auto bound_id : references_in(entity.arguments[1])) {
                const auto pts = curve_points(bound_id, entities);
                if (pts.size() >= 3) {
                    append_polygon(pts, transform, unit_scale, output.mesh);
                    if (output.stage == "source-mesh") output.stage = "curve-bounded-plane";
                }
            }
        }
    } else if (entity.type == "IFCREVOLVEDAREASOLID" && entity.arguments.size() >= 4) {
        const auto profile_refs = references_in(entity.arguments[0]);
        if (!profile_refs.empty()) {
            PlacementCache local_cache;
            bool profile_exact = true;
            auto polygon = profile_polygon(profile_refs.front(), entities, local_cache, profile_exact);
            if (polygon.size() >= 3) {
                Transform3 solid_transform{};
                if (const auto pos = step_reference(entity.arguments[1]); pos.has_value()) {
                    std::unordered_set<int> pos_guard;
                    solid_transform = placement_transform(*pos, entities, local_cache, pos_guard);
                }
                const auto final_t = compose(transform, solid_transform);
                const double angle = step_number(entity.arguments[3]).value_or(2.0 * 3.14159265358979323846);
                constexpr int steps = 16;
                const auto base_idx = static_cast<std::uint32_t>(output.mesh.vertices.size());
                const auto poly_count = static_cast<std::uint32_t>(polygon.size());
                for (int s = 0; s <= steps; ++s) {
                    const double theta = angle * (static_cast<double>(s) / static_cast<double>(steps));
                    const double cos_t = std::cos(theta);
                    const double sin_t = std::sin(theta);
                    for (const auto& pt : polygon) {
                        const Point3 revolved{pt.x * cos_t, pt.x * sin_t, pt.y};
                        output.mesh.vertices.push_back(scale(transform_point(final_t, revolved), unit_scale));
                    }
                }
                for (int s = 0; s < steps; ++s) {
                    const auto ring1 = base_idx + s * poly_count;
                    const auto ring2 = base_idx + (s + 1) * poly_count;
                    for (std::uint32_t i = 0; i < poly_count; ++i) {
                        const auto next = (i + 1) % poly_count;
                        output.mesh.indices.insert(output.mesh.indices.end(), {
                            ring1 + i, ring1 + next, ring2 + next,
                            ring1 + i, ring2 + next, ring2 + i,
                        });
                    }
                }
                output.stage = "revolved-area-solid";
            }
        }
    } else if (entity.type == "IFCGEOMETRICSET" || entity.type == "IFCGEOMETRICCURVESET") {
        for (const auto& arg : entity.arguments) {
            for (const auto item_ref : references_in(arg)) {
                append_geometry_item(item_ref, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
            }
        }
    } else if (entity.type == "IFCSHAPEREPRESENTATION" || entity.type == "IFCREPRESENTATION") {
        append_representation(id, entities, transform, unit_scale, output, placement_cache, mapping_cache, guard);
    }
    guard.erase(id);
}

inline RecoveredMesh product_recovered_mesh(const StepEntity& product, const EntityIndex& entities, double unit_scale, PlacementCache& placement_cache, MappingCache& mapping_cache) {
    RecoveredMesh output;
    if (product.arguments.size() <= 5) return output;

    Transform3 product_transform;
    if (product.arguments.size() > 5) {
        if (const auto placement_id = step_reference(product.arguments[5]); placement_id.has_value()) {
            std::unordered_set<int> guard;
            product_transform = placement_transform(*placement_id, entities, placement_cache, guard);
        }
    }

    if (product.arguments.size() <= 6) return output;
    const auto shape_id = step_reference(product.arguments[6]);
    if (!shape_id.has_value()) return output;
    const auto shape = entities.find(*shape_id);
    if (shape == entities.end()) return output;

    std::vector<int> representation_ids;
    if (shape->second.type == "IFCPRODUCTDEFINITIONSHAPE" || shape->second.type == "IFCPRODUCTREPRESENTATION") {
        if (shape->second.arguments.size() > 2) {
            representation_ids = references_in(shape->second.arguments[2]);
        }
    } else if (shape->second.type == "IFCSHAPEREPRESENTATION" || shape->second.type == "IFCREPRESENTATION") {
        representation_ids.push_back(shape->second.id);
    }
    if (representation_ids.empty()) return output;

    std::vector<int> candidates;
    const auto add = [&candidates](int id) {
        if (std::find(candidates.begin(), candidates.end(), id) == candidates.end()) candidates.push_back(id);
    };
    for (const auto id : representation_ids) {
        const auto representation = entities.find(id);
        if (representation == entities.end()) continue;
        const auto identifier = representation->second.arguments.size() > 1 ? step_string(representation->second.arguments[1]) : std::string{};
        if (identifier == "Body" || identifier == "Body-Fallback" || identifier == "Facetation" || identifier == "Mesh") add(id);
    }
    for (const auto id : representation_ids) add(id);
    for (const auto id : candidates) {
        RecoveredMesh candidate;
        std::unordered_set<int> guard;
        append_representation(id, entities, product_transform, unit_scale, candidate, placement_cache, mapping_cache, guard);
        if (!candidate.mesh.vertices.empty() && !candidate.mesh.indices.empty()) return candidate;
    }
    return output;
}

inline Bounds3 mesh_bounds(const MeshBuffer& mesh) {
    Bounds3 bounds;
    for (const auto& p : mesh.vertices) {
        if (!std::isfinite(p.x) || !std::isfinite(p.y) || !std::isfinite(p.z)) continue;
        bounds.minimum.x = std::min(bounds.minimum.x, p.x);
        bounds.minimum.y = std::min(bounds.minimum.y, p.y);
        bounds.minimum.z = std::min(bounds.minimum.z, p.z);
        bounds.maximum.x = std::max(bounds.maximum.x, p.x);
        bounds.maximum.y = std::max(bounds.maximum.y, p.y);
        bounds.maximum.z = std::max(bounds.maximum.z, p.z);
        bounds.valid = true;
    }
    return bounds;
}

inline std::string source_guid(const StepEntity& entity) {
    return entity.arguments.empty() ? std::string{} : step_string(entity.arguments.front());
}

inline std::string product_name(const StepEntity& entity) {
    if (entity.arguments.size() > 2) {
        const auto name = step_string(entity.arguments[2]);
        if (!name.empty()) return name;
    }
    return entity.type + " " + std::to_string(entity.id);
}

} // namespace tbe::core
