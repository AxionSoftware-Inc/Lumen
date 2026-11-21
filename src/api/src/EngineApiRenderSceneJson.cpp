#include "EngineApiRenderScene.hpp"
#include "EngineApiInternal.hpp"
#include "EngineApiRenderScenePlan.hpp"

#include <iomanip>
#include <sstream>

namespace tbe::api::detail {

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