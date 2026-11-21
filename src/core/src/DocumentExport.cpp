#include "DocumentInternal.hpp"
#include <fstream>

namespace tbe::core {

using namespace detail;

Plan2dSceneView Document::export_plan_2d(std::int64_t level_id) const {
    Plan2dSceneView view;
    view.header.level_id = level_id;

    float min_x = 1e9f, min_y = 1e9f, max_x = -1e9f, max_y = -1e9f;
    auto update_bounds = [&](float x, float y) {
        if (x < min_x) min_x = x;
        if (y < min_y) min_y = y;
        if (x > max_x) max_x = x;
        if (y > max_y) max_y = y;
    };

    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            if (level_id != 0 && wall->level_id != 0 && static_cast<std::int64_t>(wall->level_id) != level_id) {
                continue;
            }
            const float sx = static_cast<float>(wall->axis.start.x);
            const float sy = static_cast<float>(wall->axis.start.y);
            const float ex = static_cast<float>(wall->axis.end.x);
            const float ey = static_cast<float>(wall->axis.end.y);
            update_bounds(sx, sy);
            update_bounds(ex, ey);

            std::uint32_t flags = 0;
            float bulge = 0.0f;

            view.walls.push_back(Plan2dWallRecord{
                .id = static_cast<std::int64_t>(element.id()),
                .start_x = sx,
                .start_y = sy,
                .end_x = ex,
                .end_y = ey,
                .thickness = static_cast<float>(wall->thickness_meters),
                .flags = flags,
                .arc_bulge = bulge,
            });

            for (const auto& opening : wall->openings) {
                view.openings.push_back(Plan2dOpeningRecord{
                    .id = static_cast<std::int64_t>(opening.element_id),
                    .host_wall_id = static_cast<std::int64_t>(element.id()),
                    .kind = opening.kind == OpeningKind::Door ? static_cast<std::uint16_t>(1) : static_cast<std::uint16_t>(2),
                    .swing_direction = 1,
                    .offset_meters = static_cast<float>(opening.offset_meters),
                    .width_meters = static_cast<float>(opening.width_meters),
                    .sill_height_meters = static_cast<float>(opening.sill_height_meters),
                });
            }
        } else if (const auto* column = element.column()) {
            if (level_id != 0 && column->level_id != 0 && static_cast<std::int64_t>(column->level_id) != level_id) {
                continue;
            }
            const float cx = static_cast<float>(column->position.x);
            const float cy = static_cast<float>(column->position.y);
            const float w = static_cast<float>(column->width_meters);
            const float d = static_cast<float>(column->depth_meters);
            update_bounds(cx - w * 0.5f, cy - d * 0.5f);
            update_bounds(cx + w * 0.5f, cy + d * 0.5f);

            view.columns.push_back(Plan2dColumnRecord{
                .id = static_cast<std::int64_t>(element.id()),
                .center_x = cx,
                .center_y = cy,
                .width = w,
                .depth = d,
                .rotation_radians = 0.0f,
            });
        } else if (const auto* stair = element.stair()) {
            if (level_id != 0 && stair->base_level_id != 0 && static_cast<std::int64_t>(stair->base_level_id) != level_id) {
                continue;
            }
            const float sx = static_cast<float>(stair->start.x);
            const float sy = static_cast<float>(stair->start.y);
            const auto dir_len = std::sqrt(stair->direction.x * stair->direction.x + stair->direction.y * stair->direction.y);
            float ex = sx, ey = sy;
            if (dir_len > 1e-6) {
                ex += static_cast<float>(stair->direction.x / dir_len * stair->total_run_meters);
                ey += static_cast<float>(stair->direction.y / dir_len * stair->total_run_meters);
            }
            update_bounds(sx, sy);
            update_bounds(ex, ey);

            view.stairs.push_back(Plan2dStairRecord{
                .id = static_cast<std::int64_t>(element.id()),
                .start_x = sx,
                .start_y = sy,
                .end_x = ex,
                .end_y = ey,
                .width = static_cast<float>(stair->width_meters),
                .step_count = static_cast<std::uint32_t>(stair->riser_count > 0 ? stair->riser_count : 16),
                .cut_step_index = 8,
            });
        } else if (const auto* room = element.room()) {
            if (level_id != 0 && room->level_id != 0 && static_cast<std::int64_t>(room->level_id) != level_id) {
                continue;
            }
            Plan2dRoomData r;
            r.id = static_cast<std::int64_t>(element.id());
            r.area_square_meters = static_cast<float>(room->interior_area_square_meters);
            const auto& poly = !room->interior_boundary_polygon.empty() ? room->interior_boundary_polygon : room->centerline_boundary_polygon;
            for (const auto& pt : poly) {
                const float px = static_cast<float>(pt.x);
                const float py = static_cast<float>(pt.y);
                update_bounds(px, py);
                r.polygon.push_back(Plan2dPoint{.x = px, .y = py});
            }
            view.rooms.push_back(std::move(r));
        }
    }

    if (min_x <= max_x && min_y <= max_y) {
        view.header.min_x = min_x;
        view.header.min_y = min_y;
        view.header.max_x = max_x;
        view.header.max_y = max_y;
    }

    return view;
}

