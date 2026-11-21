#include "DocumentInternal.hpp"

namespace tbe::core {

using namespace detail;

void Document::set_wall_properties(ElementId wall_id, double thickness_meters, double height_meters, ElementId wall_type_id) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (thickness_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("wall thickness and height must be positive");
    }
    if (wall_type_id != 0 && get_wall_type(wall_type_id) == nullptr) {
        throw std::invalid_argument("wall type does not exist");
    }
    wall->thickness_meters = thickness_meters;
    wall->height_meters = height_meters;
    wall->wall_type_id = wall_type_id;
    // Wall editing is a canonical authoring path. A property edit with no
    // selected type must not leave a second, hidden layered source attached
    // to the same wall; legacy assembly-only records are handled explicitly
    // by set_element_assembly and normalized at project load.
    wall->assembly_id = 0;
    if (const auto* wall_type = get_wall_type(wall_type_id)) {
        wall->thickness_meters = total_wall_type_thickness(*wall_type);
    }
    auto updated = *wall;
    validate_wall_axis(updated.axis, wall->thickness_meters, resolved_wall_height(updated));
    validate_wall_openings(updated);
    mark_wall_dirty(wall_element);
    refresh_dependencies_for_wall(wall_id);
    invalidate_dependency_graph_cache();
}

void Document::set_wall_axis(ElementId wall_id, Line2 axis) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall->arc.has_value()) {
        throw std::invalid_argument("curved wall requires an arc geometry edit");
    }
    validate_wall_axis(axis, wall->thickness_meters, resolved_wall_height(*wall));

    auto updated = *wall;
    updated.axis = axis;
    validate_wall_openings(updated);

    wall->axis = axis;
    mark_wall_dirty(wall_element);
    for (auto& element : elements_) {
        auto* roof = element.roof();
        if (roof != nullptr && std::find(roof->source_wall_ids.begin(), roof->source_wall_ids.end(), wall_id) != roof->source_wall_ids.end()) {
            roof->generated_geometry_dirty = true;
            element.touch();
        }
    }
    refresh_dependencies_for_wall(wall_id);
    // Axis edits are a normal authoring path, not only a low-level geometry
    // update. Rebuild joins immediately so a moved endpoint cannot keep the
    // previous miter/cap relation and make the next corner look torn.
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
}

void Document::set_curved_wall_geometry(ElementId wall_id, Line2 chord, WallArcData arc) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall == nullptr || !wall->arc.has_value()) {
        throw std::invalid_argument("wall is not curved");
    }
    validate_wall_axis(chord, wall->thickness_meters, resolved_wall_height(*wall));

    const auto distance_to_center = [&](Point2 point) {
        return std::hypot(point.x - arc.center.x, point.y - arc.center.y);
    };
    if (!std::isfinite(arc.center.x) || !std::isfinite(arc.center.y) ||
        !std::isfinite(arc.radius_meters) || !std::isfinite(arc.start_angle_radians) ||
        !std::isfinite(arc.sweep_radians) || arc.radius_meters <= epsilon ||
        std::abs(arc.sweep_radians) <= epsilon ||
        std::abs(arc.sweep_radians) > (2.0 * std::numbers::pi) + 1.0e-6) {
        throw std::invalid_argument("curved wall arc geometry is invalid");
    }
    const auto endpoint_tolerance = std::max(1.0e-5, arc.radius_meters * 1.0e-4);
    if (std::abs(distance_to_center(chord.start) - arc.radius_meters) > endpoint_tolerance ||
        std::abs(distance_to_center(chord.end) - arc.radius_meters) > endpoint_tolerance) {
        throw std::invalid_argument("curved wall endpoints must lie on the arc");
    }

    auto updated = *wall;
    updated.axis = chord;
    updated.arc = arc;
    validate_wall_openings(updated);

    wall->axis = chord;
    wall->arc = std::move(arc);
    mark_wall_dirty(wall_element);
    for (auto& element : elements_) {
        auto* roof = element.roof();
        if (roof != nullptr && std::find(roof->source_wall_ids.begin(), roof->source_wall_ids.end(), wall_id) != roof->source_wall_ids.end()) {
            roof->generated_geometry_dirty = true;
            element.touch();
        }
    }
    refresh_dependencies_for_wall(wall_id);
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
}

