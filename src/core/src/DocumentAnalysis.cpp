#include "tbe/core/Document.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <utility>

#include "DocumentAnalysisInternal.hpp"

namespace tbe::core {

namespace {

using namespace analysis_internal;

} // namespace

std::vector<MaterialTakeoffRow> Document::generate_material_takeoff() const {
    std::map<std::pair<ElementId, QuantityType>, MaterialTakeoffRow> aggregated;

    for (const auto& row : generate_wall_schedule()) {
        for (const auto& [material_id, volume] : row.material_volume_by_id) {
            const auto* material = get_material(material_id);
            auto& takeoff = aggregated[{material_id, QuantityType::Volume}];
            takeoff.material_id = material_id;
            takeoff.material_name = material == nullptr ? "Unknown" : material->name;
            takeoff.quantity_type = QuantityType::Volume;
            takeoff.unit = "m3";
            takeoff.quantity += volume;
            takeoff.source_element_ids.push_back(row.wall_id);
            if (material != nullptr && material->unit_cost.has_value()) {
                takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
            }
        }
    }

    for (const auto& row : generate_opening_schedule()) {
        if (row.type != OpeningKind::Window) {
            continue;
        }
        ElementId material_id = 0;
        if (const auto material = std::find_if(materials_.begin(), materials_.end(), [](const auto& item) {
                return item.second.category == MaterialCategory::Glass;
            }); material != materials_.end()) {
            material_id = material->first;
        }
        if (material_id == 0) {
            continue;
        }
        auto& takeoff = aggregated[{material_id, QuantityType::Area}];
        takeoff.material_id = material_id;
        takeoff.material_name = materials_.at(material_id).name;
        takeoff.quantity_type = QuantityType::Area;
        takeoff.unit = "m2";
        takeoff.quantity += row.area_square_meters;
        takeoff.source_element_ids.push_back(row.element_id);
    }

    for (const auto& row : generate_floor_finish_schedule()) {
        for (const auto& [material_id, volume] : row.layer_quantities) {
            const auto* material = get_material(material_id);
            auto& takeoff = aggregated[{material_id, QuantityType::Volume}];
            takeoff.material_id = material_id;
            takeoff.material_name = material == nullptr ? "Unknown" : material->name;
            takeoff.quantity_type = QuantityType::Volume;
            takeoff.unit = "m3";
            takeoff.quantity += volume;
            takeoff.source_element_ids.push_back(row.floor_system_id);
            if (material != nullptr && material->unit_cost.has_value()) {
                takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
            }
        }
    }

    for (const auto& row : generate_ceiling_schedule()) {
        for (const auto& [material_id, volume] : row.layer_quantities) {
            const auto* material = get_material(material_id);
            auto& takeoff = aggregated[{material_id, QuantityType::Volume}];
            takeoff.material_id = material_id;
            takeoff.material_name = material == nullptr ? "Unknown" : material->name;
            takeoff.quantity_type = QuantityType::Volume;
            takeoff.unit = "m3";
            takeoff.quantity += volume;
            takeoff.source_element_ids.push_back(row.ceiling_system_id);
            if (material != nullptr && material->unit_cost.has_value()) {
                takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
            }
        }
    }

    for (const auto& element : elements_) {
        const auto* slab = element.slab();
        if (slab == nullptr) {
            if (const auto* roof = element.roof()) {
                const auto area = roof->area_square_meters > 0.0 ? roof->area_square_meters : resolved_roof_surface_area(*roof);
                const auto thickness = roof->assembly_id != 0
                    ? (get_layered_assembly(roof->assembly_id) == nullptr ? roof->thickness_meters : layered_assembly_total_thickness(*get_layered_assembly(roof->assembly_id)))
                    : roof->thickness_meters;
                if (roof->assembly_id != 0) {
                    if (const auto* assembly = get_layered_assembly(roof->assembly_id)) {
                        for (const auto& layer : assembly->layers) {
                            const auto volume = area * layer.thickness_meters;
                            const auto* material = get_material(layer.material_id);
                            auto& takeoff = aggregated[{layer.material_id, QuantityType::Volume}];
                            takeoff.material_id = layer.material_id;
                            takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                            takeoff.quantity_type = QuantityType::Volume;
                            takeoff.unit = "m3";
                            takeoff.quantity += volume;
                            takeoff.source_element_ids.push_back(element.id());
                            if (material != nullptr && material->unit_cost.has_value()) {
                                takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
                            }
                        }
                    }
                } else if (roof->material_id != 0) {
                    const auto* material = get_material(roof->material_id);
                    auto& takeoff = aggregated[{roof->material_id, QuantityType::Volume}];
                    takeoff.material_id = roof->material_id;
                    takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                    takeoff.quantity_type = QuantityType::Volume;
                    takeoff.unit = "m3";
                    takeoff.quantity += area * thickness;
                    takeoff.source_element_ids.push_back(element.id());
                    if (material != nullptr && material->unit_cost.has_value()) {
                        takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (area * thickness * *material->unit_cost);
                    }
                }
            } else if (const auto* column = element.column()) {
                if (column->material_id != 0) {
                    const auto* material = get_material(column->material_id);
                    auto& takeoff = aggregated[{column->material_id, QuantityType::Volume}];
                    takeoff.material_id = column->material_id;
                    takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                    takeoff.quantity_type = QuantityType::Volume;
                    takeoff.unit = "m3";
                    takeoff.quantity += column->volume_cubic_meters;
                    takeoff.source_element_ids.push_back(element.id());
                    if (material != nullptr && material->unit_cost.has_value()) {
                        takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (column->volume_cubic_meters * *material->unit_cost);
                    }
                }
            } else if (const auto* beam = element.beam()) {
                if (beam->material_id != 0) {
                    const auto* material = get_material(beam->material_id);
                    auto& takeoff = aggregated[{beam->material_id, QuantityType::Volume}];
                    takeoff.material_id = beam->material_id;
                    takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                    takeoff.quantity_type = QuantityType::Volume;
                    takeoff.unit = "m3";
                    takeoff.quantity += beam->volume_cubic_meters;
                    takeoff.source_element_ids.push_back(element.id());
                    if (material != nullptr && material->unit_cost.has_value()) {
                        takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (beam->volume_cubic_meters * *material->unit_cost);
                    }
                }
            } else if (const auto* stair = element.stair()) {
                if (stair->material_id != 0) {
                    const auto* material = get_material(stair->material_id);
                    auto& takeoff = aggregated[{stair->material_id, QuantityType::Volume}];
                    takeoff.material_id = stair->material_id;
                    takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                    takeoff.quantity_type = QuantityType::Volume;
                    takeoff.unit = "m3";
                    takeoff.quantity += stair->volume_cubic_meters;
                    takeoff.source_element_ids.push_back(element.id());
                    if (material != nullptr && material->unit_cost.has_value()) {
                        takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (stair->volume_cubic_meters * *material->unit_cost);
                    }
                }
            }
            continue;
        }
        const auto slab_area = slab->area_square_meters > 0.0 ? slab->area_square_meters : polygon_area(slab->boundary_polygon);
        if (slab->assembly_id != 0) {
            if (const auto* assembly = get_layered_assembly(slab->assembly_id)) {
                for (const auto& layer : assembly->layers) {
                    const auto volume = slab_area * layer.thickness_meters;
                    const auto* material = get_material(layer.material_id);
                    auto& takeoff = aggregated[{layer.material_id, QuantityType::Volume}];
                    takeoff.material_id = layer.material_id;
                    takeoff.material_name = material == nullptr ? "Unknown" : material->name;
                    takeoff.quantity_type = QuantityType::Volume;
                    takeoff.unit = "m3";
                    takeoff.quantity += volume;
                    takeoff.source_element_ids.push_back(element.id());
                    if (material != nullptr && material->unit_cost.has_value()) {
                        takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
                    }
                }
            }
        } else if (slab->material_id != 0) {
            const auto volume = slab_area * slab->thickness_meters;
            const auto* material = get_material(slab->material_id);
            auto& takeoff = aggregated[{slab->material_id, QuantityType::Volume}];
            takeoff.material_id = slab->material_id;
            takeoff.material_name = material == nullptr ? "Unknown" : material->name;
            takeoff.quantity_type = QuantityType::Volume;
            takeoff.unit = "m3";
            takeoff.quantity += volume;
            takeoff.source_element_ids.push_back(element.id());
            if (material != nullptr && material->unit_cost.has_value()) {
                takeoff.estimated_cost = takeoff.estimated_cost.value_or(0.0) + (volume * *material->unit_cost);
            }
        }
    }

    std::vector<MaterialTakeoffRow> rows;
    for (auto& [_, row] : aggregated) {
        std::sort(row.source_element_ids.begin(), row.source_element_ids.end());
        row.source_element_ids.erase(std::unique(row.source_element_ids.begin(), row.source_element_ids.end()), row.source_element_ids.end());
        rows.push_back(std::move(row));
    }
    return rows;
}

ValidationReport Document::validate_document() const {
    ValidationReport report;
    (void)dependency_graph();

    // Keep validation linearithmic for streamed documents. A vector of all
    // previous elevations turns duplicate checking into O(n²) when a large
    // project contains many lightweight levels.
    std::map<double, ElementId> level_elevations;
    for (const auto& element : elements_) {
        const auto* level = element.level();
        if (level == nullptr) continue;
        if (!std::isfinite(level->elevation_meters)) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch,
                element.id(), "level elevation must be finite");
        }
        if (!std::isfinite(level->default_wall_height_meters) ||
            level->default_wall_height_meters <= 0.0) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort,
                element.id(), "level default wall height must be positive and finite");
        }
        if (std::isfinite(level->elevation_meters)) {
            const auto next = level_elevations.lower_bound(level->elevation_meters);
            const auto conflicts = [&](const auto iterator) {
                return iterator != level_elevations.end() &&
                    std::abs(iterator->first - level->elevation_meters) <= epsilon;
            };
            if (conflicts(next) ||
                (next != level_elevations.begin() && conflicts(std::prev(next)))) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch,
                    element.id(), "level elevations must be unique");
            }
            level_elevations.emplace(level->elevation_meters, element.id());
        }
    }

    for (const auto& [wall_type_id, wall_type] : wall_types_) {
        if (total_wall_type_thickness(wall_type) <= 0.0) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, wall_type_id, "wall type total thickness must be positive");
        }
        if (wall_type.core_start_layer < -1 || wall_type.core_end_layer < -1 ||
            (wall_type.core_start_layer < 0) != (wall_type.core_end_layer < 0) ||
            (wall_type.core_start_layer >= 0 &&
             (wall_type.core_start_layer > wall_type.core_end_layer ||
              wall_type.core_end_layer >= static_cast<int>(wall_type.layers.size())))) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, wall_type_id, "wall type core layer range is invalid");
        }
        for (std::size_t index = 0; index < wall_type.layers.size(); ++index) {
            const auto& layer = wall_type.layers[index];
            if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, wall_type_id, "wall type layer thickness must be positive");
            }
            if (layer.material_id == 0 || get_material(layer.material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, wall_type_id, "wall type references missing material");
            }
            if (layer.function == WallLayerFunction::ExteriorFinish && layer.side == WallLayerSide::Interior) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, wall_type_id, "exterior finish layer is marked as interior");
            }
            if (layer.function == WallLayerFunction::InteriorFinish && layer.side == WallLayerSide::Exterior) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, wall_type_id, "interior finish layer is marked as exterior");
            }
            if (wall_type.core_start_layer >= 0 &&
                index >= static_cast<std::size_t>(wall_type.core_start_layer) &&
                index <= static_cast<std::size_t>(wall_type.core_end_layer) &&
                layer.function != WallLayerFunction::Core) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, wall_type_id, "wall type core range contains a non-core layer");
            }
        }
    }
    for (const auto& [assembly_id, assembly] : layered_assemblies_) {
        if (layered_assembly_total_thickness(assembly) <= 0.0) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, assembly_id, "assembly total thickness must be positive");
        }
        if (assembly.core_start_layer < -1 || assembly.core_end_layer < -1 ||
            (assembly.core_start_layer < 0) != (assembly.core_end_layer < 0) ||
            (assembly.core_start_layer >= 0 &&
             (assembly.core_start_layer > assembly.core_end_layer ||
              assembly.core_end_layer >= static_cast<int>(assembly.layers.size())))) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, assembly_id, "assembly core layer range is invalid");
        }
        for (std::size_t index = 0; index < assembly.layers.size(); ++index) {
            const auto& layer = assembly.layers[index];
            if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, assembly_id, "assembly layer thickness must be positive");
            }
            if (layer.material_id == 0 || get_material(layer.material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, assembly_id, "assembly references missing material");
            }
            if (assembly.core_start_layer >= 0 &&
                index >= static_cast<std::size_t>(assembly.core_start_layer) &&
                index <= static_cast<std::size_t>(assembly.core_end_layer) &&
                layer.function != WallLayerFunction::Core) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, assembly_id, "assembly core range contains a non-core layer");
            }
            if (layer.function == WallLayerFunction::ExteriorFinish && layer.side == WallLayerSide::Interior) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, assembly_id, "exterior finish layer is marked as interior");
            }
            if (layer.function == WallLayerFunction::InteriorFinish && layer.side == WallLayerSide::Exterior) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, assembly_id, "interior finish layer is marked as exterior");
            }
        }
    }

    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            if (line_length(wall->axis) <= epsilon) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "wall length must be positive");
            }
            const auto wall_base_level_id = wall->base_level_id != 0 ? wall->base_level_id : wall->level_id;
            if (wall_base_level_id != 0 && (find_ptr(wall_base_level_id) == nullptr || find_ptr(wall_base_level_id)->level() == nullptr)) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "wall base level does not exist");
            }
            if (wall->height_mode == WallHeightMode::TopLevel) {
                if (wall->top_level_id == 0 || find_ptr(wall->top_level_id) == nullptr || find_ptr(wall->top_level_id)->level() == nullptr) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "wall top level does not exist");
                } else if (wall_base_level_id != 0 &&
                    find_ptr(wall_base_level_id) != nullptr && find_ptr(wall_base_level_id)->level() != nullptr) {
                    const auto base = level_elevation(wall_base_level_id) + wall->base_offset_meters;
                    const auto top = level_elevation(wall->top_level_id) + wall->top_offset_meters;
                    if (!std::isfinite(base) || !std::isfinite(top) || top <= base + epsilon) {
                        add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "wall constrained top level must be above base level");
                    }
                }
            }
            if (wall->wall_type_id != 0 && get_wall_type(wall->wall_type_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "wall references missing wall type");
            }
            if (wall->assembly_id != 0) {
                const auto* assembly = get_layered_assembly(wall->assembly_id);
                if (assembly == nullptr) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "wall references missing assembly");
                } else if (assembly->kind != LayeredAssemblyKind::Wall) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "wall assembly must have Wall kind");
                }
            }

            std::set<std::pair<ElementId, std::string>> seen_joins;
            for (const auto& join : wall->joins) {
                if (find_ptr(join.other_wall_id) == nullptr || find_ptr(join.other_wall_id)->wall() == nullptr) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "join references missing wall");
                    continue;
                }

                std::ostringstream key;
                key << join.other_wall_id << ':' << join.point.x << ':' << join.point.y;
                if (!seen_joins.insert({join.other_wall_id, key.str()}).second) {
                    add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::DuplicateJoin, element.id(), "duplicate join detected");
                }
            }

            for (std::size_t index = 0; index < wall->openings.size(); ++index) {
                const auto& opening = wall->openings[index];
                const auto* opening_element = find_ptr(opening.element_id);
                const auto structural_void = opening.kind == OpeningKind::StructuralVoid;
                const auto valid_structural_cutter = opening_element != nullptr &&
                    (opening_element->column() != nullptr || opening_element->beam() != nullptr);
                if (opening_element == nullptr ||
                    (!structural_void && opening_element->door() == nullptr && opening_element->window() == nullptr) ||
                    (structural_void && !valid_structural_cutter)) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::OrphanOpening, element.id(), "wall references missing opening");
                    continue;
                }

                // Structural voids are owned by the wall but cut by a column
                // or beam. They have no hosted-opening level contract.
                if (structural_void) {
                    continue;
                }

                const auto opening_level_id = opening_element->door() != nullptr ? opening_element->door()->level_id : opening_element->window()->level_id;
                if (opening_level_id != wall->level_id) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, opening.element_id, "opening level does not match host wall");
                }

                try {
                    validate_wall_openings(*wall);
                } catch (const std::invalid_argument& error) {
                    const auto message = std::string(error.what());
                    const auto code = message.find("overlaps") != std::string::npos
                        ? ValidationIssueCode::OverlappingOpenings
                        : ValidationIssueCode::OpeningOutsideWall;
                    add_issue(report, ValidationSeverity::Error, code, opening.element_id, message);
                    break;
                }
            }
        } else if (const auto* door = element.door()) {
            const auto* host = find_ptr(door->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::OrphanOpening, element.id(), "door host wall does not exist");
            } else if (host->wall()->level_id != door->level_id) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "door level does not match host wall");
            }
        } else if (const auto* window = element.window()) {
            const auto* host = find_ptr(window->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::OrphanOpening, element.id(), "window host wall does not exist");
            } else if (host->wall()->level_id != window->level_id) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "window level does not match host wall");
            }
        } else if (const auto* room = element.room()) {
            if (room->centerline_area_square_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, element.id(), "room area must be positive");
            }
            if (room->interior_area_square_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, element.id(), "room interior area must be positive");
            }
            if (std::abs(room->floor_finish_area_square_meters - room->interior_area_square_meters) > 1.0e-6) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::NonPositiveRoomArea, element.id(), "room floor area should match interior area");
            }
            if (std::abs(room->ceiling_area_square_meters - room->interior_area_square_meters) > 1.0e-6) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::NonPositiveRoomArea, element.id(), "room ceiling area should match interior area");
            }
            for (const auto boundary_id : room->boundary_wall_ids) {
                const auto* boundary = find_ptr(boundary_id);
                if (boundary == nullptr || boundary->wall() == nullptr) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::MissingRoomBoundaryWall, element.id(), "room boundary references missing wall");
                }
            }
        } else if (const auto* slab = element.slab()) {
            if (find_ptr(slab->level_id) == nullptr || find_ptr(slab->level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "slab level does not exist");
            }
            if (slab->thickness_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "slab thickness must be positive");
            }
            if (polygon_area(slab->boundary_polygon) <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, element.id(), "slab boundary area must be positive");
            }
            if (slab->material_id != 0 && get_material(slab->material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "slab references missing material");
            }
            if (slab->assembly_id != 0 && get_layered_assembly(slab->assembly_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "slab references missing assembly");
            }
        } else if (const auto* roof = element.roof()) {
            if (find_ptr(roof->level_id) == nullptr || find_ptr(roof->level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "roof level does not exist");
            }
            if (roof->thickness_meters <= 0.0 || polygon_area(roof->boundary_polygon) <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "roof dimensions must be positive");
            }
            if (roof->material_id != 0 && get_material(roof->material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "roof references missing material");
            }
            if (roof->assembly_id != 0 && get_layered_assembly(roof->assembly_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "roof references missing assembly");
            }
        } else if (const auto* column = element.column()) {
            if (find_ptr(column->level_id) == nullptr || find_ptr(column->level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "column level does not exist");
            }
            if (column->width_meters <= 0.0 || column->depth_meters <= 0.0 || column->height_meters <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "column dimensions must be positive");
            }
            if (column->material_id != 0 && get_material(column->material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "column references missing material");
            }
        } else if (const auto* beam = element.beam()) {
            if (find_ptr(beam->level_id) == nullptr || find_ptr(beam->level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "beam level does not exist");
            }
            if (beam->width_meters <= 0.0 || beam->height_meters <= 0.0 || line_length(Line2{.start = beam->start, .end = beam->end}) <= 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "beam dimensions must be positive");
            }
            if (beam->material_id != 0 && get_material(beam->material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "beam references missing material");
            }
        } else if (const auto* stair = element.stair()) {
            if (stair->width_meters <= 0.0 || stair->total_rise_meters <= 0.0 || stair->total_run_meters <= 0.0 || stair->riser_count <= 0 || stair->tread_count <= 0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "stair dimensions and counts must be positive");
            }
            const auto minimum_path_points = stair->layout_kind == StairLayoutKind::Straight ? 0U :
                stair->layout_kind == StairLayoutKind::LShape ? 3U :
                stair->layout_kind == StairLayoutKind::UShape ? 4U : 2U;
            if (stair->landing_depth_meters < 0.0 ||
                (minimum_path_points > 0 && stair->path_points.size() < minimum_path_points)) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "stair layout path or landing is invalid");
            }
            for (std::size_t point_index = 1; point_index < stair->path_points.size(); ++point_index) {
                if (line_length(Line2{.start = stair->path_points[point_index - 1], .end = stair->path_points[point_index]}) <= epsilon) {
                    add_issue(report, ValidationSeverity::Error, ValidationIssueCode::WallTooShort, element.id(), "stair path contains a zero-length flight");
                    break;
                }
            }
            if (find_ptr(stair->base_level_id) == nullptr || find_ptr(stair->base_level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "stair base level does not exist");
            }
            if (stair->top_level_id != 0 && (find_ptr(stair->top_level_id) == nullptr || find_ptr(stair->top_level_id)->level() == nullptr)) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "stair top level does not exist");
            } else if (stair->top_level_id != 0 && stair->top_level_id != stair->base_level_id &&
                find_ptr(stair->base_level_id) != nullptr && find_ptr(stair->base_level_id)->level() != nullptr &&
                level_elevation(stair->top_level_id) <= level_elevation(stair->base_level_id) + epsilon) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "stair top level must be above base level");
            }
            if (stair->material_id != 0 && get_material(stair->material_id) == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, element.id(), "stair references missing material");
            }
        } else if (const auto* proxy = element.proxy()) {
            if (find_ptr(proxy->level_id) == nullptr || find_ptr(proxy->level_id)->level() == nullptr) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, element.id(), "proxy level does not exist");
            }
        }
    }

    for (const auto& [system_id, system] : floor_systems_) {
        if (system.level_id != 0 &&
            (find_ptr(system.level_id) == nullptr || find_ptr(system.level_id)->level() == nullptr)) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, system_id, "floor system level does not exist");
        }
        const auto* room_element = find_ptr(system.room_id);
        const auto* room = room_element == nullptr ? nullptr : room_element->room();
        if (room == nullptr && system.room_id != 0) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::MissingRoomBoundaryWall, system_id, "floor system references missing room");
        } else if (room != nullptr) {
            if (system.area_square_meters < 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, system_id, "floor system area cannot be negative");
            }
            if (!cyclic_polygon_equal(system.boundary_polygon, room->interior_boundary_polygon)) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::MissingRoomBoundaryWall, system_id, "floor system boundary should match room interior boundary");
            }
            if (std::abs(system.area_square_meters - room->interior_area_square_meters) > 1.0e-6) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::NonPositiveRoomArea, system_id, "floor system area should match room interior area");
            }
            if (system.level_id != room->level_id) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, system_id, "floor system level does not match room");
            }
        } else if (system.area_square_meters <= 0.0 || polygon_area(system.boundary_polygon) <= epsilon) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, system_id, "manual floor system profile must have positive area");
        }
        const auto* assembly = get_layered_assembly(system.assembly_id);
        if (assembly == nullptr) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, system_id, "floor system references missing assembly");
        } else if (assembly->kind != LayeredAssemblyKind::Floor) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, system_id, "floor system assembly must be floor kind");
        }
    }

    for (const auto& [system_id, system] : ceiling_systems_) {
        if (system.level_id != 0 &&
            (find_ptr(system.level_id) == nullptr || find_ptr(system.level_id)->level() == nullptr)) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, system_id, "ceiling system level does not exist");
        }
        const auto* room_element = find_ptr(system.room_id);
        const auto* room = room_element == nullptr ? nullptr : room_element->room();
        if (room == nullptr && system.room_id != 0) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::MissingRoomBoundaryWall, system_id, "ceiling system references missing room");
        } else if (room != nullptr) {
            if (system.area_square_meters < 0.0) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, system_id, "ceiling system area cannot be negative");
            }
            if (!cyclic_polygon_equal(system.boundary_polygon, room->interior_boundary_polygon)) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::MissingRoomBoundaryWall, system_id, "ceiling system boundary should match room interior boundary");
            }
            if (std::abs(system.area_square_meters - room->interior_area_square_meters) > 1.0e-6) {
                add_issue(report, ValidationSeverity::Warning, ValidationIssueCode::NonPositiveRoomArea, system_id, "ceiling system area should match room interior area");
            }
            if (system.level_id != room->level_id) {
                add_issue(report, ValidationSeverity::Error, ValidationIssueCode::LevelMismatch, system_id, "ceiling system level does not match room");
            }
        } else if (system.area_square_meters <= 0.0 || polygon_area(system.boundary_polygon) <= epsilon) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::NonPositiveRoomArea, system_id, "manual ceiling system profile must have positive area");
        }
        const auto* assembly = get_layered_assembly(system.assembly_id);
        if (assembly == nullptr) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, system_id, "ceiling system references missing assembly");
        } else if (assembly->kind != LayeredAssemblyKind::Ceiling) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::InvalidJoin, system_id, "ceiling system assembly must be ceiling kind");
        }
    }

    // Validation must stay lightweight.  Detailed layer quantities and
    // material takeoff are explicit report operations, not a side effect of
    // merely validating the document.
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall == nullptr) {
            continue;
        }
        const auto gross_area = line_length(wall->axis) * resolved_wall_height(*wall);
        auto opening_area = 0.0;
        for (const auto& opening : wall->openings) {
            opening_area += opening.width_meters * opening.height_meters;
        }
        if (opening_area > gross_area + epsilon) {
            add_issue(report, ValidationSeverity::Error, ValidationIssueCode::OpeningOutsideWall, element.id(), "opening area exceeds wall gross area");
        }
    }
    return report;
}

} // namespace tbe::core
