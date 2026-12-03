#include "tbe/core/Document.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <utility>
#include <vector>

#include "DocumentAnalysisInternal.hpp"

namespace tbe::core {

namespace {

using namespace analysis_internal;

bool point_in_polygon_schedule(Point2 pt, const std::vector<Point2>& poly) {
    if (poly.size() < 3) return false;
    constexpr double kBoundaryTol = 1e-6;
    for (std::size_t i = 0, j = poly.size() - 1; i < poly.size(); j = i++) {
        const auto ax = poly[j].x;
        const auto ay = poly[j].y;
        const auto bx = poly[i].x;
        const auto by = poly[i].y;
        const auto dx = bx - ax;
        const auto dy = by - ay;
        const auto len_sq = dx * dx + dy * dy;
        if (len_sq > 1e-12) {
            const auto t = std::clamp(((pt.x - ax) * dx + (pt.y - ay) * dy) / len_sq, 0.0, 1.0);
            const auto px = ax + t * dx;
            const auto py = ay + t * dy;
            if (std::hypot(pt.x - px, pt.y - py) <= kBoundaryTol) {
                return false;
            }
        }
    }
    bool inside = false;
    for (std::size_t i = 0, j = poly.size() - 1; i < poly.size(); j = i++) {
        const auto xi = poly[i].x;
        const auto yi = poly[i].y;
        const auto xj = poly[j].x;
        const auto yj = poly[j].y;
        const bool intersect = ((yi > pt.y) != (yj > pt.y)) &&
            (pt.x < (xj - xi) * (pt.y - yi) / ((yj - yi) == 0.0 ? 1e-12 : (yj - yi)) + xi);
        if (intersect) inside = !inside;
    }
    return inside;
}

std::pair<double, double> schedule_beam_z_interval(
    const BeamData& beam,
    double level_elev
) noexcept {
    double base_z = level_elev + beam.elevation_offset_meters;
    double top_z = base_z;
    if (beam.vertical_justification == BeamVerticalJustification::Top) {
        base_z -= beam.height_meters;
    } else if (beam.vertical_justification == BeamVerticalJustification::Bottom) {
        top_z += beam.height_meters;
    } else {
        base_z -= beam.height_meters * 0.5;
        top_z += beam.height_meters * 0.5;
    }
    return {base_z, top_z};
}

} // namespace

std::vector<WallRoomAdjacency> Document::wall_room_adjacencies() const {
    std::vector<WallRoomAdjacency> rows;
    std::map<ElementId, std::vector<WallRoomAdjacency>> by_wall;
    for (const auto& element : elements_) {
        const auto* room = element.room();
        if (room == nullptr) {
            continue;
        }

        for (const auto wall_id : room->boundary_wall_ids) {
            const auto* wall_element = find_ptr(wall_id);
            const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
            if (wall == nullptr) {
                continue;
            }

            const auto polygon = room->centerline_boundary_polygon;
            auto side = WallRoomSide::Exterior;
            if (polygon.size() >= 2) {
                const auto center = Point2{
                    .x = (wall->axis.start.x + wall->axis.end.x) / 2.0,
                    .y = (wall->axis.start.y + wall->axis.end.y) / 2.0,
                };
                const auto probe = is_vertical(wall->axis)
                    ? Point2{.x = center.x + 0.01, .y = center.y}
                    : Point2{.x = center.x, .y = center.y + 0.01};
                auto inside = false;
                for (std::size_t i = 0, j = polygon.size() - 1; i < polygon.size(); j = i++) {
                    const auto intersect = ((polygon[i].y > probe.y) != (polygon[j].y > probe.y)) &&
                        (probe.x < (polygon[j].x - polygon[i].x) * (probe.y - polygon[i].y) / (polygon[j].y - polygon[i].y + epsilon) + polygon[i].x);
                    if (intersect) {
                        inside = !inside;
                    }
                }
                if (is_vertical(wall->axis)) {
                    side = inside ? WallRoomSide::Right : WallRoomSide::Left;
                } else {
                    side = inside ? WallRoomSide::Left : WallRoomSide::Right;
                }
            }

            by_wall[wall_id].push_back(WallRoomAdjacency{
                .wall_id = wall_id,
                .room_id = element.id(),
                .side = side,
            });
        }
    }
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall == nullptr) {
            continue;
        }
        auto& entries = by_wall[element.id()];
        if (entries.empty()) {
            entries.push_back(WallRoomAdjacency{
                .wall_id = element.id(),
                .room_id = 0,
                .side = WallRoomSide::Exterior,
            });
        } else if (entries.size() == 1) {
            entries.push_back(WallRoomAdjacency{
                .wall_id = element.id(),
                .room_id = 0,
                .side = WallRoomSide::Exterior,
            });
        }
        for (const auto& entry : entries) {
            rows.push_back(entry);
        }
    }
    return rows;
}