void Document::flip_wall(ElementId wall_id) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall == nullptr) return;

    const auto old_axis = wall->axis;
    const auto wall_length = length(old_axis);
    if (wall_length <= epsilon) return;

    wall->axis = Line2{.start = old_axis.end, .end = old_axis.start};
    std::swap(wall->disallow_join_start, wall->disallow_join_end);

    for (auto& opening : wall->openings) {
        opening.offset_meters = wall_length - opening.offset_meters - opening.width_meters;
    }
    for (auto& elem : elements_) {
        if (auto* door = elem.door()) {
            if (door->host_wall_id == wall_id) {
                door->offset_meters = wall_length - door->offset_meters - door->width_meters;
                elem.touch();
            }
        } else if (auto* window = elem.window()) {
            if (window->host_wall_id == wall_id) {
                window->offset_meters = wall_length - window->offset_meters - window->width_meters;
                elem.touch();
            }
        }
    }

    if (wall->arc.has_value()) {
        auto& arc = *wall->arc;
        arc.start_angle_radians = arc.start_angle_radians + arc.sweep_radians;
        while (arc.start_angle_radians < 0.0) arc.start_angle_radians += 2.0 * std::numbers::pi;
        while (arc.start_angle_radians >= 2.0 * std::numbers::pi) arc.start_angle_radians -= 2.0 * std::numbers::pi;
        arc.sweep_radians = -arc.sweep_radians;
    }

    mark_wall_dirty(wall_element);
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    regenerate_dirty_geometry();
    refresh_dependencies_for_wall(wall_id);
    invalidate_dependency_graph_cache();
}

void Document::trim_extend_walls(
    ElementId first_wall_id,
    bool first_uses_start,
    ElementId second_wall_id,
    bool second_uses_start
) {
    if (first_wall_id == second_wall_id) {
        throw std::invalid_argument("trim/extend requires two distinct walls");
    }

    auto& first_element = require_wall(first_wall_id);
    auto& second_element = require_wall(second_wall_id);
    auto* first_wall = first_element.wall();
    auto* second_wall = second_element.wall();
    if (first_wall == nullptr || second_wall == nullptr) {
        throw std::invalid_argument("trim/extend requires wall elements");
    }
    if (std::abs(resolved_wall_base_elevation(*first_wall) -
                 resolved_wall_base_elevation(*second_wall)) > epsilon) {
        throw std::invalid_argument("trim/extend walls must share a base elevation");
    }

    const auto intersection = line_intersection(first_wall->axis, second_wall->axis);
    if (!intersection.has_value()) {
        throw std::invalid_argument("trim/extend walls must not be parallel");
    }

    auto first_axis = first_wall->axis;
    auto second_axis = second_wall->axis;
    if (first_uses_start) {
        first_axis.start = *intersection;
    } else {
        first_axis.end = *intersection;
    }
    if (second_uses_start) {
        second_axis.start = *intersection;
    } else {
        second_axis.end = *intersection;
    }

    constexpr double minimum_trimmed_length_meters = 0.10;
    if (length(first_axis) < minimum_trimmed_length_meters ||
        length(second_axis) < minimum_trimmed_length_meters) {
        throw std::invalid_argument("trim/extend would leave a wall too short");
    }

    // Validate every changed wall before writing either one. This keeps an
    // opening-validation failure atomic instead of leaving a half-trimmed
    // pair in the project.
    auto first_updated = *first_wall;
    first_updated.axis = first_axis;
    validate_wall_axis(first_axis, first_wall->thickness_meters, resolved_wall_height(first_updated));
    validate_wall_openings(first_updated);
    auto second_updated = *second_wall;
    second_updated.axis = second_axis;
    validate_wall_axis(second_axis, second_wall->thickness_meters, resolved_wall_height(second_updated));
    validate_wall_openings(second_updated);

    first_wall->axis = first_axis;
    second_wall->axis = second_axis;
    mark_wall_dirty(first_element);
    mark_wall_dirty(second_element);
    for (auto& element : elements_) {
        auto* roof = element.roof();
        if (roof == nullptr) {
            continue;
        }
        const auto first_used = std::find(
            roof->source_wall_ids.begin(), roof->source_wall_ids.end(), first_wall_id);
        const auto second_used = std::find(
            roof->source_wall_ids.begin(), roof->source_wall_ids.end(), second_wall_id);
        if (first_used != roof->source_wall_ids.end() ||
            second_used != roof->source_wall_ids.end()) {
            roof->generated_geometry_dirty = true;
            element.touch();
        }
    }
    mark_rooms_dirty_for_wall(first_wall_id);
    mark_rooms_dirty_for_wall(second_wall_id);
    touch_related_rooms(first_wall_id);
    touch_related_rooms(second_wall_id);
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
}

