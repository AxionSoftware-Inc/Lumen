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
std::string floor_surface_key(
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

std::vector<Vec3> mesh_positions(const tbe::core::MeshBuffer& mesh) {
    std::vector<Vec3> positions;
    positions.reserve(mesh.vertices.size());
    for (const auto& vertex : mesh.vertices) {
        positions.push_back(to_vec3(vertex));
    }
    return positions;
}


bool render_scene_stage_includes_kind(RenderSceneStage stage, ApiElementKind kind) {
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

bool has_exact_ifc_geometry(const Element& element) {
    const auto found = element.metadata().find("ifc_exact_geometry");
    return found != element.metadata().end() && found->second.value == "true";
}

std::string_view ifc_entity_type(const Element& element) {
    const auto found = element.metadata().find("ifc_entity");
    return found == element.metadata().end() ? std::string_view{} : found->second.value;
}

bool is_small_ifc_detail_proxy(const Element& element) {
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

bool is_runtime_hidden_ifc_proxy(const Element& element, RenderSceneDetail detail) {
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

RenderSceneMeshDTO mesh_dto_from_mesh_buffer(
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

std::size_t interactive_triangle_budget(
    const Element& element,
    const tbe::core::MeshBuffer& mesh,
    RenderSceneDetail detail
) {
    constexpr std::size_t kDetailTriangleBudget = 128;
    if (detail == RenderSceneDetail::Exact || !is_small_ifc_detail_proxy(element)) return 0;
    const auto budget = kDetailTriangleBudget;
    return mesh.indices.size() / 3 > budget
        ? budget
        : 0;
}

RenderSceneMeshDTO make_flat_polygon_mesh(const std::vector<tbe::core::Point2>& polygon, double z, double thickness = 0.02) {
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
    return dto;
}

RenderSceneMeshDTO make_opening_mesh(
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

std::map<ElementId, double> level_elevation_map(const Document& document) {
    std::map<ElementId, double> elevations;
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            elevations[element.id()] = safe_value(level->elevation_meters);
        }
    }
    return elevations;
}

double level_elevation(const std::map<ElementId, double>& levels, ElementId level_id, double fallback = 0.0) {
    const auto found = levels.find(level_id);
    return found == levels.end() ? fallback : found->second;
}

double resolved_wall_base_elevation(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    const auto level_id = wall.base_level_id != 0 ? wall.base_level_id : wall.level_id;
    return level_elevation(levels, level_id, 0.0) + wall.base_offset_meters;
}

double resolved_wall_height(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    if (wall.height_mode == tbe::core::WallHeightMode::TopLevel && wall.top_level_id != 0) {
        const auto top = level_elevation(levels, wall.top_level_id, 0.0) + wall.top_offset_meters;
        return std::max(0.01, top - resolved_wall_base_elevation(wall, levels));
    }
    return std::max(0.01, wall.height_meters);
}

RenderSceneObjectDTO make_object_dto(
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

// Layer assemblies are deliberately sent as compact semantic metadata. The
// viewport can draw a plan cut/pattern from this profile without receiving a
// separate mesh for every layer and without duplicating the profile for each
// triangle.
std::string layer_profile(const std::vector<tbe::core::WallAssemblyLayer>& layers) {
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

std::string wall_layer_profile(const Document& document, const tbe::core::WallData& wall) {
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

std::string wall_centerline_points_string(const tbe::core::WallData& wall) {
    const auto points = wall_centerline_points(wall);
    std::ostringstream result;
    result << std::setprecision(12);
    for (std::size_t index = 0; index < points.size(); ++index) {
        if (index != 0) result << ';';
        result << points[index].x << ',' << points[index].y;
    }
    return result.str();
}

std::string polygon_points_string(const std::vector<Point2>& polygon) {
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
std::string wall_profile_corners(const tbe::core::WallData& wall) {
    // Mesh generation, plan projection and feature-edge metadata must never
    // derive their own wall footprint.  In mixed curved/straight joins that
    // used to make one subsystem see the raw arc while another saw a mitered
    // cap, which produced both visible seams and unstable overlay depth.
    return polygon_points_string(
        tbe::core::GeometryService{}.build_wall_footprint(wall));
}

Vec3 wall_feature_point(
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

std::vector<RenderSceneFeatureEdgeDTO> wall_feature_edges(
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
        for (std::size_t index = 0; index < profile.polygon.size(); ++index) {
            const auto& first = profile.polygon[index];
            const auto& second = profile.polygon[(index + 1) % profile.polygon.size()];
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

std::vector<RenderSceneFeatureEdgeDTO> roof_feature_edges(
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

std::vector<RenderSceneFeatureEdgeDTO> stair_feature_edges(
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

std::string wall_type_category_name(tbe::core::WallTypeCategory category) {
    switch (category) {
    case tbe::core::WallTypeCategory::Interior: return "Interior";
    case tbe::core::WallTypeCategory::Exterior: return "Exterior";
    case tbe::core::WallTypeCategory::Generic: return "Generic";
    }
    return "Generic";
}

double section_cross(Point2 left, Point2 right) {
    return left.x * right.y - left.y * right.x;
}

double section_dot(Point2 left, Point2 right) {
    return left.x * right.x + left.y * right.y;
}

RenderSceneMeshDTO make_section_box(double x_min, double x_max, double y_min, double y_max, double z_min, double z_max, std::uint64_t material_id) {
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

RenderSceneMeshDTO make_section_ribbon(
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

void append_section_object(
    RenderSceneDTO& scene,
    ElementId source_id,
    ApiElementKind kind,
    ElementId level_id,
    std::size_t layer_index,
    RenderSceneMeshDTO mesh,
    std::map<std::string, std::string> metadata,
    std::size_t fragment_index = 0
) {
    metadata["section_source_id"] = std::to_string(source_id);
    metadata["section_layer_index"] = std::to_string(layer_index);
    metadata["section_fragment_index"] = std::to_string(fragment_index);
    auto object = make_object_dto(
        9000000000000000ULL + (source_id * 10000ULL) +
            (static_cast<ElementId>(layer_index) * 100ULL) +
            static_cast<ElementId>(fragment_index),
        kind,
        level_id,
        1,
        std::move(mesh),
        kind == ApiElementKind::Wall ? "wall" : "structural",
        std::move(metadata),
        false,
        true
    );
    scene.vertex_count += object.mesh.positions.size();
    scene.index_count += object.mesh.indices.size();
    scene.objects.push_back(std::move(object));
}

bool section_line_intersection(Point2 section_start, Point2 section_direction, Point2 wall_start, Point2 wall_direction, double& section_parameter, double& wall_parameter) {
    const auto denominator = section_cross(section_direction, wall_direction);
    if (std::abs(denominator) <= 1.0e-9) return false;
    const auto delta = Point2{.x = wall_start.x - section_start.x, .y = wall_start.y - section_start.y};
    section_parameter = section_cross(delta, wall_direction) / denominator;
    wall_parameter = section_cross(delta, section_direction) / denominator;
    return true;
}

std::vector<tbe::core::WallAssemblyLayer> section_wall_layers(const Document& document, const tbe::core::WallData& wall) {
    // WallTypeData is canonical. Keep the legacy assembly fallback only for a
    // raw compatibility document, and never let it shadow a valid wall type
    // if an old payload happens to contain both references.
    if (wall.wall_type_id != 0) {
        if (const auto* wall_type = document.get_wall_type(wall.wall_type_id)) return wall_type->layers;
    }
    if (wall.assembly_id != 0) {
        if (const auto* assembly = document.get_layered_assembly(wall.assembly_id)) return assembly->layers;
    }
    return {tbe::core::WallAssemblyLayer{.material_id = 0, .thickness_meters = wall.thickness_meters}};
}

RenderSceneDTO build_section_scene(const Document& document, Vec2 start, Vec2 end) {
    const auto section_start = Point2{.x = start.x, .y = start.y};
    const auto section_end = Point2{.x = end.x, .y = end.y};
    const auto direction = Point2{.x = section_end.x - section_start.x, .y = section_end.y - section_start.y};
    const auto section_length = std::sqrt(section_dot(direction, direction));
    if (section_length <= 1.0e-9) throw std::invalid_argument("section line must have positive length");
    const auto unit = Point2{.x = direction.x / section_length, .y = direction.y / section_length};
    const auto levels = level_elevation_map(document);
    RenderSceneDTO scene;
    scene.scene_version = 2;
    scene.units = "meters";
    scene.coordinate_system = "Section distance X, Z elevation";
    // Keep the section definition in the returned scene as well. This lets
    // the Project Browser continue to expose the active section after the
    // viewport has switched from the plan scene to the generated cut scene.
    scene.sections.push_back(RenderSceneSectionDTO{
        .name = "Current Section",
        .start = start,
        .end = end,
    });
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level()) {
            scene.levels.push_back(RenderSceneLevelDTO{.level_id = to_id(element.id()), .name = level->name, .elevation_meters = level->elevation_meters, .default_wall_height_meters = level->default_wall_height_meters});
        }
    }
    for (const auto& [material_id, material] : document.materials()) {
        scene.materials.push_back(RenderSceneMaterialDTO{.id = to_id(material_id), .name = material.name, .category = to_api_material_category(material.category), .display_color = material.display_color});
    }

    // A concave L/U footprint can cross the section line in several disjoint
    // spans. Pair sorted crossings instead of filling from the first to the
    // last one, otherwise a section incorrectly bridges a courtyard/notch.
    const auto polygon_intervals = [&](const std::vector<Point2>& polygon) {
        std::vector<double> intersections;
        for (std::size_t index = 0; index < polygon.size(); ++index) {
            const auto edge_start = polygon[index];
            const auto edge_end = polygon[(index + 1) % polygon.size()];
            double section_parameter = 0.0;
            double edge_parameter = 0.0;
            if (section_line_intersection(section_start, direction, edge_start,
                                          Point2{.x = edge_end.x - edge_start.x,
                                                 .y = edge_end.y - edge_start.y},
                                          section_parameter, edge_parameter) &&
                section_parameter >= -1.0e-6 && section_parameter <= 1.0 + 1.0e-6 &&
                edge_parameter >= -1.0e-6 && edge_parameter <= 1.0 + 1.0e-6) {
                intersections.push_back(section_parameter * section_length);
            }
        }
        std::sort(intersections.begin(), intersections.end());
        intersections.erase(
            std::unique(intersections.begin(), intersections.end(), [](double left, double right) {
                return std::abs(left - right) <= 1.0e-6;
            }),
            intersections.end()
        );
        std::vector<std::pair<double, double>> intervals;
        for (std::size_t index = 0; index + 1 < intersections.size(); index += 2) {
            if (intersections[index + 1] - intersections[index] > 1.0e-6) {
                intervals.emplace_back(intersections[index], intersections[index + 1]);
            }
        }
        return intervals;
    };

    auto append_horizontal_layers = [&](const std::vector<Point2>& polygon,
                                        ElementId source_id,
                                        ApiElementKind kind,
                                        ElementId level_id,
                                        double base_z,
                                        ElementId assembly_id,
                                        ElementId fallback_material_id,
                                        std::string section_kind) {
        const auto intervals = polygon_intervals(polygon);
        if (intervals.empty()) return;

        std::vector<tbe::core::WallAssemblyLayer> layers;
        if (assembly_id != 0) {
            if (const auto* assembly = document.get_layered_assembly(assembly_id)) {
                layers = assembly->layers;
            }
        }
        if (layers.empty()) {
            layers.push_back(tbe::core::WallAssemblyLayer{
                .material_id = fallback_material_id,
                .thickness_meters = 0.02,
            });
        }
        auto z = base_z;
        for (std::size_t index = 0; index < layers.size(); ++index) {
            const auto thickness = std::max(0.005, layers[index].thickness_meters);
            const auto next_z = z + thickness;
            for (std::size_t interval_index = 0;
                 interval_index < intervals.size(); ++interval_index) {
                const auto [section_start_x, section_end_x] = intervals[interval_index];
                append_section_object(
                    scene, source_id, kind, level_id, index,
                    make_section_box(section_start_x, section_end_x, -0.03, 0.03,
                                     z, next_z, layers[index].material_id),
                    {{"section_kind", section_kind},
                     {"layer_thickness_meters", std::to_string(thickness)},
                     {"assembly_id", std::to_string(assembly_id)}},
                    interval_index);
            }
            z = next_z;
        }
    };

    // Sloped roof meshes are already authoritative geometry. Intersect their
    // triangles with the vertical section plane so a section shows the real
    // pitched profile instead of a flat proxy at the roof level.
    const auto append_sloped_roof_cut = [&](const tbe::core::RoofData& roof,
                                            ElementId source_id) {
        if (roof.mesh.indices.empty() || roof.mesh.vertices.empty()) return false;
        const auto base_z = level_elevation(levels, roof.level_id, 0.0);
        auto fallback_material = roof.material_id;
        if (fallback_material == 0 && roof.assembly_id != 0) {
            if (const auto* assembly = document.get_layered_assembly(roof.assembly_id);
                assembly != nullptr && !assembly->layers.empty()) {
                fallback_material = assembly->layers.front().material_id;
            }
        }
        struct Segment {
            double start_x{};
            double start_z{};
            double end_x{};
            double end_z{};
            ElementId material_id{};
        };
        std::vector<Segment> segments;
        const auto add_segment = [&](Point3 first, Point3 second,
                                     ElementId material_id) {
            const auto first_x = section_dot(
                Point2{.x = first.x - section_start.x,
                       .y = first.y - section_start.y}, unit);
            const auto second_x = section_dot(
                Point2{.x = second.x - section_start.x,
                       .y = second.y - section_start.y}, unit);
            if (std::hypot(second_x - first_x, second.z - first.z) <= 1.0e-6) {
                return;
            }
            Segment candidate{
                .start_x = first_x,
                .start_z = first.z,
                .end_x = second_x,
                .end_z = second.z,
                .material_id = material_id,
            };
            if (candidate.end_x < candidate.start_x ||
                (std::abs(candidate.end_x - candidate.start_x) <= 1.0e-6 &&
                 candidate.end_z < candidate.start_z)) {
                std::swap(candidate.start_x, candidate.end_x);
                std::swap(candidate.start_z, candidate.end_z);
            }
            const auto duplicate = std::any_of(
                segments.begin(), segments.end(), [&](const Segment& existing) {
                    return existing.material_id == candidate.material_id &&
                        std::abs(existing.start_x - candidate.start_x) <= 1.0e-5 &&
                        std::abs(existing.start_z - candidate.start_z) <= 1.0e-5 &&
                        std::abs(existing.end_x - candidate.end_x) <= 1.0e-5 &&
                        std::abs(existing.end_z - candidate.end_z) <= 1.0e-5;
                });
            if (!duplicate) segments.push_back(candidate);
        };

        for (std::size_t index = 0; index + 2 < roof.mesh.indices.size(); index += 3) {
            const auto first_index = roof.mesh.indices[index];
            const auto second_index = roof.mesh.indices[index + 1];
            const auto third_index = roof.mesh.indices[index + 2];
            if (first_index >= roof.mesh.vertices.size() ||
                second_index >= roof.mesh.vertices.size() ||
                third_index >= roof.mesh.vertices.size()) {
                continue;
            }
            const std::array<Point3, 3> triangle{
                Point3{.x = roof.mesh.vertices[first_index].x,
                       .y = roof.mesh.vertices[first_index].y,
                       .z = roof.mesh.vertices[first_index].z + base_z},
                Point3{.x = roof.mesh.vertices[second_index].x,
                       .y = roof.mesh.vertices[second_index].y,
                       .z = roof.mesh.vertices[second_index].z + base_z},
                Point3{.x = roof.mesh.vertices[third_index].x,
                       .y = roof.mesh.vertices[third_index].y,
                       .z = roof.mesh.vertices[third_index].z + base_z},
            };
            const auto plane_distance = [&](Point3 point) {
                return section_cross(direction, Point2{
                    .x = point.x - section_start.x,
                    .y = point.y - section_start.y,
                }) / section_length;
            };
            std::array<double, 3> distances{
                plane_distance(triangle[0]), plane_distance(triangle[1]),
                plane_distance(triangle[2]),
            };
            std::vector<Point3> intersections;
            const auto append_unique = [&](Point3 point) {
                const auto already_present = std::any_of(
                    intersections.begin(), intersections.end(),
                    [&](Point3 existing) {
                        return std::abs(existing.x - point.x) <= 1.0e-6 &&
                            std::abs(existing.y - point.y) <= 1.0e-6 &&
                            std::abs(existing.z - point.z) <= 1.0e-6;
                    });
                if (!already_present) intersections.push_back(point);
            };
            for (const auto& [first_edge, second_edge] :
                 std::array<std::pair<std::size_t, std::size_t>, 3>{
                     std::pair{0U, 1U}, std::pair{1U, 2U}, std::pair{2U, 0U}}) {
                const auto first_distance = distances[first_edge];
                const auto second_distance = distances[second_edge];
                if (std::abs(first_distance) <= 1.0e-8) {
                    append_unique(triangle[first_edge]);
                }
                if ((first_distance < -1.0e-8 && second_distance > 1.0e-8) ||
                    (first_distance > 1.0e-8 && second_distance < -1.0e-8)) {
                    const auto t = first_distance / (first_distance - second_distance);
                    const auto& first = triangle[first_edge];
                    const auto& second = triangle[second_edge];
                    append_unique(Point3{
                        .x = first.x + ((second.x - first.x) * t),
                        .y = first.y + ((second.y - first.y) * t),
                        .z = first.z + ((second.z - first.z) * t),
                    });
                }
            }
            if (intersections.size() < 2) continue;
            std::size_t first = 0;
            std::size_t second = 1;
            auto farthest_distance = -1.0;
            for (std::size_t left = 0; left < intersections.size(); ++left) {
                for (std::size_t right = left + 1; right < intersections.size(); ++right) {
                    const auto distance = std::pow(intersections[right].x - intersections[left].x, 2.0) +
                        std::pow(intersections[right].y - intersections[left].y, 2.0) +
                        std::pow(intersections[right].z - intersections[left].z, 2.0);
                    if (distance > farthest_distance) {
                        farthest_distance = distance;
                        first = left;
                        second = right;
                    }
                }
            }
            const auto triangle_material_index = index / 3;
            const auto material_id = triangle_material_index < roof.mesh.triangle_material_ids.size() &&
                    roof.mesh.triangle_material_ids[triangle_material_index] != 0
                ? roof.mesh.triangle_material_ids[triangle_material_index]
                : fallback_material;
            add_segment(intersections[first], intersections[second], material_id);
        }
        for (std::size_t index = 0; index < segments.size(); ++index) {
            const auto& segment = segments[index];
            append_section_object(
                scene, source_id, ApiElementKind::Roof, roof.level_id, 0,
                make_section_ribbon(segment.start_x, segment.start_z,
                                    segment.end_x, segment.end_z,
                                    segment.material_id),
                {{"section_kind", "RoofSlopeCut"},
                 {"assembly_id", std::to_string(roof.assembly_id)}},
                index);
        }
        return !segments.empty();
    };

    for (const auto& [system_id, system] : document.floor_systems()) {
        append_horizontal_layers(system.boundary_polygon, system_id,
                                 ApiElementKind::FloorSystem, system.level_id,
                                 level_elevation(levels, system.level_id, 0.0),
                                 system.assembly_id, 0, "FloorCut");
    }
    for (const auto& [system_id, system] : document.ceiling_systems()) {
        append_horizontal_layers(
            system.boundary_polygon, system_id, ApiElementKind::CeilingSystem,
            system.level_id,
            level_elevation(levels, system.level_id, 0.0) +
                system.height_offset_meters,
            system.assembly_id, 0, "CeilingCut");
    }
    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall()) {
            const auto wall_direction = Point2{.x = wall->axis.end.x - wall->axis.start.x, .y = wall->axis.end.y - wall->axis.start.y};
            double section_parameter = 0.0;
            double wall_parameter = 0.0;
            const auto layers = section_wall_layers(document, *wall);
            const auto base_z = resolved_wall_base_elevation(*wall, levels);
            const auto height = resolved_wall_height(*wall, levels);
            const auto total_thickness = std::accumulate(layers.begin(), layers.end(), 0.0, [](double value, const auto& layer) { return value + layer.thickness_meters; });
            const auto wall_length = std::sqrt(section_dot(wall_direction, wall_direction));
            auto add_wall_layers = [&](double center,
                                       double width,
                                       const tbe::core::HostedOpening* opening) {
                auto cursor = center - width * 0.5;
                for (std::size_t index = 0; index < layers.size(); ++index) {
                    const auto next = cursor + layers[index].thickness_meters / std::max(total_thickness, 1.0e-9) * width;
                    const auto append_piece = [&](double z_min, double z_max, std::size_t fragment_index) {
                        if (z_max - z_min <= 1.0e-6) return;
                        std::map<std::string, std::string> metadata{
                            {"section_kind", "WallCut"},
                            {"layer_profile", wall_layer_profile(document, *wall)},
                            {"wall_type_category", wall->wall_type_id == 0 ? "Generic" : wall_type_category_name(document.get_wall_type(wall->wall_type_id)->category)},
                        };
                        if (opening != nullptr) {
                            metadata["section_opening_id"] = std::to_string(opening->element_id);
                        }
                        append_section_object(
                            scene, element.id(), ApiElementKind::Wall,
                            wall->level_id, index,
                            make_section_box(cursor, next, -0.03, 0.03,
                                             z_min, z_max,
                                             layers[index].material_id),
                            std::move(metadata), fragment_index);
                    };
                    if (opening == nullptr) {
                        append_piece(base_z, base_z + height, 0);
                    } else {
                        const auto opening_bottom = std::clamp(
                            base_z + opening->vertical_offset_meters + opening->sill_height_meters,
                            base_z, base_z + height);
                        const auto opening_top = std::clamp(
                            opening_bottom + opening->height_meters,
                            base_z, base_z + height);
                        append_piece(base_z, opening_bottom, 0);
                        append_piece(opening_top, base_z + height, 1);
                    }
                    cursor = next;
                }
            };
            if (section_line_intersection(section_start, direction, wall->axis.start, wall_direction, section_parameter, wall_parameter) && section_parameter >= -1.0e-6 && section_parameter <= 1.0 + 1.0e-6 && wall_parameter >= -1.0e-6 && wall_parameter <= 1.0 + 1.0e-6) {
                const auto station = wall_parameter * wall_length;
                const tbe::core::HostedOpening* opening_at_cut = nullptr;
                for (const auto& opening : wall->openings) {
                    const auto opening_start = opening.offset_meters - (opening.width_meters * 0.5);
                    const auto opening_end = opening.offset_meters + (opening.width_meters * 0.5);
                    if (station >= opening_start - 1.0e-6 &&
                        station <= opening_end + 1.0e-6) {
                        opening_at_cut = &opening;
                        break;
                    }
                }
                add_wall_layers(section_parameter * section_length,
                                total_thickness, opening_at_cut);
            } else if (std::abs(section_cross(direction, Point2{.x = wall->axis.start.x - section_start.x, .y = wall->axis.start.y - section_start.y})) <= wall->thickness_meters * section_length) {
                const auto a = section_dot(Point2{.x = wall->axis.start.x - section_start.x, .y = wall->axis.start.y - section_start.y}, unit);
                const auto b = section_dot(Point2{.x = wall->axis.end.x - section_start.x, .y = wall->axis.end.y - section_start.y}, unit);
                auto cursor = std::min(a, b);
                const auto end_cursor = std::max(a, b);
                for (std::size_t index = 0; index < layers.size(); ++index) {
                    const auto next = cursor + layers[index].thickness_meters / std::max(total_thickness, 1.0e-9) * (end_cursor - std::min(a, b));
                    append_section_object(scene, element.id(), ApiElementKind::Wall, wall->level_id, index, make_section_box(cursor, next, -0.03, 0.03, base_z, base_z + height, layers[index].material_id), {{"section_kind", "WallAlong"}, {"layer_profile", wall_layer_profile(document, *wall)}});
                    cursor = next;
                }
            }
        } else if (const auto* slab = element.slab()) {
            const auto intervals = polygon_intervals(slab->boundary_polygon);
            if (intervals.empty()) continue;
            std::vector<tbe::core::WallAssemblyLayer> layers;
            if (slab->assembly_id != 0) {
                if (const auto* assembly = document.get_layered_assembly(slab->assembly_id)) layers = assembly->layers;
            }
            if (layers.empty()) layers.push_back(tbe::core::WallAssemblyLayer{.material_id = slab->material_id, .thickness_meters = slab->thickness_meters});
            const auto slab_base = level_elevation(levels, slab->level_id, 0.0) + slab->elevation_offset_meters;
            auto z = slab_base;
            for (std::size_t index = 0; index < layers.size(); ++index) {
                const auto next_z = z + layers[index].thickness_meters;
                for (std::size_t interval_index = 0;
                     interval_index < intervals.size(); ++interval_index) {
                    const auto [slab_area_start, slab_area_end] = intervals[interval_index];
                    append_section_object(scene, element.id(), ApiElementKind::Slab, slab->level_id, index, make_section_box(slab_area_start, slab_area_end, -0.03, 0.03, z, next_z, layers[index].material_id), {{"section_kind", "SlabCut"}, {"layer_thickness_meters", std::to_string(layers[index].thickness_meters)}, {"assembly_id", std::to_string(slab->assembly_id)}}, interval_index);
                }
                z = next_z;
            }
        } else if (const auto* roof = element.roof()) {
            const auto has_sloped_profile =
                roof->roof_type != tbe::core::RoofType::Flat &&
                append_sloped_roof_cut(*roof, element.id());
            if (!has_sloped_profile) {
                append_horizontal_layers(
                    roof->boundary_polygon, element.id(), ApiElementKind::Roof,
                    roof->level_id, level_elevation(levels, roof->level_id, 0.0),
                    roof->assembly_id, roof->material_id, "RoofCut");
            }
        }
    }
    scene.object_count = scene.objects.size();
    return scene;
}

RenderSceneDTO build_render_scene(
    const Document& document,
    const std::set<ElementId>* visible_level_ids,
    RenderSceneDetail detail,
    RenderSceneStage stage
) {
    RenderSceneDTO scene;
    scene.scene_version = 2;
    scene.units = "meters";
    scene.coordinate_system = "X/Y plan, Z up";

    const auto elevations = level_elevation_map(document);

    const auto mesh_for_render = [&](const tbe::core::MeshBuffer& mesh, double z_offset, const Element& owner) {
        return mesh_dto_from_mesh_buffer(
            mesh,
            z_offset,
            interactive_triangle_budget(owner, mesh, detail));
    };

    auto append_object = [&](RenderSceneObjectDTO object, const Element* source_element = nullptr) {
        if (visible_level_ids != nullptr && !visible_level_ids->contains(object.level_id.value)) {
            const auto host_level = object.metadata.find("host_render_level_id");
            if (host_level == object.metadata.end() ||
                !visible_level_ids->contains(static_cast<ElementId>(std::stoull(host_level->second)))) {
                return;
            }
        }
        if (!render_scene_stage_includes_kind(stage, object.kind)) {
            return;
        }
        const auto* source = source_element != nullptr ? source_element : document.find_ptr(object.element_id.value);
        if (source != nullptr) {
            for (const auto& [key, value] : source->metadata()) {
                object.metadata[key] = value.value;
                const auto property_key = "property." + key;
                object.metadata[property_key] = value.value;
                object.metadata[property_key + ".type"] = std::to_string(static_cast<int>(value.kind));
                if (!value.unit.empty()) object.metadata[property_key + ".unit"] = value.unit;
            }
            const auto mat_name_it = source->metadata().find("material_name");
            if (mat_name_it != source->metadata().end() && !mat_name_it->second.value.empty()) {
                object.material_category = mat_name_it->second.value;
            }
            const auto mat_color_it = source->metadata().find("material_color");
            if (mat_color_it != source->metadata().end() && !mat_color_it->second.value.empty()) {
                object.metadata["material_color"] = mat_color_it->second.value;
            }
            const auto mat_id_it = source->metadata().find("material_id");
            if (mat_id_it != source->metadata().end() && !mat_id_it->second.value.empty()) {
                object.metadata["material_id"] = mat_id_it->second.value;
            }
        }
        if (object.mesh.positions.empty() || object.mesh.indices.empty()) {
            return;
        }
        for (const auto& point : object.mesh.positions) {
            if (!is_finite_vec3(point)) {
                return;
            }
        }
        scene.vertex_count += object.mesh.positions.size();
        scene.index_count += object.mesh.indices.size();
        scene.objects.push_back(std::move(object));
    };

    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            scene.levels.push_back(RenderSceneLevelDTO{
                .level_id = to_id(element.id()),
                .name = level->name,
                .elevation_meters = level->elevation_meters,
                .default_wall_height_meters = level->default_wall_height_meters,
            });
        }
    }

    for (const auto& [material_id, material] : document.materials()) {
        scene.materials.push_back(RenderSceneMaterialDTO{
            .id = to_id(material_id),
            .name = material.name,
            .category = to_api_material_category(material.category),
            .display_color = material.display_color,
        });
    }

    for (const auto& [wall_type_id, wall_type] : document.wall_types()) {
        RenderSceneWallTypeDTO dto{
            .id = to_id(wall_type_id),
            .name = wall_type.name,
            .category = to_api_wall_type_category(wall_type.category),
            .total_thickness_meters = std::accumulate(
                wall_type.layers.begin(),
                wall_type.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        dto.layers.reserve(wall_type.layers.size());
        for (const auto& layer : wall_type.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.wall_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Floor) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = floor_surface_key(document, &assembly),
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.floor_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Roof) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "roof",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.roof_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Stair) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "stair",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.stair_types.push_back(std::move(dto));
    }

    // Default template guidance: two perpendicular cuts through the model
    // center are visible immediately in plan. The actual section scene is
    // generated only when the user requests one.
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double max_x = std::numeric_limits<double>::lowest();
    double max_y = std::numeric_limits<double>::lowest();
    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall()) {
            for (const auto& point : wall_centerline_points(*wall)) {
                min_x = std::min(min_x, point.x);
                min_y = std::min(min_y, point.y);
                max_x = std::max(max_x, point.x);
                max_y = std::max(max_y, point.y);
            }
        }
    }
    if (min_x <= max_x && min_y <= max_y) {
        const auto center_x = (min_x + max_x) * 0.5;
        const auto center_y = (min_y + max_y) * 0.5;
        // Let every default cut overrun the building shell. Besides matching
        // Revit's readable section-marker convention, this keeps exterior
        // wall intersections safely inside the finite section segment.
        const auto span = std::max(max_x - min_x, max_y - min_y);
        const auto margin = std::max(1.0, span * 0.08);
        scene.sections.push_back(RenderSceneSectionDTO{.name = "Section A", .start = {.x = min_x - margin, .y = center_y}, .end = {.x = max_x + margin, .y = center_y}});
        scene.sections.push_back(RenderSceneSectionDTO{.name = "Section B", .start = {.x = center_x, .y = min_y - margin}, .end = {.x = center_x, .y = max_y + margin}});
    }

    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall(); wall != nullptr) {
            const auto base_elevation = resolved_wall_base_elevation(*wall, elevations);
            const auto layer_profile = wall_layer_profile(document, *wall);
            const auto* wall_type = wall->wall_type_id == 0 ? nullptr : document.get_wall_type(wall->wall_type_id);
            const auto* wall_assembly = wall->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(wall->assembly_id);
            bool is_glass = document.wall_uses_glass(*wall);
            if (!is_glass && wall_type != nullptr) {
                std::string tn = wall_type->name;
                for (char& c : tn) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
                if (tn.find("glass") != std::string::npos || tn.find("shisha") != std::string::npos ||
                    tn.find("curtain") != std::string::npos || tn.find("vitraj") != std::string::npos ||
                    tn.find("oyna") != std::string::npos) {
                    is_glass = true;
                }
            }
            if (!is_glass && wall_assembly != nullptr) {
                std::string an = wall_assembly->name;
                for (char& c : an) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
                if (an.find("glass") != std::string::npos || an.find("shisha") != std::string::npos ||
                    an.find("curtain") != std::string::npos || an.find("vitraj") != std::string::npos ||
                    an.find("oyna") != std::string::npos) {
                    is_glass = true;
                }
            }
            if (!is_glass && (layer_profile.find("Glass") != std::string::npos || layer_profile.find("glass") != std::string::npos ||
                              layer_profile.find("Shisha") != std::string::npos || layer_profile.find("shisha") != std::string::npos)) {
                is_glass = true;
            }
            auto wall_object = make_object_dto(
                element.id(),
                ApiElementKind::Wall,
                wall->level_id,
                element.revision(),
                mesh_for_render(wall->geometry.mesh, base_elevation, element),
                is_glass ? "glass" : material_category_name(ApiElementKind::Wall),
                {
                    {"start_x", std::to_string(wall->axis.start.x)},
                    {"start_y", std::to_string(wall->axis.start.y)},
                    {"end_x", std::to_string(wall->axis.end.x)},
                    {"end_y", std::to_string(wall->axis.end.y)},
                    // Keep Inspector geometry derived from the same semantic
                    // centerline that owns hosted openings.  For an arc this
                    // is the true arc length, not the endpoint chord.
                    {"length_meters", std::to_string(wall->arc.has_value()
                        ? std::abs(wall->arc->radius_meters * wall->arc->sweep_radians)
                        : std::hypot(
                            wall->axis.end.x - wall->axis.start.x,
                            wall->axis.end.y - wall->axis.start.y))},
                    {"thickness_meters", std::to_string(wall->thickness_meters)},
                    {"assembly_id", std::to_string(wall->assembly_id)},
                    {"wall_type_id", std::to_string(wall->wall_type_id)},
                    {"wall_type_name", wall_type != nullptr
                        ? wall_type->name
                        : wall_assembly != nullptr ? wall_assembly->name : "Generic Wall"},
                    {"wall_type_category", wall_type != nullptr
                        ? wall_type_category_name(wall_type->category)
                        : "Generic"},
                    {"height_meters", std::to_string(resolved_wall_height(*wall, elevations))},
                    {"base_level_id", std::to_string(wall->base_level_id)},
                    {"top_level_id", std::to_string(wall->top_level_id)},
                    {"base_offset_meters", std::to_string(wall->base_offset_meters)},
                    {"top_offset_meters", std::to_string(wall->top_offset_meters)},
                    {"height_mode", wall->height_mode == tbe::core::WallHeightMode::TopLevel ? "TopLevel" : "Unconnected"},
                    {"level_locked", "true"},
                    {"is_glass", is_glass ? "true" : "false"},
                    {"layer_profile", layer_profile},
                    {"profile_corners", wall_profile_corners(*wall)},
                    {"curve_kind", wall->arc.has_value() ? "arc" : "straight"},
                    {"curve_points", wall_centerline_points_string(*wall)},
                    {"curve_center_x", wall->arc.has_value() ? std::to_string(wall->arc->center.x) : std::string{}},
                    {"curve_center_y", wall->arc.has_value() ? std::to_string(wall->arc->center.y) : std::string{}},
                    {"curve_radius_meters", wall->arc.has_value() ? std::to_string(wall->arc->radius_meters) : std::string{}},
                    {"curve_start_angle_radians", wall->arc.has_value() ? std::to_string(wall->arc->start_angle_radians) : std::string{}},
                    {"curve_sweep_radians", wall->arc.has_value() ? std::to_string(wall->arc->sweep_radians) : std::string{}},
                    {"disallow_join_start", wall->disallow_join_start ? "true" : "false"},
                    {"disallow_join_end", wall->disallow_join_end ? "true" : "false"},
                }
            );
            wall_object.feature_edges = wall_feature_edges(*wall, base_elevation);
            append_object(std::move(wall_object), &element);
            for (const auto& opening : wall->openings) {
                // Structural voids cut the host wall geometry but the cutter
                // (column/beam) is rendered once as its own authoritative
                // object. Never emit a duplicate selectable opening object.
                if (opening.kind == tbe::core::OpeningKind::StructuralVoid) continue;
                const auto opening_kind = opening.kind == tbe::core::OpeningKind::Door ? ApiElementKind::Door : ApiElementKind::Window;
                // Do not build opening meshes that the current startup stage
                // will immediately discard. Large projects request these in
                // the dedicated Openings stage, which keeps the structural
                // first frame cheap without changing the source document.
                if (!render_scene_stage_includes_kind(stage, opening_kind)) continue;
                const auto* opening_element = document.find_ptr(opening.element_id);
                const auto opening_level_id =
                    opening_element != nullptr && opening_element->door() != nullptr
                        ? opening_element->door()->level_id
                        : (opening_element != nullptr && opening_element->window() != nullptr
                               ? opening_element->window()->level_id
                               : wall->level_id);
                const auto opening_locked = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_locked
                    : (opening_element != nullptr && opening_element->window() != nullptr ? opening_element->window()->level_locked : true);
                const auto opening_level_offset = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_offset_meters
                    : (opening_element != nullptr && opening_element->window() != nullptr
                           ? opening_element->window()->level_offset_meters
                           : 0.0);
                // Hosted door/window geometry is parametric. Always rebuild
                // the lightweight panel from the authoritative opening
                // dimensions so legacy/imported meshes cannot keep an old
                // height or sill after the Inspector changes it.
                std::vector<RenderSceneFeatureEdgeDTO> opening_edges;
                std::vector<RenderSceneFeatureEdgeDTO> glass_edges;
                RenderSceneMeshDTO glass_mesh;
                const auto is_window = opening.kind == tbe::core::OpeningKind::Window;
                const auto opening_mesh = make_opening_mesh(
                    *wall,
                    opening,
                    base_elevation,
                    &opening_edges,
                    is_window ? &glass_mesh : nullptr,
                    is_window ? &glass_edges : nullptr
                );
                std::string opening_material = is_window
                    ? "window_frame"
                    : material_category_name(opening_kind);
                const auto host_op_mat = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_name");
                if (host_op_mat != element.metadata().end() && !host_op_mat->second.value.empty()) {
                    opening_material = host_op_mat->second.value;
                }
                const auto host_op_color = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_color");
                const auto host_op_id = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_id");
                std::map<std::string, std::string> opening_meta = {
                    {"host_wall_id", std::to_string(element.id())},
                    {"host_render_level_id", std::to_string(wall->level_id)},
                    {"offset_meters", std::to_string(opening.offset_meters)},
                    {"width_meters", std::to_string(opening.width_meters)},
                    {"height_meters", std::to_string(opening.height_meters)},
                    {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                    {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                    {"level_offset_meters", std::to_string(opening_level_offset)},
                    {"level_locked", opening_locked ? "true" : "false"},
                };
                if (host_op_mat != element.metadata().end()) opening_meta["material_name"] = host_op_mat->second.value;
                if (host_op_color != element.metadata().end()) opening_meta["material_color"] = host_op_color->second.value;
                if (host_op_id != element.metadata().end()) opening_meta["material_id"] = host_op_id->second.value;

                auto opening_object = make_object_dto(
                    opening.element_id,
                    opening_kind,
                    opening_level_id,
                    element.revision(),
                    std::move(opening_mesh),
                    opening_material,
                    std::move(opening_meta)
                );
                opening_object.feature_edges = std::move(opening_edges);
                append_object(std::move(opening_object), opening_element);

                if (!glass_mesh.positions.empty()) {
                    constexpr std::uint64_t kVirtualOpeningGlassTag = 0x4000000000000000ULL;
                    const auto glass_id = kVirtualOpeningGlassTag | (static_cast<std::uint64_t>(opening.element_id) << 16) | 1ULL;
                    auto glass_object = make_object_dto(
                        glass_id,
                        opening_kind,
                        opening_level_id,
                        element.revision(),
                        std::move(glass_mesh),
                        "glass",
                        {
                            {"host_wall_id", std::to_string(element.id())},
                            {"host_render_level_id", std::to_string(wall->level_id)},
                            {"parent_element_id", std::to_string(opening.element_id)},
                            {"sub_part", "glazing"},
                            {"offset_meters", std::to_string(opening.offset_meters)},
                            {"width_meters", std::to_string(opening.width_meters)},
                            {"height_meters", std::to_string(opening.height_meters)},
                            {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                            {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                            {"level_offset_meters", std::to_string(opening_level_offset)},
                            {"level_locked", opening_locked ? "true" : "false"},
                        }
                    );
                    glass_object.feature_edges = std::move(glass_edges);
                    append_object(std::move(glass_object), opening_element);
                }
            }
            continue;
        }
        if (const auto* room = element.room(); room != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Room)) continue;
            const auto& polygon = room->interior_boundary_polygon.empty()
                ? room->centerline_boundary_polygon
                : room->interior_boundary_polygon;
            if (polygon.size() >= 3) {
                const auto elevation = level_elevation(elevations, room->level_id, 0.0);
                auto boundary_ids = std::string{};
                for (std::size_t index = 0; index < room->boundary_wall_ids.size(); ++index) {
                    if (index != 0) boundary_ids += ',';
                    boundary_ids += std::to_string(room->boundary_wall_ids[index]);
                }
                auto boundary_polygon = std::string{};
                for (std::size_t index = 0; index < polygon.size(); ++index) {
                    if (index != 0) boundary_polygon += ';';
                    boundary_polygon += std::to_string(polygon[index].x) + ',' +
                        std::to_string(polygon[index].y);
                }
                const auto area = room->interior_area_square_meters > 0.0
                    ? room->interior_area_square_meters
                    : room->centerline_area_square_meters;
                const auto perimeter = room->interior_perimeter_meters > 0.0
                    ? room->interior_perimeter_meters
                    : room->centerline_perimeter_meters;
                const auto raw_name = element.name();
                const auto room_name = raw_name.empty()
                    ? ("Room " + std::to_string(element.id()))
                    : std::string(raw_name);
                const auto num_it = element.metadata().find("room_number");
                const auto room_number = num_it != element.metadata().end() && !num_it->second.value.empty()
                    ? num_it->second.value
                    : std::to_string(element.id());

                double room_height = 3.0;
                const auto* lvl_elem = document.find_ptr(room->level_id);
                if (lvl_elem != nullptr && lvl_elem->level() != nullptr) {
                    room_height = lvl_elem->level()->default_wall_height_meters;
                }
                if (!room->boundary_wall_ids.empty()) {
                    if (const auto* w_elem = document.find_ptr(room->boundary_wall_ids.front())) {
                        if (const auto* w = w_elem->wall()) {
                            room_height = resolved_wall_height(*w, elevations);
                        }
                    }
                }
                const auto volume = area * room_height;

                append_object(make_object_dto(
                    element.id(),
                    ApiElementKind::Room,
                    room->level_id,
                    element.revision(),
                    make_flat_polygon_mesh(polygon, elevation + 0.01, 0.01),
                    material_category_name(ApiElementKind::Room),
                    {
                        {"boundary_wall_ids", boundary_ids},
                        {"boundary_polygon", boundary_polygon},
                        {"area_m2", std::to_string(area)},
                        {"perimeter_m", std::to_string(perimeter)},
                        {"height_m", std::to_string(room_height)},
                        {"volume_m3", std::to_string(volume)},
                        {"room_name", room_name},
                        {"name", room_name},
                        {"room_number", room_number},
                    }
                ), &element);
            }
            continue;
        }
        if (const auto* slab = element.slab(); slab != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Slab)) continue;
            const auto elevation = level_elevation(elevations, slab->level_id, 0.0) + slab->elevation_offset_meters;
            const auto* assembly = slab->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(slab->assembly_id);
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Slab,
                slab->level_id,
                element.revision(),
                mesh_for_render(slab->mesh, level_elevation(elevations, slab->level_id, 0.0), element),
                material_category_name(ApiElementKind::Slab),
                {
                    {"elevation_offset_meters", std::to_string(slab->elevation_offset_meters)},
                    {"assembly_id", std::to_string(slab->assembly_id)},
                    {"floor_type", floor_surface_key(document, assembly, slab->material_id)},
                    {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
                    {"footprint_points", polygon_points_string(slab->boundary_polygon)},
                }
            ), &element);
            (void)elevation;
            continue;
        }
        if (const auto* roof = element.roof(); roof != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Roof)) continue;
            const auto roof_base_elevation = level_elevation(elevations, roof->level_id, 0.0);
            auto roof_object = make_object_dto(
                element.id(),
                ApiElementKind::Roof,
                roof->level_id,
                element.revision(),
                mesh_for_render(roof->mesh, roof_base_elevation, element),
                material_category_name(ApiElementKind::Roof),
                {
                    {"assembly_id", std::to_string(roof->assembly_id)},
                    {"material_id", std::to_string(roof->material_id)},
                    {"roof_type_name", roof->assembly_id == 0
                        ? "Generic Roof"
                        : document.get_layered_assembly(roof->assembly_id) != nullptr
                            ? document.get_layered_assembly(roof->assembly_id)->name
                            : "Generic Roof"},
                    {"roof_type", roof->roof_type == tbe::core::RoofType::SimpleGable
                        ? "SimpleGable"
                        : roof->roof_type == tbe::core::RoofType::AutoFootprint ? "AutoFootprint" : "Flat"},
                    {"slope_degrees", roof->slope_degrees.has_value() ? std::to_string(*roof->slope_degrees) : ""},
                    {"overhang_meters", roof->overhang_meters.has_value() ? std::to_string(*roof->overhang_meters) : ""},
                    {"footprint_points", polygon_points_string(roof->boundary_polygon)},
                }
            );
            roof_object.feature_edges = roof_feature_edges(*roof, roof_base_elevation);
            append_object(std::move(roof_object), &element);
            continue;
        }
        if (const auto* column = element.column(); column != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Column)) continue;
            std::string column_mat = material_category_name(ApiElementKind::Column);
            if (column->material_id != 0) {
                if (const auto* mat = document.get_material(column->material_id)) {
                    column_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Column,
                column->level_id,
                element.revision(),
                mesh_for_render(column->mesh, level_elevation(elevations, column->level_id, 0.0), element),
                column_mat,
                {
                    {"position_x", std::to_string(column->position.x)},
                    {"position_y", std::to_string(column->position.y)},
                    {"width_meters", std::to_string(column->width_meters)},
                    {"depth_meters", std::to_string(column->depth_meters)},
                    {"height_meters", std::to_string(column->height_meters)},
                    {"level_locked", "true"},
                }
            ), &element);
            continue;
        }
        if (const auto* beam = element.beam(); beam != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Beam)) continue;
            std::string beam_mat = material_category_name(ApiElementKind::Beam);
            if (beam->material_id != 0) {
                if (const auto* mat = document.get_material(beam->material_id)) {
                    beam_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Beam,
                beam->level_id,
                element.revision(),
                mesh_for_render(beam->mesh, level_elevation(elevations, beam->level_id, 0.0), element),
                beam_mat
            ), &element);
            continue;
        }
        if (const auto* stair = element.stair(); stair != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Stair)) continue;
            std::string path_points;
            for (std::size_t point_index = 0; point_index < stair->path_points.size(); ++point_index) {
                if (point_index != 0) path_points += ';';
                path_points += std::to_string(stair->path_points[point_index].x);
                path_points += ',';
                path_points += std::to_string(stair->path_points[point_index].y);
            }
            const auto* assembly = stair->assembly_id == 0 ? nullptr : document.get_layered_assembly(stair->assembly_id);
            const std::string stair_type_name = assembly != nullptr ? assembly->name : "Monolithic Stair";
            const auto base_elevation = level_elevation(elevations, stair->base_level_id, 0.0);
            auto stair_object = make_object_dto(
                element.id(),
                ApiElementKind::Stair,
                stair->base_level_id,
                element.revision(),
                mesh_for_render(stair->mesh, base_elevation, element),
                material_category_name(ApiElementKind::Stair),
                {
                    {"base_level_id", std::to_string(stair->base_level_id)},
                    {"top_level_id", std::to_string(stair->top_level_id)},
                    {"width_meters", std::to_string(stair->width_meters)},
                    {"total_rise_meters", std::to_string(stair->total_rise_meters)},
                    {"total_run_meters", std::to_string(stair->total_run_meters)},
                    {"riser_count", std::to_string(stair->riser_count)},
                    {"tread_count", std::to_string(stair->tread_count)},
                    {"assembly_id", std::to_string(stair->assembly_id)},
                    {"stair_type_name", stair_type_name},
                    {"layout_kind", std::to_string(static_cast<int>(stair->layout_kind))},
                    {"landing_depth_meters", std::to_string(stair->landing_depth_meters)},
                    {"railing_enabled", stair->railing_enabled ? "true" : "false"},
                    {"path_points", path_points},
                    {"level_locked", "true"},
                }
            );
            stair_object.feature_edges = stair_feature_edges(*stair, assembly, base_elevation);
            append_object(std::move(stair_object), &element);
            continue;
        }
        if (const auto* proxy = element.proxy(); proxy != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Proxy)) continue;
            if (is_runtime_hidden_ifc_proxy(element, detail)) continue;
            const auto elevation = level_elevation(elevations, proxy->level_id, 0.0);
            // Small exact IFC detail stays visually faithful. The interactive
            // mesh_for_render path applies the deterministic triangle budget;
            // replacing it with a generic box was cheap but made furniture and
            // fixtures read as a wireframe cage. Only true fallback proxies
            // (with no source mesh) use the selectable envelope.
            auto proxy_mesh = proxy->mesh.vertices.empty() || proxy->mesh.indices.empty()
                ? make_section_box(
                    proxy->position.x - proxy->width_meters * 0.5,
                    proxy->position.x + proxy->width_meters * 0.5,
                    proxy->position.y - proxy->depth_meters * 0.5,
                    proxy->position.y + proxy->depth_meters * 0.5,
                    elevation,
                    elevation + proxy->height_meters,
                    0)
                : mesh_for_render(proxy->mesh, elevation, element);
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Proxy,
                proxy->level_id,
                element.revision(),
                std::move(proxy_mesh),
                material_category_name(ApiElementKind::Proxy),
                {
                    {"name", std::string(element.name())},
                    {"element_name", std::string(element.name())},
                    {"position_x", std::to_string(proxy->position.x)},
                    {"position_y", std::to_string(proxy->position.y)},
                    {"width_meters", std::to_string(proxy->width_meters)},
                    {"depth_meters", std::to_string(proxy->depth_meters)},
                    {"height_meters", std::to_string(proxy->height_meters)},
                    {"level_locked", "true"},
                    {"ifc_proxy", "true"},
                    // Keep the source entity at the render/cache boundary.
                    // In particular, a CAD import can be a single
                    // IFCBUILDINGELEMENTPROXY that needs part-level touch
                    // targets even though the source has no Door/Window IDs.
                    {"ifc_entity", std::string(ifc_entity_type(element))},
                }
            ), &element);
        }
    }

    for (const auto& [system_id, system] : document.floor_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::FloorSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0);
        const auto* assembly = system.assembly_id == 0
            ? nullptr
            : document.get_layered_assembly(system.assembly_id);
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::FloorSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::FloorSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"floor_type", floor_surface_key(document, assembly)},
             {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    for (const auto& [system_id, system] : document.ceiling_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::CeilingSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0) + system.height_offset_meters;
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::CeilingSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::CeilingSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    scene.object_count = scene.objects.size();
    return scene;
}