std::vector<WallScheduleRow> Document::generate_wall_schedule() const {
    std::vector<WallScheduleRow> rows;
    const auto adjacencies = wall_room_adjacencies();
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall == nullptr) {
            continue;
        }

        const auto length_meters = line_length(wall->axis);
        const auto resolved_height = resolved_wall_height(*wall);
        const auto gross_area = length_meters * resolved_height;
        auto opening_area = 0.0;
        for (const auto& opening : wall->openings) {
            opening_area += opening.width_meters * opening.height_meters;
        }
        const auto net_area = std::max(0.0, gross_area - opening_area);
        std::map<ElementId, double> material_volumes;
        if (const auto* wall_type = get_wall_type(wall->wall_type_id)) {
            for (const auto& layer : wall_type->layers) {
                material_volumes[layer.material_id] += net_area * layer.thickness_meters;
            }
        } else if (const auto* assembly = get_layered_assembly(wall->assembly_id);
                   assembly != nullptr && assembly->kind == LayeredAssemblyKind::Wall) {
            for (const auto& layer : assembly->layers) {
                material_volumes[layer.material_id] += net_area * layer.thickness_meters;
            }
        }
        std::map<ElementId, double> material_costs;
        for (const auto& [material_id, volume] : material_volumes) {
            const auto* material = get_material(material_id);
            if (material != nullptr && material->unit_cost.has_value()) {
                material_costs[material_id] = volume * *material->unit_cost;
            }
        }
        const auto room_count = std::count_if(adjacencies.begin(), adjacencies.end(), [&](const WallRoomAdjacency& adjacency) {
            return adjacency.wall_id == element.id() && adjacency.room_id != 0;
        });
        rows.push_back(WallScheduleRow{
            .wall_id = element.id(),
            .level_id = wall->level_id,
            .wall_type_id = wall->wall_type_id,
            .wall_type_name = wall->wall_type_id != 0
                ? wall_type_name(wall->wall_type_id)
                : layered_assembly_name(wall->assembly_id),
            .length_meters = length_meters,
            .thickness_meters = wall_thickness(*wall),
            .height_meters = resolved_height,
            .gross_area_square_meters = gross_area,
            .opening_area_square_meters = opening_area,
            .net_area_square_meters = net_area,
            .gross_volume_cubic_meters = gross_area * wall_thickness(*wall),
            .net_volume_cubic_meters = net_area * wall_thickness(*wall),
            .interior_finish_area_square_meters = room_count == 0 ? 0.0 : net_area * static_cast<double>(std::min<std::size_t>(room_count, 2)),
            .exterior_finish_area_square_meters = room_count < 2 ? net_area : 0.0,
            .material_volume_by_id = std::move(material_volumes),
            .material_cost_by_id = std::move(material_costs),
        });
    }
    return rows;
}