ElementId Document::split_wall(ElementId wall_id, double offset_meters) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall->arc.has_value()) {
        throw std::invalid_argument("curved walls cannot be split into segments");
    }
    const auto wall_length = length(wall->axis);
    if (offset_meters <= epsilon || offset_meters >= (wall_length - epsilon)) {
        throw std::invalid_argument("split offset must stay inside wall");
    }

    const auto direction = unit_direction(wall->axis);
    const auto split_point = add(wall->axis.start, scale(direction, offset_meters));
    const auto original_end = wall->axis.end;
    const auto original_openings = wall->openings;

    wall->axis.end = split_point;
    wall->openings.clear();
    mark_wall_dirty(wall_element);

    const auto new_wall_id = allocate_id();
    const auto split_name = std::string(wall_element.name()) + " Split";
    elements_.emplace_back(new_wall_id, ElementKind::Wall, split_name, WallData{
        .level_id = wall->level_id,
        .base_level_id = wall->base_level_id,
        .top_level_id = wall->top_level_id,
        .axis = Line2{.start = split_point, .end = original_end},
        .thickness_meters = wall->thickness_meters,
        .height_meters = wall->height_meters,
        .base_offset_meters = wall->base_offset_meters,
        .top_offset_meters = wall->top_offset_meters,
        .height_mode = wall->height_mode,
    });
    index_element(new_wall_id);

    for (const auto& opening : original_openings) {
        if (opening.offset_meters < offset_meters) {
            add_opening_to_wall(wall_id, opening);
            continue;
        }

        auto shifted = opening;
        shifted.offset_meters -= offset_meters;
        add_opening_to_wall(new_wall_id, shifted);

        if (auto* opening_element = find_ptr(opening.element_id)) {
            if (auto* door = opening_element->door()) {
                door->host_wall_id = new_wall_id;
                door->offset_meters = shifted.offset_meters;
                door->level_id = wall->level_id;
                opening_element->touch();
            } else if (auto* window = opening_element->window()) {
                window->host_wall_id = new_wall_id;
                window->offset_meters = shifted.offset_meters;
                window->level_id = wall->level_id;
                opening_element->touch();
            }
        }
    }

    refresh_dependencies_for_wall(wall_id);
    refresh_dependencies_for_wall(new_wall_id);
    invalidate_dependency_graph_cache();
    return new_wall_id;
}


ElementId Document::create_wall(
    std::string name,
    Line2 axis,
    double thickness_meters,
    double height_meters,
    ElementId level_id,
    ElementId assembly_id,
    ElementId wall_type_id
) {
    if (name.empty()) {
        throw std::invalid_argument("wall name must not be empty");
    }
    validate_wall_axis(axis, thickness_meters, height_meters);
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    if (assembly_id != 0) {
        const auto* assembly = get_layered_assembly(assembly_id);
        if (assembly == nullptr || assembly->kind != LayeredAssemblyKind::Wall) {
            throw std::invalid_argument("wall assembly must exist and have Wall kind");
        }
        if (wall_type_id != 0) {
            throw std::invalid_argument("wall cannot use both a wall type and an assembly");
        }
        // Wall-kind assemblies are a load-time compatibility format. Convert
        // them immediately so a newly authored wall never carries a second
        // composition source beside WallTypeData.
        wall_type_id = wall_type_for_assembly(*assembly);
        assembly_id = 0;
        thickness_meters = total_wall_type_thickness(*get_wall_type(wall_type_id));
        validate_wall_axis(axis, thickness_meters, height_meters);
    }
    if (wall_type_id != 0) {
        const auto* wall_type = get_wall_type(wall_type_id);
        if (wall_type == nullptr) {
            throw std::invalid_argument("wall type does not exist");
        }
        thickness_meters = total_wall_type_thickness(*wall_type);
        validate_wall_axis(axis, thickness_meters, height_meters);
    }

    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Wall, std::move(name), WallData{
        .level_id = level_id,
        .base_level_id = level_id,
        .wall_type_id = wall_type_id,
        .assembly_id = assembly_id,
        .axis = axis,
        .thickness_meters = thickness_meters,
        .height_meters = height_meters,
    });
    index_element(id);
    if (level_id != 0) {
        dirty_room_level_ids_.push_back(level_id);
    }
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
    return id;
}

