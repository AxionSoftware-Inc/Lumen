#include "DocumentJsonInternal.hpp"

namespace tbe::core {

Document Document::from_json(std::string_view json) {
    const auto root = JsonParser(json).parse();
    const auto& root_object = as_object(root);

    auto document = Document(as_string(field(root_object, "name")));
    if (const auto units = root_object.find("units"); units != root_object.end()) {
        const auto& units_object = as_object(units->second);
        UnitSettings settings{};
        if (const auto system = units_object.find("system"); system != units_object.end()) {
            settings.system = string_to_unit_system(as_string(system->second));
        }
        if (const auto length = units_object.find("length"); length != units_object.end()) {
            settings.length = string_to_length_unit(as_string(length->second));
        }
        if (const auto angle = units_object.find("angle"); angle != units_object.end()) {
            settings.angle = as_string(angle->second);
        }
        document.set_unit_settings(std::move(settings));
    }
    std::vector<Element> elements;

    if (const auto materials_it = root_object.find("materials"); materials_it != root_object.end()) {
        for (const auto& item : as_array(materials_it->second)) {
            const auto& object = as_object(item);
            MaterialDefinition material{
                .material_id = as_id(field(object, "material_id")),
                .name = as_string(field(object, "name")),
                .category = string_to_material_category(as_string(field(object, "category"))),
            };
            if (const auto density = object.find("density"); density != object.end()) {
                material.density_kg_per_m3 = as_number(density->second);
            }
            if (const auto unit_cost = object.find("unit_cost"); unit_cost != object.end()) {
                material.unit_cost = as_number(unit_cost->second);
            }
            if (const auto display_color = object.find("display_color"); display_color != object.end()) {
                material.display_color = as_string(display_color->second);
            }
            if (const auto metadata = object.find("metadata"); metadata != object.end()) {
                for (const auto& [key, value] : as_object(metadata->second)) {
                    material.metadata[key] = as_string(value);
                }
            }
            document.update_material(std::move(material));
        }
    }

    if (const auto wall_types_it = root_object.find("wall_types"); wall_types_it != root_object.end()) {
        for (const auto& item : as_array(wall_types_it->second)) {
            const auto& object = as_object(item);
            WallTypeData wall_type{
                .wall_type_id = as_id(field(object, "wall_type_id")),
                .name = as_string(field(object, "name")),
                .category = object.find("category") == object.end()
                    ? WallTypeCategory::Generic
                    : string_to_wall_type_category(as_string(field(object, "category"))),
                .core_start_layer = object.find("core_start_layer") == object.end() ? -1 : static_cast<int>(as_number(field(object, "core_start_layer"))),
                .core_end_layer = object.find("core_end_layer") == object.end() ? -1 : static_cast<int>(as_number(field(object, "core_end_layer"))),
            };
            for (const auto& layer_value : as_array(field(object, "layers"))) {
                const auto& layer = as_object(layer_value);
                wall_type.layers.push_back(WallAssemblyLayer{
                    .material_id = as_id(field(layer, "material_id")),
                    .thickness_meters = as_number(field(layer, "thickness")),
                    .function = string_to_wall_layer_function(as_string(field(layer, "function"))),
                    .priority = layer.find("priority") == layer.end() ? 0 : static_cast<int>(as_number(field(layer, "priority"))),
                    .structural = layer.find("structural") != layer.end() && as_bool(field(layer, "structural")),
                    .side = layer.find("side") == layer.end() ? WallLayerSide::Unspecified : string_to_wall_layer_side(as_string(field(layer, "side"))),
                    .wraps_openings = layer.find("wraps_openings") == layer.end() || as_bool(field(layer, "wraps_openings")),
                    .wraps_ends = layer.find("wraps_ends") == layer.end() || as_bool(field(layer, "wraps_ends")),
                });
            }
            document.update_wall_type(std::move(wall_type));
        }
    }

    if (const auto assemblies_it = root_object.find("assemblies"); assemblies_it != root_object.end()) {
        for (const auto& item : as_array(assemblies_it->second)) {
            const auto& object = as_object(item);
            LayeredAssemblyData assembly{
                .assembly_id = as_id(field(object, "assembly_id")),
                .kind = string_to_layered_assembly_kind(as_string(field(object, "kind"))),
                .name = as_string(field(object, "name")),
                .core_start_layer = object.find("core_start_layer") == object.end() ? -1 : static_cast<int>(as_number(field(object, "core_start_layer"))),
                .core_end_layer = object.find("core_end_layer") == object.end() ? -1 : static_cast<int>(as_number(field(object, "core_end_layer"))),
            };
            for (const auto& layer_value : as_array(field(object, "layers"))) {
                const auto& layer = as_object(layer_value);
                assembly.layers.push_back(WallAssemblyLayer{
                    .material_id = as_id(field(layer, "material_id")),
                    .thickness_meters = as_number(field(layer, "thickness")),
                    .function = string_to_wall_layer_function(as_string(field(layer, "function"))),
                    .priority = layer.find("priority") == layer.end() ? 0 : static_cast<int>(as_number(field(layer, "priority"))),
                    .structural = layer.find("structural") != layer.end() && as_bool(field(layer, "structural")),
                    .side = layer.find("side") == layer.end() ? WallLayerSide::Unspecified : string_to_wall_layer_side(as_string(field(layer, "side"))),
                    .wraps_openings = layer.find("wraps_openings") == layer.end() || as_bool(field(layer, "wraps_openings")),
                    .wraps_ends = layer.find("wraps_ends") == layer.end() || as_bool(field(layer, "wraps_ends")),
                });
            }
            document.update_layered_assembly(std::move(assembly));
        }
    }

    if (const auto systems_it = root_object.find("floor_systems"); systems_it != root_object.end()) {
        for (const auto& item : as_array(systems_it->second)) {
            const auto& object = as_object(item);
            FloorSystemData system{
                .system_id = as_id(field(object, "system_id")),
                .room_id = as_id(field(object, "room_id")),
                .level_id = as_id(field(object, "level_id")),
                .assembly_id = as_id(field(object, "assembly_id")),
                .area_square_meters = as_number(field(object, "area")),
                .manual_profile = object.find("manual_profile") != object.end() && as_bool(field(object, "manual_profile")),
                .dirty = object.find("dirty") != object.end() && as_bool(field(object, "dirty")),
            };
            for (const auto& point_value : as_array(field(object, "boundary_polygon"))) {
                system.boundary_polygon.push_back(parse_point(point_value));
            }
            if (const auto openings = object.find("stair_opening_ids"); openings != object.end()) {
                for (const auto& value : as_array(openings->second)) system.stair_opening_ids.push_back(as_id(value));
            }
            document.floor_systems_[system.system_id] = std::move(system);
        }
    }

    if (const auto systems_it = root_object.find("ceiling_systems"); systems_it != root_object.end()) {
        for (const auto& item : as_array(systems_it->second)) {
            const auto& object = as_object(item);
            CeilingSystemData system{
                .system_id = as_id(field(object, "system_id")),
                .room_id = as_id(field(object, "room_id")),
                .level_id = as_id(field(object, "level_id")),
                .assembly_id = as_id(field(object, "assembly_id")),
                .area_square_meters = as_number(field(object, "area")),
                .height_offset_meters = object.find("height_offset") != object.end() ? as_number(field(object, "height_offset")) : 0.0,
                .manual_profile = object.find("manual_profile") != object.end() && as_bool(field(object, "manual_profile")),
                .dirty = object.find("dirty") != object.end() && as_bool(field(object, "dirty")),
            };
            for (const auto& point_value : as_array(field(object, "boundary_polygon"))) {
                system.boundary_polygon.push_back(parse_point(point_value));
            }
            if (const auto openings = object.find("stair_opening_ids"); openings != object.end()) {
                for (const auto& value : as_array(openings->second)) system.stair_opening_ids.push_back(as_id(value));
            }
            document.ceiling_systems_[system.system_id] = std::move(system);
        }
    }

    if (const auto joins_it = root_object.find("beam_column_joins"); joins_it != root_object.end()) {
        for (const auto& item : as_array(joins_it->second)) {
            const auto& join = as_object(item);
            document.beam_column_joins_.emplace_back(as_id(field(join, "beam_id")), as_id(field(join, "column_id")));
        }
    }
    if (const auto cuts_it = root_object.find("disabled_auto_structural_cuts"); cuts_it != root_object.end()) {
        for (const auto& item : as_array(cuts_it->second)) {
            const auto& cut = as_object(item);
            document.disabled_auto_structural_cuts_.emplace(
                as_id(field(cut, "wall_id")), as_id(field(cut, "cutter_id")));
        }
    }
    if (const auto relations_it = root_object.find("host_relations"); relations_it != root_object.end()) {
        for (const auto& item : as_array(relations_it->second)) {
            const auto& relation = as_object(item);
            document.host_relations_.push_back(HostRelation{
                .host_id = as_id(field(relation, "host_id")),
                .guest_id = as_id(field(relation, "guest_id")),
                .kind = static_cast<HostRelationKind>(static_cast<int>(as_number(field(relation, "kind")))),
                .priority = static_cast<int>(as_number(field(relation, "priority"))),
                .clearance_meters = as_number(field(relation, "clearance")),
            });
        }
    }

    for (const auto& item : as_array(field(root_object, "elements"))) {
        const auto& object = as_object(item);
        const auto id = as_id(field(object, "id"));
        const auto kind = string_to_kind(as_string(field(object, "kind")));
        auto name = as_string(field(object, "name"));
        const auto revision = static_cast<Revision>(as_id(field(object, "revision")));
        MetadataMap element_metadata;
        if (const auto metadata = object.find("metadata"); metadata != object.end()) {
            for (const auto& [key, value] : as_object(metadata->second)) {
                if (value.type == JsonValue::Type::String) {
                    element_metadata[key] = MetadataValue{
                        .kind = MetadataValueKind::Text,
                        .value = as_string(value),
                    };
                    continue;
                }
                const auto& value_object = as_object(value);
                MetadataValue parsed{
                    .kind = value_object.find("kind") == value_object.end()
                        ? MetadataValueKind::Text
                        : string_to_metadata_kind(as_string(field(value_object, "kind"))),
                    .value = value_object.find("value") == value_object.end()
                        ? std::string{}
                        : as_string(field(value_object, "value")),
                    .unit = value_object.find("unit") == value_object.end()
                        ? std::string{}
                        : as_string(field(value_object, "unit")),
                };
                element_metadata[key] = std::move(parsed);
            }
        }

        if (kind == ElementKind::Level) {
            const auto& level = as_object(field(object, "level"));
            elements.emplace_back(id, kind, std::move(name), LevelData{
                .name = as_string(field(level, "name")),
                .elevation_meters = as_number(field(level, "elevation")),
                .default_wall_height_meters = as_number(field(level, "default_wall_height")),
                .is_story = level.find("is_story") == level.end() ? true : as_bool(field(level, "is_story")),
            }, revision);
        } else if (kind == ElementKind::Wall) {
            const auto& wall = as_object(field(object, "wall"));
            WallData data{
                .level_id = as_id(field(wall, "level_id")),
                .base_level_id = wall.find("base_level_id") != wall.end() ? as_id(field(wall, "base_level_id")) : as_id(field(wall, "level_id")),
                .top_level_id = wall.find("top_level_id") != wall.end() ? as_id(field(wall, "top_level_id")) : 0,
                .wall_type_id = wall.find("wall_type_id") != wall.end() ? as_id(field(wall, "wall_type_id")) : 0,
                .assembly_id = wall.find("assembly_id") != wall.end() ? as_id(field(wall, "assembly_id")) : 0,
                .axis = parse_line(field(wall, "axis")),
                .thickness_meters = as_number(field(wall, "thickness")),
                .height_meters = as_number(field(wall, "height")),
                .base_offset_meters = wall.find("base_offset") != wall.end() ? as_number(field(wall, "base_offset")) : 0.0,
                .top_offset_meters = wall.find("top_offset") != wall.end() ? as_number(field(wall, "top_offset")) : 0.0,
                .height_mode = wall.find("height_mode") != wall.end() && as_string(field(wall, "height_mode")) == "TopLevel"
                    ? WallHeightMode::TopLevel
                    : WallHeightMode::Unconnected,
            };
            if (const auto djs = wall.find("disallow_join_start"); djs != wall.end()) {
                data.disallow_join_start = as_bool(djs->second);
            }
            if (const auto dje = wall.find("disallow_join_end"); dje != wall.end()) {
                data.disallow_join_end = as_bool(dje->second);
            }
            if (const auto arc = wall.find("arc"); arc != wall.end()) {
                const auto& arc_object = as_object(arc->second);
                data.arc = WallArcData{
                    .center = parse_point(field(arc_object, "center")),
                    .radius_meters = as_number(field(arc_object, "radius")),
                    .start_angle_radians = as_number(field(arc_object, "start_angle")),
                    .sweep_radians = as_number(field(arc_object, "sweep")),
                };
            }
            if (const auto mesh = wall.find("mesh"); mesh != wall.end()) {
                data.geometry.mesh = parse_mesh(mesh->second);
                data.geometry.dirty = false;
                data.geometry_is_layered = wall.find("geometry_is_layered") != wall.end() &&
                    as_bool(field(wall, "geometry_is_layered"));
            }

            for (const auto& join_value : as_array(field(wall, "joins"))) {
                const auto& join = as_object(join_value);
                const auto other_thickness_it = join.find("other_thickness");
                data.joins.push_back(WallJoin{
                    .other_wall_id = as_id(field(join, "other_wall_id")),
                    .point = parse_point(field(join, "point")),
                    .other_axis = parse_line(field(join, "other_axis")),
                    .kind = parse_join_kind(as_string(field(join, "kind"))),
                    .other_thickness_meters = other_thickness_it != join.end() ? as_number(other_thickness_it->second) : 0.0,
                });
            }
            for (const auto& opening_value : as_array(field(wall, "openings"))) {
                const auto& opening = as_object(opening_value);
                data.openings.push_back(HostedOpening{
                    .element_id = as_id(field(opening, "element_id")),
                    .kind = parse_opening_kind(as_string(field(opening, "kind"))),
                    .offset_meters = as_number(field(opening, "offset")),
                    .width_meters = as_number(field(opening, "width")),
                    .height_meters = as_number(field(opening, "height")),
                    .sill_height_meters = as_number(field(opening, "sill_height")),
                    .vertical_offset_meters = opening.find("vertical_offset") == opening.end() ? 0.0 : as_number(field(opening, "vertical_offset")),
                });
            }
            data.geometry.dirty = data.geometry.mesh.vertices.empty();
            elements.emplace_back(id, kind, std::move(name), data, revision);
        } else if (kind == ElementKind::Door) {
            const auto& door = as_object(field(object, "door"));
            elements.emplace_back(id, kind, std::move(name), DoorData{
                .level_id = as_id(field(door, "level_id")),
                .host_wall_id = as_id(field(door, "host_wall_id")),
                .offset_meters = as_number(field(door, "offset")),
                .width_meters = as_number(field(door, "width")),
                .height_meters = as_number(field(door, "height")),
                .level_offset_meters = door.find("level_offset") == door.end() ? 0.0 : as_number(field(door, "level_offset")),
                .vertical_offset_meters = door.find("vertical_offset") == door.end() ? 0.0 : as_number(field(door, "vertical_offset")),
                .level_locked = door.find("level_locked") == door.end() ? true : as_bool(field(door, "level_locked")),
                .mesh = door.find("mesh") != door.end() ? parse_mesh(field(door, "mesh")) : MeshBuffer{},
            }, revision);
        } else if (kind == ElementKind::Window) {
            const auto& window = as_object(field(object, "window"));
            elements.emplace_back(id, kind, std::move(name), WindowData{
                .level_id = as_id(field(window, "level_id")),
                .host_wall_id = as_id(field(window, "host_wall_id")),
                .offset_meters = as_number(field(window, "offset")),
                .width_meters = as_number(field(window, "width")),
                .height_meters = as_number(field(window, "height")),
                .sill_height_meters = as_number(field(window, "sill_height")),
                .level_offset_meters = window.find("level_offset") == window.end() ? 0.0 : as_number(field(window, "level_offset")),
                .vertical_offset_meters = window.find("vertical_offset") == window.end() ? 0.0 : as_number(field(window, "vertical_offset")),
                .level_locked = window.find("level_locked") == window.end() ? true : as_bool(field(window, "level_locked")),
                .mesh = window.find("mesh") != window.end() ? parse_mesh(field(window, "mesh")) : MeshBuffer{},
            }, revision);
        } else if (kind == ElementKind::Room) {
            const auto& room = as_object(field(object, "room"));
            RoomData data{
                .level_id = as_id(field(room, "level_id")),
            };
            const auto preferred_mode = room.find("preferred_boundary_mode");
            if (preferred_mode != room.end() && as_string(preferred_mode->second) == "InteriorFinishFace") {
                data.preferred_boundary_mode = RoomBoundaryMode::InteriorFinishFace;
            }
            for (const auto& id_value : as_array(field(room, "boundary_wall_ids"))) {
                data.boundary_wall_ids.push_back(as_id(id_value));
            }
            if (const auto found = room.find("centerline_boundary_polygon"); found != room.end()) {
                for (const auto& point_value : as_array(found->second)) {
                    data.centerline_boundary_polygon.push_back(parse_point(point_value));
                }
            } else {
                for (const auto& point_value : as_array(field(room, "boundary_polygon"))) {
                    data.centerline_boundary_polygon.push_back(parse_point(point_value));
                }
            }
            if (const auto found = room.find("interior_boundary_polygon"); found != room.end()) {
                for (const auto& point_value : as_array(found->second)) {
                    data.interior_boundary_polygon.push_back(parse_point(point_value));
                }
            }
            data.centerline_area_square_meters = room.find("centerline_area") != room.end()
                ? as_number(field(room, "centerline_area"))
                : as_number(field(room, "area"));
            data.interior_area_square_meters = room.find("interior_area") != room.end()
                ? as_number(field(room, "interior_area"))
                : data.centerline_area_square_meters;
            data.centerline_perimeter_meters = room.find("centerline_perimeter") != room.end()
                ? as_number(field(room, "centerline_perimeter"))
                : as_number(field(room, "perimeter"));
            data.interior_perimeter_meters = room.find("interior_perimeter") != room.end()
                ? as_number(field(room, "interior_perimeter"))
                : data.centerline_perimeter_meters;
            data.floor_finish_area_square_meters = room.find("floor_finish_area") != room.end()
                ? as_number(field(room, "floor_finish_area"))
                : data.interior_area_square_meters;
            data.ceiling_area_square_meters = room.find("ceiling_area") != room.end()
                ? as_number(field(room, "ceiling_area"))
                : data.interior_area_square_meters;
            data.baseboard_length_meters = room.find("baseboard_length") != room.end()
                ? as_number(field(room, "baseboard_length"))
                : data.interior_perimeter_meters;
            data.interior_wall_finish_area_square_meters = room.find("interior_wall_finish_area") != room.end()
                ? as_number(field(room, "interior_wall_finish_area"))
                : 0.0;
            elements.emplace_back(id, kind, std::move(name), data, revision);
        } else if (kind == ElementKind::Slab) {
            const auto& slab = as_object(field(object, "slab"));
            SlabData data{
                .level_id = as_id(field(slab, "level_id")),
                .thickness_meters = as_number(field(slab, "thickness")),
                .material_id = slab.find("material_id") != slab.end() ? as_id(field(slab, "material_id")) : 0,
                .assembly_id = slab.find("assembly_id") != slab.end() ? as_id(field(slab, "assembly_id")) : 0,
                .elevation_offset_meters = slab.find("elevation_offset") != slab.end() ? as_number(field(slab, "elevation_offset")) : 0.0,
                .generated_geometry_dirty = true,
                .area_square_meters = slab.find("area") != slab.end() ? as_number(field(slab, "area")) : 0.0,
                .volume_cubic_meters = slab.find("volume") != slab.end() ? as_number(field(slab, "volume")) : 0.0,
            };
            for (const auto& point_value : as_array(field(slab, "boundary_polygon"))) {
                data.boundary_polygon.push_back(parse_point(point_value));
            }
            data.mesh = {};
            if (const auto mesh = slab.find("mesh"); mesh != slab.end()) {
                data.mesh = parse_mesh(mesh->second);
                data.generated_geometry_dirty = false;
                data.geometry_is_layered = slab.find("geometry_is_layered") != slab.end() &&
                    as_bool(field(slab, "geometry_is_layered"));
                data.envelope_geometry.dirty = data.geometry_is_layered;
                data.envelope_geometry.source_revision = revision;
                data.envelope_geometry.assembly_revision = data.assembly_id == 0 ? 0 : 1;
            }
            elements.emplace_back(id, kind, std::move(name), data, revision);
        } else if (kind == ElementKind::Roof) {
            const auto& roof = as_object(field(object, "roof"));
            RoofData data{
                .level_id = as_id(field(roof, "level_id")),
                .boundary_polygon = {},
                .roof_type = string_to_roof_type(as_string(field(roof, "roof_type"))),
                .thickness_meters = as_number(field(roof, "thickness")),
                .material_id = roof.find("material_id") != roof.end() ? as_id(field(roof, "material_id")) : 0,
                .assembly_id = roof.find("assembly_id") != roof.end() ? as_id(field(roof, "assembly_id")) : 0,
                .generated_geometry_dirty = true,
                .mesh = {},
                .area_square_meters = roof.find("area") != roof.end() ? as_number(field(roof, "area")) : 0.0,
                .volume_cubic_meters = roof.find("volume") != roof.end() ? as_number(field(roof, "volume")) : 0.0,
            };
            if (const auto found = roof.find("slope_degrees"); found != roof.end()) {
                data.slope_degrees = as_number(found->second);
            }
            if (const auto found = roof.find("overhang_meters"); found != roof.end()) {
                data.overhang_meters = as_number(found->second);
            }
            if (const auto found = roof.find("source_wall_ids"); found != roof.end()) {
                for (const auto& id_value : as_array(found->second)) {
                    data.source_wall_ids.push_back(as_id(id_value));
                }
            }
            for (const auto& point_value : as_array(field(roof, "boundary_polygon"))) {
                data.boundary_polygon.push_back(parse_point(point_value));
            }
            if (const auto mesh = roof.find("mesh"); mesh != roof.end()) {
                data.mesh = parse_mesh(mesh->second);
                data.generated_geometry_dirty = false;
                data.geometry_is_layered = roof.find("geometry_is_layered") != roof.end() &&
                    as_bool(field(roof, "geometry_is_layered"));
                data.envelope_geometry.dirty = data.geometry_is_layered;
                data.envelope_geometry.source_revision = revision;
                data.envelope_geometry.assembly_revision = data.assembly_id == 0 ? 0 : 1;
            }
            elements.emplace_back(id, kind, std::move(name), data, revision);
        } else if (kind == ElementKind::Column) {
            const auto& column = as_object(field(object, "column"));
            elements.emplace_back(id, kind, std::move(name), ColumnData{
                .level_id = as_id(field(column, "level_id")),
                .position = parse_point(field(column, "position")),
                .width_meters = as_number(field(column, "width")),
                .depth_meters = as_number(field(column, "depth")),
                .height_meters = as_number(field(column, "height")),
                .material_id = column.find("material_id") != column.end() ? as_id(field(column, "material_id")) : 0,
                .generated_geometry_dirty = column.find("mesh") == column.end(),
                .mesh = column.find("mesh") != column.end() ? parse_mesh(field(column, "mesh")) : MeshBuffer{},
                .volume_cubic_meters = column.find("volume") != column.end() ? as_number(field(column, "volume")) : 0.0,
            }, revision);
        } else if (kind == ElementKind::Beam) {
            const auto& beam = as_object(field(object, "beam"));
            elements.emplace_back(id, kind, std::move(name), BeamData{
                .level_id = as_id(field(beam, "level_id")),
                .start = parse_point(field(beam, "start")),
                .end = parse_point(field(beam, "end")),
                .width_meters = as_number(field(beam, "width")),
                .height_meters = as_number(field(beam, "height")),
                .material_id = beam.find("material_id") != beam.end() ? as_id(field(beam, "material_id")) : 0,
                .generated_geometry_dirty = beam.find("mesh") == beam.end(),
                .mesh = beam.find("mesh") != beam.end() ? parse_mesh(field(beam, "mesh")) : MeshBuffer{},
                .length_meters = beam.find("length") != beam.end() ? as_number(field(beam, "length")) : 0.0,
                .volume_cubic_meters = beam.find("volume") != beam.end() ? as_number(field(beam, "volume")) : 0.0,
                .elevation_offset_meters = beam.find("elevation_offset") != beam.end() ? as_number(field(beam, "elevation_offset")) : 0.0,
                .start_cutback_meters = beam.find("start_cutback") != beam.end() ? as_number(field(beam, "start_cutback")) : 0.0,
                .end_cutback_meters = beam.find("end_cutback") != beam.end() ? as_number(field(beam, "end_cutback")) : 0.0,
                .vertical_justification = [&]() {
                    if (beam.find("vertical_justification") != beam.end()) {
                        const auto j = as_string(field(beam, "vertical_justification"));
                        if (j == "Bottom") return BeamVerticalJustification::Bottom;
                        if (j == "Center") return BeamVerticalJustification::Center;
                    }
                    return BeamVerticalJustification::Top;
                }(),
            }, revision);
        } else if (kind == ElementKind::Stair) {
            const auto& stair = as_object(field(object, "stair"));
            StairData data{
                .base_level_id = as_id(field(stair, "base_level_id")),
                .top_level_id = stair.find("top_level_id") != stair.end() ? as_id(field(stair, "top_level_id")) : 0,
                .start = parse_point(field(stair, "start")),
                .direction = parse_point(field(stair, "direction")),
                .width_meters = as_number(field(stair, "width")),
                .total_rise_meters = as_number(field(stair, "total_rise")),
                .total_run_meters = as_number(field(stair, "total_run")),
                .riser_count = static_cast<int>(as_number(field(stair, "riser_count"))),
                .tread_count = static_cast<int>(as_number(field(stair, "tread_count"))),
                .material_id = stair.find("material_id") != stair.end() ? as_id(field(stair, "material_id")) : 0,
                .assembly_id = stair.find("assembly_id") != stair.end() ? as_id(field(stair, "assembly_id")) : 0,
                .generated_geometry_dirty = stair.find("mesh") == stair.end(),
                .mesh = stair.find("mesh") != stair.end() ? parse_mesh(field(stair, "mesh")) : MeshBuffer{},
                .footprint_area_square_meters = stair.find("footprint_area") != stair.end() ? as_number(field(stair, "footprint_area")) : 0.0,
                .volume_cubic_meters = stair.find("volume") != stair.end() ? as_number(field(stair, "volume")) : 0.0,
            };
            if (const auto found = stair.find("layout_kind"); found != stair.end()) {
                const auto layout_value = static_cast<int>(as_number(found->second));
                if (layout_value >= static_cast<int>(StairLayoutKind::Straight) &&
                    layout_value <= static_cast<int>(StairLayoutKind::CustomPath)) {
                    data.layout_kind = static_cast<StairLayoutKind>(layout_value);
                }
            }
            if (const auto found = stair.find("landing_depth"); found != stair.end()) {
                data.landing_depth_meters = as_number(found->second);
            }
            if (const auto found = stair.find("railing_enabled"); found != stair.end()) {
                data.railing_enabled = as_bool(found->second);
            }
            if (const auto found = stair.find("path_points"); found != stair.end()) {
                for (const auto& point_value : as_array(found->second)) {
                    data.path_points.push_back(parse_point(point_value));
                }
            }
            if (!data.generated_geometry_dirty) {
                data.geometry_is_layered = stair.find("geometry_is_layered") != stair.end() &&
                    as_bool(field(stair, "geometry_is_layered"));
                data.envelope_geometry.dirty = data.geometry_is_layered;
                data.envelope_geometry.source_revision = revision;
                data.envelope_geometry.assembly_revision = data.assembly_id == 0 ? 0 : 1;
            }
            elements.emplace_back(id, kind, std::move(name), data, revision);
        } else if (kind == ElementKind::Proxy) {
            const auto& proxy = as_object(field(object, "proxy"));
            elements.emplace_back(id, kind, std::move(name), ProxyData{
                .level_id = as_id(field(proxy, "level_id")),
                .position = parse_point(field(proxy, "position")),
                .width_meters = as_number(field(proxy, "width")),
                .depth_meters = as_number(field(proxy, "depth")),
                .height_meters = as_number(field(proxy, "height")),
                .mesh = proxy.find("mesh") != proxy.end() ? parse_mesh(field(proxy, "mesh")) : MeshBuffer{},
            }, revision);
        }
        // Elements are appended in payload order. Assign metadata directly to
        // the element just parsed instead of searching the full vector for
        // every item; the latter made large-project loads O(n²).
        if (elements.empty() || elements.back().id() != id) {
            throw std::invalid_argument("element payload did not produce the declared element");
        }
        elements.back().metadata() = std::move(element_metadata);
    }

    document.replace_state(as_string(field(root_object, "name")), std::move(elements), as_id(field(root_object, "next_id")));

    // Keep the invariant at the lowest load boundary as well as at Project
    // load: every wall must expose one canonical WallTypeData source before
    // any caller can query or edit the document.
    document.normalize_wall_type_sources();

    // v1 projects stored wall compositions in WallTypeData. WallTypeData is
    // now the canonical wall source, so keep the existing type ID and repair
    // only the derived envelope thickness. Do not create a second assembly
    // record during load; that was the source of dual wall type identities.
    for (auto& element : document.elements_) {
        auto* wall = element.wall();
        if (wall == nullptr || wall->wall_type_id == 0) continue;
        if (const auto* type = document.get_wall_type(wall->wall_type_id)) {
            wall->assembly_id = 0;
            wall->thickness_meters = 0.0;
            for (const auto& layer : type->layers) {
                wall->thickness_meters += layer.thickness_meters;
            }
        }
        wall->geometry.dirty = true;
    }
    return document;
}

} // namespace tbe::core