std::vector<OpeningScheduleRow> Document::generate_opening_schedule() const {
    std::vector<OpeningScheduleRow> rows;
    for (const auto& element : elements_) {
        if (const auto* door = element.door()) {
            rows.push_back(OpeningScheduleRow{
                .element_id = element.id(),
                .type = OpeningKind::Door,
                .host_wall_id = door->host_wall_id,
                .width_meters = door->width_meters,
                .height_meters = door->height_meters,
                .area_square_meters = door->width_meters * door->height_meters,
                .level_id = door->level_id,
            });
        } else if (const auto* window = element.window()) {
            rows.push_back(OpeningScheduleRow{
                .element_id = element.id(),
                .type = OpeningKind::Window,
                .host_wall_id = window->host_wall_id,
                .width_meters = window->width_meters,
                .height_meters = window->height_meters,
                .area_square_meters = window->width_meters * window->height_meters,
                .level_id = window->level_id,
            });
        }
    }
    return rows;
}

std::vector<RoomScheduleRow> Document::generate_room_schedule() const {
    std::vector<RoomScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* room = element.room();
        if (room == nullptr) {
            continue;
        }
        rows.push_back(RoomScheduleRow{
            .room_id = element.id(),
            .level_id = room->level_id,
            .centerline_area_square_meters = room->centerline_area_square_meters,
            .interior_area_square_meters = room->interior_area_square_meters,
            .interior_perimeter_meters = room->interior_perimeter_meters,
            .baseboard_length_meters = room->baseboard_length_meters,
            .floor_finish_area_square_meters = room->floor_finish_area_square_meters,
            .ceiling_area_square_meters = room->ceiling_area_square_meters,
            .interior_wall_finish_area_square_meters = room->interior_wall_finish_area_square_meters,
        });
    }
    return rows;
}

