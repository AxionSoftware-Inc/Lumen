#include "EngineApiRenderScenePlan.hpp"

namespace tbe::api::detail {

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


} // namespace tbe::api::detail
