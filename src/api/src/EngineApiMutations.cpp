#include "EngineApiMutations.hpp"
#include "EngineApiInternal.hpp"

#include <numeric>
#include <string>
#include <utility>
#include <vector>

namespace tbe::api {

using namespace tbe::api::detail;
using tbe::core::Document;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Point3;

ApiResult<ElementIdDTO> EngineSession::create_level(std::string name, double elevation_meters, double default_wall_height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_level", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_level(std::move(name), elevation_meters, default_wall_height_meters));
    });
}

ApiVoidResult EngineSession::update_level(
    std::uint64_t level_id,
    std::optional<std::string> name,
    std::optional<double> elevation_meters,
    std::optional<double> default_wall_height_meters
) {
    return apply_mutation(*impl_, "update_level", [&](Document& document) {
        document.update_level(level_id, std::move(name), elevation_meters, default_wall_height_meters);
    });
}

ApiVoidResult EngineSession::move_level_elevation(std::uint64_t level_id, double elevation_meters) {
    return apply_mutation(*impl_, "move_level_elevation", [&](Document& document) {
        document.move_level_elevation(level_id, elevation_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_elements_to_levels(
    const std::vector<ElementIdDTO>& element_ids,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_elements_to_levels", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_elem_ids;
        raw_elem_ids.reserve(element_ids.size());
        for (const auto id : element_ids) raw_elem_ids.push_back(id.value);

        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_elements_to_levels(raw_elem_ids, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_level_elements(
    ElementIdDTO source_level_id,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_level_elements", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_level_elements(source_level_id.value, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_curved_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_curved_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_curved_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            },
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiVoidResult EngineSession::set_wall_type(std::uint64_t wall_id, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "set_wall_type", [&](Document& document) {
        document.set_wall_type(wall_id, wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall_type(
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall_type", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto wall_type_id = document.create_wall_type(std::move(name), std::move(core_layers), to_core_wall_type_category(category));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto wall_type = *document.get_wall_type(wall_type_id);
            wall_type.core_start_layer = core_start_layer;
            wall_type.core_end_layer = core_end_layer;
            document.update_wall_type(std::move(wall_type));
        }
        out = to_id(wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::upsert_wall_type_for_wall(
    std::uint64_t wall_id,
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO selected{};
    return apply_mutation_with_value(*impl_, "upsert_wall_type_for_wall", selected, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        const auto wall_type_id = document.upsert_wall_type_for_wall(
            wall_id,
            std::move(name),
            std::move(core_layers),
            to_core_wall_type_category(category),
            core_start_layer,
            core_end_layer);
        out = to_id(wall_type_id);
    });
}

ApiVoidResult EngineSession::update_wall_type(WallTypeDTO wall_type) {
    return apply_mutation(*impl_, "update_wall_type", [&](Document& document) {
        tbe::core::WallTypeData core_type{
            .wall_type_id = wall_type.id.value,
            .name = std::move(wall_type.name),
            .category = to_core_wall_type_category(wall_type.category),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        core_type.layers = to_core_layers(wall_type.layers);
        document.update_wall_type(std::move(core_type));
    });
}

ApiResult<std::vector<WallTypeDTO>> EngineSession::list_wall_types() const {
    return query_result<std::vector<WallTypeDTO>>([&]() {
        std::vector<WallTypeDTO> rows;
        for (const auto& [wall_type_id, wall_type] : impl_->document().wall_types()) {
            WallTypeDTO row{
                .id = to_id(wall_type_id),
                .name = wall_type.name,
                .category = to_api_wall_type_category(wall_type.category),
                .total_thickness_meters = std::accumulate(wall_type.layers.begin(), wall_type.layers.end(), 0.0, [](double total, const auto& layer) { return total + layer.thickness_meters; }),
                .core_start_layer = wall_type.core_start_layer,
                .core_end_layer = wall_type.core_end_layer,
            };
            for (const auto& layer : wall_type.layers) {
                row.layers.push_back(AssemblyLayerDTO{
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
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::set_wall_level_constraints(
    std::uint64_t wall_id,
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    ApiWallHeightMode height_mode
) {
    return apply_mutation(*impl_, "set_wall_level_constraints", [&](Document& document) {
        document.set_wall_level_constraints(
            wall_id,
            base_level_id,
            top_level_id,
            base_offset_meters,
            top_offset_meters,
            to_core_wall_height_mode(height_mode)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_door(std::string name, std::uint64_t host_wall_id, double offset_meters, double width_meters, double height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_door", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_door(std::move(name), host_wall_id, offset_meters, width_meters, height_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_window(
    std::string name,
    std::uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_window", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_window(std::move(name), host_wall_id, offset_meters, width_meters, height_meters, sill_height_meters));
    });
}

ApiVoidResult EngineSession::set_opening_level_lock(std::uint64_t opening_id, bool locked) {
    return apply_mutation(*impl_, "set_opening_level_lock", [&](Document& document) {
        document.set_opening_level_lock(opening_id, locked);
    });
}

ApiVoidResult EngineSession::set_opening_level(std::uint64_t opening_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_opening_level", [&](Document& document) {
        document.set_opening_level(opening_id, level_id);
    });
}

ApiVoidResult EngineSession::set_opening_level_constraint(
    std::uint64_t opening_id,
    std::uint64_t level_id,
    double level_offset_meters
) {
    return apply_mutation(*impl_, "set_opening_level_constraint", [&](Document& document) {
        document.set_opening_level_constraint(opening_id, level_id, level_offset_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::create_elements_from_profile(ProfileDraftDTO draft) {
    std::vector<ElementIdDTO> created;
    return apply_mutation_with_value(*impl_, "create_elements_from_profile", created, [&](Document& document, std::vector<ElementIdDTO>& out) {
        tbe::core::ProfileDraft core_draft{
            .mode = to_core_profile_mode(draft.mode),
            .target_kind = to_core_profile_target(draft.target_kind),
            .level_id = draft.level_id.value,
            .closed = draft.closed,
            .thickness_meters = draft.thickness_meters,
            .height_meters = draft.height_meters,
            .vertical_offset_meters = draft.vertical_offset_meters,
            .material_id = draft.material_id.value,
            .assembly_id = draft.assembly_id.value,
            .roof_type = to_core_roof_type(draft.roof_type),
        };
        core_draft.points.reserve(draft.points.size());
        for (const auto& point : draft.points) {
            core_draft.points.push_back(to_point(point));
        }
        core_draft.picked_wall_ids.reserve(draft.picked_wall_ids.size());
        for (const auto& wall_id : draft.picked_wall_ids) {
            core_draft.picked_wall_ids.push_back(wall_id.value);
        }
        for (const auto id : document.create_elements_from_profile(core_draft)) {
            out.push_back(to_id(id));
        }
    });
}

ApiResult<std::vector<RoomDTO>> EngineSession::detect_rooms() {
    std::vector<RoomDTO> rooms;
    auto result = apply_mutation_with_value(*impl_, "detect_rooms", rooms, [&](Document& document, std::vector<RoomDTO>& out) {
        const auto room_ids = document.detect_rooms();
        out.reserve(room_ids.size());
        for (const auto room_id : room_ids) {
            const auto* element = document.find_ptr(room_id);
            if (element != nullptr && element->room() != nullptr) {
                out.push_back(to_room_dto(*element));
            }
        }
    });
    if (result.ok() && result.value.has_value()) {
        impl_->cached_rooms = *result.value;
        impl_->freshness.room_metrics = FreshnessState::Clean;
        impl_->freshness.geometry = dirty_or_stale(impl_->freshness.geometry);
        impl_->freshness.schedules = dirty_or_stale(impl_->freshness.schedules);
        result.freshness = FreshnessState::Clean;
    }
    return result;
}

ApiVoidResult EngineSession::auto_join_walls() {
    return apply_mutation(*impl_, "auto_join_walls", [&](Document& document) {
        document.auto_join_walls();
    });
}

ApiVoidResult EngineSession::set_wall_axis(std::uint64_t wall_id, Vec2 start, Vec2 end) {
    return apply_mutation(*impl_, "set_wall_axis", [&](Document& document) {
        document.set_wall_axis_with_joins(wall_id, Line2{.start = to_point(start), .end = to_point(end)});
    });
}

ApiVoidResult EngineSession::set_wall_join_allowed(std::uint64_t wall_id, bool start_allowed, bool end_allowed) {
    return apply_mutation(*impl_, "set_wall_join_allowed", [&](Document& document) {
        document.set_wall_join_allowed(wall_id, start_allowed, end_allowed);
    });
}

ApiVoidResult EngineSession::flip_wall(std::uint64_t wall_id) {
    return apply_mutation(*impl_, "flip_wall", [&](Document& document) {
        document.flip_wall(wall_id);
    });
}

ApiVoidResult EngineSession::set_curved_wall_geometry(
    std::uint64_t wall_id,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians
) {
    return apply_mutation(*impl_, "set_curved_wall_geometry", [&](Document& document) {
        document.set_curved_wall_geometry(
            wall_id,
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            }
        );
    });
}

ApiVoidResult EngineSession::trim_extend_walls(
    std::uint64_t first_wall_id,
    bool first_uses_start,
    std::uint64_t second_wall_id,
    bool second_uses_start
) {
    return apply_mutation(*impl_, "trim_extend_walls", [&](Document& document) {
        document.trim_extend_walls(
            first_wall_id,
            first_uses_start,
            second_wall_id,
            second_uses_start
        );
    });
}

ApiVoidResult EngineSession::update_wall_properties(std::uint64_t wall_id, double thickness_meters, double height_meters, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "update_wall_properties", [&](Document& document) {
        document.set_wall_properties(wall_id, thickness_meters, height_meters, wall_type_id);
    });
}

ApiVoidResult EngineSession::set_element_assembly(std::uint64_t element_id, std::uint64_t assembly_id) {
    return apply_mutation(*impl_, "set_element_assembly", [&](Document& document) {
        document.set_element_assembly(element_id, assembly_id);
    });
}

ApiVoidResult EngineSession::apply_material_to_element(std::uint64_t element_id, std::uint64_t material_id) {
    return apply_mutation(*impl_, "apply_material_to_element", [&](Document& document) {
        document.set_element_material(element_id, material_id);
    });
}

ApiVoidResult EngineSession::set_element_family_reference(
    std::uint64_t element_id,
    std::string family_asset_id,
    std::string family_name,
    std::string family_type_id,
    std::string family_type_name,
    std::string family_category,
    std::string family_asset_path,
    std::string family_parameter_definitions_json,
    std::string family_parameter_values_json,
    std::string family_plan_svg
) {
    return apply_mutation(*impl_, "set_element_family_reference", [&](Document& document) {
        document.set_element_family_reference(
            element_id,
            std::move(family_asset_id),
            std::move(family_name),
            std::move(family_type_id),
            std::move(family_type_name),
            std::move(family_category),
            std::move(family_asset_path),
            std::move(family_parameter_definitions_json),
            std::move(family_parameter_values_json),
            std::move(family_plan_svg)
        );
    });
}

ApiVoidResult EngineSession::move_element(std::uint64_t element_id, double delta_x, double delta_y) {
    return apply_mutation(*impl_, "move_element", [&](Document& document) {
        document.move_element(element_id, {.x = delta_x, .y = delta_y});
    });
}

ApiVoidResult EngineSession::rotate_element(std::uint64_t element_id, double angle_radians, double center_x, double center_y) {
    return apply_mutation(*impl_, "rotate_element", [&](Document& document) {
        document.rotate_element(element_id, angle_radians, {.x = center_x, .y = center_y});
    });
}

ApiVoidResult EngineSession::update_family_instance(
    std::uint64_t element_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    return apply_mutation(*impl_, "update_family_instance", [&](Document& document) {
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        document.update_family_instance(
            element_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_material(
    std::string name,
    ApiMaterialCategory category,
    std::optional<double> density_kg_per_m3,
    std::optional<double> unit_cost,
    std::string display_color
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_material", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_material(
            std::move(name),
            to_core_material_category(category),
            density_kg_per_m3,
            unit_cost,
            {},
            std::move(display_color)
        ));
    });
}

ApiVoidResult EngineSession::update_material(MaterialDTO material) {
    return apply_mutation(*impl_, "update_material", [&](Document& document) {
        document.update_material(tbe::core::MaterialDefinition{
            .material_id = material.id.value,
            .name = std::move(material.name),
            .category = to_core_material_category(material.category),
            .density_kg_per_m3 = material.density_kg_per_m3,
            .unit_cost = material.unit_cost,
            .display_color = std::move(material.display_color),
        });
    });
}

ApiResult<std::vector<MaterialDTO>> EngineSession::list_materials() const {
    return query_result<std::vector<MaterialDTO>>([&]() {
        std::vector<MaterialDTO> rows;
        for (const auto& [material_id, material] : impl_->document().materials()) {
            rows.push_back(MaterialDTO{
                .id = to_id(material_id),
                .name = material.name,
                .category = to_api_material_category(material.category),
                .density_kg_per_m3 = material.density_kg_per_m3,
                .unit_cost = material.unit_cost,
                .display_color = material.display_color,
            });
        }
        return rows;
    });
}

ApiResult<ElementIdDTO> EngineSession::create_layered_assembly(
    ApiLayeredAssemblyKind kind,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_layered_assembly", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto assembly_id = document.create_layered_assembly(to_core_assembly_kind(kind), std::move(name), std::move(core_layers));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto assembly = *document.get_layered_assembly(assembly_id);
            assembly.core_start_layer = core_start_layer;
            assembly.core_end_layer = core_end_layer;
            document.update_layered_assembly(std::move(assembly));
        }
        out = to_id(assembly_id);
    });
}

ApiVoidResult EngineSession::update_layered_assembly(LayeredAssemblyDTO assembly) {
    return apply_mutation(*impl_, "update_layered_assembly", [&](Document& document) {
        tbe::core::LayeredAssemblyData core_assembly{
            .assembly_id = assembly.id.value,
            .kind = to_core_assembly_kind(assembly.kind),
            .name = std::move(assembly.name),
        };
        core_assembly.layers = to_core_layers(assembly.layers);
        core_assembly.core_start_layer = assembly.core_start_layer;
        core_assembly.core_end_layer = assembly.core_end_layer;
        document.update_layered_assembly(std::move(core_assembly));
    });
}

ApiResult<std::vector<LayeredAssemblyDTO>> EngineSession::list_layered_assemblies() const {
    return query_result<std::vector<LayeredAssemblyDTO>>([&]() {
        std::vector<LayeredAssemblyDTO> rows;
        for (const auto& [assembly_id, assembly] : impl_->document().layered_assemblies()) {
            LayeredAssemblyDTO row{
                .id = to_id(assembly_id),
                .kind = to_api_assembly_kind(assembly.kind),
                .name = assembly.name,
                .core_start_layer = assembly.core_start_layer,
                .core_end_layer = assembly.core_end_layer,
            };
            for (const auto& layer : assembly.layers) {
                row.layers.push_back(AssemblyLayerDTO{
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
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::update_roof_properties(
    std::uint64_t roof_id, ApiRoofType roof_type,
    std::optional<double> slope_degrees, std::optional<double> overhang_meters
) {
    return apply_mutation(*impl_, "update_roof_properties", [&](Document& document) {
        document.update_roof_properties(roof_id, to_core_roof_type(roof_type), slope_degrees, overhang_meters);
    });
}

ApiVoidResult EngineSession::set_roof_level(std::uint64_t roof_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_roof_level", [&](Document& document) {
        document.set_roof_level(roof_id, level_id);
    });
}

namespace {
tbe::core::BeamVerticalJustification to_core_beam_justification(int value) noexcept {
    switch (value) {
        case 1: return tbe::core::BeamVerticalJustification::Bottom;
        case 2: return tbe::core::BeamVerticalJustification::Center;
        default: return tbe::core::BeamVerticalJustification::Top;
    }
}
} // namespace

ApiVoidResult EngineSession::set_structural_wall_cut(std::uint64_t wall_id, std::uint64_t cutter_id, bool enabled, double clearance_meters) {
    return apply_mutation(*impl_, "set_structural_wall_cut", [&](Document& document) {
        document.set_structural_wall_cut(wall_id, cutter_id, enabled, clearance_meters);
    });
}

ApiVoidResult EngineSession::set_beam_column_join(std::uint64_t beam_id, std::uint64_t column_id, bool enabled) {
    return apply_mutation(*impl_, "set_beam_column_join", [&](Document& document) {
        document.set_beam_column_join(beam_id, column_id, enabled);
    });
}

ApiVoidResult EngineSession::update_column(
    std::uint64_t column_id,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::uint64_t material_id
) {
    return apply_mutation(*impl_, "update_column", [&](Document& document) {
        document.update_column(column_id, width_meters, depth_meters, height_meters, material_id);
    });
}

ApiVoidResult EngineSession::update_beam(
    std::uint64_t beam_id,
    Vec2 start,
    Vec2 end,
    double width_meters,
    double height_meters,
    double elevation_offset_meters,
    int vertical_justification,
    std::uint64_t material_id
) {
    return apply_mutation(*impl_, "update_beam", [&](Document& document) {
        document.update_beam(
            beam_id,
            to_point(start),
            to_point(end),
            width_meters,
            height_meters,
            elevation_offset_meters,
            to_core_beam_justification(vertical_justification),
            material_id
        );
    });
}

ApiVoidResult EngineSession::set_beam_elevation_offset(std::uint64_t beam_id, double offset_meters) {
    return apply_mutation(*impl_, "set_beam_elevation_offset", [&](Document& document) {
        document.set_beam_elevation_offset(beam_id, offset_meters);
    });
}

ApiVoidResult EngineSession::set_beam_cutbacks(std::uint64_t beam_id, double start_cutback_meters, double end_cutback_meters) {
    return apply_mutation(*impl_, "set_beam_cutbacks", [&](Document& document) {
        document.set_beam_cutbacks(beam_id, start_cutback_meters, end_cutback_meters);
    });
}

ApiVoidResult EngineSession::set_beam_vertical_justification(std::uint64_t beam_id, int vertical_justification) {
    return apply_mutation(*impl_, "set_beam_vertical_justification", [&](Document& document) {
        document.set_beam_vertical_justification(beam_id, to_core_beam_justification(vertical_justification));
    });
}

ApiResult<ElementIdDTO> EngineSession::split_wall(std::uint64_t wall_id, double offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "split_wall", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.split_wall(wall_id, offset_meters));
    });
}

ApiVoidResult EngineSession::delete_element(std::uint64_t element_id) {
    return apply_mutation(*impl_, "delete_element", [&](Document& document) {
        document.delete_element(element_id);
    });
}

ApiVoidResult EngineSession::move_hosted_opening(std::uint64_t opening_id, double offset_meters) {
    return apply_mutation(*impl_, "move_hosted_opening", [&](Document& document) {
        document.move_hosted_opening(opening_id, offset_meters);
    });
}

ApiVoidResult EngineSession::resize_door(std::uint64_t door_id, double width_meters, double height_meters) {
    return apply_mutation(*impl_, "resize_door", [&](Document& document) {
        document.resize_door(door_id, width_meters, height_meters);
    });
}

ApiVoidResult EngineSession::resize_window(std::uint64_t window_id, double width_meters, double height_meters, double sill_height_meters) {
    return apply_mutation(*impl_, "resize_window", [&](Document& document) {
        document.resize_window(window_id, width_meters, height_meters, sill_height_meters);
    });
}

ApiVoidResult EngineSession::update_hosted_opening(
    std::uint64_t opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    return apply_mutation(*impl_, "update_hosted_opening", [&](Document& document) {
        document.update_hosted_opening(
            opening_id,
            offset_meters,
            width_meters,
            height_meters,
            sill_height_meters
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_floor_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_floor_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_floor_system_for_room(room_id, assembly_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_ceiling_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id, double height_offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_ceiling_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_ceiling_system_for_room(room_id, assembly_id, height_offset_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_roof(
    std::uint64_t level_id,
    std::vector<Vec2> boundary_polygon,
    ApiRoofType roof_type,
    double thickness_meters,
    std::uint64_t material_id,
    std::uint64_t assembly_id,
    std::optional<double> slope_degrees,
    std::optional<double> overhang_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_roof", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_roof(
            level_id,
            to_point_list(boundary_polygon),
            to_core_roof_type(roof_type),
            thickness_meters,
            material_id,
            assembly_id,
            slope_degrees,
            overhang_meters
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_column(
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_column", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_column(level_id, to_point(position), width_meters, depth_meters, height_meters, material_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_proxy(
    std::string name,
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_proxy", created, [&](Document& document, ElementIdDTO& out) {
        if (vertices.empty() || indices.empty() || indices.size() % 3 != 0) {
            throw std::invalid_argument("family proxy mesh must contain triangles");
        }
        for (const auto index : indices) {
            if (index >= vertices.size()) {
                throw std::invalid_argument("family proxy mesh index is out of range");
            }
        }
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        out = to_id(document.create_proxy(
            std::move(name),
            level_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_beam(
    std::uint64_t level_id,
    Vec2 start,
    Vec2 end,
    double width_meters,
    double height_meters,
    std::uint64_t material_id,
    double elevation_offset_meters,
    int vertical_justification
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_beam", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_beam(
            level_id,
            to_point(start),
            to_point(end),
            width_meters,
            height_meters,
            material_id,
            elevation_offset_meters,
            0.0,
            0.0,
            to_core_beam_justification(vertical_justification)
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    Vec2 start,
    Vec2 direction,
    double width_meters,
    double total_rise_meters,
    double total_run_meters,
    int riser_count,
    int tread_count,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_stair(
            base_level_id,
            top_level_id,
            to_point(start),
            to_point(direction),
            width_meters,
            total_rise_meters,
            total_run_meters,
            riser_count,
            tread_count,
            material_id
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair_layout(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled,
    std::uint64_t material_id
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_result<ElementIdDTO>(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair_layout", created, [&](Document& document, ElementIdDTO& out) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        out = to_id(document.create_stair_layout(
            base_level_id,
            top_level_id,
            std::move(points),
            width_meters,
            total_rise_meters,
            riser_count,
            tread_count,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled,
            material_id
        ));
    });
}

ApiVoidResult EngineSession::update_stair_layout(
    std::uint64_t stair_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_void(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    return apply_mutation(*impl_, "update_stair_layout", [&](Document& document) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        document.update_stair_layout(
            stair_id,
            std::move(points),
            width_meters,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled
        );
    });
}

} // namespace tbe::api
