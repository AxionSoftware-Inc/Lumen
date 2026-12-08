#pragma once

#include "EngineApiRenderScene.hpp"
#include "EngineApiInternal.hpp"
#include "tbe/core/Element.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <numeric>
#include <set>
#include <sstream>
#include <string>
#include <vector>

namespace tbe::api::detail {

using tbe::core::Document;
using tbe::core::Element;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Point3;

inline std::string floor_surface_key(
    const Document& document,
    const tbe::core::LayeredAssemblyData* assembly,
    ElementId fallback_material_id = 0
) {
    std::string searchable;
    if (assembly != nullptr) {
        searchable += assembly->name;
        for (const auto& layer : assembly->layers) {
            if (const auto* material = document.get_material(layer.material_id); material != nullptr) {
                searchable += ' ';
                searchable += material->name;
            }
        }
    } else if (fallback_material_id != 0) {
        if (const auto* material = document.get_material(fallback_material_id); material != nullptr) {
            searchable = material->name;
        }
    }
    std::transform(searchable.begin(), searchable.end(), searchable.begin(), [](unsigned char character) {
        return static_cast<char>(std::tolower(character));
    });
    if (searchable.find("grass") != std::string::npos ||
        searchable.find("lawn") != std::string::npos ||
        searchable.find("landscape") != std::string::npos) {
        return "grass";
    }
    if (searchable.find("paving") != std::string::npos ||
        searchable.find("walkway") != std::string::npos ||
        searchable.find("sidewalk") != std::string::npos ||
        searchable.find("paver") != std::string::npos) {
        return "paving";
    }
    if (searchable.find("asphalt") != std::string::npos ||
        searchable.find("bitumen") != std::string::npos) {
        return "asphalt";
    }
    if (searchable.find("wood") != std::string::npos ||
        searchable.find("timber") != std::string::npos ||
        searchable.find("laminate") != std::string::npos ||
        searchable.find("parquet") != std::string::npos) {
        return "wood";
    }
    if (searchable.find("concrete") != std::string::npos ||
        searchable.find("cement") != std::string::npos ||
        searchable.find("screed") != std::string::npos) {
        return "concrete";
    }
    return "generic";
}

inline std::vector<Vec3> mesh_positions(const tbe::core::MeshBuffer& mesh) {
    std::vector<Vec3> positions;
    positions.reserve(mesh.vertices.size());
    for (const auto& vertex : mesh.vertices) {
        positions.push_back(to_vec3(vertex));
    }
    return positions;
}


inline bool render_scene_stage_includes_kind(RenderSceneStage stage, ApiElementKind kind) {
    if (stage == RenderSceneStage::Full) return true;
    if (kind == ApiElementKind::Wall ||
        kind == ApiElementKind::Slab ||
        kind == ApiElementKind::FloorSystem ||
        kind == ApiElementKind::CeilingSystem ||
        kind == ApiElementKind::Roof ||
        kind == ApiElementKind::Column ||
        kind == ApiElementKind::Beam ||
        kind == ApiElementKind::Door ||
        kind == ApiElementKind::Window) {
        return true;
    }
    if (stage == RenderSceneStage::Openings &&
        (kind == ApiElementKind::Door || kind == ApiElementKind::Window)) {
        return true;
    }
    return false;
}

inline bool has_exact_ifc_geometry(const Element& element) {
    const auto found = element.metadata().find("ifc_exact_geometry");
    return found != element.metadata().end() && found->second.value == "true";
}

inline std::string_view ifc_entity_type(const Element& element) {
    const auto found = element.metadata().find("ifc_entity");
    return found == element.metadata().end() ? std::string_view{} : found->second.value;
}

inline bool is_small_ifc_detail_proxy(const Element& element) {
    if (!element.proxy() || !has_exact_ifc_geometry(element)) return false;

    const auto type = ifc_entity_type(element);
    // These categories are useful for coordination and selection, but their
    // dense source meshes should not determine the architectural viewport
    // budget. The exact meshes remain in the document JSON and IFC export.
    if (type == "IFCFURNISHINGELEMENT" || type == "IFCFURNITURE" ||
        type == "IFCRAILING" || type == "IFCFASTENER" ||
        type == "IFCMECHANICALFASTENER" || type == "IFCDISCRETEACCESSORY" ||
        type == "IFCELECTRICAPPLIANCE" || type == "IFCFLOWSEGMENT" ||
        type == "IFCFLOWFITTING" || type == "IFCFLOWTERMINAL" ||
        type == "IFCOPENINGELEMENT" ||
        type == "IFCFLOWCONTROLLER" || type == "IFCFLOWMOVINGDEVICE" ||
        type == "IFCFLOWSTORAGEDEVICE" || type == "IFCFLOWTREATMENTDEVICE" ||
        type == "IFCFLOWINSTRUMENT" || type == "IFCDISTRIBUTIONELEMENT" ||
        type == "IFCDISTRIBUTIONFLOWELEMENT" || type == "IFCDISTRIBUTIONCONTROLELEMENT" ||
        type == "IFCENERGYCONVERSIONDEVICE" || type == "IFCMOTORCONNECTION" ||
        type == "IFCLIGHTFIXTURE" || type == "IFCSENSOR" ||
        type == "IFCSANITARYTERMINAL" || type == "IFCSPACEHEATER" ||
        type == "IFCUNITARYEQUIPMENT" || type == "IFCVEHICLE") {
        return true;
    }

    // Generic proxies are ambiguous. Only small ones are treated as detail;
    // large structural/architectural proxies stay exact by default.
    if (type != "IFCBUILDINGELEMENTPROXY") return false;
    const auto* proxy = element.proxy();
    const auto largest_dimension = std::max({
        proxy->width_meters,
        proxy->depth_meters,
        proxy->height_meters,
    });
    return largest_dimension > 0.0 && largest_dimension <= 2.5;
}

inline bool is_runtime_hidden_ifc_proxy(const Element& element, RenderSceneDetail detail) {
    // IFCOPENINGELEMENT describes a void/cutter, not a visible architectural
    // object. IFC spatial containers are likewise coordination metadata: some
    // exporters attach a site/building envelope to them, and drawing that
    // envelope in the interactive viewport produces a giant box around the
    // actual building. Keep all of them in the exact document/IFC round trip,
    // but do not turn their container bounds into viewport geometry.
    if (detail != RenderSceneDetail::Interactive || element.proxy() == nullptr) return false;
    const auto type = ifc_entity_type(element);
    return type == "IFCOPENINGELEMENT" ||
        type == "IFCPROJECT" ||
        type == "IFCSITE" ||
        type == "IFCBUILDING";
}

inline RenderSceneMeshDTO mesh_dto_from_mesh_buffer(
    const tbe::core::MeshBuffer& mesh,
    double z_offset = 0.0,
    std::size_t triangle_budget = 0
) {
    RenderSceneMeshDTO dto;
    const auto triangle_count = mesh.indices.size() / 3;
    if (triangle_budget == 0 || triangle_count <= triangle_budget) {
        dto.positions = mesh_positions(mesh);
        if (z_offset != 0.0) {
            for (auto& point : dto.positions) {
                point.z += z_offset;
            }
        }
        dto.indices = mesh.indices;
        dto.triangle_material_ids = mesh.triangle_material_ids;
        return dto;
    }

    // Runtime LOD is deliberately deterministic and preserves the six
    // coordinate extremes before uniform sampling. This keeps the object's
    // culling/fit envelope stable while dropping dense IFC tessellation. The
    // source MeshBuffer is never modified, so project save/export remains exact.
    std::array<std::size_t, 6> extreme_vertices{};
    std::array<double, 6> extreme_values{
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
    };
    for (std::size_t vertex_index = 0; vertex_index < mesh.vertices.size(); ++vertex_index) {
        const auto& vertex = mesh.vertices[vertex_index];
        const std::array<double, 6> values{
            vertex.x, vertex.x, vertex.y, vertex.y, vertex.z, vertex.z,
        };
        for (std::size_t axis = 0; axis < values.size(); ++axis) {
            const bool lower = axis % 2 == 0;
            if ((lower && values[axis] < extreme_values[axis]) ||
                (!lower && values[axis] > extreme_values[axis])) {
                extreme_values[axis] = values[axis];
                extreme_vertices[axis] = vertex_index;
            }
        }
    }

    std::vector<bool> selected_triangles(triangle_count, false);
    const auto select_triangle = [&](std::size_t triangle_index) {
        if (triangle_index < selected_triangles.size()) selected_triangles[triangle_index] = true;
    };
    for (const auto extreme_vertex : extreme_vertices) {
        for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
            const auto offset = triangle_index * 3;
            if (mesh.indices[offset] == extreme_vertex ||
                mesh.indices[offset + 1] == extreme_vertex ||
                mesh.indices[offset + 2] == extreme_vertex) {
                select_triangle(triangle_index);
                break;
            }
        }
    }
    const auto stride = std::max<std::size_t>(1, (triangle_count + triangle_budget - 1) / triangle_budget);
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; triangle_index += stride) {
        select_triangle(triangle_index);
    }
    select_triangle(triangle_count - 1);

    const auto invalid_index = std::numeric_limits<std::uint32_t>::max();
    std::vector<std::uint32_t> remap(mesh.vertices.size(), invalid_index);
    const auto append_vertex = [&](std::uint32_t source_index) {
        if (source_index >= mesh.vertices.size()) return invalid_index;
        auto& mapped = remap[source_index];
        if (mapped == invalid_index) {
            mapped = static_cast<std::uint32_t>(dto.positions.size());
            auto point = to_vec3(mesh.vertices[source_index]);
            point.z += z_offset;
            dto.positions.push_back(point);
        }
        return mapped;
    };
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
        if (!selected_triangles[triangle_index]) continue;
        const auto offset = triangle_index * 3;
        const auto first = append_vertex(mesh.indices[offset]);
        const auto second = append_vertex(mesh.indices[offset + 1]);
        const auto third = append_vertex(mesh.indices[offset + 2]);
        if (first == invalid_index || second == invalid_index || third == invalid_index) continue;
        dto.indices.insert(dto.indices.end(), {first, second, third});
        if (triangle_index < mesh.triangle_material_ids.size()) {
            dto.triangle_material_ids.push_back(mesh.triangle_material_ids[triangle_index]);
        }
    }
    return dto;
}

