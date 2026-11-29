#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <set>
#include <stdexcept>
#include <unordered_map>
#include <utility>
#include <vector>

namespace tbe::core {
namespace detail {

std::vector<Point2> rectangle_polygon(Point2 center, double width, double depth) {
    const auto half_width = width / 2.0;
    const auto half_depth = depth / 2.0;
    return {
        Point2{.x = center.x - half_width, .y = center.y - half_depth},
        Point2{.x = center.x + half_width, .y = center.y - half_depth},
        Point2{.x = center.x + half_width, .y = center.y + half_depth},
        Point2{.x = center.x - half_width, .y = center.y + half_depth},
    };
}

MeshBuffer extrude_column_mesh(Point2 center, double width, double depth, double height) {
    return extrude_polygon_mesh(rectangle_polygon(center, width, depth), height, 0.0);
}

MeshBuffer extrude_beam_mesh(
    Point2 start,
    Point2 end,
    double width,
    double height,
    double elevation_offset,
    double start_cutback,
    double end_cutback,
    BeamVerticalJustification justification
) {
    const auto raw_length = length(Line2{.start = start, .end = end});
    if (raw_length <= epsilon || width <= 0.0 || height <= 0.0) {
        return {};
    }
    const auto direction = unit_direction(Line2{.start = start, .end = end});
    const auto normal = scale(perpendicular_left(direction), width / 2.0);

    // Apply start and end coping cutbacks (clamped so beam length cannot invert)
    const auto safe_start_cutback = std::max(0.0, start_cutback);
    const auto safe_end_cutback = std::max(0.0, end_cutback);
    auto trimmed_start = start;
    auto trimmed_end = end;
    if (safe_start_cutback + safe_end_cutback < raw_length - 0.01) {
        trimmed_start = add(start, scale(direction, safe_start_cutback));
        trimmed_end = add(end, scale(direction, -safe_end_cutback));
    }

    std::vector<Point2> polygon{
        add(trimmed_start, normal),
        add(trimmed_end, normal),
        add(trimmed_end, scale(normal, -1.0)),
        add(trimmed_start, scale(normal, -1.0)),
    };

    // Calculate vertical base Z based on justification:
    // Top (Standard BIM/Revit): beam bottom is at -height, top is at 0.0
    // Bottom: beam bottom is at 0.0, top is at +height
    // Center: beam is centered around 0.0 (-height/2 to +height/2)
    double base_z = elevation_offset;
    if (justification == BeamVerticalJustification::Top) {
        base_z = elevation_offset - height;
    } else if (justification == BeamVerticalJustification::Center) {
        base_z = elevation_offset - (height * 0.5);
    }

    return extrude_polygon_mesh(polygon, height, base_z);
}

} // namespace detail

using namespace detail;

void Document::set_beam_column_join(ElementId beam_id, ElementId column_id, bool enabled) {
    const auto* beam = find_ptr(beam_id);
    const auto* column = find_ptr(column_id);
    if (beam == nullptr || beam->beam() == nullptr || column == nullptr || column->column() == nullptr) {
        throw std::invalid_argument("join requires a beam and a column");
    }
    const auto relation = std::make_pair(beam_id, column_id);
    const auto found = std::find(beam_column_joins_.begin(), beam_column_joins_.end(), relation);
    if (enabled && found == beam_column_joins_.end()) beam_column_joins_.push_back(relation);
    if (!enabled && found != beam_column_joins_.end()) beam_column_joins_.erase(found);
    invalidate_dependency_graph_cache();
}

void Document::set_beam_elevation_offset(ElementId beam_id, double offset_meters) {
    auto* beam_element = find_ptr(beam_id);
    if (beam_element == nullptr || beam_element->beam() == nullptr) {
        throw std::invalid_argument("set_beam_elevation_offset requires a beam element");
    }
    auto* beam = beam_element->beam();
    if (std::abs(beam->elevation_offset_meters - offset_meters) > epsilon) {
        beam->elevation_offset_meters = offset_meters;
        beam->generated_geometry_dirty = true;
        beam_element->touch();
    }
}

void Document::set_beam_cutbacks(ElementId beam_id, double start_cutback_meters, double end_cutback_meters) {
    if (start_cutback_meters < 0.0 || end_cutback_meters < 0.0) {
        throw std::invalid_argument("beam cutbacks must be non-negative");
    }
    auto* beam_element = find_ptr(beam_id);
    if (beam_element == nullptr || beam_element->beam() == nullptr) {
        throw std::invalid_argument("set_beam_cutbacks requires a beam element");
    }
    auto* beam = beam_element->beam();
    beam->start_cutback_meters = start_cutback_meters;
    beam->end_cutback_meters = end_cutback_meters;
    beam->generated_geometry_dirty = true;
    beam_element->touch();
}

void Document::set_beam_vertical_justification(ElementId beam_id, BeamVerticalJustification justification) {
    auto* beam_element = find_ptr(beam_id);
    if (beam_element == nullptr || beam_element->beam() == nullptr) {
        throw std::invalid_argument("set_beam_vertical_justification requires a beam element");
    }
    auto* beam = beam_element->beam();
    if (beam->vertical_justification != justification) {
        beam->vertical_justification = justification;
        beam->generated_geometry_dirty = true;
        beam_element->touch();
    }
}

void Document::set_structural_wall_cut(ElementId wall_id, ElementId cutter_id, bool enabled, double clearance_meters) {
    if (clearance_meters < 0.0) throw std::invalid_argument("structural cut clearance cannot be negative");
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    auto* cutter = find_ptr(cutter_id);
    const auto is_structural_proxy = [&]() {
        if (cutter == nullptr || cutter->proxy() == nullptr) return false;
        const auto it = cutter->metadata().find("family_category");
        return it != cutter->metadata().end() && (it->second.value == "column" || it->second.value == "structural");
    }();
    if (cutter == nullptr || (cutter->column() == nullptr && cutter->beam() == nullptr && !is_structural_proxy)) {
        throw std::invalid_argument("wall cut requires a column or beam cutter");
    }
    const auto cut_key = std::make_pair(wall_id, cutter_id);
    if (!enabled) {
        disabled_auto_structural_cuts_.insert(cut_key);
    } else if (!resolving_structural_relations_) {
        disabled_auto_structural_cuts_.erase(cut_key);
    }
    auto updated = *wall;
    updated.openings.erase(std::remove_if(updated.openings.begin(), updated.openings.end(), [&](const HostedOpening& opening) {
        return opening.element_id == cutter_id && opening.kind == OpeningKind::StructuralVoid;
    }), updated.openings.end());
    if (enabled) {
        const auto dx = updated.axis.end.x - updated.axis.start.x;
        const auto dy = updated.axis.end.y - updated.axis.start.y;
        const auto length = std::sqrt(dx * dx + dy * dy);
        if (length <= epsilon) throw std::invalid_argument("wall axis is invalid");
        Point2 center{};
        double width{};
        double height{};
        if (const auto* column = cutter->column()) {
            center = column->position;
            width = std::abs(dx / length) * column->width_meters + std::abs(dy / length) * column->depth_meters;
            height = column->height_meters;
        } else if (const auto* beam = cutter->beam()) {
            center = {(beam->start.x + beam->end.x) * 0.5, (beam->start.y + beam->end.y) * 0.5};
            width = beam->width_meters;
            height = beam->height_meters;
        } else if (const auto* proxy = cutter->proxy()) {
            center = proxy->position;
            width = std::abs(dx / length) * proxy->width_meters + std::abs(dy / length) * proxy->depth_meters;
            height = proxy->height_meters;
        }
        const auto offset = ((center.x - updated.axis.start.x) * dx + (center.y - updated.axis.start.y) * dy) / length;
        const auto cutter_level_id = cutter->column() ? cutter->column()->level_id : (cutter->beam() ? cutter->beam()->level_id : cutter->proxy()->level_id);
        const auto cutter_elevation = level_elevation(cutter_level_id);
        const auto wall_base = resolved_wall_base_elevation(updated);
        const auto vertical_offset = std::max(0.0, cutter_elevation - wall_base);
        const auto max_allowed_height = std::max(0.01, resolved_wall_height(updated) - vertical_offset);

        updated.openings.push_back(HostedOpening{
            .element_id = cutter_id,
            .kind = OpeningKind::StructuralVoid,
            .offset_meters = offset,
            .width_meters = width + (2.0 * clearance_meters),
            .height_meters = std::min(height + clearance_meters, max_allowed_height),
            .sill_height_meters = 0.0,
            .vertical_offset_meters = vertical_offset,
        });
        validate_wall_openings(updated);
    }
    wall->openings = std::move(updated.openings);
    mark_wall_dirty(wall_element);
    if (resolving_structural_relations_) {
        // auto_join_structural_elements owns this transaction.  Calling the
        // normal wall refresh path here would re-enter auto_join_walls(),
        // which in turn invokes this resolver again.
        mark_rooms_dirty_for_wall(wall_id);
        touch_related_rooms(wall_id);
        invalidate_dependency_graph_cache();
        return;
    }
    refresh_dependencies_for_wall(wall_id);
}

ElementId Document::create_column(
    ElementId level_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    ElementId material_id
) {
    (void)require_level(level_id);
    if (width_meters <= 0.0 || depth_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("column dimensions must be positive");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("column material does not exist");
    }
    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Column, "Column", ColumnData{
        .level_id = level_id,
        .position = position,
        .width_meters = width_meters,
        .depth_meters = depth_meters,
        .height_meters = height_meters,
        .material_id = material_id,
        .generated_geometry_dirty = false,
        .mesh = extrude_column_mesh(position, width_meters, depth_meters, height_meters),
        .volume_cubic_meters = width_meters * depth_meters * height_meters,
    });
    index_element(id);
    auto_join_structural_elements();
    invalidate_dependency_graph_cache();
    return id;
}

