#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

// -----------------------------------------------------------------------------
// Material Catalog Operations
// -----------------------------------------------------------------------------

ElementId Document::create_material(
    std::string name,
    MaterialCategory category,
    std::optional<double> density_kg_per_m3,
    std::optional<double> unit_cost,
    std::map<std::string, std::string> metadata,
    std::string display_color
) {
    if (name.empty()) {
        throw std::invalid_argument("material name must not be empty");
    }

    const auto material_id = allocate_id();
    materials_[material_id] = MaterialDefinition{
        .material_id = material_id,
        .name = std::move(name),
        .category = category,
        .density_kg_per_m3 = density_kg_per_m3,
        .unit_cost = unit_cost,
        .display_color = display_color.empty() ? "#B0B7C3" : std::move(display_color),
        .metadata = std::move(metadata),
    };
    return material_id;
}

const MaterialDefinition* Document::get_material(ElementId material_id) const noexcept {
    const auto found = materials_.find(material_id);
    return found == materials_.end() ? nullptr : &found->second;
}

void Document::update_material(MaterialDefinition material) {
    if (material.material_id == 0 || material.name.empty()) {
        throw std::invalid_argument("material definition is invalid");
    }
    if (material.category == MaterialCategory::Glass) {
        const auto uses_material = [&](const auto& layers) {
            return std::any_of(layers.begin(), layers.end(), [&](const auto& layer) {
                return layer.material_id == material.material_id;
            });
        };
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            if (wall == nullptr || wall->openings.empty()) {
                return false;
            }
            if (wall->wall_type_id != 0) {
                const auto* wall_type = get_wall_type(wall->wall_type_id);
                if (wall_type != nullptr && uses_material(wall_type->layers)) {
                    return true;
                }
            }
            if (wall->assembly_id != 0) {
                const auto* assembly = get_layered_assembly(wall->assembly_id);
                if (assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall && uses_material(assembly->layers)) {
                    return true;
                }
            }
            return false;
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a material used by a wall with hosted openings cannot be changed to glass");
        }
    }
    materials_[material.material_id] = std::move(material);
    invalidate_dependency_graph_cache();
}

const std::map<ElementId, MaterialDefinition>& Document::materials() const noexcept {
    return materials_;
}