inline std::size_t interactive_triangle_budget(
    const Element& element,
    const tbe::core::MeshBuffer& mesh,
    RenderSceneDetail detail
) {
    (void)element;
    (void)mesh;
    (void)detail;
    return 0;
}

inline RenderSceneMeshDTO make_flat_polygon_mesh(const std::vector<tbe::core::Point2>& polygon, double z, double thickness = 0.02) {
    RenderSceneMeshDTO dto;
    if (polygon.size() < 3) {
        return dto;
    }
    dto.positions.reserve(polygon.size() * 2);
    for (const auto& point : polygon) {
        dto.positions.push_back(Vec3{.x = point.x, .y = point.y, .z = z});
    }
    for (const auto& point : polygon) {
        dto.positions.push_back(Vec3{.x = point.x, .y = point.y, .z = z + thickness});
    }
    const auto top_triangles = tbe::core::triangulate_simple_polygon(polygon);
    for (std::size_t index = 0; index + 2 < top_triangles.size(); index += 3) {
        const auto first = top_triangles[index];
        const auto second = top_triangles[index + 1];
        const auto third = top_triangles[index + 2];
        dto.indices.push_back(first);
        dto.indices.push_back(second);
        dto.indices.push_back(third);
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + third));
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + second));
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + first));
    }
    const auto vertex_count = static_cast<std::uint32_t>(polygon.size());
    for (std::uint32_t index = 0; index < vertex_count; ++index) {
        const auto next = (index + 1) % vertex_count;
        dto.indices.push_back(index);
        dto.indices.push_back(next);
        dto.indices.push_back(vertex_count + next);
        dto.indices.push_back(index);
        dto.indices.push_back(vertex_count + next);
        dto.indices.push_back(vertex_count + index);
    }
    return dto;
}