ElementId Document::create_beam(
    ElementId level_id,
    Point2 start,
    Point2 end,
    double width_meters,
    double height_meters,
    ElementId material_id,
    double elevation_offset_meters,
    double start_cutback_meters,
    double end_cutback_meters,
    BeamVerticalJustification vertical_justification
) {
    (void)require_level(level_id);
    const auto beam_length = length(Line2{.start = start, .end = end});
    if (beam_length <= epsilon || width_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("beam dimensions must be positive");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("beam material does not exist");
    }
    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Beam, "Beam", BeamData{
        .level_id = level_id,
        .start = start,
        .end = end,
        .width_meters = width_meters,
        .height_meters = height_meters,
        .material_id = material_id,
        .generated_geometry_dirty = false,
        .mesh = extrude_beam_mesh(start, end, width_meters, height_meters, elevation_offset_meters, start_cutback_meters, end_cutback_meters, vertical_justification),
        .length_meters = beam_length,
        .volume_cubic_meters = beam_length * width_meters * height_meters,
        .elevation_offset_meters = elevation_offset_meters,
        .start_cutback_meters = start_cutback_meters,
        .end_cutback_meters = end_cutback_meters,
        .vertical_justification = vertical_justification,
    });
    index_element(id);
    auto_join_structural_elements();
    invalidate_dependency_graph_cache();
    return id;
}