std::vector<SlabScheduleRow> Document::generate_slab_schedule() const {
    std::vector<SlabScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* slab = element.slab();
        if (slab == nullptr) {
            continue;
        }
        std::string label;
        if (slab->assembly_id != 0) {
            label = layered_assembly_name(slab->assembly_id);
        } else if (slab->material_id != 0) {
            const auto* material = get_material(slab->material_id);
            label = material == nullptr ? std::string{} : material->name;
        }
        auto material_volumes = slab->assembly_id == 0 || get_layered_assembly(slab->assembly_id) == nullptr
            ? (slab->material_id == 0
                ? std::map<ElementId, double>{}
                : std::map<ElementId, double>{{slab->material_id, slab->area_square_meters * slab->thickness_meters}})
            : [&]() {
                std::map<ElementId, double> quantities;
                for (const auto& layer : get_layered_assembly(slab->assembly_id)->layers) {
                    quantities[layer.material_id] += slab->area_square_meters * layer.thickness_meters;
                }
                return quantities;
            }();
        std::map<ElementId, double> material_costs;
        for (const auto& [material_id, volume] : material_volumes) {
            const auto* material = get_material(material_id);
            if (material != nullptr && material->unit_cost.has_value()) {
                material_costs[material_id] = volume * *material->unit_cost;
            }
        }
        const auto gross_area = slab->area_square_meters > 0.0
            ? slab->area_square_meters
            : polygon_area(slab->boundary_polygon);
        const auto gross_volume = slab->volume_cubic_meters > 0.0
            ? slab->volume_cubic_meters
            : gross_area * slab->thickness_meters;

        double slab_level_elev = 0.0;
        if (const auto* lvl_elem = find_ptr(slab->level_id);
            lvl_elem != nullptr && lvl_elem->level() != nullptr) {
            slab_level_elev = lvl_elem->level()->elevation_meters;
        }
        const auto slab_base_z = slab_level_elev + slab->elevation_offset_meters;
        const auto slab_top_z = slab_base_z + slab->thickness_meters;

        double deducted_volume = 0.0;
        if (slab->boundary_polygon.size() >= 3 && gross_volume > epsilon) {
            for (const auto& candidate : elements_) {
                if (const auto* col = candidate.column()) {
                    if (!point_in_polygon_schedule(col->position, slab->boundary_polygon)) {
                        continue;
                    }
                    double col_base_z = 0.0;
                    if (const auto* clvl = find_ptr(col->level_id);
                        clvl != nullptr && clvl->level() != nullptr) {
                        col_base_z = clvl->level()->elevation_meters;
                    }
                    const auto col_top_z = col_base_z + col->height_meters;
                    const auto overlap_z =
                        std::min(slab_top_z, col_top_z) - std::max(slab_base_z, col_base_z);
                    if (overlap_z > 0.001) {
                        deducted_volume += col->width_meters * col->depth_meters * overlap_z;
                    }
                } else if (const auto* beam = candidate.beam()) {
                    const Point2 mid{
                        .x = (beam->start.x + beam->end.x) * 0.5,
                        .y = (beam->start.y + beam->end.y) * 0.5,
                    };
                    if (!point_in_polygon_schedule(mid, slab->boundary_polygon)) {
                        continue;
                    }
                    double beam_lvl_elev = 0.0;
                    if (const auto* blvl = find_ptr(beam->level_id);
                        blvl != nullptr && blvl->level() != nullptr) {
                        beam_lvl_elev = blvl->level()->elevation_meters;
                    }
                    const auto [b_base_z, b_top_z] =
                        schedule_beam_z_interval(*beam, beam_lvl_elev);
                    const auto overlap_z =
                        std::min(slab_top_z, b_top_z) - std::max(slab_base_z, b_base_z);
                    if (overlap_z > 0.001) {
                        const auto raw_len = line_length(Line2{.start = beam->start, .end = beam->end});
                        const auto effective_len = std::max(
                            0.0,
                            raw_len - std::max(0.0, beam->start_cutback_meters) -
                                std::max(0.0, beam->end_cutback_meters)
                        );
                        deducted_volume += beam->width_meters * effective_len * overlap_z;
                    }
                }
            }
        }
        const auto net_volume = std::max(0.0, gross_volume - deducted_volume);
        if (deducted_volume > epsilon && gross_volume > epsilon) {
            const auto ratio = net_volume / gross_volume;
            for (auto& [mat_id, mat_vol] : material_volumes) {
                mat_vol *= ratio;
            }
            material_costs.clear();
            for (const auto& [material_id, volume] : material_volumes) {
                const auto* material = get_material(material_id);
                if (material != nullptr && material->unit_cost.has_value()) {
                    material_costs[material_id] = volume * *material->unit_cost;
                }
            }
        }

        rows.push_back(SlabScheduleRow{
            .slab_id = element.id(),
            .level_id = slab->level_id,
            .area_square_meters = gross_area,
            .thickness_meters = slab->thickness_meters,
            .volume_cubic_meters = net_volume,
            .material_or_assembly_name = std::move(label),
            .material_volume_by_id = std::move(material_volumes),
            .material_cost_by_id = std::move(material_costs),
        });
    }
    return rows;
}

std::vector<ColumnScheduleRow> Document::generate_column_schedule() const {
    std::vector<ColumnScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* column = element.column();
        if (column == nullptr) {
            continue;
        }
        const auto* material = get_material(column->material_id);
        rows.push_back(ColumnScheduleRow{
            .column_id = element.id(),
            .level_id = column->level_id,
            .width_meters = column->width_meters,
            .depth_meters = column->depth_meters,
            .height_meters = column->height_meters,
            .volume_cubic_meters = column->volume_cubic_meters > 0.0 ? column->volume_cubic_meters : column->width_meters * column->depth_meters * column->height_meters,
            .material_name = material == nullptr ? std::string{} : material->name,
        });
    }
    return rows;
}

std::vector<BeamScheduleRow> Document::generate_beam_schedule() const {
    std::vector<BeamScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* beam = element.beam();
        if (beam == nullptr) {
            continue;
        }
        const auto* material = get_material(beam->material_id);
        const auto beam_length = beam->length_meters > 0.0 ? beam->length_meters : line_length(Line2{.start = beam->start, .end = beam->end});
        rows.push_back(BeamScheduleRow{
            .beam_id = element.id(),
            .level_id = beam->level_id,
            .length_meters = beam_length,
            .width_meters = beam->width_meters,
            .height_meters = beam->height_meters,
            .volume_cubic_meters = beam->volume_cubic_meters > 0.0 ? beam->volume_cubic_meters : beam_length * beam->width_meters * beam->height_meters,
            .material_name = material == nullptr ? std::string{} : material->name,
        });
    }
    return rows;
}