inline AABB3D make_opening_void_bounds_and_edges(
    const tbe::core::WallData& wall,
    const tbe::core::HostedOpening& opening,
    double z_offset = 0.0,
    std::vector<RenderSceneFeatureEdgeDTO>* out_edges = nullptr
) {
    const auto& axis = wall.axis;
    const auto dx = axis.end.x - axis.start.x;
    const auto dy = axis.end.y - axis.start.y;
    const auto length = wall.arc.has_value()
        ? std::abs(wall.arc->radius_meters * wall.arc->sweep_radians)
        : std::sqrt((dx * dx) + (dy * dy));
    const auto wall_thickness = wall.thickness_meters;
    if (!std::isfinite(length) || length <= 1.0e-9 ||
        !std::isfinite(opening.offset_meters) ||
        !std::isfinite(opening.width_meters) ||
        !std::isfinite(opening.height_meters) ||
        !std::isfinite(opening.sill_height_meters) ||
        !std::isfinite(opening.vertical_offset_meters) ||
        !std::isfinite(wall_thickness) ||
        opening.width_meters <= 0.0 || opening.height_meters <= 0.0 || wall_thickness <= 0.0) {
        return AABB3D{};
    }
    double ux = dx / length;
    double uy = dy / length;
    double center_x = axis.start.x + (ux * opening.offset_meters);
    double center_y = axis.start.y + (uy * opening.offset_meters);
    if (wall.arc.has_value()) {
        const auto& arc = *wall.arc;
        const auto fraction = std::clamp(opening.offset_meters / length, 0.0, 1.0);
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
        center_x = arc.center.x + (std::cos(angle) * arc.radius_meters);
        center_y = arc.center.y + (std::sin(angle) * arc.radius_meters);
        const auto direction = arc.sweep_radians >= 0.0 ? 1.0 : -1.0;
        ux = -std::sin(angle) * direction;
        uy = std::cos(angle) * direction;
    }
    const auto nx = -uy;
    const auto ny = ux;
    const auto sill = safe_value(opening.sill_height_meters);
    const auto half_width = opening.width_meters / 2.0;
    const auto half_t = wall_thickness / 2.0;
    const auto bottom = opening.vertical_offset_meters + sill + z_offset;
    const auto top = opening.vertical_offset_meters + sill + opening.height_meters + z_offset;

    auto pt = [&](double u, double n, double z) -> Vec3 {
        return Vec3{
            .x = center_x + (ux * u) + (nx * n),
            .y = center_y + (uy * u) + (ny * n),
            .z = z,
        };
    };

    const Vec3 corners[8] = {
        pt(-half_width, -half_t, bottom),
        pt( half_width, -half_t, bottom),
        pt( half_width, -half_t, top),
        pt(-half_width, -half_t, top),
        pt(-half_width,  half_t, bottom),
        pt( half_width,  half_t, bottom),
        pt( half_width,  half_t, top),
        pt(-half_width,  half_t, top),
    };

    if (out_edges != nullptr) {
        const int edge_pairs[12][2] = {
            {0, 1}, {1, 2}, {2, 3}, {3, 0},
            {4, 5}, {5, 6}, {6, 7}, {7, 4},
            {0, 4}, {1, 5}, {2, 6}, {3, 7},
        };
        for (const auto& pair : edge_pairs) {
            out_edges->push_back(RenderSceneFeatureEdgeDTO{
                .start = corners[pair[0]],
                .end = corners[pair[1]],
                .role = RenderSceneFeatureEdgeRole::OpeningContour,
            });
        }
    }

    std::vector<Vec3> pts(std::begin(corners), std::end(corners));
    return make_bounds3d(pts);
}