void Document::export_floorplan_svg(const std::filesystem::path& path) const {
    std::ofstream out(path);
    if (!out) {
        throw std::runtime_error("failed to open svg export path");
    }

    out << "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"-2 -2 20 20\">\n";
    out << "<rect x=\"-2\" y=\"-2\" width=\"20\" height=\"20\" fill=\"#faf7f0\"/>\n";

    for (const auto& element : elements_) {
        const auto kind_name = svg_element_kind_name(element.kind());
        const auto hit_kind_name = svg_hit_kind_name(element.kind());
        out << "<g id=\"tbe-" << kind_name << '-' << element.id()
            << "\" data-element-id=\"" << element.id()
            << "\" data-kind=\"" << kind_name
            << "\" data-hit-kind=\"" << hit_kind_name
            << "\">\n";

        if (const auto* slab = element.slab()) {
            out << "<polygon points=\"";
            for (const auto& point : slab->boundary_polygon) {
                out << point.x << ',' << -point.y << ' ';
            }
            out << "\" fill=\"none\" stroke=\"#7f8c8d\" stroke-width=\"0.05\" stroke-dasharray=\"0.18 0.12\"/>\n";
        } else if (const auto* roof = element.roof()) {
            out << "<polygon points=\"";
            for (const auto& point : roof->boundary_polygon) {
                out << point.x << ',' << -point.y << ' ';
            }
            out << "\" fill=\"none\" stroke=\"#8e5b3a\" stroke-width=\"0.05\" stroke-dasharray=\"0.12 0.10\"/>\n";
        } else if (const auto* column = element.column()) {
            out << "<rect x=\"" << (column->position.x - (column->width_meters / 2.0))
                << "\" y=\"" << (-(column->position.y + (column->depth_meters / 2.0)))
                << "\" width=\"" << column->width_meters
                << "\" height=\"" << column->depth_meters
                << "\" fill=\"#7f8c8d\" fill-opacity=\"0.35\" stroke=\"#34495e\" stroke-width=\"0.03\"/>\n";
        } else if (const auto* beam = element.beam()) {
            out << "<line x1=\"" << beam->start.x << "\" y1=\"" << -beam->start.y
                << "\" x2=\"" << beam->end.x << "\" y2=\"" << -beam->end.y
                << "\" stroke=\"#9b6b2f\" stroke-width=\"" << beam->width_meters << "\" stroke-linecap=\"square\"/>\n";
        } else if (const auto* stair = element.stair()) {
            const auto direction_length = std::sqrt((stair->direction.x * stair->direction.x) + (stair->direction.y * stair->direction.y));
            if (direction_length > epsilon) {
                const auto unit = Point2{.x = stair->direction.x / direction_length, .y = stair->direction.y / direction_length};
                const auto run_end = add(stair->start, scale(unit, stair->total_run_meters));
                const auto normal = scale(perpendicular_left(unit), stair->width_meters / 2.0);
                out << "<polygon points=\""
                    << add(stair->start, normal).x << ',' << -add(stair->start, normal).y << ' '
                    << add(run_end, normal).x << ',' << -add(run_end, normal).y << ' '
                    << add(run_end, scale(normal, -1.0)).x << ',' << -add(run_end, scale(normal, -1.0)).y << ' '
                    << add(stair->start, scale(normal, -1.0)).x << ',' << -add(stair->start, scale(normal, -1.0)).y
                    << "\" fill=\"#f4d35e\" fill-opacity=\"0.2\" stroke=\"#c26d00\" stroke-width=\"0.03\"/>\n";
            }
        } else if (const auto* wall = element.wall()) {
            out << "<line x1=\"" << wall->axis.start.x << "\" y1=\"" << -wall->axis.start.y
                << "\" x2=\"" << wall->axis.end.x << "\" y2=\"" << -wall->axis.end.y
                << "\" stroke=\"#243447\" stroke-width=\"" << wall->thickness_meters << "\" stroke-linecap=\"round\"/>\n";
            out << "<text x=\"" << ((wall->axis.start.x + wall->axis.end.x) / 2.0)
                << "\" y=\"" << (-(wall->axis.start.y + wall->axis.end.y) / 2.0)
                << "\" font-size=\"0.35\" fill=\"#7a3d1d\">W" << element.id() << "</text>\n";
            for (const auto& opening : wall->openings) {
                const auto opening_kind_name = opening.kind == OpeningKind::Door ? std::string{"door"} : std::string{"window"};
                out << "<g id=\"tbe-" << opening_kind_name << '-' << opening.element_id
                    << "\" data-element-id=\"" << opening.element_id
                    << "\" data-kind=\"" << opening_kind_name
                    << "\" data-hit-kind=\"opening\">\n";
                const auto start_x = wall->axis.start.x + opening.offset_meters - (opening.width_meters / 2.0);
                out << "<rect x=\"" << start_x << "\" y=\"" << (-wall->axis.start.y - (wall->thickness_meters / 2.0))
                    << "\" width=\"" << opening.width_meters << "\" height=\"" << wall->thickness_meters
                    << "\" fill=\"#f4d35e\" stroke=\"#c26d00\" stroke-width=\"0.03\"/>\n";
                out << "</g>\n";
            }
        } else if (const auto* room = element.room()) {
            out << "<polygon points=\"";
            for (const auto& point : room->centerline_boundary_polygon) {
                out << point.x << ',' << -point.y << ' ';
            }
            out << "\" fill=\"#6fb98f\" fill-opacity=\"0.18\" stroke=\"#3f7d5d\" stroke-width=\"0.05\"/>\n";
            if (!room->interior_boundary_polygon.empty()) {
                out << "<polygon points=\"";
                for (const auto& point : room->interior_boundary_polygon) {
                    out << point.x << ',' << -point.y << ' ';
                }
                out << "\" fill=\"none\" stroke=\"#c04c34\" stroke-width=\"0.04\" stroke-dasharray=\"0.15 0.12\"/>\n";
            }
            if (!room->centerline_boundary_polygon.empty()) {
                std::string floor_name;
                std::string ceiling_name;
                for (const auto& [system_id, system] : floor_systems_) {
                    if (system.room_id == element.id()) {
                        floor_name = layered_assembly_name(system.assembly_id);
                        break;
                    }
                }
                for (const auto& [system_id, system] : ceiling_systems_) {
                    if (system.room_id == element.id()) {
                        ceiling_name = layered_assembly_name(system.assembly_id);
                        break;
                    }
                }
                out << "<text x=\"" << room->centerline_boundary_polygon.front().x + 0.5
                    << "\" y=\"" << -room->centerline_boundary_polygon.front().y - 0.5
                    << "\" font-size=\"0.35\" fill=\"#204b36\">R" << element.id() << " " << room->interior_area_square_meters << "m2";
                if (!floor_name.empty()) {
                    out << " F:" << escape_xml(floor_name);
                }
                if (!ceiling_name.empty()) {
                    out << " C:" << escape_xml(ceiling_name);
                }
                out << "</text>\n";
            }
        }
        out << "</g>\n";
    }

    out << "</svg>\n";
}