std::string api_kind_json_name(ApiElementKind kind) {
    return api_kind_name(kind);
}

std::string render_scene_to_json(const RenderSceneDTO& scene) {
    std::ostringstream out;
    out << '{';
    out << "\"scene_version\":" << scene.scene_version << ',';
    out << "\"units\":\"" << escape_json(scene.units) << "\",";
    out << "\"coordinate_system\":\"" << escape_json(scene.coordinate_system) << "\",";
    out << "\"object_count\":" << scene.object_count << ',';
    out << "\"vertex_count\":" << scene.vertex_count << ',';
    out << "\"index_count\":" << scene.index_count << ',';
    out << "\"levels\":[";
    for (std::size_t index = 0; index < scene.levels.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& level = scene.levels[index];
        out << "{\"level_id\":" << level.level_id.value
            << ",\"name\":\"" << escape_json(level.name) << "\""
            << ",\"elevation_meters\":" << safe_value(level.elevation_meters)
            << ",\"default_wall_height_meters\":" << safe_value(level.default_wall_height_meters)
            << "}";
    }
    out << "],";
    out << "\"materials\":[";
    for (std::size_t index = 0; index < scene.materials.size(); ++index) {
        if (index != 0) out << ',';
        const auto& material = scene.materials[index];
        out << "{\"id\":" << material.id.value
            << ",\"name\":\"" << escape_json(material.name) << "\""
            << ",\"category\":\"" << static_cast<int>(material.category) << "\""
            << ",\"display_color\":\"" << escape_json(material.display_color) << "\"}";
    }
    out << "],\"wall_types\":[";
    for (std::size_t index = 0; index < scene.wall_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& wall_type = scene.wall_types[index];
        out << "{\"id\":" << wall_type.id.value
            << ",\"name\":\"" << escape_json(wall_type.name) << "\""
            << ",\"category\":\"" << wall_type_category_name(
                wall_type.category == ApiWallTypeCategory::Interior
                    ? tbe::core::WallTypeCategory::Interior
                    : wall_type.category == ApiWallTypeCategory::Exterior
                        ? tbe::core::WallTypeCategory::Exterior
                        : tbe::core::WallTypeCategory::Generic) << "\""
            << ",\"total_thickness_meters\":" << safe_value(wall_type.total_thickness_meters)
            << ",\"core_start_layer\":" << wall_type.core_start_layer
            << ",\"core_end_layer\":" << wall_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < wall_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = wall_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"floor_types\":[";
    for (std::size_t index = 0; index < scene.floor_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& floor_type = scene.floor_types[index];
        out << "{\"id\":" << floor_type.id.value
            << ",\"name\":\"" << escape_json(floor_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(floor_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(floor_type.total_thickness_meters)
            << ",\"core_start_layer\":" << floor_type.core_start_layer
            << ",\"core_end_layer\":" << floor_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < floor_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = floor_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"roof_types\":[";
    for (std::size_t index = 0; index < scene.roof_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& roof_type = scene.roof_types[index];
        out << "{\"id\":" << roof_type.id.value
            << ",\"name\":\"" << escape_json(roof_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(roof_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(roof_type.total_thickness_meters)
            << ",\"core_start_layer\":" << roof_type.core_start_layer
            << ",\"core_end_layer\":" << roof_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < roof_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = roof_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"stair_types\":[";
    for (std::size_t index = 0; index < scene.stair_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& stair_type = scene.stair_types[index];
        out << "{\"id\":" << stair_type.id.value
            << ",\"name\":\"" << escape_json(stair_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(stair_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(stair_type.total_thickness_meters)
            << ",\"core_start_layer\":" << stair_type.core_start_layer
            << ",\"core_end_layer\":" << stair_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < stair_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = stair_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"sections\":[";
    for (std::size_t index = 0; index < scene.sections.size(); ++index) {
        if (index != 0) out << ',';
        const auto& section = scene.sections[index];
        out << "{\"name\":\"" << escape_json(section.name) << "\",\"start\":{\"x\":" << safe_value(section.start.x) << ",\"y\":" << safe_value(section.start.y) << "},\"end\":{\"x\":" << safe_value(section.end.x) << ",\"y\":" << safe_value(section.end.y) << "}}";
    }
    out << "],";
    out << "\"objects\":[";
    for (std::size_t object_index = 0; object_index < scene.objects.size(); ++object_index) {
        const auto& object = scene.objects[object_index];
        if (object_index != 0) {
            out << ',';
        }
        out << '{';
        out << "\"element_id\":" << object.element_id.value << ',';
        out << "\"kind\":\"" << api_kind_json_name(object.kind) << "\",";
        out << "\"level_id\":" << object.level_id.value << ',';
        out << "\"selectable\":" << (object.selectable ? "true" : "false") << ',';
        out << "\"visible_by_default\":" << (object.visible_by_default ? "true" : "false") << ',';
        out << "\"revision\":" << object.revision << ',';
        out << "\"material_category\":\"" << escape_json(object.material_category) << "\",";
        if (!object.feature_edges.empty()) {
            out << "\"feature_edges\":[";
            for (std::size_t index = 0; index < object.feature_edges.size(); ++index) {
                if (index != 0) out << ',';
                const auto& edge = object.feature_edges[index];
                const auto role = edge.role == RenderSceneFeatureEdgeRole::OpeningContour
                    ? "opening_contour" : "silhouette";
                out << "{\"role\":\"" << role << "\",\"start\":{\"x\":"
                    << safe_value(edge.start.x) << ",\"y\":" << safe_value(edge.start.y)
                    << ",\"z\":" << safe_value(edge.start.z) << "},\"end\":{\"x\":"
                    << safe_value(edge.end.x) << ",\"y\":" << safe_value(edge.end.y)
                    << ",\"z\":" << safe_value(edge.end.z) << "}}";
            }
            out << "],";
        }
        if (!object.metadata.empty()) {
            out << "\"metadata\":{";
            auto first_metadata = true;
            for (const auto& [key, value] : object.metadata) {
                if (!first_metadata) {
                    out << ',';
                }
                first_metadata = false;
                out << "\"" << escape_json(key) << "\":\"" << escape_json(value) << "\"";
            }
            out << "},";
        }
        out << "\"bounds\":{\"min\":{\"x\":" << safe_value(object.bounds.min.x) << ",\"y\":" << safe_value(object.bounds.min.y) << ",\"z\":" << safe_value(object.bounds.min.z)
            << "},\"max\":{\"x\":" << safe_value(object.bounds.max.x) << ",\"y\":" << safe_value(object.bounds.max.y) << ",\"z\":" << safe_value(object.bounds.max.z) << "}},";
        out << "\"mesh\":{\"positions\":[";
        for (std::size_t index = 0; index < object.mesh.positions.size(); ++index) {
            if (index != 0) {
                out << ',';
            }
            const auto& point = object.mesh.positions[index];
            out << "{\"x\":" << safe_value(point.x) << ",\"y\":" << safe_value(point.y) << ",\"z\":" << safe_value(point.z) << "}";
        }
        out << "],\"indices\":[";
        for (std::size_t index = 0; index < object.mesh.indices.size(); ++index) {
            if (index != 0) {
                out << ',';
            }
            out << object.mesh.indices[index];
        }
        out << ']';
        out << ",\"triangle_material_ids\":[";
        for (std::size_t index = 0; index < object.mesh.triangle_material_ids.size(); ++index) {
            if (index != 0) out << ',';
            out << object.mesh.triangle_material_ids[index];
        }
        out << ']';
        if (object.mesh.normals.has_value()) {
            out << ",\"normals\":[";
            const auto& normals = *object.mesh.normals;
            for (std::size_t index = 0; index < normals.size(); ++index) {
                if (index != 0) {
                    out << ',';
                }
                const auto& normal = normals[index];
                out << "{\"x\":" << safe_value(normal.x) << ",\"y\":" << safe_value(normal.y) << ",\"z\":" << safe_value(normal.z) << "}";
            }
            out << ']';
        }
        out << "}}";
    }
    out << "]}";
    return out.str();
}
} // namespace tbe::api::detail