ElementId Document::create_curved_wall(
    std::string name,
    Line2 chord,
    WallArcData arc,
    double thickness_meters,
    double height_meters,
    ElementId level_id,
    ElementId assembly_id,
    ElementId wall_type_id
) {
    if (name.empty()) {
        throw std::invalid_argument("wall name must not be empty");
    }
    validate_wall_axis(chord, thickness_meters, height_meters);
    const auto distance_to_center = [&](Point2 point) {
        return std::hypot(point.x - arc.center.x, point.y - arc.center.y);
    };
    if (!std::isfinite(arc.center.x) || !std::isfinite(arc.center.y) ||
        !std::isfinite(arc.radius_meters) || !std::isfinite(arc.start_angle_radians) ||
        !std::isfinite(arc.sweep_radians) || arc.radius_meters <= epsilon ||
        std::abs(arc.sweep_radians) <= epsilon ||
        std::abs(arc.sweep_radians) > (2.0 * std::numbers::pi) + 1.0e-6) {
        throw std::invalid_argument("curved wall arc geometry is invalid");
    }
    const auto endpoint_tolerance = std::max(1.0e-5, arc.radius_meters * 1.0e-4);
    if (std::abs(distance_to_center(chord.start) - arc.radius_meters) > endpoint_tolerance ||
        std::abs(distance_to_center(chord.end) - arc.radius_meters) > endpoint_tolerance) {
        throw std::invalid_argument("curved wall endpoints must lie on the arc");
    }
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    if (assembly_id != 0) {
        const auto* assembly = get_layered_assembly(assembly_id);
        if (assembly == nullptr || assembly->kind != LayeredAssemblyKind::Wall) {
            throw std::invalid_argument("wall assembly must exist and have Wall kind");
        }
        if (wall_type_id != 0) {
            throw std::invalid_argument("wall cannot use both a wall type and an assembly");
        }
        wall_type_id = wall_type_for_assembly(*assembly);
        assembly_id = 0;
        thickness_meters = total_wall_type_thickness(*get_wall_type(wall_type_id));
        validate_wall_axis(chord, thickness_meters, height_meters);
    }
    if (wall_type_id != 0) {
        const auto* wall_type = get_wall_type(wall_type_id);
        if (wall_type == nullptr) {
            throw std::invalid_argument("wall type does not exist");
        }
        thickness_meters = total_wall_type_thickness(*wall_type);
        validate_wall_axis(chord, thickness_meters, height_meters);
    }

    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Wall, std::move(name), WallData{
        .level_id = level_id,
        .base_level_id = level_id,
        .wall_type_id = wall_type_id,
        .assembly_id = assembly_id,
        .axis = chord,
        .thickness_meters = thickness_meters,
        .height_meters = height_meters,
        .arc = std::move(arc),
    });
    index_element(id);
    if (level_id != 0) {
        dirty_room_level_ids_.push_back(level_id);
    }
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
    return id;
}

void Document::set_wall_type(ElementId wall_id, ElementId wall_type_id) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall_type_id != 0 && get_wall_type(wall_type_id) == nullptr) {
        throw std::invalid_argument("wall type does not exist");
    }
    if (wall != nullptr && !wall->openings.empty() && wall_type_id != 0) {
        const auto* wall_type = get_wall_type(wall_type_id);
        if (wall_type != nullptr && wall_type_uses_glass(*wall_type)) {
            throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
        }
    }
    // A wall uses exactly one layered source at a time. This also clears a
    // legacy assembly when the user explicitly chooses Unassigned.
    wall->assembly_id = 0;
    wall->wall_type_id = wall_type_id;
    if (const auto* wall_type = get_wall_type(wall_type_id)) {
        wall->thickness_meters = total_wall_type_thickness(*wall_type);
    }
    mark_wall_dirty(wall_element);
    refresh_dependencies_for_wall(wall_id);
}