void Document::export_mesh_obj(const std::filesystem::path& path) const {
    std::ofstream out(path);
    if (!out) {
        throw std::runtime_error("failed to open obj export path");
    }

    std::uint32_t vertex_base = 1;
    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            for (const auto& vertex : wall->geometry.mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < wall->geometry.mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + wall->geometry.mesh.indices[index]) << ' '
                    << (vertex_base + wall->geometry.mesh.indices[index + 1]) << ' '
                    << (vertex_base + wall->geometry.mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(wall->geometry.mesh.vertices.size());
        } else if (const auto* slab = element.slab()) {
            for (const auto& vertex : slab->mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < slab->mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + slab->mesh.indices[index]) << ' '
                    << (vertex_base + slab->mesh.indices[index + 1]) << ' '
                    << (vertex_base + slab->mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(slab->mesh.vertices.size());
        } else if (const auto* roof = element.roof()) {
            for (const auto& vertex : roof->mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < roof->mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + roof->mesh.indices[index]) << ' '
                    << (vertex_base + roof->mesh.indices[index + 1]) << ' '
                    << (vertex_base + roof->mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(roof->mesh.vertices.size());
        } else if (const auto* column = element.column()) {
            for (const auto& vertex : column->mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < column->mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + column->mesh.indices[index]) << ' '
                    << (vertex_base + column->mesh.indices[index + 1]) << ' '
                    << (vertex_base + column->mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(column->mesh.vertices.size());
        } else if (const auto* beam = element.beam()) {
            for (const auto& vertex : beam->mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < beam->mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + beam->mesh.indices[index]) << ' '
                    << (vertex_base + beam->mesh.indices[index + 1]) << ' '
                    << (vertex_base + beam->mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(beam->mesh.vertices.size());
        } else if (const auto* stair = element.stair()) {
            for (const auto& vertex : stair->mesh.vertices) {
                out << "v " << vertex.x << ' ' << vertex.y << ' ' << vertex.z << '\n';
            }
            for (std::size_t index = 0; index + 2 < stair->mesh.indices.size(); index += 3) {
                out << "f "
                    << (vertex_base + stair->mesh.indices[index]) << ' '
                    << (vertex_base + stair->mesh.indices[index + 1]) << ' '
                    << (vertex_base + stair->mesh.indices[index + 2]) << '\n';
            }
            vertex_base += static_cast<std::uint32_t>(stair->mesh.vertices.size());
        }
    }
}

void Document::export_debug_report_json(const std::filesystem::path& path) const {
    std::ofstream out(path);
    if (!out) {
        throw std::runtime_error("failed to open debug report path");
    }

    const auto dependencies = build_dependency_graph();
    const auto validation = validate_document();
    const auto adjacencies = wall_room_adjacencies();
    const auto wall_schedule = generate_wall_schedule();
    const auto opening_schedule = generate_opening_schedule();
    const auto room_schedule = generate_room_schedule();
    const auto slab_schedule = generate_slab_schedule();
    const auto roof_schedule = generate_roof_schedule();
    const auto column_schedule = generate_column_schedule();
    const auto beam_schedule = generate_beam_schedule();
    const auto stair_schedule = generate_stair_schedule();
    const auto floor_schedule = generate_floor_finish_schedule();
    const auto ceiling_schedule = generate_ceiling_schedule();
    const auto material_takeoff = generate_material_takeoff();

    out << "{";
    out << "\"document_name\":\"" << escape_json(name_) << "\",";
    out << "\"element_count\":" << elements_.size() << ',';
    out << "\"validation\":{\"issues\":" << validation.issue_count()
        << ",\"warnings\":" << validation.warning_count()
        << ",\"errors\":" << validation.error_count() << "},";
    out << "\"materials\":[";
    {
        auto first_material = true;
        for (const auto& [material_id, material] : materials_) {
            if (!first_material) {
                out << ',';
            }
            first_material = false;
            out << "{\"material_id\":" << material_id
                << ",\"name\":\"" << escape_json(material.name) << "\""
                << ",\"category\":\"" << material_category_label(material.category) << "\""
                << ",\"display_color\":\"" << escape_json(material.display_color) << "\"}";
        }
    }
    out << "],\"wall_types\":[";
    {
        auto first_type = true;
        for (const auto& [wall_type_id, wall_type] : wall_types_) {
            if (!first_type) {
                out << ',';
            }
            first_type = false;
            out << "{\"wall_type_id\":" << wall_type_id << ",\"name\":\"" << escape_json(wall_type.name) << "\"}";
        }
    }
    out << "],\"assemblies\":[";
    {
        auto first_assembly = true;
        for (const auto& [assembly_id, assembly] : layered_assemblies_) {
            if (!first_assembly) {
                out << ',';
            }
            first_assembly = false;
            out << "{\"assembly_id\":" << assembly_id
                << ",\"kind\":\"" << (assembly.kind == LayeredAssemblyKind::Floor ? "floor" : "ceiling")
                << "\",\"name\":\"" << escape_json(assembly.name) << "\"}";
        }
    }
    out << "],\"elements\":[";
    for (std::size_t index = 0; index < elements_.size(); ++index) {
        const auto& element = elements_[index];
        if (index != 0) {
            out << ',';
        }
        out << "{\"id\":" << element.id() << ",\"name\":\"" << escape_json(element.name()) << "\",\"kind\":";
        if (element.wall() != nullptr) {
            out << "\"Wall\",\"dirty\":" << (element.wall()->geometry.dirty ? "true" : "false")
                << ",\"wall_type_id\":" << element.wall()->wall_type_id;
        } else if (element.room() != nullptr) {
            out << "\"Room\",\"dirty\":false";
        } else if (element.slab() != nullptr) {
            out << "\"Slab\",\"dirty\":" << (element.slab()->generated_geometry_dirty ? "true" : "false");
        } else if (element.roof() != nullptr) {
            out << "\"Roof\",\"dirty\":" << (element.roof()->generated_geometry_dirty ? "true" : "false");
        } else if (element.column() != nullptr) {
            out << "\"Column\",\"dirty\":" << (element.column()->generated_geometry_dirty ? "true" : "false");
        } else if (element.beam() != nullptr) {
            out << "\"Beam\",\"dirty\":" << (element.beam()->generated_geometry_dirty ? "true" : "false");
        } else if (element.stair() != nullptr) {
            out << "\"Stair\",\"dirty\":" << (element.stair()->generated_geometry_dirty ? "true" : "false");
        } else if (element.door() != nullptr) {
            out << "\"Door\",\"dirty\":false";
        } else if (element.window() != nullptr) {
            out << "\"Window\",\"dirty\":false";
        } else {
            out << "\"Level\",\"dirty\":false";
        }
        out << '}';
    }
    out << "],\"dependencies\":{\"rooms_by_wall\":{";
    auto first = true;
    for (const auto& [wall_id, room_ids] : dependencies.rooms_by_wall) {
        if (!first) {
            out << ',';
        }
        first = false;
        out << '"' << wall_id << "\":[";
        for (std::size_t index = 0; index < room_ids.size(); ++index) {
            if (index != 0) {
                out << ',';
            }
            out << room_ids[index];
        }
        out << ']';
    }
    out << "}},\"adjacencies\":[";
    for (std::size_t index = 0; index < adjacencies.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& adjacency = adjacencies[index];
        out << "{\"wall_id\":" << adjacency.wall_id << ",\"room_id\":" << adjacency.room_id << ",\"side\":\""
            << (adjacency.side == WallRoomSide::Left ? "left" : adjacency.side == WallRoomSide::Right ? "right" : "exterior") << "\"}";
    }
    out << "],\"floor_systems\":[";
    {
        auto first_system = true;
        for (const auto& [system_id, system] : floor_systems_) {
            if (!first_system) {
                out << ',';
            }
            first_system = false;
            out << "{\"system_id\":" << system_id << ",\"room_id\":" << system.room_id
                << ",\"assembly_name\":\"" << escape_json(layered_assembly_name(system.assembly_id))
                << "\",\"dirty\":" << (system.dirty ? "true" : "false") << "}";
        }
    }
    out << "],\"ceiling_systems\":[";
    {
        auto first_system = true;
        for (const auto& [system_id, system] : ceiling_systems_) {
            if (!first_system) {
                out << ',';
            }
            first_system = false;
            out << "{\"system_id\":" << system_id << ",\"room_id\":" << system.room_id
                << ",\"assembly_name\":\"" << escape_json(layered_assembly_name(system.assembly_id))
                << "\",\"dirty\":" << (system.dirty ? "true" : "false") << "}";
        }
    }
    out << "],\"schedules\":{\"walls\":[";
    for (std::size_t index = 0; index < wall_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = wall_schedule[index];
        out << "{\"wall_id\":" << row.wall_id << ",\"gross_area\":" << row.gross_area_square_meters
            << ",\"opening_area\":" << row.opening_area_square_meters << ",\"net_area\":" << row.net_area_square_meters
            << ",\"wall_type_name\":\"" << escape_json(row.wall_type_name) << "\"}";
    }
    out << "],\"openings\":[";
    for (std::size_t index = 0; index < opening_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = opening_schedule[index];
        out << "{\"element_id\":" << row.element_id << ",\"area\":" << row.area_square_meters << "}";
    }
    out << "],\"rooms\":[";
    for (std::size_t index = 0; index < room_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = room_schedule[index];
        out << "{\"room_id\":" << row.room_id << ",\"centerline_area\":" << row.centerline_area_square_meters
            << ",\"interior_area\":" << row.interior_area_square_meters
            << ",\"floor_area\":" << row.floor_finish_area_square_meters
            << ",\"wall_finish_area\":" << row.interior_wall_finish_area_square_meters << "}";
    }
    out << "],\"slabs\":[";
    for (std::size_t index = 0; index < slab_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = slab_schedule[index];
        out << "{\"slab_id\":" << row.slab_id << ",\"area\":" << row.area_square_meters
            << ",\"volume\":" << row.volume_cubic_meters
            << ",\"material_or_assembly\":\"" << escape_json(row.material_or_assembly_name) << "\"}";
    }
    out << "],\"roofs\":[";
    for (std::size_t index = 0; index < roof_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = roof_schedule[index];
        out << "{\"roof_id\":" << row.roof_id << ",\"area\":" << row.area_square_meters
            << ",\"volume\":" << row.volume_cubic_meters << "}";
    }
    out << "],\"columns\":[";
    for (std::size_t index = 0; index < column_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = column_schedule[index];
        out << "{\"column_id\":" << row.column_id << ",\"volume\":" << row.volume_cubic_meters << "}";
    }
    out << "],\"beams\":[";
    for (std::size_t index = 0; index < beam_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = beam_schedule[index];
        out << "{\"beam_id\":" << row.beam_id << ",\"length\":" << row.length_meters << ",\"volume\":" << row.volume_cubic_meters << "}";
    }
    out << "],\"stairs\":[";
    for (std::size_t index = 0; index < stair_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = stair_schedule[index];
        out << "{\"stair_id\":" << row.stair_id << ",\"run\":" << row.total_run_meters << ",\"rise\":" << row.total_rise_meters << "}";
    }
    out << "],\"floors\":[";
    for (std::size_t index = 0; index < floor_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = floor_schedule[index];
        out << "{\"floor_system_id\":" << row.floor_system_id << ",\"room_id\":" << row.room_id
            << ",\"area\":" << row.area_square_meters
            << ",\"assembly_name\":\"" << escape_json(row.assembly_name) << "\"}";
    }
    out << "],\"ceilings\":[";
    for (std::size_t index = 0; index < ceiling_schedule.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = ceiling_schedule[index];
        out << "{\"ceiling_system_id\":" << row.ceiling_system_id << ",\"room_id\":" << row.room_id
            << ",\"area\":" << row.area_square_meters
            << ",\"assembly_name\":\"" << escape_json(row.assembly_name) << "\"}";
    }
    out << "],\"material_takeoff\":[";
    for (std::size_t index = 0; index < material_takeoff.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& row = material_takeoff[index];
        out << "{\"material_id\":" << row.material_id << ",\"name\":\"" << escape_json(row.material_name)
            << "\",\"quantity\":" << row.quantity << ",\"unit\":\"" << row.unit << "\"}";
    }
    out << "],\"material_takeoff_by_category\":[";
    {
        std::map<std::string, double> quantities_by_category;
        for (const auto& row : material_takeoff) {
            const auto* material = get_material(row.material_id);
            const auto category = material == nullptr
                ? std::string{"Unknown"}
                : material_category_label(material->category);
            quantities_by_category[category] += row.quantity;
        }
        auto first_category = true;
        for (const auto& [category, quantity] : quantities_by_category) {
            if (!first_category) {
                out << ',';
            }
            first_category = false;
            out << "{\"category\":\"" << escape_json(category) << "\",\"quantity\":" << quantity << "}";
        }
    }
    out << "]},\"issues\":[";
    for (std::size_t index = 0; index < validation.issues.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& issue = validation.issues[index];
        out << "{\"element_id\":" << issue.element_id
            << ",\"message\":\"" << escape_json(issue.message) << "\"}";
    }
    out << "]}\n";
}

} // namespace tbe::core