void Document::auto_join_structural_elements() {
    if (resolving_structural_relations_ || !automatic_wall_join_enabled_) {
        return;
    }
    struct ResolutionScope {
        bool& active;
        ~ResolutionScope() { active = false; }
    } scope{resolving_structural_relations_};
    resolving_structural_relations_ = true;

    // Relations are cheap semantic records. They deliberately do not boolean-
    // union meshes, keeping edits and save/reload deterministic on mobile.
    beam_column_joins_.clear();
    host_relations_.clear();
    for (auto& element : elements_) {
        if (auto* wall = element.wall()) {
            const auto before = wall->openings.size();
            wall->openings.erase(std::remove_if(wall->openings.begin(), wall->openings.end(), [](const HostedOpening& opening) {
                return opening.kind == OpeningKind::StructuralVoid;
            }), wall->openings.end());
            if (wall->openings.size() != before) mark_wall_dirty(element);
        }
    }
    struct ColumnData {
        ElementId id;
        ElementId level_id;
        Point2 pos;
        double width;
        double depth;
        double base_z;
        double top_z;
    };
    std::vector<std::pair<ElementId, double>> all_levels;
    for (const auto& element : elements_) {
        if (const auto* level = element.level()) {
            all_levels.push_back({element.id(), level->elevation_meters});
        }
    }

    std::unordered_map<ElementId, std::vector<ColumnData>> columns_by_level;
    std::vector<ColumnData> all_columns;
    std::unordered_map<ElementId, std::vector<const Element*>> walls_by_level;
    std::unordered_map<ElementId, std::vector<Element*>> beams_by_level;
    for (auto& element : elements_) {
        if (const auto* column = element.column()) {
            const auto elev = level_elevation(column->level_id);
            const ColumnData cd{
                .id = element.id(),
                .level_id = column->level_id,
                .pos = column->position,
                .width = column->width_meters,
                .depth = column->depth_meters,
                .base_z = elev,
                .top_z = elev + column->height_meters,
            };
            columns_by_level[column->level_id].push_back(cd);
            all_columns.push_back(cd);
        } else if (const auto* proxy = element.proxy()) {
            const auto it = element.metadata().find("family_category");
            if (it != element.metadata().end() && (it->second.value == "column" || it->second.value == "structural")) {
                const auto elev = level_elevation(proxy->level_id);
                const ColumnData cd{
                    .id = element.id(),
                    .level_id = proxy->level_id,
                    .pos = proxy->position,
                    .width = proxy->width_meters,
                    .depth = proxy->depth_meters,
                    .base_z = elev,
                    .top_z = elev + proxy->height_meters,
                };
                columns_by_level[proxy->level_id].push_back(cd);
                all_columns.push_back(cd);
            }
        } else if (const auto* wall = element.wall()) {
            walls_by_level[wall->level_id].push_back(&element);
            const auto wall_base_z = resolved_wall_base_elevation(*wall);
            const auto wall_top_z = wall_base_z + resolved_wall_height(*wall);
            for (const auto& [lvl_id, lvl_elev] : all_levels) {
                if (lvl_id == wall->level_id) continue;
                if (lvl_elev >= wall_base_z - 0.05 && lvl_elev < wall_top_z - 0.05) {
                    walls_by_level[lvl_id].push_back(&element);
                } else if (wall->height_mode == WallHeightMode::TopLevel && wall->top_level_id == lvl_id) {
                    walls_by_level[lvl_id].push_back(&element);
                }
            }
        } else if (element.beam() != nullptr) {
            beams_by_level[element.beam()->level_id].push_back(&element);
        }
    }

    LOG_BENCH("auto_join_structural_elements: elements bucketed by level.");

    for (const auto& [level_id, beams] : beams_by_level) {
        for (auto* beam_element : beams) {
            auto* beam = beam_element->beam();
            if (beam == nullptr) continue;
            const auto dx = beam->end.x - beam->start.x;
            const auto dy = beam->end.y - beam->start.y;
            const auto length_squared = dx * dx + dy * dy;
            if (length_squared <= epsilon) continue;

            const auto beam_elev = level_elevation(beam->level_id);
            double beam_base_z = beam_elev + beam->elevation_offset_meters;
            double beam_top_z = beam_base_z;
            if (beam->vertical_justification == BeamVerticalJustification::Top) {
                beam_base_z -= beam->height_meters;
            } else if (beam->vertical_justification == BeamVerticalJustification::Bottom) {
                beam_top_z += beam->height_meters;
            } else { // Center
                beam_base_z -= beam->height_meters * 0.5;
                beam_top_z += beam->height_meters * 0.5;
            }

            double auto_start_cutback = 0.0;
            double auto_end_cutback = 0.0;

            const auto beam_min_x = std::min(beam->start.x, beam->end.x) - 1.0;
            const auto beam_max_x = std::max(beam->start.x, beam->end.x) + 1.0;
            const auto beam_min_y = std::min(beam->start.y, beam->end.y) - 1.0;
            const auto beam_max_y = std::max(beam->start.y, beam->end.y) + 1.0;

            for (const auto& col : all_columns) {
                if (col.pos.x < beam_min_x || col.pos.x > beam_max_x ||
                    col.pos.y < beam_min_y || col.pos.y > beam_max_y) {
                    continue;
                }
                // Check 3D vertical overlap between beam and column so beams are only
                // cut back when a physical column occupies that vertical interval.
                const auto z_overlap = std::min(beam_top_z, col.top_z) - std::max(beam_base_z, col.base_z);
                if (z_overlap < -0.05) {
                    continue;
                }

                const auto t = std::clamp(((col.pos.x - beam->start.x) * dx +
                    (col.pos.y - beam->start.y) * dy) / length_squared, 0.0, 1.0);
                const auto px = beam->start.x + t * dx;
                const auto py = beam->start.y + t * dy;
                const auto distance = std::hypot(col.pos.x - px, col.pos.y - py);
                const auto col_radius = std::max(col.width, col.depth) * 0.5;
                const auto tolerance = (beam->width_meters + std::max(col.width, col.depth)) * 0.5 + 0.02;
                if (distance <= tolerance) {
                    beam_column_joins_.emplace_back(beam_element->id(), col.id);
                    host_relations_.push_back({.host_id = col.id, .guest_id = beam_element->id(), .kind = HostRelationKind::Join, .priority = 100});

                    // Compute coping cutback if the column physically intersects the beam vertically
                    // and its center is near the start or end endpoint.
                    if (z_overlap > 0.001) {
                        const auto dist_to_start = std::hypot(col.pos.x - beam->start.x, col.pos.y - beam->start.y);
                        const auto dist_to_end = std::hypot(col.pos.x - beam->end.x, col.pos.y - beam->end.y);
                        if (dist_to_start <= col_radius + 0.05) {
                            auto_start_cutback = std::max(auto_start_cutback, col_radius);
                        }
                        if (dist_to_end <= col_radius + 0.05) {
                            auto_end_cutback = std::max(auto_end_cutback, col_radius);
                        }
                    }
                }
            }

            // Always synchronize cutbacks with actual column presence
            if (std::abs(beam->start_cutback_meters - auto_start_cutback) > 0.001 ||
                std::abs(beam->end_cutback_meters - auto_end_cutback) > 0.001) {
                beam->start_cutback_meters = auto_start_cutback;
                beam->end_cutback_meters = auto_end_cutback;
                beam->generated_geometry_dirty = true;
            }
        }
    }

    LOG_BENCH("auto_join_structural_elements: beam_column cutbacks done.");

    // Columns precisely embedded in a same-level wall are cut automatically.
    // Beams retain Embed by default: an arbitrary beam crossing a wall is not
    // enough evidence for a destructive structural opening.
    for (const auto& [level_id, columns] : columns_by_level) {
        const auto wall_it = walls_by_level.find(level_id);
        if (wall_it == walls_by_level.end()) continue;
        const auto& level_walls = wall_it->second;

        for (const auto& col : columns) {
            for (const auto* wall_element : level_walls) {
                const auto* wall = wall_element->wall();
                if (wall == nullptr) continue;
                const auto wall_min_x = std::min(wall->axis.start.x, wall->axis.end.x) - 0.5;
                const auto wall_max_x = std::max(wall->axis.start.x, wall->axis.end.x) + 0.5;
                if (col.pos.x < wall_min_x || col.pos.x > wall_max_x) continue;
                const auto wall_min_y = std::min(wall->axis.start.y, wall->axis.end.y) - 0.5;
                const auto wall_max_y = std::max(wall->axis.start.y, wall->axis.end.y) + 0.5;
                if (col.pos.y < wall_min_y || col.pos.y > wall_max_y) continue;

                const auto dx = wall->axis.end.x - wall->axis.start.x;
                const auto dy = wall->axis.end.y - wall->axis.start.y;
                const auto length_squared = dx * dx + dy * dy;
                if (length_squared <= epsilon) continue;
                const auto t = ((col.pos.x - wall->axis.start.x) * dx +
                    (col.pos.y - wall->axis.start.y) * dy) / length_squared;
                if (t <= 0.0 || t >= 1.0) continue;
                const auto px = wall->axis.start.x + t * dx;
                const auto py = wall->axis.start.y + t * dy;
                const auto distance = std::hypot(col.pos.x - px, col.pos.y - py);
                if (distance <= wall->thickness_meters * 0.5 + 0.01) {
                    if (disabled_auto_structural_cuts_.contains(std::make_pair(wall_element->id(), col.id))) {
                        host_relations_.push_back({.host_id = wall_element->id(), .guest_id = col.id, .kind = HostRelationKind::Embed, .priority = 10});
                        continue;
                    }
                    try {
                        set_structural_wall_cut(wall_element->id(), col.id, true);
                        host_relations_.push_back({.host_id = wall_element->id(), .guest_id = col.id, .kind = HostRelationKind::Cut, .priority = 100});
                    } catch (const std::invalid_argument&) {
                        host_relations_.push_back({.host_id = wall_element->id(), .guest_id = col.id, .kind = HostRelationKind::Embed, .priority = 10});
                    }
                }
            }
        }
    }

    // Identify beam-wall intersections. If a beam runs along/over a wall,
    // establish HostRelationKind::Join.
    for (const auto& [level_id, beams] : beams_by_level) {
        const auto wall_it = walls_by_level.find(level_id);
        if (wall_it == walls_by_level.end()) continue;
        const auto& level_walls = wall_it->second;

        for (const auto* beam_element : beams) {
            const auto* beam = beam_element->beam();
            if (beam == nullptr) continue;
            const auto b_dx = beam->end.x - beam->start.x;
            const auto b_dy = beam->end.y - beam->start.y;
            const auto b_len = std::hypot(b_dx, b_dy);
            if (b_len <= epsilon) continue;

            const auto b_min_x = std::min(beam->start.x, beam->end.x) - 1.0;
            const auto b_max_x = std::max(beam->start.x, beam->end.x) + 1.0;
            const auto b_min_y = std::min(beam->start.y, beam->end.y) - 1.0;
            const auto b_max_y = std::max(beam->start.y, beam->end.y) + 1.0;
            const auto beam_elev = level_elevation(beam->level_id);

            for (const auto* wall_element : level_walls) {
                const auto* wall = wall_element->wall();
                if (wall == nullptr) continue;

                const auto w_min_x = std::min(wall->axis.start.x, wall->axis.end.x) - 0.5;
                const auto w_max_x = std::max(wall->axis.start.x, wall->axis.end.x) + 0.5;
                if (b_max_x < w_min_x || b_min_x > w_max_x) continue;

                const auto w_min_y = std::min(wall->axis.start.y, wall->axis.end.y) - 0.5;
                const auto w_max_y = std::max(wall->axis.start.y, wall->axis.end.y) + 0.5;
                if (b_max_y < w_min_y || b_min_y > w_max_y) continue;

                // Check if beam is on the wall's top level or level above base
                bool levels_match = false;
                if (wall->height_mode == WallHeightMode::TopLevel && wall->top_level_id == beam->level_id) {
                    levels_match = true;
                } else {
                    const auto wall_top_elev = level_elevation(wall->level_id) + resolved_wall_height(*wall);
                    if (std::abs(wall_top_elev - beam_elev) <= 0.05) {
                        levels_match = true;
                    }
                }
                if (!levels_match) continue;

                // Check if beam axis is collinear/parallel and overlaps wall axis
                const auto w_dx = wall->axis.end.x - wall->axis.start.x;
                const auto w_dy = wall->axis.end.y - wall->axis.start.y;
                const auto w_len = std::hypot(w_dx, w_dy);
                if (w_len <= epsilon) continue;

                const auto mid_beam = Point2{(beam->start.x + beam->end.x) * 0.5, (beam->start.y + beam->end.y) * 0.5};
                const auto t_w = ((mid_beam.x - wall->axis.start.x) * w_dx + (mid_beam.y - wall->axis.start.y) * w_dy) / (w_len * w_len);
                if (t_w >= -0.1 && t_w <= 1.1) {
                    const auto proj_x = wall->axis.start.x + std::clamp(t_w, 0.0, 1.0) * w_dx;
                    const auto proj_y = wall->axis.start.y + std::clamp(t_w, 0.0, 1.0) * w_dy;
                    const auto dist = std::hypot(mid_beam.x - proj_x, mid_beam.y - proj_y);
                    if (dist <= (wall->thickness_meters + beam->width_meters) * 0.5 + 0.05) {
                        host_relations_.push_back({
                            .host_id = beam_element->id(),
                            .guest_id = wall_element->id(),
                            .kind = HostRelationKind::Join,
                            .priority = 90
                        });
                    }
                }
            }
        }
    }
    std::unordered_map<ElementId, std::vector<ElementId>> stairs_by_top_level;
    std::unordered_map<ElementId, std::vector<ElementId>> stairs_by_base_level;
    for (const auto& element : elements_) {
        if (const auto* stair = element.stair()) {
            if (stair->top_level_id != 0) {
                stairs_by_top_level[stair->top_level_id].push_back(element.id());
            }
            if (stair->base_level_id != 0) {
                stairs_by_base_level[stair->base_level_id].push_back(element.id());
            }
        }
    }

    for (auto& [system_id, system] : floor_systems_) {
        system.stair_opening_ids.clear();
        const auto it = stairs_by_top_level.find(system.level_id);
        if (it != stairs_by_top_level.end()) {
            for (const auto stair_id : it->second) {
                system.stair_opening_ids.push_back(stair_id);
                host_relations_.push_back({.host_id = system_id, .guest_id = stair_id, .kind = HostRelationKind::Host, .priority = 50});
            }
        }
        system.dirty = true;
    }
    for (auto& [system_id, system] : ceiling_systems_) {
        system.stair_opening_ids.clear();
        const auto it = stairs_by_top_level.find(system.level_id);
        if (it != stairs_by_top_level.end()) {
            for (const auto stair_id : it->second) {
                system.stair_opening_ids.push_back(stair_id);
                host_relations_.push_back({.host_id = system_id, .guest_id = stair_id, .kind = HostRelationKind::Host, .priority = 50});
            }
        }
        system.dirty = true;
    }

    // Structural Slab cross-element and multi-story relationships
    for (const auto& element : elements_) {
        const auto* slab = element.slab();
        if (slab == nullptr) continue;
        const auto slab_elev = level_elevation(slab->level_id) + slab->elevation_offset_meters;
        const auto& slab_poly = slab->boundary_polygon;

        // Stairs reaching or originating from this slab
        const auto it_top = stairs_by_top_level.find(slab->level_id);
        if (it_top != stairs_by_top_level.end()) {
            for (const auto stair_id : it_top->second) {
                host_relations_.push_back({.host_id = element.id(), .guest_id = stair_id, .kind = HostRelationKind::Host, .priority = 50});
            }
        }
        const auto it_base = stairs_by_base_level.find(slab->level_id);
        if (it_base != stairs_by_base_level.end()) {
            for (const auto stair_id : it_base->second) {
                host_relations_.push_back({.host_id = element.id(), .guest_id = stair_id, .kind = HostRelationKind::Join, .priority = 40});
            }
        }

        if (slab_poly.size() >= 3) {
            // Columns resting on or supporting this slab
            const auto col_it = columns_by_level.find(slab->level_id);
            if (col_it != columns_by_level.end()) {
                for (const auto& col : col_it->second) {
                    if (point_in_polygon(col.pos, slab_poly)) {
                        host_relations_.push_back({.host_id = element.id(), .guest_id = col.id, .kind = HostRelationKind::Join, .priority = 90});
                    }
                }
            }

            // Walls supporting the slab or resting on it
            const auto wall_it = walls_by_level.find(slab->level_id);
            if (wall_it != walls_by_level.end()) {
                for (const auto* wall_elem : wall_it->second) {
                    const auto* wall = wall_elem->wall();
                    if (wall == nullptr) continue;
                    const auto mid_x = (wall->axis.start.x + wall->axis.end.x) * 0.5;
                    const auto mid_y = (wall->axis.start.y + wall->axis.end.y) * 0.5;
                    if (point_in_polygon({mid_x, mid_y}, slab_poly) ||
                        point_in_polygon(wall->axis.start, slab_poly) ||
                        point_in_polygon(wall->axis.end, slab_poly)) {
                        const auto wall_base = resolved_wall_base_elevation(*wall);
                        const auto wall_top = wall_base + resolved_wall_height(*wall);
                        if (std::abs(wall_top - slab_elev) <= 0.05) {
                            host_relations_.push_back({.host_id = element.id(), .guest_id = wall_elem->id(), .kind = HostRelationKind::Join, .priority = 80});
                        } else if (std::abs(wall_base - slab_elev) <= 0.05) {
                            host_relations_.push_back({.host_id = element.id(), .guest_id = wall_elem->id(), .kind = HostRelationKind::Host, .priority = 75});
                        }
                    }
                }
            }
        }
    }
    LOG_BENCH("auto_join_structural_elements: floor, ceiling, and slab relationships linked.");
    invalidate_dependency_graph_cache();
}

} // namespace tbe::core