ElementId Document::wall_type_for_assembly(const LayeredAssemblyData& assembly) {
    const auto layers_equal = [](const auto& left, const auto& right) {
        if (left.size() != right.size()) return false;
        return std::equal(left.begin(), left.end(), right.begin(), [](const auto& first, const auto& second) {
            return first.material_id == second.material_id &&
                std::abs(first.thickness_meters - second.thickness_meters) <= epsilon &&
                first.function == second.function &&
                first.priority == second.priority &&
                first.structural == second.structural &&
                first.side == second.side &&
                first.wraps_openings == second.wraps_openings &&
                first.wraps_ends == second.wraps_ends;
        });
    };
    for (const auto& [wall_type_id, wall_type] : wall_types_) {
        if (wall_type.name == assembly.name && layers_equal(wall_type.layers, assembly.layers)) {
            return wall_type_id;
        }
    }
    return create_wall_type(assembly.name, assembly.layers, WallTypeCategory::Generic);
}

void Document::normalize_wall_type_sources() {
    const auto requires_normalization = std::any_of(elements_.begin(), elements_.end(), [&](const auto& element) {
        const auto* wall = element.wall();
        return wall != nullptr && (
            wall->assembly_id != 0 ||
            (wall->wall_type_id != 0 && get_wall_type(wall->wall_type_id) == nullptr) ||
            (wall->wall_type_id != 0 &&
             get_wall_type(wall->wall_type_id) != nullptr &&
             !wall->openings.empty() &&
             wall_type_uses_glass(*get_wall_type(wall->wall_type_id))));
    });
    if (!requires_normalization) return;

    std::set<ElementId> affected_levels;
    for (auto& element : elements_) {
        auto* wall = element.wall();
        if (wall == nullptr) continue;

        const auto* existing_type = wall->wall_type_id == 0
            ? nullptr
            : get_wall_type(wall->wall_type_id);
        const auto* assembly = wall->assembly_id == 0
            ? nullptr
            : get_layered_assembly(wall->assembly_id);
        const auto previous_wall_type_id = wall->wall_type_id;
        const auto previous_assembly_id = wall->assembly_id;
        const auto previous_thickness = wall->thickness_meters;

        if (existing_type != nullptr &&
            (!wall->openings.empty() && wall_type_uses_glass(*existing_type))) {
            // A corrupted/legacy file may have assigned a glass type before
            // opening validation existed. Keep the hosted openings usable and
            // drop only the invalid type reference; the wall envelope stays
            // intact until the user selects a solid type.
            wall->wall_type_id = 0;
            wall->assembly_id = 0;
        } else if (existing_type != nullptr) {
            wall->assembly_id = 0;
            wall->thickness_meters = total_wall_type_thickness(*existing_type);
        } else if (assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall) {
            if (!wall->openings.empty() && layered_assembly_uses_glass(*assembly)) {
                // Preserve a valid opening host instead of migrating an
                // invalid glass-wall assignment into WallTypeData.
                wall->wall_type_id = 0;
                wall->assembly_id = 0;
            } else {
                const auto wall_type_id = wall_type_for_assembly(*assembly);
                const auto* wall_type = get_wall_type(wall_type_id);
                wall->wall_type_id = wall_type_id;
                wall->assembly_id = 0;
                if (wall_type != nullptr) {
                    wall->thickness_meters = total_wall_type_thickness(*wall_type);
                }
            }
        } else {
            // A missing type/assembly must not remain as a dangling semantic
            // reference. Keep the authored envelope as an explicit generic
            // wall until the user assigns a catalog type.
            wall->wall_type_id = 0;
            wall->assembly_id = 0;
        }
        const auto changed = previous_wall_type_id != wall->wall_type_id ||
            previous_assembly_id != wall->assembly_id ||
            std::abs(previous_thickness - wall->thickness_meters) > epsilon;
        if (!changed) continue;
        wall->geometry.dirty = true;
        wall->layered_geometry.dirty = true;
        if (wall->level_id != 0) affected_levels.insert(wall->level_id);
    }
    for (auto& element : elements_) {
        auto* room = element.room();
        if (room == nullptr || !affected_levels.contains(room->level_id)) continue;
        dirty_room_ids_.push_back(element.id());
        element.touch();
    }
    for (auto& [_, system] : floor_systems_) {
        if (affected_levels.contains(system.level_id)) system.dirty = true;
    }
    for (auto& [_, system] : ceiling_systems_) {
        if (affected_levels.contains(system.level_id)) system.dirty = true;
    }
    invalidate_dependency_graph_cache();
}