inline RenderSceneMeshDTO make_opening_mesh(
    const tbe::core::WallData& wall,
    const tbe::core::HostedOpening& opening,
    double z_offset = 0.0,
    std::vector<RenderSceneFeatureEdgeDTO>* out_edges = nullptr,
    RenderSceneMeshDTO* out_glass_mesh = nullptr,
    std::vector<RenderSceneFeatureEdgeDTO>* out_glass_edges = nullptr
) {
    RenderSceneMeshDTO dto;
    const auto& axis = wall.axis;
    const auto dx = axis.end.x - axis.start.x;
    const auto dy = axis.end.y - axis.start.y;
    const auto length = wall.arc.has_value()
        ? std::abs(wall.arc->radius_meters * wall.arc->sweep_radians)
        : std::sqrt((dx * dx) + (dy * dy));
    const auto wall_thickness = wall.thickness_meters;
    if (!std::isfinite(length) || length <= 1.0e-9 ||
        !std::isfinite(opening.offset_meters) ||
        !std::isfinite(opening.width_meters) ||
        !std::isfinite(opening.height_meters) ||
        !std::isfinite(opening.sill_height_meters) ||
        !std::isfinite(opening.vertical_offset_meters) ||
        !std::isfinite(wall_thickness) ||
        opening.width_meters <= 0.0 || opening.height_meters <= 0.0 || wall_thickness <= 0.0) {
        return dto;
    }
    double ux = dx / length;
    double uy = dy / length;
    double center_x = axis.start.x + (ux * opening.offset_meters);
    double center_y = axis.start.y + (uy * opening.offset_meters);
    if (wall.arc.has_value()) {
        const auto& arc = *wall.arc;
        const auto fraction = std::clamp(opening.offset_meters / length, 0.0, 1.0);
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
        center_x = arc.center.x + (std::cos(angle) * arc.radius_meters);
        center_y = arc.center.y + (std::sin(angle) * arc.radius_meters);
        const auto direction = arc.sweep_radians >= 0.0 ? 1.0 : -1.0;
        ux = -std::sin(angle) * direction;
        uy = std::cos(angle) * direction;
    }
    const auto nx = -uy;
    const auto ny = ux;
    const auto sill = safe_value(opening.sill_height_meters);
    const auto width = opening.width_meters;
    const auto height = opening.height_meters;
    const auto half_width = width / 2.0;
    // vertical_offset_meters is relative to the host wall base. z_offset is
    // that wall base's world elevation, so both are required here.
    const auto bottom = opening.vertical_offset_meters + sill + z_offset;
    const auto top = opening.vertical_offset_meters + sill + height + z_offset;

    auto pt = [&](double u, double n, double z) -> Vec3 {
        return Vec3{
            .x = center_x + (ux * u) + (nx * n),
            .y = center_y + (uy * u) + (ny * n),
            .z = z,
        };
    };

    auto add_edge = [&](Vec3 start, Vec3 end) {
        if (!out_edges) return;
        out_edges->push_back(RenderSceneFeatureEdgeDTO{
            .start = start,
            .end = end,
            .role = RenderSceneFeatureEdgeRole::OpeningContour,
        });
    };

    auto add_rect = [&](double u_min, double u_max, double n, double z_min, double z_max) {
        if (!out_edges || u_min >= u_max || z_min >= z_max) return;
        const auto p0 = pt(u_min, n, z_min);
        const auto p1 = pt(u_max, n, z_min);
        const auto p2 = pt(u_max, n, z_max);
        const auto p3 = pt(u_min, n, z_max);
        add_edge(p0, p1);
        add_edge(p1, p2);
        add_edge(p2, p3);
        add_edge(p3, p0);
    };

    auto append_box_to = [&](RenderSceneMeshDTO& target, double u_min, double u_max, double n_min, double n_max, double z_min, double z_max) {
        if (u_min >= u_max || n_min >= n_max || z_min >= z_max) return;
        const auto base_idx = static_cast<std::uint32_t>(target.positions.size());
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_min), .y = center_y + (uy * u_min) + (ny * n_min), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_min), .y = center_y + (uy * u_max) + (ny * n_min), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_max), .y = center_y + (uy * u_max) + (ny * n_max), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_max), .y = center_y + (uy * u_min) + (ny * n_max), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_min), .y = center_y + (uy * u_min) + (ny * n_min), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_min), .y = center_y + (uy * u_max) + (ny * n_min), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_max), .y = center_y + (uy * u_max) + (ny * n_max), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_max), .y = center_y + (uy * u_min) + (ny * n_max), .z = z_max});

        const std::uint32_t box_indices[] = {
            base_idx + 0, base_idx + 1, base_idx + 2, base_idx + 0, base_idx + 2, base_idx + 3,
            base_idx + 4, base_idx + 6, base_idx + 5, base_idx + 4, base_idx + 7, base_idx + 6,
            base_idx + 0, base_idx + 4, base_idx + 5, base_idx + 0, base_idx + 5, base_idx + 1,
            base_idx + 1, base_idx + 5, base_idx + 6, base_idx + 1, base_idx + 6, base_idx + 2,
            base_idx + 2, base_idx + 6, base_idx + 7, base_idx + 2, base_idx + 7, base_idx + 3,
            base_idx + 3, base_idx + 7, base_idx + 4, base_idx + 3, base_idx + 4, base_idx + 0,
        };
        target.indices.insert(target.indices.end(), std::begin(box_indices), std::end(box_indices));
    };

    auto add_rect_to = [&](std::vector<RenderSceneFeatureEdgeDTO>& target_edges, double u_min, double u_max, double n, double z_min, double z_max) {
        if (u_min >= u_max || z_min >= z_max) return;
        const auto p0 = pt(u_min, n, z_min);
        const auto p1 = pt(u_max, n, z_min);
        const auto p2 = pt(u_max, n, z_max);
        const auto p3 = pt(u_min, n, z_max);
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p0, .end = p1, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p1, .end = p2, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p2, .end = p3, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p3, .end = p0, .role = RenderSceneFeatureEdgeRole::OpeningContour});
    };

    auto append_box = [&](double u_min, double u_max, double n_min, double n_max, double z_min, double z_max) {
        append_box_to(dto, u_min, u_max, n_min, n_max, z_min, z_max);
    };

    if (width < 0.25 || height < 0.25) {
        // Fallback for extremely small openings: single envelope box
        constexpr auto through_wall_clearance_meters = 0.02;
        const auto panel_thickness = std::max(0.05, wall_thickness + (through_wall_clearance_meters * 2.0));
        const auto half_thickness = panel_thickness / 2.0;
        append_box(-half_width, half_width, -half_thickness, half_thickness, bottom, top);
        return dto;
    }

    if (opening.kind == tbe::core::OpeningKind::Window) {
        // Master frame dimensions
        const auto frame_w = std::clamp(width * 0.055, 0.045, 0.065);
        const auto frame_d = std::clamp(wall_thickness * 0.45, 0.065, 0.090);
        const auto half_fd = frame_d / 2.0;

        // 1. Outer Master Frame (Asosiy korobka rom)
        append_box(-half_width, -half_width + frame_w, -half_fd, half_fd, bottom, top);
        append_box(half_width - frame_w, half_width, -half_fd, half_fd, bottom, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, top - frame_w, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, bottom, bottom + frame_w);

        // Feature edges: Outer frame perimeter (exterior & interior)
        add_rect(-half_width, half_width, -half_fd, bottom, top);
        add_rect(-half_width, half_width, half_fd, bottom, top);

        // 2. Exterior Drip Sill / Otliv (-n side)
        // Protrudes outwards beyond exterior wall face with a slight overhang
        const auto ext_overhang = 0.025;
        const auto ext_n_outer = -((wall_thickness / 2.0) + 0.035);
        const auto ext_n_inner = -half_fd + 0.005;
        const auto ext_sill_h = frame_w * 0.40;
        append_box(
            -half_width - ext_overhang,
            half_width + ext_overhang,
            ext_n_outer,
            ext_n_inner,
            bottom,
            bottom + ext_sill_h
        );

        // Feature edges: Exterior Drip Sill
        add_edge(pt(-half_width - ext_overhang, ext_n_outer, bottom + ext_sill_h), pt(half_width + ext_overhang, ext_n_outer, bottom + ext_sill_h));
        add_edge(pt(-half_width - ext_overhang, ext_n_outer, bottom), pt(half_width + ext_overhang, ext_n_outer, bottom));
        add_edge(pt(-half_width - ext_overhang, ext_n_inner, bottom + ext_sill_h), pt(-half_width - ext_overhang, ext_n_outer, bottom + ext_sill_h));
        add_edge(pt(half_width + ext_overhang, ext_n_inner, bottom + ext_sill_h), pt(half_width + ext_overhang, ext_n_outer, bottom + ext_sill_h));

        // 3. Interior Window Sill Board / Podokonnik (+n side)
        // Elegant interior sill board, extending 35mm past jambs and 45mm into room
        const auto int_overhang = 0.035;
        const auto int_n_inner = half_fd - 0.005;
        const auto int_n_outer = (wall_thickness / 2.0) + 0.045;
        const auto int_sill_h = frame_w * 0.55;
        append_box(
            -half_width - int_overhang,
            half_width + int_overhang,
            int_n_inner,
            int_n_outer,
            bottom,
            bottom + int_sill_h
        );

        // Feature edges: Interior Sill Board (Podokonnik)
        add_edge(pt(-half_width - int_overhang, int_n_outer, bottom + int_sill_h), pt(half_width + int_overhang, int_n_outer, bottom + int_sill_h));
        add_edge(pt(-half_width - int_overhang, int_n_outer, bottom), pt(half_width + int_overhang, int_n_outer, bottom));
        add_edge(pt(-half_width - int_overhang, int_n_inner, bottom + int_sill_h), pt(-half_width - int_overhang, int_n_outer, bottom + int_sill_h));
        add_edge(pt(half_width + int_overhang, int_n_inner, bottom + int_sill_h), pt(half_width + int_overhang, int_n_outer, bottom + int_sill_h));

        // Inner clear daylight opening
        const auto inner_u_min = -half_width + frame_w;
        const auto inner_u_max = half_width - frame_w;
        const auto inner_z_min = bottom + frame_w;
        const auto inner_z_max = top - frame_w;
        const auto inner_w = inner_u_max - inner_u_min;
        const auto inner_h = inner_z_max - inner_z_min;

        // Daylight perimeter lines
        add_rect(inner_u_min, inner_u_max, -half_fd, inner_z_min, inner_z_max);
        add_rect(inner_u_min, inner_u_max, half_fd, inner_z_min, inner_z_max);

        const auto glass_t = 0.014;
        const auto half_gt = glass_t / 2.0;

        if (inner_w <= 0.1 || inner_h <= 0.1) {
            if (out_glass_mesh != nullptr) {
                append_box_to(*out_glass_mesh, inner_u_min, inner_u_max, -half_gt, half_gt, inner_z_min, inner_z_max);
            } else {
                append_box(inner_u_min, inner_u_max, -half_gt, half_gt, inner_z_min, inner_z_max);
            }
            return dto;
        }

        // Helper lambda to append a casement sash (stvorka) with its 4-sided frame, glass, and optional handle
        auto append_sash = [&](double su_min, double su_max, double sz_min, double sz_max, bool is_operable, bool handle_on_left) {
            const auto sw = su_max - su_min;
            const auto sh = sz_max - sz_min;
            if (sw <= 0.08 || sh <= 0.08) {
                if (out_glass_mesh != nullptr) {
                    append_box_to(*out_glass_mesh, su_min, su_max, -half_gt, half_gt, sz_min, sz_max);
                    if (out_glass_edges != nullptr) {
                        add_rect_to(*out_glass_edges, su_min, su_max, half_fd, sz_min, sz_max);
                    }
                } else {
                    append_box(su_min, su_max, -half_gt, half_gt, sz_min, sz_max);
                    add_rect(su_min, su_max, half_fd, sz_min, sz_max);
                }
                return;
            }

            const auto sash_prof_w = std::min(0.045, sw * 0.22);
            const auto sash_d = is_operable ? (frame_d * 0.72) : (frame_d * 0.55);
            const auto half_sd = sash_d / 2.0;
            const auto sn_min = is_operable ? (-half_sd - 0.004) : -half_sd;
            const auto sn_max = is_operable ? (half_sd + 0.007) : half_sd;

            // 4 sash frame profile bars (Left, Right, Top, Bottom)
            append_box(su_min, su_min + sash_prof_w, sn_min, sn_max, sz_min, sz_max);
            append_box(su_max - sash_prof_w, su_max, sn_min, sn_max, sz_min, sz_max);
            append_box(su_min + sash_prof_w, su_max - sash_prof_w, sn_min, sn_max, sz_max - sash_prof_w, sz_max);
            append_box(su_min + sash_prof_w, su_max - sash_prof_w, sn_min, sn_max, sz_min, sz_min + sash_prof_w);

            // Feature edges: Sash frame outer perimeter
            add_rect(su_min, su_max, sn_max, sz_min, sz_max);
            add_rect(su_min, su_max, sn_min, sz_min, sz_max);

            // Glazing bead & double-glazed glass unit
            const auto g_u_min = su_min + sash_prof_w;
            const auto g_u_max = su_max - sash_prof_w;
            const auto g_z_min = sz_min + sash_prof_w;
            const auto g_z_max = sz_max - sash_prof_w;
            if (g_u_max > g_u_min && g_z_max > g_z_min) {
                // Double-glazed glass unit
                if (out_glass_mesh != nullptr) {
                    append_box_to(*out_glass_mesh, g_u_min, g_u_max, -half_gt, half_gt, g_z_min, g_z_max);
                    if (out_glass_edges != nullptr) {
                        add_rect_to(*out_glass_edges, g_u_min, g_u_max, sn_max, g_z_min, g_z_max);
                        add_rect_to(*out_glass_edges, g_u_min, g_u_max, sn_min, g_z_min, g_z_max);
                    }
                } else {
                    append_box(g_u_min, g_u_max, -half_gt, half_gt, g_z_min, g_z_max);
                    add_rect(g_u_min, g_u_max, sn_max, g_z_min, g_z_max);
                    add_rect(g_u_min, g_u_max, sn_min, g_z_min, g_z_max);
                }

                // Subtle glazing bead (shtapik) profile around the pane
                const auto bead_w = 0.008;
                if ((g_u_max - g_u_min) > (bead_w * 3.0) && (g_z_max - g_z_min) > (bead_w * 3.0)) {
                    append_box(g_u_min, g_u_min + bead_w, sn_min, sn_max, g_z_min, g_z_max);
                    append_box(g_u_max - bead_w, g_u_max, sn_min, sn_max, g_z_min, g_z_max);
                    append_box(g_u_min + bead_w, g_u_max - bead_w, sn_min, sn_max, g_z_max - bead_w, g_z_max);
                    append_box(g_u_min + bead_w, g_u_max - bead_w, sn_min, sn_max, g_z_min, g_z_min + bead_w);
                }
            }

            // Window handle on operable sash
            if (is_operable) {
                const auto u_h = handle_on_left
                    ? (su_min + (sash_prof_w / 2.0))
                    : (su_max - (sash_prof_w / 2.0));
                const auto z_h = sz_min + (sh * 0.44);

                // Handle rosette / base plate (interior +n face)
                append_box(u_h - 0.013, u_h + 0.013, sn_max, sn_max + 0.009, z_h - 0.035, z_h + 0.035);
                add_rect(u_h - 0.013, u_h + 0.013, sn_max + 0.009, z_h - 0.035, z_h + 0.035);

                // Handle neck / stem
                append_box(u_h - 0.007, u_h + 0.007, sn_max + 0.009, sn_max + 0.026, z_h - 0.008, z_h + 0.008);

                // Ergonomic downward lever handle
                append_box(u_h - 0.008, u_h + 0.008, sn_max + 0.022, sn_max + 0.033, z_h - 0.080, z_h + 0.008);
                add_edge(pt(u_h, sn_max + 0.033, z_h), pt(u_h, sn_max + 0.033, z_h - 0.075));
            }
        };

        if (width >= 1.70 && inner_w > 0.9) {
            // 3-bay panoramic window (Fixed Left, Operable Center, Fixed Right)
            const auto mullion_w = 0.038;
            const auto bay_w = (inner_w - (mullion_w * 2.0)) / 3.0;

            const auto u1 = inner_u_min + bay_w;
            const auto u2 = u1 + mullion_w;
            const auto u3 = u2 + bay_w;
            const auto u4 = u3 + mullion_w;

            // Mullion 1 & Mullion 2
            append_box(u1, u2, -half_fd, half_fd, inner_z_min, inner_z_max);
            append_box(u3, u4, -half_fd, half_fd, inner_z_min, inner_z_max);

            // Mullion feature edges
            add_edge(pt(u1, half_fd, inner_z_min), pt(u1, half_fd, inner_z_max));
            add_edge(pt(u2, half_fd, inner_z_min), pt(u2, half_fd, inner_z_max));
            add_edge(pt(u3, half_fd, inner_z_min), pt(u3, half_fd, inner_z_max));
            add_edge(pt(u4, half_fd, inner_z_min), pt(u4, half_fd, inner_z_max));
            add_edge(pt(u1, -half_fd, inner_z_min), pt(u1, -half_fd, inner_z_max));
            add_edge(pt(u2, -half_fd, inner_z_min), pt(u2, -half_fd, inner_z_max));
            add_edge(pt(u3, -half_fd, inner_z_min), pt(u3, -half_fd, inner_z_max));
            add_edge(pt(u4, -half_fd, inner_z_min), pt(u4, -half_fd, inner_z_max));

            // Left bay (Fixed sash)
            append_sash(inner_u_min, u1, inner_z_min, inner_z_max, false, false);
            // Center bay (Operable sash with handle)
            append_sash(u2, u3, inner_z_min, inner_z_max, true, true);
            // Right bay (Fixed sash)
            append_sash(u4, inner_u_max, inner_z_min, inner_z_max, false, false);
        } else if (width >= 0.85 && inner_w > 0.4) {
            // 2-bay standard architectural window (Fixed Left, Operable Right with Handle)
            const auto mullion_w = 0.038;
            const auto half_mw = mullion_w / 2.0;

            // Central vertical mullion (impost)
            append_box(-half_mw, half_mw, -half_fd, half_fd, inner_z_min, inner_z_max);

            // Mullion feature edges
            add_edge(pt(-half_mw, half_fd, inner_z_min), pt(-half_mw, half_fd, inner_z_max));
            add_edge(pt(half_mw, half_fd, inner_z_min), pt(half_mw, half_fd, inner_z_max));
            add_edge(pt(-half_mw, -half_fd, inner_z_min), pt(-half_mw, -half_fd, inner_z_max));
            add_edge(pt(half_mw, -half_fd, inner_z_min), pt(half_mw, -half_fd, inner_z_max));

            // Left bay (Fixed sash)
            append_sash(inner_u_min, -half_mw, inner_z_min, inner_z_max, false, false);
            // Right bay (Operable sash with handle on the mullion-side)
            append_sash(half_mw, inner_u_max, inner_z_min, inner_z_max, true, true);
        } else {
            // Single-bay window (Full operable sash with handle on the right)
            append_sash(inner_u_min, inner_u_max, inner_z_min, inner_z_max, true, false);
        }
    } else {
        // Door: 3-sided frame (jambs + head), slim floor threshold, recessed leaf panel, panel accents, and lever handle
        const auto frame_w = std::min(0.06, width * 0.12);
        const auto frame_d = std::clamp(wall_thickness * 0.55, 0.07, 0.14);
        const auto half_fd = frame_d / 2.0;

        // Frame: Left jamb, Right jamb, Top head
        append_box(-half_width, -half_width + frame_w, -half_fd, half_fd, bottom, top);
        append_box(half_width - frame_w, half_width, -half_fd, half_fd, bottom, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, top - frame_w, top);

        // Feature edges: Door frame outer perimeter (front and back)
        add_edge(pt(-half_width, half_fd, bottom), pt(-half_width, half_fd, top));
        add_edge(pt(half_width, half_fd, bottom), pt(half_width, half_fd, top));
        add_edge(pt(-half_width, half_fd, top), pt(half_width, half_fd, top));
        add_edge(pt(-half_width, -half_fd, bottom), pt(-half_width, -half_fd, top));
        add_edge(pt(half_width, -half_fd, bottom), pt(half_width, -half_fd, top));
        add_edge(pt(-half_width, -half_fd, top), pt(half_width, -half_fd, top));

        // Feature edges: Door frame inner jambs
        add_edge(pt(-half_width + frame_w, half_fd, bottom), pt(-half_width + frame_w, half_fd, top - frame_w));
        add_edge(pt(half_width - frame_w, half_fd, bottom), pt(half_width - frame_w, half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, half_fd, top - frame_w), pt(half_width - frame_w, half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, -half_fd, bottom), pt(-half_width + frame_w, -half_fd, top - frame_w));
        add_edge(pt(half_width - frame_w, -half_fd, bottom), pt(half_width - frame_w, -half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, -half_fd, top - frame_w), pt(half_width - frame_w, -half_fd, top - frame_w));

        // Low threshold along the floor
        const auto threshold_h = 0.015;
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, bottom, bottom + threshold_h);

        // Main door leaf (panel)
        const auto reveal = 0.005;
        const auto leaf_u_min = -half_width + frame_w + reveal;
        const auto leaf_u_max = half_width - frame_w - reveal;
        const auto leaf_z_min = bottom + threshold_h;
        const auto leaf_z_max = top - frame_w - reveal;
        const auto leaf_t = 0.042;
        const auto half_lt = leaf_t / 2.0;
        append_box(leaf_u_min, leaf_u_max, -half_lt, half_lt, leaf_z_min, leaf_z_max);

        // Feature edges: Door leaf perimeter (front & back)
        add_rect(leaf_u_min, leaf_u_max, half_lt, leaf_z_min, leaf_z_max);
        add_rect(leaf_u_min, leaf_u_max, -half_lt, leaf_z_min, leaf_z_max);

        // Architectural door panel reliefs (embossed upper and lower panels)
        const auto leaf_w = leaf_u_max - leaf_u_min;
        if (leaf_w > 0.35 && height >= 1.6) {
            const auto panel_margin = std::max(0.06, leaf_w * 0.14);
            const auto pu_min = leaf_u_min + panel_margin;
            const auto pu_max = leaf_u_max - panel_margin;
            const auto mid_z = bottom + (height * 0.44);

            // Lower panel (front and back slight relief)
            append_box(pu_min, pu_max, -half_lt - 0.004, half_lt + 0.004, leaf_z_min + 0.10, mid_z - 0.06);
            add_rect(pu_min, pu_max, half_lt + 0.004, leaf_z_min + 0.10, mid_z - 0.06);
            add_rect(pu_min, pu_max, -half_lt - 0.004, leaf_z_min + 0.10, mid_z - 0.06);

            // Upper panel
            append_box(pu_min, pu_max, -half_lt - 0.004, half_lt + 0.004, mid_z + 0.06, leaf_z_max - 0.10);
            add_rect(pu_min, pu_max, half_lt + 0.004, mid_z + 0.06, leaf_z_max - 0.10);
            add_rect(pu_min, pu_max, -half_lt - 0.004, mid_z + 0.06, leaf_z_max - 0.10);
        }

        // Door handle & escutcheon plate
        const auto z_handle = bottom + std::clamp(height * 0.48, 0.95, 1.05);
        const auto u_latch = half_width - frame_w - 0.07;
        if (u_latch > leaf_u_min + 0.1) {
            // Escutcheon plate
            append_box(u_latch - 0.016, u_latch + 0.016, -half_lt - 0.008, half_lt + 0.008, z_handle - 0.065, z_handle + 0.065);
            add_rect(u_latch - 0.016, u_latch + 0.016, half_lt + 0.008, z_handle - 0.065, z_handle + 0.065);
            add_rect(u_latch - 0.016, u_latch + 0.016, -half_lt - 0.008, z_handle - 0.065, z_handle + 0.065);

            // Front lever handle
            append_box(u_latch - 0.085, u_latch + 0.01, half_lt + 0.008, half_lt + 0.045, z_handle - 0.01, z_handle + 0.012);
            add_edge(pt(u_latch, half_lt + 0.026, z_handle), pt(u_latch - 0.08, half_lt + 0.026, z_handle));

            // Back lever handle
            append_box(u_latch - 0.085, u_latch + 0.01, -half_lt - 0.045, -half_lt - 0.008, z_handle - 0.01, z_handle + 0.012);
            add_edge(pt(u_latch, -half_lt - 0.026, z_handle), pt(u_latch - 0.08, -half_lt - 0.026, z_handle));
        }
    }
    return dto;
}