void Document::set_element_material(ElementId element_id, ElementId material_id) {
    auto mat_it = materials_.find(material_id);
    if (mat_it == materials_.end()) {
        materials_[material_id] = MaterialDefinition{
            .material_id = material_id,
            .name = "Material " + std::to_string(material_id),
            .category = MaterialCategory::Generic,
            .density_kg_per_m3 = 1800.0,
            .unit_cost = 0.0,
            .display_color = "#B0B7C3",
            .metadata = {},
        };
        mat_it = materials_.find(material_id);
    }
    const auto* material = &mat_it->second;

    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        // Check if element_id is a hosted opening in a wall
        for (auto& elem : elements_) {
            if (auto* w = elem.wall()) {
                for (const auto& op : w->openings) {
                    if (op.element_id == element_id) {
                        element = &elem;
                        elem.metadata()["material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
                        elem.metadata()["material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
                        elem.metadata()["material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
                        elem.metadata()["opening." + std::to_string(element_id) + ".material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
                        elem.touch();
                        invalidate_dependency_graph_cache();
                        return;
                    }
                }
            }
        }
        const auto floor_sys = floor_systems_.find(element_id);
        if (floor_sys != floor_systems_.end()) {
            const auto assembly_id = create_layered_assembly(
                LayeredAssemblyKind::Floor,
                material->name + " Floor System",
                {{.material_id = material_id, .thickness_meters = 0.20, .function = WallLayerFunction::Core, .structural = true}}
            );
            floor_sys->second.assembly_id = assembly_id;
            floor_sys->second.dirty = true;
            invalidate_dependency_graph_cache();
            return;
        }
        const auto ceil_sys = ceiling_systems_.find(element_id);
        if (ceil_sys != ceiling_systems_.end()) {
            const auto assembly_id = create_layered_assembly(
                LayeredAssemblyKind::Ceiling,
                material->name + " Ceiling System",
                {{.material_id = material_id, .thickness_meters = 0.05, .function = WallLayerFunction::Core, .structural = true}}
            );
            ceil_sys->second.assembly_id = assembly_id;
            ceil_sys->second.dirty = true;
            invalidate_dependency_graph_cache();
            return;
        }
        throw std::invalid_argument("element does not exist");
    }

    if (auto* wall = element->wall()) {
        const double thickness = wall->thickness_meters > 0.02 ? wall->thickness_meters : 0.20;
        const auto wall_type_id = create_wall_type(
            material->name + " Wall",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        auto wt_it = wall_types_.find(wall_type_id);
        if (wt_it != wall_types_.end()) {
            wt_it->second.category = material->category == MaterialCategory::Glass ? WallTypeCategory::Exterior : WallTypeCategory::Generic;
        }
        set_wall_type(element_id, wall_type_id);
    } else if (auto* slab = element->slab()) {
        const double thickness = slab->thickness_meters > 0.01 ? slab->thickness_meters : 0.20;
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Floor,
            material->name + " Slab",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* roof = element->roof()) {
        const double thickness = roof->thickness_meters > 0.01 ? roof->thickness_meters : 0.25;
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Roof,
            material->name + " Roof",
            {{.material_id = material_id, .thickness_meters = thickness, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* stair = element->stair()) {
        const auto assembly_id = create_layered_assembly(
            LayeredAssemblyKind::Stair,
            material->name + " Stair",
            {{.material_id = material_id, .thickness_meters = 0.20, .function = WallLayerFunction::Core, .structural = true}}
        );
        set_element_assembly(element_id, assembly_id);
    } else if (auto* column = element->column()) {
        column->material_id = material_id;
        column->generated_geometry_dirty = true;
    } else if (auto* beam = element->beam()) {
        beam->material_id = material_id;
        beam->generated_geometry_dirty = true;
    }

    element->metadata()["material_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(material_id)};
    element->metadata()["material_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->name};
    element->metadata()["material_color"] = MetadataValue{.kind = MetadataValueKind::Text, .value = material->display_color};
    element->touch();
    invalidate_dependency_graph_cache();
}

// -----------------------------------------------------------------------------
// Wall Type Operations
// -----------------------------------------------------------------------------

ElementId Document::create_wall_type(std::string name, std::vector<WallAssemblyLayer> layers, WallTypeCategory category) {
    if (name.empty()) {
        throw std::invalid_argument("wall type name must not be empty");
    }
    if (layers.empty()) {
        throw std::invalid_argument("wall type must contain layers");
    }

    for (const auto& layer : layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("wall type layer thickness must be positive");
        }
    }

    const auto wall_type_id = allocate_id();
    WallTypeData wall_type{
        .wall_type_id = wall_type_id,
        .name = std::move(name),
        .category = category,
        .layers = std::move(layers),
    };
    detail::normalize_wall_layer_semantics(
        wall_type.layers,
        wall_type.core_start_layer,
        wall_type.core_end_layer
    );
    wall_types_[wall_type_id] = std::move(wall_type);
    return wall_type_id;
}

const WallTypeData* Document::get_wall_type(ElementId wall_type_id) const noexcept {
    const auto found = wall_types_.find(wall_type_id);
    return found == wall_types_.end() ? nullptr : &found->second;
}

void Document::update_wall_type(WallTypeData wall_type) {
    if (wall_type.wall_type_id == 0 || wall_type.name.empty() || wall_type.layers.empty()) {
        throw std::invalid_argument("wall type is invalid");
    }
    for (const auto& layer : wall_type.layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("wall type layer thickness must be positive");
        }
    }
    detail::normalize_wall_layer_semantics(
        wall_type.layers,
        wall_type.core_start_layer,
        wall_type.core_end_layer
    );
    if (wall_type.core_start_layer < -1 || wall_type.core_end_layer < -1 ||
        (wall_type.core_start_layer < 0) != (wall_type.core_end_layer < 0) ||
        (wall_type.core_start_layer >= 0 &&
         (wall_type.core_start_layer > wall_type.core_end_layer ||
          wall_type.core_end_layer >= static_cast<int>(wall_type.layers.size())))) {
        throw std::invalid_argument("wall type core layer range is invalid");
    }
    const auto wall_type_id = wall_type.wall_type_id;
    if (wall_type_uses_glass(wall_type)) {
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            return wall != nullptr && wall->wall_type_id == wall_type_id && !wall->openings.empty();
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a glass wall type cannot be assigned while the wall has hosted openings");
        }
    }
    const auto previous = get_wall_type(wall_type_id);
    const auto previous_thickness = previous == nullptr ? -1.0 : total_wall_type_thickness(*previous);
    // The interactive envelope only depends on the total wall thickness.
    // Splitting that thickness into more layers is a detailed-cache change,
    // not a reason to rebuild the lightweight viewport mesh.
    const auto envelope_geometry_changed = previous == nullptr ||
        std::abs(previous_thickness - total_wall_type_thickness(wall_type)) > epsilon;
    const auto layered_geometry_changed = envelope_geometry_changed || previous == nullptr ||
        previous->core_start_layer != wall_type.core_start_layer ||
        previous->core_end_layer != wall_type.core_end_layer ||
        previous->layers.size() != wall_type.layers.size() ||
        std::any_of(previous->layers.begin(), previous->layers.end(), [&](const auto& layer) {
            const auto index = static_cast<std::size_t>(&layer - previous->layers.data());
            if (index >= wall_type.layers.size()) {
                return true;
            }
            const auto& next_layer = wall_type.layers[index];
            return layer.material_id != next_layer.material_id ||
                layer.function != next_layer.function ||
                layer.priority != next_layer.priority ||
                layer.structural != next_layer.structural ||
                layer.side != next_layer.side ||
                layer.wraps_openings != next_layer.wraps_openings ||
                layer.wraps_ends != next_layer.wraps_ends ||
                std::abs(layer.thickness_meters - next_layer.thickness_meters) > epsilon;
        });
    wall_types_[wall_type.wall_type_id] = std::move(wall_type);
    const auto total_thickness = total_wall_type_thickness(wall_types_.at(wall_type_id));
    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr && wall->wall_type_id == wall_type_id) {
            if (layered_geometry_changed) {
                wall->layered_geometry.dirty = true;
            }
            if (envelope_geometry_changed) {
                wall->thickness_meters = total_thickness;
                mark_wall_dirty(element);
            }
        }
    }
    invalidate_dependency_graph_cache();
}

const std::map<ElementId, WallTypeData>& Document::wall_types() const noexcept {
    return wall_types_;
}

double Document::wall_thickness(const WallData& wall) const {
    if (wall.wall_type_id != 0) {
        if (const auto* wall_type = get_wall_type(wall.wall_type_id)) {
            return total_wall_type_thickness(*wall_type);
        }
    }
    return wall.thickness_meters;
}

std::string Document::wall_type_name(ElementId wall_type_id) const {
    if (const auto* wall_type = get_wall_type(wall_type_id)) {
        return wall_type->name;
    }
    return {};
}

double Document::total_wall_type_thickness(const WallTypeData& wall_type) const {
    auto total = 0.0;
    for (const auto& layer : wall_type.layers) {
        total += layer.thickness_meters;
    }
    return total;
}

bool Document::wall_type_uses_glass(const WallTypeData& wall_type) const {
    return std::any_of(wall_type.layers.begin(), wall_type.layers.end(), [&](const auto& layer) {
        const auto* material = get_material(layer.material_id);
        return material != nullptr && material->category == MaterialCategory::Glass;
    });
}

bool Document::wall_uses_glass(const WallData& wall) const {
    if (wall.wall_type_id != 0) {
        const auto* wall_type = get_wall_type(wall.wall_type_id);
        if (wall_type != nullptr && wall_type_uses_glass(*wall_type)) {
            return true;
        }
    }
    if (wall.assembly_id != 0) {
        const auto* assembly = get_layered_assembly(wall.assembly_id);
        if (assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall && layered_assembly_uses_glass(*assembly)) {
            return true;
        }
    }
    return false;
}

// -----------------------------------------------------------------------------
// Layered Assembly Operations
// -----------------------------------------------------------------------------

ElementId Document::create_layered_assembly(LayeredAssemblyKind kind, std::string name, std::vector<WallAssemblyLayer> layers) {
    if (name.empty() || layers.empty()) {
        throw std::invalid_argument("layered assembly is invalid");
    }
    for (const auto& layer : layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("assembly layer thickness must be positive");
        }
    }

    const auto assembly_id = allocate_id();
    LayeredAssemblyData assembly{
        .assembly_id = assembly_id,
        .kind = kind,
        .name = std::move(name),
        .layers = std::move(layers),
        .revision = 1,
    };
    normalize_layered_assembly_semantics(assembly);
    layered_assemblies_[assembly_id] = std::move(assembly);
    invalidate_dependency_graph_cache();
    return assembly_id;
}

const LayeredAssemblyData* Document::get_layered_assembly(ElementId assembly_id) const noexcept {
    const auto found = layered_assemblies_.find(assembly_id);
    return found == layered_assemblies_.end() ? nullptr : &found->second;
}

void Document::update_layered_assembly(LayeredAssemblyData assembly) {
    if (assembly.assembly_id == 0 || assembly.name.empty() || assembly.layers.empty()) {
        throw std::invalid_argument("layered assembly is invalid");
    }
    for (const auto& layer : assembly.layers) {
        if (!std::isfinite(layer.thickness_meters) || layer.thickness_meters <= 0.0) {
            throw std::invalid_argument("assembly layer thickness must be positive");
        }
    }
    normalize_layered_assembly_semantics(assembly);
    if (assembly.core_start_layer < -1 || assembly.core_end_layer < -1 ||
        (assembly.core_start_layer < 0) != (assembly.core_end_layer < 0) ||
        (assembly.core_start_layer >= 0 &&
         (assembly.core_start_layer > assembly.core_end_layer ||
          assembly.core_end_layer >= static_cast<int>(assembly.layers.size())))) {
        throw std::invalid_argument("assembly core layer range is invalid");
    }
    const auto assembly_id = assembly.assembly_id;
    if (assembly.kind == LayeredAssemblyKind::Wall && layered_assembly_uses_glass(assembly)) {
        const auto hosted_opening = std::find_if(elements_.begin(), elements_.end(), [&](const auto& element) {
            const auto* wall = element.wall();
            return wall != nullptr && wall->assembly_id == assembly_id && !wall->openings.empty();
        });
        if (hosted_opening != elements_.end()) {
            throw std::invalid_argument("a glass wall assembly cannot be assigned while the wall has hosted openings");
        }
    }
    const auto previous = get_layered_assembly(assembly_id);
    const auto previous_thickness = previous == nullptr ? -1.0 : layered_assembly_total_thickness(*previous);
    const auto next_thickness = layered_assembly_total_thickness(assembly);
    // The interactive envelope only depends on the total wall thickness.
    // Changes to the layer split stay in the detailed cache and are loaded
    // only by a section/documentation request.
    const auto envelope_geometry_changed = previous == nullptr ||
        std::abs(previous_thickness - next_thickness) > epsilon;
    const auto layered_geometry_changed = envelope_geometry_changed || previous == nullptr ||
        previous->core_start_layer != assembly.core_start_layer ||
        previous->core_end_layer != assembly.core_end_layer ||
        previous->layers.size() != assembly.layers.size() ||
        std::any_of(previous->layers.begin(), previous->layers.end(), [&](const auto& layer) {
            const auto index = static_cast<std::size_t>(&layer - previous->layers.data());
            if (index >= assembly.layers.size()) {
                return true;
            }
            const auto& next_layer = assembly.layers[index];
            return layer.material_id != next_layer.material_id ||
                layer.function != next_layer.function ||
                layer.priority != next_layer.priority ||
                layer.structural != next_layer.structural ||
                layer.side != next_layer.side ||
                layer.wraps_openings != next_layer.wraps_openings ||
                layer.wraps_ends != next_layer.wraps_ends ||
                std::abs(layer.thickness_meters - next_layer.thickness_meters) > epsilon;
        });
    assembly.revision = previous == nullptr
        ? 1
        : (layered_geometry_changed ? previous->revision + 1 : previous->revision);
    const auto assembly_was_missing = previous == nullptr;
    layered_assemblies_[assembly_id] = std::move(assembly);
    const auto& stored_assembly = layered_assemblies_.at(assembly_id);
    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr && wall->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !wall->geometry.dirty && !wall->geometry.mesh.indices.empty();
            if (layered_geometry_changed) {
                wall->layered_geometry.dirty = true;
            }
            if (envelope_geometry_changed) {
                wall->thickness_meters = layered_assembly_total_thickness(stored_assembly);
                if (preserve_loaded_envelope) {
                    wall->geometry.assembly_revision = stored_assembly.revision;
                } else {
                    mark_wall_dirty(element);
                }
            }
        } else if (auto* slab = element.slab(); slab != nullptr && slab->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !slab->generated_geometry_dirty && !slab->envelope_geometry.dirty &&
                (!slab->envelope_geometry.mesh.indices.empty() || !slab->mesh.indices.empty());
            if (layered_geometry_changed) {
                slab->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        slab->envelope_geometry,
                        slab->mesh,
                        slab->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!slab->geometry_is_layered && !slab->envelope_geometry.mesh.indices.empty()) {
                        slab->mesh = slab->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    slab->envelope_geometry.dirty = false;
                } else {
                    slab->envelope_geometry.dirty = slab->envelope_geometry.dirty || envelope_geometry_changed;
                    slab->generated_geometry_dirty = slab->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        } else if (auto* roof = element.roof(); roof != nullptr && roof->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !roof->generated_geometry_dirty && !roof->envelope_geometry.dirty &&
                (!roof->envelope_geometry.mesh.indices.empty() || !roof->mesh.indices.empty());
            if (layered_geometry_changed) {
                roof->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        roof->envelope_geometry,
                        roof->mesh,
                        roof->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!roof->geometry_is_layered && !roof->envelope_geometry.mesh.indices.empty()) {
                        roof->mesh = roof->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    roof->envelope_geometry.dirty = false;
                } else {
                    roof->envelope_geometry.dirty = roof->envelope_geometry.dirty || envelope_geometry_changed;
                    roof->generated_geometry_dirty = roof->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        } else if (auto* stair = element.stair(); stair != nullptr && stair->assembly_id == assembly_id) {
            const auto preserve_loaded_envelope = assembly_was_missing &&
                !stair->generated_geometry_dirty && !stair->envelope_geometry.dirty &&
                (!stair->envelope_geometry.mesh.indices.empty() || !stair->mesh.indices.empty());
            if (layered_geometry_changed) {
                stair->layered_geometry.dirty = true;
                if ((preserve_loaded_envelope || !envelope_geometry_changed) &&
                    rebind_envelope_material(
                        stair->envelope_geometry,
                        stair->mesh,
                        stair->geometry_is_layered,
                        &stored_assembly
                    )) {
                    if (!stair->geometry_is_layered && !stair->envelope_geometry.mesh.indices.empty()) {
                        stair->mesh = stair->envelope_geometry.mesh;
                    }
                }
                if (preserve_loaded_envelope) {
                    stair->envelope_geometry.dirty = false;
                } else {
                    stair->envelope_geometry.dirty = stair->envelope_geometry.dirty || envelope_geometry_changed;
                    stair->generated_geometry_dirty = stair->generated_geometry_dirty || envelope_geometry_changed;
                }
                element.touch();
            }
        }
    }
    invalidate_dependency_graph_cache();
}

void Document::set_element_assembly(ElementId element_id, ElementId assembly_id) {
    const auto* assembly = get_layered_assembly(assembly_id);
    if (assembly == nullptr) throw std::invalid_argument("compound assembly does not exist");
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        // Floor systems are document-owned authoring records rather than
        // Element variants, but their stable IDs are exposed by the same
        // render-scene selection contract. Keep one assembly command for both
        // slab elements and generated/manual floor systems.
        const auto system = floor_systems_.find(element_id);
        if (system == floor_systems_.end()) {
            throw std::invalid_argument("element does not exist");
        }
        if (assembly->kind != LayeredAssemblyKind::Floor) {
            throw std::invalid_argument("floor system requires Floor assembly");
        }
        system->second.assembly_id = assembly_id;
        system->second.dirty = true;
        invalidate_dependency_graph_cache();
        return;
    }
    if (auto* wall = element->wall()) {
        if (assembly->kind != LayeredAssemblyKind::Wall) throw std::invalid_argument("wall requires Wall assembly");
        if (!wall->openings.empty() && layered_assembly_uses_glass(*assembly)) {
            throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
        }
        // Wall-kind assemblies are accepted only for old callers. Convert
        // them to the canonical wall-type store immediately; no active wall
        // is allowed to keep an assembly_id source.
        const auto wall_type_id = wall_type_for_assembly(*assembly);
        set_wall_type(element_id, wall_type_id);
    } else if (auto* slab = element->slab()) {
        if (assembly->kind != LayeredAssemblyKind::Floor) throw std::invalid_argument("slab requires Floor assembly");
        slab->assembly_id = assembly_id;
        slab->thickness_meters = layered_assembly_total_thickness(*assembly);
        slab->envelope_geometry.dirty = true;
        slab->layered_geometry.dirty = true;
        slab->generated_geometry_dirty = true;
        element->touch();
    } else if (auto* roof = element->roof()) {
        if (assembly->kind != LayeredAssemblyKind::Roof) throw std::invalid_argument("roof requires Roof assembly");
        roof->assembly_id = assembly_id;
        roof->thickness_meters = layered_assembly_total_thickness(*assembly);
        roof->envelope_geometry.dirty = true;
        roof->layered_geometry.dirty = true;
        roof->generated_geometry_dirty = true;
        element->touch();
    } else if (auto* stair = element->stair()) {
        if (assembly->kind != LayeredAssemblyKind::Stair) throw std::invalid_argument("stair requires Stair assembly");
        stair->assembly_id = assembly_id;
        stair->envelope_geometry.dirty = true;
        stair->layered_geometry.dirty = true;
        stair->generated_geometry_dirty = true;
        element->touch();
    } else {
        throw std::invalid_argument("element does not support compound assemblies");
    }
    invalidate_dependency_graph_cache();
}

const std::map<ElementId, LayeredAssemblyData>& Document::layered_assemblies() const noexcept {
    return layered_assemblies_;
}

bool Document::layered_assembly_uses_glass(const LayeredAssemblyData& assembly) const {
    return std::any_of(assembly.layers.begin(), assembly.layers.end(), [&](const auto& layer) {
        const auto* material = get_material(layer.material_id);
        return material != nullptr && material->category == MaterialCategory::Glass;
    });
}

std::string Document::layered_assembly_name(ElementId assembly_id) const {
    if (const auto* assembly = get_layered_assembly(assembly_id)) {
        return assembly->name;
    }
    return {};
}

// -----------------------------------------------------------------------------
// Level Catalog Operations
// -----------------------------------------------------------------------------

ElementId Document::create_level(std::string name, double elevation_meters, double default_wall_height_meters) {
    if (name.empty()) {
        throw std::invalid_argument("level name must not be empty");
    }
    if (!std::isfinite(elevation_meters)) {
        throw std::invalid_argument("level elevation must be finite");
    }
    if (!std::isfinite(default_wall_height_meters) || default_wall_height_meters <= 0.0) {
        throw std::invalid_argument("default wall height must be positive");
    }
    ensure_level_elevation_available(elevation_meters);

    const auto id = allocate_id();
    const auto level_name = name;
    elements_.emplace_back(id, ElementKind::Level, std::move(name), LevelData{
        .name = level_name,
        .elevation_meters = elevation_meters,
        .default_wall_height_meters = default_wall_height_meters,
    });
    index_element(id);
    index_level(id, elevation_meters);
    invalidate_dependency_graph_cache();
    return id;
}

double Document::level_elevation(ElementId level_id) const {
    if (level_id == 0) {
        return 0.0;
    }
    const auto* element = find_ptr(level_id);
    const auto* level = element == nullptr ? nullptr : element->level();
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    return level->elevation_meters;
}

void Document::update_level(
    ElementId level_id,
    std::optional<std::string> name,
    std::optional<double> elevation_meters,
    std::optional<double> default_wall_height_meters
) {
    auto& level_element = require_level(level_id);
    auto* level = const_cast<LevelData*>(level_element.level());
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    if (name.has_value()) {
        if (name->empty()) {
            throw std::invalid_argument("level name must not be empty");
        }
        level->name = *name;
    }
    if (default_wall_height_meters.has_value()) {
        if (!std::isfinite(*default_wall_height_meters) || *default_wall_height_meters <= 0.0) {
            throw std::invalid_argument("default wall height must be positive");
        }
        level->default_wall_height_meters = *default_wall_height_meters;
    }
    if (elevation_meters.has_value()) {
        move_level_elevation(level_id, *elevation_meters);
        return;
    }
    level_element.touch();
    invalidate_dependency_graph_cache();
}

void Document::move_level_elevation(ElementId level_id, double elevation_meters) {
    auto& level_element = require_level(level_id);
    auto* level = const_cast<LevelData*>(level_element.level());
    if (level == nullptr) {
        throw std::invalid_argument("level does not exist");
    }
    if (!std::isfinite(elevation_meters)) {
        throw std::invalid_argument("level elevation must be finite");
    }
    if (std::abs(level->elevation_meters - elevation_meters) <= epsilon) {
        return;
    }
    ensure_level_elevation_available(elevation_meters, level_id);

    const auto elevation_for = [&](ElementId candidate_id) {
        return candidate_id == level_id ? elevation_meters : level_elevation(candidate_id);
    };
    for (const auto& element : elements_) {
        if (const auto* wall = element.wall(); wall != nullptr &&
            wall->height_mode == WallHeightMode::TopLevel && wall->top_level_id != 0) {
            const auto base_id = wall->base_level_id != 0 ? wall->base_level_id : wall->level_id;
            const auto base = elevation_for(base_id) + wall->base_offset_meters;
            const auto top = elevation_for(wall->top_level_id) + wall->top_offset_meters;
            if (!std::isfinite(base) || !std::isfinite(top) || top <= base + epsilon) {
                throw std::invalid_argument("moving level would invert a wall top/base constraint");
            }
        }
        if (const auto* stair = element.stair(); stair != nullptr &&
            stair->top_level_id != 0 && stair->top_level_id != stair->base_level_id &&
            elevation_for(stair->top_level_id) <= elevation_for(stair->base_level_id) + epsilon) {
            throw std::invalid_argument("moving level would invert a stair top/base constraint");
        }
    }
    const auto previous_elevation = level->elevation_meters;
    unindex_level(level_id, previous_elevation);
    level->elevation_meters = elevation_meters;
    index_level(level_id, elevation_meters);
    level_element.touch();

    for (auto& element : elements_) {
        if (auto* wall = element.wall(); wall != nullptr) {
            if (wall->level_id == level_id || wall->base_level_id == level_id || wall->top_level_id == level_id) {
                mark_wall_dirty(element);
                for (const auto& opening : wall->openings) {
                    const auto* opening_element = find_ptr(opening.element_id);
                    const auto follows_level = opening_element != nullptr &&
                        ((opening_element->door() != nullptr && opening_element->door()->level_locked) ||
                         (opening_element->window() != nullptr && opening_element->window()->level_locked));
                    if (follows_level) {
                        sync_opening_level_constraint(opening.element_id);
                    }
                }
                refresh_dependencies_for_wall(element.id());
            }
        } else if (auto* door = element.door(); door != nullptr) {
            if (door->level_locked && door->level_id == level_id) {
                sync_opening_level_constraint(element.id());
                element.touch();
            }
        } else if (auto* window = element.window(); window != nullptr) {
            if (window->level_locked && window->level_id == level_id) {
                sync_opening_level_constraint(element.id());
                element.touch();
            }
        } else if (auto* slab = element.slab(); slab != nullptr) {
            if (slab->level_id == level_id) {
                slab->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* roof = element.roof(); roof != nullptr) {
            if (roof->level_id == level_id) {
                roof->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* column = element.column(); column != nullptr) {
            if (column->level_id == level_id) {
                column->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* beam = element.beam(); beam != nullptr) {
            if (beam->level_id == level_id) {
                beam->generated_geometry_dirty = true;
                element.touch();
            }
        } else if (auto* stair = element.stair(); stair != nullptr) {
            if (stair->base_level_id == level_id || stair->top_level_id == level_id) {
                stair->generated_geometry_dirty = true;
                element.touch();
            }
        }
    }

    for (auto& [system_id, system] : floor_systems_) {
        if (system.level_id == level_id) {
            system.dirty = true;
        }
    }
    for (auto& [system_id, system] : ceiling_systems_) {
        if (system.level_id == level_id) {
            system.dirty = true;
        }
    }
    invalidate_dependency_graph_cache();
}

void Document::ensure_level_elevation_available(double elevation_meters, ElementId ignored_level_id) const {
    const auto conflicts = [&](const auto iterator) {
        return iterator != level_ids_by_elevation_.end() &&
            iterator->second != ignored_level_id &&
            std::abs(iterator->first - elevation_meters) <= epsilon;
    };
    const auto next = level_ids_by_elevation_.lower_bound(elevation_meters);
    if (conflicts(next)) {
        throw std::invalid_argument("level elevations must be unique");
    }
    if (next != level_ids_by_elevation_.begin()) {
        const auto previous = std::prev(next);
        if (conflicts(previous)) {
            throw std::invalid_argument("level elevations must be unique");
        }
    }
}

void Document::index_level(ElementId level_id, double elevation_meters) {
    ensure_level_elevation_available(elevation_meters, level_id);
    const auto [iterator, inserted] = level_ids_by_elevation_.emplace(elevation_meters, level_id);
    if (!inserted && iterator->second != level_id) {
        throw std::invalid_argument("level elevations must be unique");
    }
}

void Document::unindex_level(ElementId level_id, double elevation_meters) noexcept {
    const auto iterator = level_ids_by_elevation_.find(elevation_meters);
    if (iterator != level_ids_by_elevation_.end() && iterator->second == level_id) {
        level_ids_by_elevation_.erase(iterator);
    }
}

Element& Document::require_level(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->level() == nullptr) {
        throw std::invalid_argument("level does not exist");
    }

    return *element;
}

} // namespace tbe::core