ElementId Document::upsert_wall_type_for_wall(
    ElementId wall_id,
    std::string name,
    std::vector<WallAssemblyLayer> layers,
    WallTypeCategory category,
    int core_start_layer,
    int core_end_layer
) {
    auto& wall_element = require_wall(wall_id);
    if (layers.empty()) {
        throw std::invalid_argument("wall type must contain layers");
    }

    // Normalize omitted core bounds and layer sides before comparing or
    // storing the candidate. Otherwise the same layer stack could compare
    // differently merely because one caller supplied -1 and another supplied
    // the inferred core range, causing catalog growth over time.
    auto normalized_layers = layers;
    auto normalized_core_start = core_start_layer;
    auto normalized_core_end = core_end_layer;
    normalize_wall_layer_semantics(normalized_layers, normalized_core_start, normalized_core_end);

    // Reuse an existing semantically identical type before allocating a new
    // record. This makes repeated Inspector edits idempotent even when the
    // user changes away and back to a previous layer stack.
    auto layers_equal = [](const auto& left, const auto& right) {
        if (left.size() != right.size()) return false;
        return std::equal(left.begin(), left.end(), right.begin(), [](const auto& first, const auto& second) {
            return first.material_id == second.material_id &&
                std::abs(first.thickness_meters - second.thickness_meters) <= epsilon &&
                first.function == second.function &&
                first.priority == second.priority &&
                first.structural == second.structural &&
                first.side == second.side &&
                first.wraps_openings == second.wraps_openings &&
                first.wraps_ends == second.wraps_ends;
        });
    };

    const auto* wall = wall_element.wall();
    const auto current_type_id = wall == nullptr ? 0 : wall->wall_type_id;
    for (const auto& [candidate_id, candidate] : wall_types_) {
        if (candidate.category == category &&
            candidate.name == name &&
            candidate.core_start_layer == normalized_core_start &&
            candidate.core_end_layer == normalized_core_end &&
            layers_equal(candidate.layers, normalized_layers)) {
            set_wall_type(wall_id, candidate_id);
            return candidate_id;
        }
    }

    auto sole_user = current_type_id != 0 && get_wall_type(current_type_id) != nullptr;
    if (sole_user) {
        for (const auto& element : elements_) {
            const auto* other_wall = element.wall();
            if (other_wall != nullptr && element.id() != wall_id &&
                other_wall->wall_type_id == current_type_id) {
                sole_user = false;
                break;
            }
        }
    }

    if (sole_user) {
        auto edited = *get_wall_type(current_type_id);
        edited.name = std::move(name);
        edited.category = category;
        edited.layers = std::move(normalized_layers);
        edited.core_start_layer = normalized_core_start;
        edited.core_end_layer = normalized_core_end;
        update_wall_type(std::move(edited));
        return current_type_id;
    }

    auto created = create_wall_type(std::move(name), std::move(normalized_layers), category);
    auto edited = *get_wall_type(created);
    edited.core_start_layer = normalized_core_start;
    edited.core_end_layer = normalized_core_end;
    update_wall_type(std::move(edited));
    set_wall_type(wall_id, created);
    return created;
}