inline std::map<ElementId, double> level_elevation_map(const Document& document) {
    std::map<ElementId, double> elevations;
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            elevations[element.id()] = safe_value(level->elevation_meters);
        }
    }
    return elevations;
}

inline double level_elevation(const std::map<ElementId, double>& levels, ElementId level_id, double fallback = 0.0) {
    const auto found = levels.find(level_id);
    return found == levels.end() ? fallback : found->second;
}

inline double resolved_wall_base_elevation(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    const auto level_id = wall.base_level_id != 0 ? wall.base_level_id : wall.level_id;
    return level_elevation(levels, level_id, 0.0) + wall.base_offset_meters;
}

inline double resolved_wall_height(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    if (wall.height_mode == tbe::core::WallHeightMode::TopLevel && wall.top_level_id != 0) {
        const auto top = level_elevation(levels, wall.top_level_id, 0.0) + wall.top_offset_meters;
        return std::max(0.01, top - resolved_wall_base_elevation(wall, levels));
    }
    return std::max(0.01, wall.height_meters);
}

inline RenderSceneObjectDTO make_object_dto(
    ElementId element_id,
    ApiElementKind kind,
    ElementId level_id,
    std::uint64_t revision,
    RenderSceneMeshDTO mesh,
    std::string material_category,
    std::map<std::string, std::string> metadata = {},
    bool selectable = true,
    bool visible_by_default = true
) {
    RenderSceneObjectDTO object;
    object.element_id = to_id(element_id);
    object.kind = kind;
    object.level_id = to_id(level_id);
    object.selectable = selectable;
    object.visible_by_default = visible_by_default;
    object.revision = revision;
    object.mesh = std::move(mesh);
    object.material_category = std::move(material_category);
    object.metadata = std::move(metadata);
    object.bounds = make_bounds3d(object.mesh.positions);
    return object;
}