std::vector<StairScheduleRow> Document::generate_stair_schedule() const {
    std::vector<StairScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* stair = element.stair();
        if (stair == nullptr) {
            continue;
        }
        const auto* material = get_material(stair->material_id);
        rows.push_back(StairScheduleRow{
            .stair_id = element.id(),
            .base_level_id = stair->base_level_id,
            .top_level_id = stair->top_level_id,
            .width_meters = stair->width_meters,
            .total_rise_meters = stair->total_rise_meters,
            .total_run_meters = stair->total_run_meters,
            .riser_count = stair->riser_count,
            .tread_count = stair->tread_count,
            .footprint_area_square_meters = stair->footprint_area_square_meters > 0.0 ? stair->footprint_area_square_meters : stair->width_meters * stair->total_run_meters,
            .volume_cubic_meters = stair->volume_cubic_meters > 0.0 ? stair->volume_cubic_meters : (stair->width_meters * stair->total_run_meters * stair->total_rise_meters / 2.0),
            .material_name = material == nullptr ? std::string{} : material->name,
        });
    }
    return rows;
}

std::vector<FloorFinishScheduleRow> Document::generate_floor_finish_schedule() const {
    std::vector<FloorFinishScheduleRow> rows;
    for (const auto& [system_id, system] : floor_systems_) {
        FloorFinishScheduleRow row{
            .floor_system_id = system_id,
            .room_id = system.room_id,
            .area_square_meters = system.area_square_meters,
            .assembly_name = layered_assembly_name(system.assembly_id),
        };
        if (const auto* assembly = get_layered_assembly(system.assembly_id)) {
            for (const auto& layer : assembly->layers) {
                row.layer_quantities[layer.material_id] += system.area_square_meters * layer.thickness_meters;
            }
        }
        rows.push_back(std::move(row));
    }
    return rows;
}

std::vector<CeilingScheduleRow> Document::generate_ceiling_schedule() const {
    std::vector<CeilingScheduleRow> rows;
    for (const auto& [system_id, system] : ceiling_systems_) {
        CeilingScheduleRow row{
            .ceiling_system_id = system_id,
            .room_id = system.room_id,
            .area_square_meters = system.area_square_meters,
            .assembly_name = layered_assembly_name(system.assembly_id),
        };
        if (const auto* assembly = get_layered_assembly(system.assembly_id)) {
            for (const auto& layer : assembly->layers) {
                row.layer_quantities[layer.material_id] += system.area_square_meters * layer.thickness_meters;
            }
        }
        rows.push_back(std::move(row));
    }
    return rows;
}

std::vector<RoofScheduleRow> Document::generate_roof_schedule() const {
    std::vector<RoofScheduleRow> rows;
    for (const auto& element : elements_) {
        const auto* roof = element.roof();
        if (roof == nullptr) {
            continue;
        }
        std::string label;
        if (roof->assembly_id != 0) {
            label = layered_assembly_name(roof->assembly_id);
        } else if (roof->material_id != 0) {
            const auto* material = get_material(roof->material_id);
            label = material == nullptr ? std::string{} : material->name;
        }
        rows.push_back(RoofScheduleRow{
            .roof_id = element.id(),
            .level_id = roof->level_id,
            .roof_type = roof->roof_type,
            .area_square_meters = roof->area_square_meters > 0.0 ? roof->area_square_meters : resolved_roof_surface_area(*roof),
            .thickness_meters = roof->thickness_meters,
            .volume_cubic_meters = roof->volume_cubic_meters > 0.0 ? roof->volume_cubic_meters : resolved_roof_surface_area(*roof) * roof->thickness_meters,
            .material_or_assembly_name = std::move(label),
        });
    }
    return rows;
}

} // namespace tbe::core