namespace detail {

PickWallLoopResult build_pick_wall_loop(
    const Document& document,
    const std::vector<ElementId>& picked_wall_ids
) {
    if (picked_wall_ids.size() < 3) {
        throw std::invalid_argument("pick-walls profile needs at least 3 walls");
    }

    struct LoopWallRef {
        ElementId wall_id{};
        Point2 start{};
        Point2 end{};
        std::vector<Point2> path{};
        std::size_t start_node{};
        std::size_t end_node{};
    };

    std::vector<Point2> nodes;
    auto find_or_add_node = [&](Point2 point, std::optional<std::size_t> exclude_node = std::nullopt) {
        for (std::size_t index = 0; index < nodes.size(); ++index) {
            if (exclude_node.has_value() && *exclude_node == index) {
                continue;
            }
            if (same_point(nodes[index], point) || std::hypot(nodes[index].x - point.x, nodes[index].y - point.y) <= 0.15) {
                return index;
            }
        }
        nodes.push_back(point);
        return nodes.size() - 1;
    };

    std::vector<LoopWallRef> walls;
    walls.reserve(picked_wall_ids.size());
    for (const auto wall_id : picked_wall_ids) {
        if (std::find_if(
                walls.begin(),
                walls.end(),
                [wall_id](const LoopWallRef& wall) { return wall.wall_id == wall_id; }) != walls.end()) {
            throw std::invalid_argument("pick-walls profile contains duplicate walls");
        }
        const auto* wall_element = document.find_ptr(wall_id);
        const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
        if (wall == nullptr) {
            throw std::invalid_argument("pick-walls profile references a non-wall element");
        }
        const auto start_node = find_or_add_node(wall->axis.start);
        const auto end_node = find_or_add_node(wall->axis.end, start_node);
        if (start_node == end_node) {
            throw std::invalid_argument("pick-walls profile contains a zero-length wall");
        }
        walls.push_back(LoopWallRef{
            .wall_id = wall_id,
            .start = wall->axis.start,
            .end = wall->axis.end,
            .path = wall_path_points(*wall),
            .start_node = start_node,
            .end_node = end_node,
        });
    }

    std::vector<std::vector<std::size_t>> adjacency(nodes.size());
    for (std::size_t index = 0; index < walls.size(); ++index) {
        adjacency[walls[index].start_node].push_back(index);
        adjacency[walls[index].end_node].push_back(index);
    }
    for (const auto& connected : adjacency) {
        if (connected.size() != 2) {
            throw std::invalid_argument("pick-walls profile must form one connected closed loop");
        }
    }

    std::vector<bool> visited(walls.size(), false);
    std::vector<ElementId> ordered_wall_ids;
    std::vector<Point2> polygon;
    ordered_wall_ids.reserve(walls.size());
    polygon.reserve(walls.size());

    std::size_t current_wall_index = 0;
    std::size_t current_node = walls[current_wall_index].start_node;
    const auto start_node = current_node;
    for (std::size_t step = 0; step < walls.size(); ++step) {
        if (visited[current_wall_index]) {
            throw std::invalid_argument("pick-walls profile contains an ambiguous or repeated loop");
        }
        visited[current_wall_index] = true;
        const auto& wall = walls[current_wall_index];
        const auto append_path_point = [&](Point2 point) {
            if (polygon.empty() || !same_point(polygon.back(), point)) {
                polygon.push_back(point);
            }
        };
        if (wall.start_node == current_node) {
            for (const auto point : wall.path) append_path_point(point);
        } else {
            for (auto point = wall.path.rbegin(); point != wall.path.rend(); ++point) {
                append_path_point(*point);
            }
        }
        ordered_wall_ids.push_back(wall.wall_id);

        const auto next_node = wall.start_node == current_node ? wall.end_node : wall.start_node;
        const auto& connected = adjacency[next_node];
        const auto next_wall_it = std::find_if(
            connected.begin(),
            connected.end(),
            [&](std::size_t candidate) { return candidate != current_wall_index; });
        current_node = next_node;
        if (step + 1 == walls.size()) {
            if (current_node != start_node) {
                throw std::invalid_argument("pick-walls profile does not close back to its start");
            }
            continue;
        }
        if (next_wall_it == connected.end()) {
            throw std::invalid_argument("pick-walls profile became disconnected while ordering walls");
        }
        current_wall_index = *next_wall_it;
    }

    if (polygon.size() > 1 && same_point(polygon.front(), polygon.back())) {
        polygon.pop_back();
    }

    if (std::find(visited.begin(), visited.end(), false) != visited.end()) {
        throw std::invalid_argument("pick-walls profile must be a single simple loop");
    }

    polygon = detail::simplify_polygon(std::move(polygon));
    if (polygon.size() < 3 || has_duplicate_points(polygon) || polygon_has_self_intersection(polygon)) {
        throw std::invalid_argument("pick-walls profile produced an invalid closed boundary");
    }
    if (detail::polygon_signed_area(polygon) < 0.0) {
        std::reverse(polygon.begin(), polygon.end());
        std::reverse(ordered_wall_ids.begin(), ordered_wall_ids.end());
    }
    return PickWallLoopResult{
        .polygon = std::move(polygon),
        .ordered_wall_ids = std::move(ordered_wall_ids),
    };
}

} // namespace detail

} // namespace tbe::core
