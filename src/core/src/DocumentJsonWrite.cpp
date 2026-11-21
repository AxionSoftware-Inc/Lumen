#include "DocumentJsonInternal.hpp"

namespace tbe::core {
namespace {

void write_point(std::ostream& out, Point2 point) {
    out << "{\"x\":" << point.x << ",\"y\":" << point.y << '}';
}

void write_line(std::ostream& out, Line2 line) {
    out << "{\"start\":";
    write_point(out, line.start);
    out << ",\"end\":";
    write_point(out, line.end);
    out << '}';
}

void write_ids(std::ostream& out, const std::vector<ElementId>& ids) {
    out << '[';
    for (std::size_t index = 0; index < ids.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        out << ids[index];
    }
    out << ']';
}

void write_points(std::ostream& out, const std::vector<Point2>& points) {
    out << '[';
    for (std::size_t index = 0; index < points.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        write_point(out, points[index]);
    }
    out << ']';
}

void write_mesh(std::ostream& out, const MeshBuffer& mesh) {
    out << "{\"vertices\":[";
    for (std::size_t index = 0; index < mesh.vertices.size(); ++index) {
        if (index != 0) out << ',';
        const auto& vertex = mesh.vertices[index];
        out << "{\"x\":" << vertex.x << ",\"y\":" << vertex.y << ",\"z\":" << vertex.z << '}';
    }
    out << "],\"indices\":[";
    for (std::size_t index = 0; index < mesh.indices.size(); ++index) {
        if (index != 0) out << ',';
        out << mesh.indices[index];
    }
    out << ']';
    if (!mesh.triangle_material_ids.empty()) {
        out << ",\"triangle_material_ids\":[";
        for (std::size_t index = 0; index < mesh.triangle_material_ids.size(); ++index) {
            if (index != 0) out << ',';
            out << mesh.triangle_material_ids[index];
        }
        out << ']';
    }
    out << '}';
}

bool has_exact_ifc_geometry(const Element& element) {
    const auto found = element.metadata().find("ifc_exact_geometry");
    return found != element.metadata().end() && found->second.value == "true";
}

} // namespace

std::string Document::to_json() const {
    for (const auto& [material_id, material] : materials()) {
        (void)material_id;
        if (material.density_kg_per_m3.has_value()) {
            ensure_finite(*material.density_kg_per_m3, "material.density");
        }
        if (material.unit_cost.has_value()) {
            ensure_finite(*material.unit_cost, "material.unit_cost");
        }
    }
    for (const auto& [wall_type_id, wall_type] : wall_types()) {
        (void)wall_type_id;
        for (const auto& layer : wall_type.layers) {
            ensure_finite(layer.thickness_meters, "wall_type.layer.thickness");
        }
    }
    for (const auto& [assembly_id, assembly] : layered_assemblies()) {
        (void)assembly_id;
        for (const auto& layer : assembly.layers) {
            ensure_finite(layer.thickness_meters, "assembly.layer.thickness");
        }
    }
    for (const auto& [system_id, system] : floor_systems()) {
        (void)system_id;
        ensure_finite(system.area_square_meters, "floor_system.area");
        for (const auto& point : system.boundary_polygon) {
            ensure_finite_point(point, "floor_system.boundary_polygon");
        }
    }
    for (const auto& [system_id, system] : ceiling_systems()) {
        (void)system_id;
        ensure_finite(system.area_square_meters, "ceiling_system.area");
        ensure_finite(system.height_offset_meters, "ceiling_system.height_offset");
        for (const auto& point : system.boundary_polygon) {
            ensure_finite_point(point, "ceiling_system.boundary_polygon");
        }
    }
    for (const auto& element : elements_) {
        if (const auto* level = element.level()) {
            ensure_finite(level->elevation_meters, "level.elevation");
            ensure_finite(level->default_wall_height_meters, "level.default_wall_height");
        } else if (const auto* wall = element.wall()) {
            ensure_finite_line(wall->axis, "wall.axis");
            ensure_finite(wall->thickness_meters, "wall.thickness");
            ensure_finite(wall->height_meters, "wall.height");
            if (wall->arc.has_value()) {
                ensure_finite_point(wall->arc->center, "wall.arc.center");
                ensure_finite(wall->arc->radius_meters, "wall.arc.radius");
                ensure_finite(wall->arc->start_angle_radians, "wall.arc.start_angle");
                ensure_finite(wall->arc->sweep_radians, "wall.arc.sweep");
            }
            for (const auto& join : wall->joins) {
                ensure_finite_point(join.point, "wall.join.point");
                ensure_finite_line(join.other_axis, "wall.join.other_axis");
                ensure_finite(join.other_thickness_meters, "wall.join.other_thickness");
            }
            for (const auto& opening : wall->openings) {
                ensure_finite(opening.offset_meters, "wall.opening.offset");
                ensure_finite(opening.width_meters, "wall.opening.width");
                ensure_finite(opening.height_meters, "wall.opening.height");
                ensure_finite(opening.sill_height_meters, "wall.opening.sill_height");
            }
        } else if (const auto* door = element.door()) {
            ensure_finite(door->offset_meters, "door.offset");
            ensure_finite(door->width_meters, "door.width");
            ensure_finite(door->height_meters, "door.height");
        } else if (const auto* window = element.window()) {
            ensure_finite(window->offset_meters, "window.offset");
            ensure_finite(window->width_meters, "window.width");
            ensure_finite(window->height_meters, "window.height");
            ensure_finite(window->sill_height_meters, "window.sill_height");
        } else if (const auto* room = element.room()) {
            ensure_finite(room->centerline_area_square_meters, "room.centerline_area");
            ensure_finite(room->interior_area_square_meters, "room.interior_area");
            ensure_finite(room->centerline_perimeter_meters, "room.centerline_perimeter");
            ensure_finite(room->interior_perimeter_meters, "room.interior_perimeter");
            ensure_finite(room->floor_finish_area_square_meters, "room.floor_finish_area");
            ensure_finite(room->ceiling_area_square_meters, "room.ceiling_area");
            ensure_finite(room->baseboard_length_meters, "room.baseboard_length");
            ensure_finite(room->interior_wall_finish_area_square_meters, "room.interior_wall_finish_area");
            for (const auto& point : room->centerline_boundary_polygon) {
                ensure_finite_point(point, "room.centerline_boundary_polygon");
            }
            for (const auto& point : room->interior_boundary_polygon) {
                ensure_finite_point(point, "room.interior_boundary_polygon");
            }
        } else if (const auto* slab = element.slab()) {
            ensure_finite(slab->thickness_meters, "slab.thickness");
            ensure_finite(slab->area_square_meters, "slab.area");
            ensure_finite(slab->volume_cubic_meters, "slab.volume");
            ensure_finite(slab->elevation_offset_meters, "slab.elevation_offset");
            for (const auto& point : slab->boundary_polygon) {
                ensure_finite_point(point, "slab.boundary_polygon");
            }
        } else if (const auto* roof = element.roof()) {
            ensure_finite(roof->thickness_meters, "roof.thickness");
            ensure_finite(roof->area_square_meters, "roof.area");
            ensure_finite(roof->volume_cubic_meters, "roof.volume");
            if (roof->slope_degrees.has_value()) {
                ensure_finite(*roof->slope_degrees, "roof.slope_degrees");
            }
            if (roof->overhang_meters.has_value()) {
                ensure_finite(*roof->overhang_meters, "roof.overhang_meters");
            }
            for (const auto& point : roof->boundary_polygon) {
                ensure_finite_point(point, "roof.boundary_polygon");
            }
        } else if (const auto* column = element.column()) {
            ensure_finite_point(column->position, "column.position");
            ensure_finite(column->width_meters, "column.width");
            ensure_finite(column->depth_meters, "column.depth");
            ensure_finite(column->height_meters, "column.height");
            ensure_finite(column->volume_cubic_meters, "column.volume");
        } else if (const auto* beam = element.beam()) {
            ensure_finite_point(beam->start, "beam.start");
            ensure_finite_point(beam->end, "beam.end");
            ensure_finite(beam->width_meters, "beam.width");
            ensure_finite(beam->height_meters, "beam.height");
            ensure_finite(beam->length_meters, "beam.length");
            ensure_finite(beam->volume_cubic_meters, "beam.volume");
            ensure_finite(beam->elevation_offset_meters, "beam.elevation_offset");
            ensure_finite(beam->start_cutback_meters, "beam.start_cutback");
            ensure_finite(beam->end_cutback_meters, "beam.end_cutback");
        } else if (const auto* stair = element.stair()) {
            ensure_finite_point(stair->start, "stair.start");
            ensure_finite_point(stair->direction, "stair.direction");
            ensure_finite(stair->width_meters, "stair.width");
            ensure_finite(stair->total_rise_meters, "stair.total_rise");
            ensure_finite(stair->total_run_meters, "stair.total_run");
            ensure_finite(stair->landing_depth_meters, "stair.landing_depth");
            ensure_finite(stair->footprint_area_square_meters, "stair.footprint_area");
            ensure_finite(stair->volume_cubic_meters, "stair.volume");
            for (const auto& point : stair->path_points) {
                ensure_finite(point.x, "stair.path_point.x");
                ensure_finite(point.y, "stair.path_point.y");
            }
        }
    }

    std::ostringstream out;
    // Authored geometry, especially circular walls, must survive a save/load
    // cycle without collapsing a radius or sweep to the old six-digit stream
    // default.  The document JSON is a semantic checkpoint, so keep enough
    // precision for round-trip authoring edits.
    out << std::setprecision(17);
    out << "{\"schema\":\"tbe.document.v1\",";
    out << "\"name\":\"" << escape_json(name_) << "\",";
    out << "\"units\":{\"system\":\"" << unit_system_to_string(unit_settings_.system)
        << "\",\"length\":\"" << length_unit_to_string(unit_settings_.length)
        << "\",\"angle\":\"" << escape_json(unit_settings_.angle) << "\"},";
    out << "\"next_id\":" << next_id_ << ',';
    out << "\"materials\":[";
    {
        auto first = true;
        for (const auto& [material_id, material] : materials()) {
            if (!first) {
                out << ',';
            }
            first = false;
            out << "{\"material_id\":" << material_id
                << ",\"name\":\"" << escape_json(material.name) << "\""
                << ",\"category\":\"" << material_category_to_string(material.category) << "\"";
            if (material.density_kg_per_m3.has_value()) {
                out << ",\"density\":" << *material.density_kg_per_m3;
            }
            if (material.unit_cost.has_value()) {
                out << ",\"unit_cost\":" << *material.unit_cost;
            }
            out << ",\"display_color\":\"" << escape_json(material.display_color) << "\"";
            out << ",\"metadata\":{";
            auto first_meta = true;
            for (const auto& [key, value] : material.metadata) {
                if (!first_meta) {
                    out << ',';
                }
                first_meta = false;
                out << "\"" << escape_json(key) << "\":\"" << escape_json(value) << "\"";
            }
            out << "}}";
        }
    }
    out << "],";
    out << "\"wall_types\":[";
    {
        auto first = true;
        for (const auto& [wall_type_id, wall_type] : wall_types()) {
            if (!first) {
                out << ',';
            }
            first = false;
            out << "{\"wall_type_id\":" << wall_type_id
                << ",\"name\":\"" << escape_json(wall_type.name) << "\""
                << ",\"category\":\"" << wall_type_category_to_string(wall_type.category) << "\""
                << ",\"core_start_layer\":" << wall_type.core_start_layer
                << ",\"core_end_layer\":" << wall_type.core_end_layer
                << ",\"layers\":[";
            for (std::size_t index = 0; index < wall_type.layers.size(); ++index) {
                if (index != 0) {
                    out << ',';
                }
                const auto& layer = wall_type.layers[index];
                out << "{\"material_id\":" << layer.material_id
                    << ",\"thickness\":" << layer.thickness_meters
                    << ",\"function\":\"" << wall_layer_function_to_string(layer.function) << "\""
                    << ",\"priority\":" << layer.priority
                    << ",\"structural\":" << (layer.structural ? "true" : "false")
                    << ",\"side\":\"" << wall_layer_side_to_string(layer.side) << "\""
                    << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                    << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false") << "}";
            }
            out << "]}";
        }
    }
    out << "],";
    out << "\"assemblies\":[";
    {
        auto first = true;
        for (const auto& [assembly_id, assembly] : layered_assemblies()) {
            if (!first) {
                out << ',';
            }
            first = false;
            out << "{\"assembly_id\":" << assembly_id
                << ",\"kind\":\"" << layered_assembly_kind_to_string(assembly.kind) << "\""
                << ",\"name\":\"" << escape_json(assembly.name) << "\""
                << ",\"core_start_layer\":" << assembly.core_start_layer
                << ",\"core_end_layer\":" << assembly.core_end_layer
                << ",\"layers\":[";
            for (std::size_t index = 0; index < assembly.layers.size(); ++index) {
                if (index != 0) {
                    out << ',';
                }
                const auto& layer = assembly.layers[index];
                out << "{\"material_id\":" << layer.material_id
                    << ",\"thickness\":" << layer.thickness_meters
                    << ",\"function\":\"" << wall_layer_function_to_string(layer.function) << "\""
                    << ",\"priority\":" << layer.priority
                    << ",\"structural\":" << (layer.structural ? "true" : "false")
                    << ",\"side\":\"" << wall_layer_side_to_string(layer.side) << "\""
                    << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                    << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false") << "}";
            }
            out << "]}";
        }
    }
    out << "],";
    out << "\"beam_column_joins\":[";
    for (std::size_t index = 0; index < beam_column_joins_.size(); ++index) {
        if (index != 0) out << ',';
        out << "{\"beam_id\":" << beam_column_joins_[index].first
            << ",\"column_id\":" << beam_column_joins_[index].second << '}';
    }
    out << "],";
    out << "\"disabled_auto_structural_cuts\":[";
    for (auto it = disabled_auto_structural_cuts_.begin(); it != disabled_auto_structural_cuts_.end(); ++it) {
        if (it != disabled_auto_structural_cuts_.begin()) out << ',';
        out << "{\"wall_id\":" << it->first << ",\"cutter_id\":" << it->second << '}';
    }
    out << "],";
    out << "\"host_relations\":[";
    for (std::size_t index = 0; index < host_relations_.size(); ++index) {
        if (index != 0) out << ',';
        const auto& relation = host_relations_[index];
        out << "{\"host_id\":" << relation.host_id << ",\"guest_id\":" << relation.guest_id
            << ",\"kind\":" << static_cast<int>(relation.kind)
            << ",\"priority\":" << relation.priority
            << ",\"clearance\":" << relation.clearance_meters << '}';
    }
    out << "],";
    out << "\"floor_systems\":[";
    {
        auto first = true;
        for (const auto& [system_id, system] : floor_systems()) {
            if (!first) {
                out << ',';
            }
            first = false;
            out << "{\"system_id\":" << system_id
                << ",\"room_id\":" << system.room_id
                << ",\"level_id\":" << system.level_id
                << ",\"assembly_id\":" << system.assembly_id
                << ",\"area\":" << system.area_square_meters
                << ",\"manual_profile\":" << (system.manual_profile ? "true" : "false")
                << ",\"dirty\":" << (system.dirty ? "true" : "false")
                << ",\"stair_opening_ids\":";
            write_ids(out, system.stair_opening_ids);
            out
                << ",\"boundary_polygon\":";
            write_points(out, system.boundary_polygon);
            out << '}';
        }
    }
    out << "],";
    out << "\"ceiling_systems\":[";
    {
        auto first = true;
        for (const auto& [system_id, system] : ceiling_systems()) {
            if (!first) {
                out << ',';
            }
            first = false;
            out << "{\"system_id\":" << system_id
                << ",\"room_id\":" << system.room_id
                << ",\"level_id\":" << system.level_id
                << ",\"assembly_id\":" << system.assembly_id
                << ",\"area\":" << system.area_square_meters
                << ",\"height_offset\":" << system.height_offset_meters
                << ",\"manual_profile\":" << (system.manual_profile ? "true" : "false")
                << ",\"dirty\":" << (system.dirty ? "true" : "false")
                << ",\"stair_opening_ids\":";
            write_ids(out, system.stair_opening_ids);
            out
                << ",\"boundary_polygon\":";
            write_points(out, system.boundary_polygon);
            out << '}';
        }
    }
    out << "],";
    out << "\"elements\":[";

    for (std::size_t index = 0; index < elements_.size(); ++index) {
        const auto& element = elements_[index];
        if (index != 0) {
            out << ',';
        }

        out << "{\"id\":" << element.id();
        out << ",\"kind\":\"" << kind_to_string(element.kind()) << '"';
        out << ",\"name\":\"" << escape_json(element.name()) << '"';
        out << ",\"revision\":" << element.revision();
        if (!element.metadata().empty()) {
            out << ",\"metadata\":{";
            auto first_metadata = true;
            for (const auto& [key, value] : element.metadata()) {
                if (!first_metadata) out << ',';
                first_metadata = false;
                out << "\"" << escape_json(key) << "\":{\"kind\":\""
                    << metadata_kind_to_string(value.kind)
                    << "\",\"value\":\"" << escape_json(value.value) << "\"";
                if (!value.unit.empty()) {
                    out << ",\"unit\":\"" << escape_json(value.unit) << "\"";
                }
                out << '}';
            }
            out << '}';
        }

        if (const auto* level = element.level()) {
            out << ",\"level\":{\"name\":\"" << escape_json(level->name) << "\",";
            out << "\"elevation\":" << level->elevation_meters << ',';
            out << "\"default_wall_height\":" << level->default_wall_height_meters << ',';
            out << "\"is_story\":" << (level->is_story ? "true" : "false") << '}';
        } else if (const auto* wall = element.wall()) {
            out << ",\"wall\":{\"level_id\":" << wall->level_id << ",\"wall_type_id\":" << wall->wall_type_id << ",\"axis\":";
            write_line(out, wall->axis);
            out << ",\"thickness\":" << wall->thickness_meters;
            out << ",\"height\":" << wall->height_meters;
            out << ",\"assembly_id\":" << wall->assembly_id;
            out << ",\"base_level_id\":" << wall->base_level_id;
            out << ",\"top_level_id\":" << wall->top_level_id;
            out << ",\"base_offset\":" << wall->base_offset_meters;
            out << ",\"top_offset\":" << wall->top_offset_meters;
            out << ",\"height_mode\":\"" << (wall->height_mode == WallHeightMode::TopLevel ? "TopLevel" : "Unconnected") << "\"";
            out << ",\"geometry_is_layered\":" << (wall->geometry_is_layered ? "true" : "false");
            if (wall->disallow_join_start) {
                out << ",\"disallow_join_start\":true";
            }
            if (wall->disallow_join_end) {
                out << ",\"disallow_join_end\":true";
            }
            if (wall->arc.has_value()) {
                out << ",\"arc\":{\"center\":";
                write_point(out, wall->arc->center);
                out << ",\"radius\":" << wall->arc->radius_meters
                    << ",\"start_angle\":" << wall->arc->start_angle_radians
                    << ",\"sweep\":" << wall->arc->sweep_radians << '}';
            }
            out << ",\"joins\":[";
            for (std::size_t join_index = 0; join_index < wall->joins.size(); ++join_index) {
                if (join_index != 0) {
                    out << ',';
                }
                const auto& join = wall->joins[join_index];
                out << "{\"other_wall_id\":" << join.other_wall_id << ",\"point\":";
                write_point(out, join.point);
                out << ",\"other_axis\":";
                write_line(out, join.other_axis);
                out << ",\"kind\":\"" << join_kind_to_string(join.kind) << "\"";
                if (join.other_thickness_meters > 0.0) {
                    out << ",\"other_thickness\":" << join.other_thickness_meters;
                }
                out << "}";
            }
            out << "],\"openings\":[";
            for (std::size_t opening_index = 0; opening_index < wall->openings.size(); ++opening_index) {
                if (opening_index != 0) {
                    out << ',';
                }
                const auto& opening = wall->openings[opening_index];
                out << "{\"element_id\":" << opening.element_id;
                out << ",\"kind\":\"" << opening_kind_to_string(opening.kind) << '"';
                out << ",\"offset\":" << opening.offset_meters;
                out << ",\"width\":" << opening.width_meters;
                out << ",\"height\":" << opening.height_meters;
                out << ",\"sill_height\":" << opening.sill_height_meters;
                out << ",\"vertical_offset\":" << opening.vertical_offset_meters << '}';
            }
            out << ']';
            if (has_exact_ifc_geometry(element) && !wall->geometry.mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, wall->geometry.mesh);
            }
            out << '}';
        } else if (const auto* door = element.door()) {
            out << ",\"door\":{\"level_id\":" << door->level_id;
            out << ",\"host_wall_id\":" << door->host_wall_id;
            out << ",\"offset\":" << door->offset_meters;
            out << ",\"width\":" << door->width_meters;
            out << ",\"height\":" << door->height_meters;
            out << ",\"level_offset\":" << door->level_offset_meters;
            out << ",\"vertical_offset\":" << door->vertical_offset_meters;
            out << ",\"level_locked\":" << (door->level_locked ? "true" : "false");
            if (has_exact_ifc_geometry(element) && !door->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, door->mesh);
            }
            out << '}';
        } else if (const auto* window = element.window()) {
            out << ",\"window\":{\"level_id\":" << window->level_id;
            out << ",\"host_wall_id\":" << window->host_wall_id;
            out << ",\"offset\":" << window->offset_meters;
            out << ",\"width\":" << window->width_meters;
            out << ",\"height\":" << window->height_meters;
            out << ",\"sill_height\":" << window->sill_height_meters;
            out << ",\"level_offset\":" << window->level_offset_meters;
            out << ",\"vertical_offset\":" << window->vertical_offset_meters;
            out << ",\"level_locked\":" << (window->level_locked ? "true" : "false");
            if (has_exact_ifc_geometry(element) && !window->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, window->mesh);
            }
            out << '}';
        } else if (const auto* room = element.room()) {
            out << ",\"room\":{\"boundary_wall_ids\":";
            write_ids(out, room->boundary_wall_ids);
            out << ",\"level_id\":" << room->level_id;
            out << ",\"preferred_boundary_mode\":\"" << (room->preferred_boundary_mode == RoomBoundaryMode::InteriorFinishFace ? "InteriorFinishFace" : "Centerline") << '"';
            out << ",\"centerline_area\":" << room->centerline_area_square_meters;
            out << ",\"interior_area\":" << room->interior_area_square_meters;
            out << ",\"centerline_perimeter\":" << room->centerline_perimeter_meters;
            out << ",\"interior_perimeter\":" << room->interior_perimeter_meters;
            out << ",\"floor_finish_area\":" << room->floor_finish_area_square_meters;
            out << ",\"ceiling_area\":" << room->ceiling_area_square_meters;
            out << ",\"baseboard_length\":" << room->baseboard_length_meters;
            out << ",\"interior_wall_finish_area\":" << room->interior_wall_finish_area_square_meters;
            out << ",\"centerline_boundary_polygon\":";
            write_points(out, room->centerline_boundary_polygon);
            out << ",\"interior_boundary_polygon\":";
            write_points(out, room->interior_boundary_polygon);
            out << '}';
        } else if (const auto* slab = element.slab()) {
            out << ",\"slab\":{\"level_id\":" << slab->level_id
                << ",\"thickness\":" << slab->thickness_meters
                << ",\"material_id\":" << slab->material_id
                << ",\"assembly_id\":" << slab->assembly_id
                << ",\"elevation_offset\":" << slab->elevation_offset_meters
                << ",\"generated_geometry_dirty\":" << (slab->generated_geometry_dirty ? "true" : "false")
                << ",\"geometry_is_layered\":" << (slab->geometry_is_layered ? "true" : "false")
                << ",\"area\":" << slab->area_square_meters
                << ",\"volume\":" << slab->volume_cubic_meters
                << ",\"boundary_polygon\":";
            write_points(out, slab->boundary_polygon);
            if (has_exact_ifc_geometry(element) && !slab->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, slab->mesh);
            }
            out << '}';
        } else if (const auto* roof = element.roof()) {
            out << ",\"roof\":{\"level_id\":" << roof->level_id
                << ",\"roof_type\":\"" << roof_type_to_string(roof->roof_type) << "\""
                << ",\"thickness\":" << roof->thickness_meters
                << ",\"material_id\":" << roof->material_id
                << ",\"assembly_id\":" << roof->assembly_id
                << ",\"generated_geometry_dirty\":" << (roof->generated_geometry_dirty ? "true" : "false")
                << ",\"geometry_is_layered\":" << (roof->geometry_is_layered ? "true" : "false")
                << ",\"area\":" << roof->area_square_meters
                << ",\"volume\":" << roof->volume_cubic_meters;
            if (roof->slope_degrees.has_value()) {
                out << ",\"slope_degrees\":" << *roof->slope_degrees;
            }
            if (roof->overhang_meters.has_value()) {
                out << ",\"overhang_meters\":" << *roof->overhang_meters;
            }
            out << ",\"source_wall_ids\":";
            write_ids(out, roof->source_wall_ids);
            out << ",\"boundary_polygon\":";
            write_points(out, roof->boundary_polygon);
            if (has_exact_ifc_geometry(element) && !roof->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, roof->mesh);
            }
            out << '}';
        } else if (const auto* column = element.column()) {
            out << ",\"column\":{\"level_id\":" << column->level_id
                << ",\"position\":";
            write_point(out, column->position);
            out << ",\"width\":" << column->width_meters
                << ",\"depth\":" << column->depth_meters
                << ",\"height\":" << column->height_meters
                << ",\"material_id\":" << column->material_id
                << ",\"generated_geometry_dirty\":" << (column->generated_geometry_dirty ? "true" : "false")
                << ",\"volume\":" << column->volume_cubic_meters;
            if (has_exact_ifc_geometry(element) && !column->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, column->mesh);
            }
            out << '}';
        } else if (const auto* beam = element.beam()) {
            out << ",\"beam\":{\"level_id\":" << beam->level_id
                << ",\"start\":";
            write_point(out, beam->start);
            out << ",\"end\":";
            write_point(out, beam->end);
            out << ",\"width\":" << beam->width_meters
                << ",\"height\":" << beam->height_meters
                << ",\"material_id\":" << beam->material_id
                << ",\"elevation_offset\":" << beam->elevation_offset_meters
                << ",\"start_cutback\":" << beam->start_cutback_meters
                << ",\"end_cutback\":" << beam->end_cutback_meters
                << ",\"vertical_justification\":" << (beam->vertical_justification == BeamVerticalJustification::Bottom ? "\"Bottom\"" : (beam->vertical_justification == BeamVerticalJustification::Center ? "\"Center\"" : "\"Top\""))
                << ",\"generated_geometry_dirty\":" << (beam->generated_geometry_dirty ? "true" : "false")
                << ",\"length\":" << beam->length_meters
                << ",\"volume\":" << beam->volume_cubic_meters;
            if (has_exact_ifc_geometry(element) && !beam->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, beam->mesh);
            }
            out << '}';
        } else if (const auto* stair = element.stair()) {
            out << ",\"stair\":{\"base_level_id\":" << stair->base_level_id
                << ",\"top_level_id\":" << stair->top_level_id
                << ",\"start\":";
            write_point(out, stair->start);
            out << ",\"direction\":";
            write_point(out, stair->direction);
            out << ",\"width\":" << stair->width_meters
                << ",\"total_rise\":" << stair->total_rise_meters
                << ",\"total_run\":" << stair->total_run_meters
                << ",\"riser_count\":" << stair->riser_count
                << ",\"tread_count\":" << stair->tread_count
                << ",\"material_id\":" << stair->material_id
                << ",\"assembly_id\":" << stair->assembly_id
                 << ",\"generated_geometry_dirty\":" << (stair->generated_geometry_dirty ? "true" : "false")
                 << ",\"geometry_is_layered\":" << (stair->geometry_is_layered ? "true" : "false")
                 << ",\"layout_kind\":" << static_cast<int>(stair->layout_kind)
                 << ",\"landing_depth\":" << stair->landing_depth_meters
                 << ",\"railing_enabled\":" << (stair->railing_enabled ? "true" : "false")
                 << ",\"path_points\":[";
            for (std::size_t point_index = 0; point_index < stair->path_points.size(); ++point_index) {
                if (point_index != 0) out << ',';
                write_point(out, stair->path_points[point_index]);
            }
            out << ']'
                << ",\"footprint_area\":" << stair->footprint_area_square_meters
                 << ",\"volume\":" << stair->volume_cubic_meters;
            if (has_exact_ifc_geometry(element) && !stair->mesh.vertices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, stair->mesh);
            }
            out << '}';
        } else if (const auto* proxy = element.proxy()) {
            out << ",\"proxy\":{\"level_id\":" << proxy->level_id
                << ",\"position\":";
            write_point(out, proxy->position);
            out << ",\"width\":" << proxy->width_meters
                << ",\"depth\":" << proxy->depth_meters
                << ",\"height\":" << proxy->height_meters;
            // Family instances use the same lightweight proxy boundary as
            // unsupported IFC products, but their evaluated mesh is authored
            // locally rather than tagged as IFC exact geometry. Persist any
            // non-empty proxy mesh so a project reopen cannot silently fall
            // back to the bounding envelope and lose the family shape.
            if (!proxy->mesh.vertices.empty() && !proxy->mesh.indices.empty()) {
                out << ",\"mesh\":";
                write_mesh(out, proxy->mesh);
            }
            out << '}';
        }

        out << '}';
    }

    out << "]}";
    return out.str();
}


} // namespace tbe::core
