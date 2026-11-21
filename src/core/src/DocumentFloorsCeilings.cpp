#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

ElementId Document::create_floor_system_for_room(ElementId room_id, ElementId assembly_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("floor assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("assembly kind must be floor");
    }
    for (auto& [system_id, system] : floor_systems_) {
        if (system.room_id == room_id) {
            system.assembly_id = assembly_id;
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
            return system_id;
        }
    }
    const auto system_id = allocate_id();
    floor_systems_[system_id] = FloorSystemData{
        .system_id = system_id,
        .room_id = room_id,
        .level_id = room->level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = room->interior_boundary_polygon,
        .area_square_meters = room->interior_area_square_meters,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_ceiling_system_for_room(ElementId room_id, ElementId assembly_id, double height_offset_meters) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("ceiling assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Ceiling) {
        throw std::invalid_argument("assembly kind must be ceiling");
    }
    height_offset_meters = normalized_ceiling_height_offset(height_offset_meters);
    for (auto& [system_id, system] : ceiling_systems_) {
        if (system.room_id == room_id) {
            system.assembly_id = assembly_id;
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.height_offset_meters = height_offset_meters;
            system.dirty = false;
            return system_id;
        }
    }
    const auto system_id = allocate_id();
    ceiling_systems_[system_id] = CeilingSystemData{
        .system_id = system_id,
        .room_id = room_id,
        .level_id = room->level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = room->interior_boundary_polygon,
        .area_square_meters = room->interior_area_square_meters,
        .height_offset_meters = height_offset_meters,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_floor_system_from_profile(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    ElementId assembly_id,
    double thickness_meters
) {
    (void)thickness_meters;
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("floor assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("assembly kind must be floor");
    }
    boundary_polygon = simplify_polygon(std::move(boundary_polygon));
    if (boundary_polygon.size() < 3 || polygon_area(boundary_polygon) <= epsilon) {
        throw std::invalid_argument("floor profile must be a valid closed polygon");
    }
    for (const auto& [existing_id, system] : floor_systems_) {
        if (system.level_id == level_id &&
            cyclic_polygon_equal(system.boundary_polygon, boundary_polygon)) {
            throw std::invalid_argument("a floor already exists for this boundary on the selected level");
        }
        (void)existing_id;
    }
    const auto area = polygon_area(boundary_polygon);
    const auto system_id = allocate_id();
    floor_systems_[system_id] = FloorSystemData{
        .system_id = system_id,
        .room_id = 0,
        .level_id = level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = std::move(boundary_polygon),
        .area_square_meters = area,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

ElementId Document::create_ceiling_system_from_profile(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    ElementId assembly_id,
    double height_offset_meters
) {
    height_offset_meters = normalized_ceiling_height_offset(height_offset_meters);
    if (level_id != 0) {
        (void)require_level(level_id);
    }
    const auto* assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && assembly == nullptr) {
        throw std::invalid_argument("ceiling assembly does not exist");
    }
    if (assembly != nullptr && assembly->kind != LayeredAssemblyKind::Ceiling) {
        throw std::invalid_argument("assembly kind must be ceiling");
    }
    boundary_polygon = simplify_polygon(std::move(boundary_polygon));
    if (boundary_polygon.size() < 3 || polygon_area(boundary_polygon) <= epsilon) {
        throw std::invalid_argument("ceiling profile must be a valid closed polygon");
    }
    for (const auto& [existing_id, system] : ceiling_systems_) {
        if (system.level_id == level_id &&
            std::abs(system.height_offset_meters - height_offset_meters) <= epsilon &&
            cyclic_polygon_equal(system.boundary_polygon, boundary_polygon)) {
            throw std::invalid_argument("a ceiling already exists for this boundary on the selected level");
        }
        (void)existing_id;
    }
    const auto area = polygon_area(boundary_polygon);
    const auto system_id = allocate_id();
    ceiling_systems_[system_id] = CeilingSystemData{
        .system_id = system_id,
        .room_id = 0,
        .level_id = level_id,
        .assembly_id = assembly_id,
        .boundary_polygon = std::move(boundary_polygon),
        .area_square_meters = area,
        .height_offset_meters = height_offset_meters,
        .manual_profile = true,
        .dirty = false,
    };
    invalidate_dependency_graph_cache();
    return system_id;
}

std::vector<ElementId> Document::generate_floor_systems_for_all_rooms(ElementId default_assembly_id) {
    std::vector<ElementId> ids;
    for (const auto& element : elements_) {
        if (element.room() != nullptr) {
            ids.push_back(create_floor_system_for_room(element.id(), default_assembly_id));
        }
    }
    return ids;
}

std::vector<ElementId> Document::generate_ceiling_systems_for_all_rooms(ElementId default_assembly_id, double height_offset_meters) {
    std::vector<ElementId> ids;
    for (const auto& element : elements_) {
        if (element.room() != nullptr) {
            ids.push_back(create_ceiling_system_for_room(element.id(), default_assembly_id, height_offset_meters));
        }
    }
    return ids;
}

void Document::update_floor_system_from_room(ElementId room_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    for (auto& [_, system] : floor_systems_) {
        if (system.room_id == room_id) {
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
        }
    }
    invalidate_dependency_graph_cache();
}

void Document::update_ceiling_system_from_room(ElementId room_id) {
    const auto& room_element = require_room(room_id);
    const auto* room = room_element.room();
    for (auto& [_, system] : ceiling_systems_) {
        if (system.room_id == room_id) {
            system.level_id = room->level_id;
            system.boundary_polygon = room->interior_boundary_polygon;
            system.area_square_meters = room->interior_area_square_meters;
            system.dirty = false;
        }
    }
    invalidate_dependency_graph_cache();
}

} // namespace tbe::core