inline double section_cross(Point2 left, Point2 right) {
    return left.x * right.y - left.y * right.x;
}

inline double section_dot(Point2 left, Point2 right) {
    return left.x * right.x + left.y * right.y;
}

inline RenderSceneMeshDTO make_section_box(double x_min, double x_max, double y_min, double y_max, double z_min, double z_max, std::uint64_t material_id) {
    RenderSceneMeshDTO mesh;
    mesh.positions = {
        {.x = x_min, .y = y_min, .z = z_min}, {.x = x_max, .y = y_min, .z = z_min},
        {.x = x_max, .y = y_max, .z = z_min}, {.x = x_min, .y = y_max, .z = z_min},
        {.x = x_min, .y = y_min, .z = z_max}, {.x = x_max, .y = y_min, .z = z_max},
        {.x = x_max, .y = y_max, .z = z_max}, {.x = x_min, .y = y_max, .z = z_max},
    };
    const std::array<std::uint32_t, 36> indices{
        0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6,
        0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2,
        2, 6, 7, 2, 7, 3, 4, 0, 3, 4, 3, 7,
    };
    mesh.indices.assign(indices.begin(), indices.end());
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
    return mesh;
}

inline RenderSceneMeshDTO make_section_ribbon(
    double start_x,
    double start_z,
    double end_x,
    double end_z,
    std::uint64_t material_id,
    double half_width = 0.025,
    double half_depth = 0.03
) {
    const auto dx = end_x - start_x;
    const auto dz = end_z - start_z;
    const auto length = std::sqrt((dx * dx) + (dz * dz));
    if (length <= 1.0e-8) return {};
    const auto normal_x = -dz / length * half_width;
    const auto normal_z = dx / length * half_width;
    const auto first_a = Vec3{.x = start_x + normal_x, .y = -half_depth, .z = start_z + normal_z};
    const auto first_b = Vec3{.x = start_x - normal_x, .y = -half_depth, .z = start_z - normal_z};
    const auto second_a = Vec3{.x = end_x + normal_x, .y = -half_depth, .z = end_z + normal_z};
    const auto second_b = Vec3{.x = end_x - normal_x, .y = -half_depth, .z = end_z - normal_z};
    RenderSceneMeshDTO mesh;
    mesh.positions = {
        first_a, second_a, second_b, first_b,
        Vec3{.x = first_a.x, .y = half_depth, .z = first_a.z},
        Vec3{.x = second_a.x, .y = half_depth, .z = second_a.z},
        Vec3{.x = second_b.x, .y = half_depth, .z = second_b.z},
        Vec3{.x = first_b.x, .y = half_depth, .z = first_b.z},
    };
    const std::array<std::uint32_t, 36> indices{
        0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6,
        0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2,
        2, 6, 7, 2, 7, 3, 4, 0, 3, 4, 3, 7,
    };
    mesh.indices.assign(indices.begin(), indices.end());
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
    return mesh;
}

} // namespace tbe::api::detail
