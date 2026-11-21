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

void Document::set_wall_axis_with_joins(ElementId wall_id, Line2 axis) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall->arc.has_value()) {
        throw std::invalid_argument("curved wall requires an arc geometry edit");
    }
    validate_wall_axis(axis, wall->thickness_meters, resolved_wall_height(*wall));

    struct AxisUpdate {
        ElementId id{};
        Line2 before{};
        Line2 after{};
    };
    std::vector<AxisUpdate> updates{
        AxisUpdate{.id = wall_id, .before = wall->axis, .after = axis},
    };
    const auto raw_start_delta = subtract(axis.start, wall->axis.start);
    const auto raw_end_delta = subtract(axis.end, wall->axis.end);
    const auto input_is_translation = std::abs(raw_start_delta.x - raw_end_delta.x) <= epsilon &&
        std::abs(raw_start_delta.y - raw_end_delta.y) <= epsilon;

    // Endpoint drags are allowed to be a few pixels inaccurate on touch. If
    // the moved endpoint lands close to another wall's endpoint or line,
    // resolve that contact before the join graph is rebuilt. Otherwise the
    // two walls can be recorded as joined at a shallow diagonal intersection
    // even though the user's intention was a perpendicular/T connection.
    // Body translations must preserve rigid deltas across both endpoints so
    // attached neighbors are never detached by an asymmetric endpoint snap.
    if (!input_is_translation && (
        std::abs(axis.start.x - wall->axis.start.x) > epsilon ||
        std::abs(axis.start.y - wall->axis.start.y) > epsilon ||
        std::abs(axis.end.x - wall->axis.end.x) > epsilon ||
        std::abs(axis.end.y - wall->axis.end.y) > epsilon)) {
        constexpr double endpoint_snap_tolerance_meters = 0.35;
        const auto point_on_segment = [](Point2 point, Line2 line) {
            return between(point.x, line.start.x, line.end.x) &&
                between(point.y, line.start.y, line.end.y);
        };
        const auto distance = [](Point2 first, Point2 second) {
            return std::hypot(first.x - second.x, first.y - second.y);
        };
        const auto moved_start = distance(axis.start, wall->axis.start) > epsilon;
        const auto moved_end = distance(axis.end, wall->axis.end) > epsilon;
        auto snap_endpoint = [&](Point2& endpoint, Point2 original_endpoint, bool moved, bool disallow_join) {
            if (!moved || disallow_join) return;
            auto best_distance = endpoint_snap_tolerance_meters;
            std::optional<Point2> best;
            for (const auto& other_element : elements_) {
                const auto* other_wall = other_element.wall();
                if (other_wall == nullptr || other_element.id() == wall_id ||
                    other_wall->level_id != wall->level_id) {
                    continue;
                }
                for (const auto candidate : {other_wall->axis.start, other_wall->axis.end}) {
                    if (distance(endpoint, original_endpoint) > 0.20 &&
                        distance(candidate, original_endpoint) <= 0.20) {
                        continue;
                    }
                    const auto candidate_distance = distance(endpoint, candidate);
                    if (candidate_distance < best_distance) {
                        best_distance = candidate_distance;
                        best = candidate;
                    }
                }
                const auto intersection = line_intersection(axis, other_wall->axis);
                if (intersection.has_value() && point_on_segment(*intersection, other_wall->axis)) {
                    if (distance(endpoint, original_endpoint) > 0.20 &&
                        distance(*intersection, original_endpoint) <= 0.20) {
                        continue;
                    }
                    const auto intersection_distance = distance(endpoint, *intersection);
                    if (intersection_distance < best_distance) {
                        best_distance = intersection_distance;
                        best = intersection;
                    }
                }
            }
            if (best.has_value()) endpoint = *best;
        };
        snap_endpoint(axis.start, wall->axis.start, moved_start, wall->disallow_join_start);
        snap_endpoint(axis.end, wall->axis.end, moved_end, wall->disallow_join_end);
        updates.front().after = axis;
    }
    const auto translate = [](Point2 point, Point2 delta) {
        return Point2{.x = point.x + delta.x, .y = point.y + delta.y};
    };
    const auto source = updates.front();
    const auto start_delta = subtract(source.after.start, source.before.start);
    const auto end_delta = subtract(source.after.end, source.before.end);
    const auto is_translation = std::abs(start_delta.x - end_delta.x) <= epsilon &&
        std::abs(start_delta.y - end_delta.y) <= epsilon;
    const auto source_axis = wall->axis;
    const auto source_level_id = wall->level_id;

    // A wall move carries immediately joined endpoints with it. For rigid
    // translations, intersecting walls are extended/trimmed along their axis
    // (preserving angled orientations). For endpoint edits, joined corners
    // follow the moved endpoint so junctions stay closed like in Revit.
    // The graph is intentionally not recursively walked beyond immediately
    // joined neighbors.
    constexpr double joined_endpoint_tolerance_meters = 0.35;
    if (is_translation) {
        const auto endpoint_distance = [](Point2 point, Line2 line) {
            return std::min(
                length(Line2{.start = point, .end = line.start}),
                length(Line2{.start = point, .end = line.end})
            );
        };
        const auto point_on_segment = [](Point2 point, Line2 line) {
            return between(point.x, line.start.x, line.end.x) &&
                between(point.y, line.start.y, line.end.y);
        };

        // Resolve immediate attachment from the pre-move axes instead of
        // trusting a possibly stale serialized join list. A body move carries
        // an attached endpoint even when it slightly overruns a T host; it
        // never walks beyond that directly attached wall.
        for (const auto& other_element : elements_) {
            const auto* other_wall = other_element.wall();
            if (other_wall == nullptr || other_element.id() == wall_id ||
                other_wall->level_id != source_level_id) {
                continue;
            }
            const auto intersection = line_intersection(source_axis, other_wall->axis);
            if (!intersection.has_value()) continue;

            const auto source_on_segment = point_on_segment(*intersection, source_axis);
            const auto other_on_segment = point_on_segment(*intersection, other_wall->axis);
            const auto source_near_endpoint =
                endpoint_distance(*intersection, source_axis) <= joined_endpoint_tolerance_meters;
            const auto other_near_endpoint =
                endpoint_distance(*intersection, other_wall->axis) <= joined_endpoint_tolerance_meters;
            if ((!source_on_segment && !source_near_endpoint) ||
                (!other_on_segment && !other_near_endpoint) ||
                !other_near_endpoint) {
                continue;
            }

            auto other_axis = other_wall->axis;
            const auto start_distance = length(Line2{
                .start = other_axis.start, .end = *intersection});
            const auto end_distance = length(Line2{
                .start = other_axis.end, .end = *intersection});
            const bool start_attached = (start_distance <= end_distance &&
                start_distance <= joined_endpoint_tolerance_meters);
            const bool end_attached = (!start_attached && end_distance <= joined_endpoint_tolerance_meters);
            if (!start_attached && !end_attached) {
                continue;
            }
            if (start_attached && other_wall->disallow_join_start) continue;
            if (end_attached && other_wall->disallow_join_end) continue;

            // Project along other_wall's own axis to the moved wall line so
            // angled/perpendicular walls lengthen or shorten along their own
            // ray without tilting or skewing.
            const auto new_intersection = line_intersection(source.after, other_wall->axis);
            if (new_intersection.has_value()) {
                const auto fixed_pt = start_attached ? other_axis.end : other_axis.start;
                const auto orig_vec = subtract(start_attached ? other_axis.start : other_axis.end, fixed_pt);
                const auto new_vec = subtract(*new_intersection, fixed_pt);
                const double dot = (orig_vec.x * new_vec.x) + (orig_vec.y * new_vec.y);
                if (dot > epsilon && length(Line2{.start = fixed_pt, .end = *new_intersection}) >= 0.15) {
                    if (start_attached) other_axis.start = *new_intersection;
                    else other_axis.end = *new_intersection;
                } else {
                    if (start_attached) other_axis.start = translate(other_axis.start, start_delta);
                    else other_axis.end = translate(other_axis.end, start_delta);
                }
            } else {
                if (start_attached) other_axis.start = translate(other_axis.start, start_delta);
                else other_axis.end = translate(other_axis.end, start_delta);
            }

            updates.push_back(AxisUpdate{
                .id = other_element.id(),
                .before = other_wall->axis,
                .after = other_axis,
            });
        }
    } else {
        // Endpoint handle move: directly attached corners move together with
        // the dragged endpoint so junctions stay connected.
        const bool start_moved = (std::abs(start_delta.x) > epsilon || std::abs(start_delta.y) > epsilon);
        const bool end_moved = (std::abs(end_delta.x) > epsilon || std::abs(end_delta.y) > epsilon);

        for (const auto& other_element : elements_) {
            const auto* other_wall = other_element.wall();
            if (other_wall == nullptr || other_element.id() == wall_id ||
                other_wall->level_id != source_level_id) {
                continue;
            }
            auto other_axis = other_wall->axis;
            bool changed = false;

            if (start_moved && !wall->disallow_join_start) {
                if (!other_wall->disallow_join_start &&
                    length(Line2{.start = other_axis.start, .end = source.before.start}) <= joined_endpoint_tolerance_meters) {
                    other_axis.start = source.after.start;
                    changed = true;
                }
                if (!other_wall->disallow_join_end &&
                    length(Line2{.start = other_axis.end, .end = source.before.start}) <= joined_endpoint_tolerance_meters) {
                    other_axis.end = source.after.start;
                    changed = true;
                }
            }

            if (end_moved && !wall->disallow_join_end) {
                if (!other_wall->disallow_join_start &&
                    length(Line2{.start = other_axis.start, .end = source.before.end}) <= joined_endpoint_tolerance_meters) {
                    other_axis.start = source.after.end;
                    changed = true;
                }
                if (!other_wall->disallow_join_end &&
                    length(Line2{.start = other_axis.end, .end = source.before.end}) <= joined_endpoint_tolerance_meters) {
                    other_axis.end = source.after.end;
                    changed = true;
                }
            }

            if (changed) {
                updates.push_back(AxisUpdate{
                    .id = other_element.id(),
                    .before = other_wall->axis,
                    .after = other_axis,
                });
            }
        }
    }

    // Validate connected edits. A body translation of a wall must not collapse or
    // invert any immediately joined neighbor; reject the entire mutation so no
    // wall is left partially moved or inverted.
    for (std::size_t i = 1; i < updates.size(); ++i) {
        const auto& update = updates[i];
        auto& element = require_wall(update.id);
        auto* candidate = element.wall();
        auto checked = *candidate;
        checked.axis = update.after;
        validate_wall_axis(update.after, candidate->thickness_meters, resolved_wall_height(checked));
        validate_wall_openings(checked);
        const auto before_direction = subtract(update.before.end, update.before.start);
        const auto after_direction = subtract(update.after.end, update.after.start);
        const auto direction_dot = (before_direction.x * after_direction.x) +
            (before_direction.y * after_direction.y);
        if (direction_dot <= epsilon) {
            throw std::invalid_argument(
                "wall move would invert or collapse an immediately joined wall");
        }
    }

    for (const auto& update : updates) {
        auto& element = require_wall(update.id);
        element.wall()->axis = update.after;
        mark_wall_dirty(element);
        for (auto& related : elements_) {
            auto* roof = related.roof();
            if (roof != nullptr && std::find(roof->source_wall_ids.begin(), roof->source_wall_ids.end(), update.id) != roof->source_wall_ids.end()) {
                roof->generated_geometry_dirty = true;
                related.touch();
            }
        }
        refresh_dependencies_for_wall(update.id);
    }
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    invalidate_dependency_graph_cache();
}

void Document::set_wall_join_allowed(ElementId wall_id, bool start_allowed, bool end_allowed) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (wall == nullptr) return;

    wall->disallow_join_start = !start_allowed;
    wall->disallow_join_end = !end_allowed;

    if (!start_allowed || !end_allowed) {
        std::vector<WallJoin> kept_joins;
        for (const auto& join : wall->joins) {
            const auto dist_start = length(Line2{.start = wall->axis.start, .end = join.point});
            const auto dist_end = length(Line2{.start = wall->axis.end, .end = join.point});
            const auto is_start = dist_start <= dist_end;
            if ((is_start && !start_allowed) || (!is_start && !end_allowed)) {
                if (auto* other = find_ptr(join.other_wall_id)) {
                    if (auto* other_wall = other->wall()) {
                        other_wall->joins.erase(
                            std::remove_if(other_wall->joins.begin(), other_wall->joins.end(),
                                [&](const WallJoin& other_join) {
                                    return other_join.other_wall_id == wall_id;
                                }),
                            other_wall->joins.end()
                        );
                        mark_wall_dirty(*other);
                    }
                }
                continue;
            }
            kept_joins.push_back(join);
        }
        wall->joins = std::move(kept_joins);
    }

    mark_wall_dirty(wall_element);
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    regenerate_dirty_geometry();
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

void Document::auto_join_walls() {
    constexpr double endpoint_join_tolerance_meters = 0.35;

    std::unordered_map<ElementId, std::vector<Element*>> walls_by_level;
    for (auto& element : elements_) {
        if (auto* wall = element.wall()) {
            if (!wall->joins.empty()) {
                wall->joins.clear();
                mark_wall_dirty(element);
            }
            walls_by_level[wall->level_id].push_back(&element);
        }
    }

    for (auto& [level_id, walls] : walls_by_level) {
        const auto count = walls.size();
        for (std::size_t i = 0; i < count; ++i) {
            auto* first = walls[i];
            auto* first_wall = first->wall();
            if (first_wall == nullptr) {
                continue;
            }

            const auto first_min_x = std::min(first_wall->axis.start.x, first_wall->axis.end.x) - endpoint_join_tolerance_meters;
            const auto first_max_x = std::max(first_wall->axis.start.x, first_wall->axis.end.x) + endpoint_join_tolerance_meters;
            const auto first_min_y = std::min(first_wall->axis.start.y, first_wall->axis.end.y) - endpoint_join_tolerance_meters;
            const auto first_max_y = std::max(first_wall->axis.start.y, first_wall->axis.end.y) + endpoint_join_tolerance_meters;

            for (std::size_t j = i + 1; j < count; ++j) {
                auto* second = walls[j];
                auto* second_wall = second->wall();
                if (second_wall == nullptr) {
                    continue;
                }

                const auto second_min_x = std::min(second_wall->axis.start.x, second_wall->axis.end.x) - endpoint_join_tolerance_meters;
                const auto second_max_x = std::max(second_wall->axis.start.x, second_wall->axis.end.x) + endpoint_join_tolerance_meters;
                if (first_max_x < second_min_x || second_max_x < first_min_x) continue;

                const auto second_min_y = std::min(second_wall->axis.start.y, second_wall->axis.end.y) - endpoint_join_tolerance_meters;
                const auto second_max_y = std::max(second_wall->axis.start.y, second_wall->axis.end.y) + endpoint_join_tolerance_meters;
                if (first_max_y < second_min_y || second_max_y < first_min_y) continue;

            // A curved wall's axis is an endpoint chord, not its visible
            // centerline. Never run the straight-line intersection/mitre
            // solver against that chord: it can pull the curve endpoint to a
            // false crossing and corrupt the authored arc. Curved walls only
            // participate in safe end-to-end joins for now.
            if (first_wall->arc.has_value() || second_wall->arc.has_value()) {
                auto closest_distance = endpoint_join_tolerance_meters;
                std::optional<Point2> first_contact;
                std::optional<Point2> second_contact;
                for (const auto first_point : {first_wall->axis.start, first_wall->axis.end}) {
                    if (first_point.x == first_wall->axis.start.x && first_point.y == first_wall->axis.start.y && first_wall->disallow_join_start) continue;
                    if (first_point.x == first_wall->axis.end.x && first_point.y == first_wall->axis.end.y && first_wall->disallow_join_end) continue;
                    for (const auto second_point : {second_wall->axis.start, second_wall->axis.end}) {
                        if (second_point.x == second_wall->axis.start.x && second_point.y == second_wall->axis.start.y && second_wall->disallow_join_start) continue;
                        if (second_point.x == second_wall->axis.end.x && second_point.y == second_wall->axis.end.y && second_wall->disallow_join_end) continue;
                        const auto distance = length(Line2{.start = first_point, .end = second_point});
                        if (distance <= closest_distance) {
                            closest_distance = distance;
                            first_contact = first_point;
                            second_contact = second_point;
                        }
                    }
                }
                if (!first_contact.has_value() || !second_contact.has_value()) {
                    continue;
                }
                const auto first_is_arc = first_wall->arc.has_value();
                const auto second_is_arc = second_wall->arc.has_value();
                // A small touch gap is repaired on the straight wall only.
                // Moving an arc endpoint would invalidate its circle, while
                // snapping the line endpoint preserves both authored curves
                // and a single exact cap plane at the join.
                auto straight_snapped = false;
                if (first_is_arc != second_is_arc) {
                    auto& straight_wall = first_is_arc ? *second_wall : *first_wall;
                    const auto straight_contact = first_is_arc ? *second_contact : *first_contact;
                    const auto arc_contact = first_is_arc ? *first_contact : *second_contact;
                    auto snapped_axis = straight_wall.axis;
                    const auto start_distance = length(Line2{
                        .start = snapped_axis.start,
                        .end = straight_contact});
                    const auto end_distance = length(Line2{
                        .start = snapped_axis.end,
                        .end = straight_contact});
                    if (start_distance <= end_distance) {
                        snapped_axis.start = arc_contact;
                    } else {
                        snapped_axis.end = arc_contact;
                    }
                    auto candidate = straight_wall;
                    candidate.axis = snapped_axis;
                    try {
                        validate_wall_axis(
                            candidate.axis,
                            candidate.thickness_meters,
                            resolved_wall_height(candidate));
                        validate_wall_openings(candidate);
                        straight_wall.axis = snapped_axis;
                        straight_snapped = true;
                    } catch (const std::invalid_argument&) {
                        // Keep the user's original line if snapping would
                        // invalidate an opening or collapse a short wall.
                    }
                    if (straight_snapped) {
                        if (first_is_arc) {
                            second_contact = arc_contact;
                        } else {
                            first_contact = arc_contact;
                        }
                    }
                }
                const auto join_point = straight_snapped
                    ? (first_is_arc ? *first_contact : *second_contact)
                    : Point2{
                        .x = (first_contact->x + second_contact->x) * 0.5,
                        .y = (first_contact->y + second_contact->y) * 0.5,
                    };
                const auto first_other_axis = second_wall->arc.has_value()
                    ? wall_join_reference_axis(*second_wall, *second_contact)
                    : second_wall->axis;
                const auto second_other_axis = first_wall->arc.has_value()
                    ? wall_join_reference_axis(*first_wall, *first_contact)
                    : first_wall->axis;
                first_wall->joins.push_back(WallJoin{
                    .other_wall_id = second->id(),
                    .point = join_point,
                    .other_axis = first_other_axis,
                    .kind = WallJoinKind::End,
                    .other_thickness_meters = second_wall->thickness_meters,
                });
                second_wall->joins.push_back(WallJoin{
                    .other_wall_id = first->id(),
                    .point = join_point,
                    .other_axis = second_other_axis,
                    .kind = WallJoinKind::End,
                    .other_thickness_meters = first_wall->thickness_meters,
                });
                mark_wall_dirty(*first);
                mark_wall_dirty(*second);
                continue;
            }

            auto line_intersection_point = line_intersection(first_wall->axis, second_wall->axis);
            auto parallel_endpoint_join = false;
            if (!line_intersection_point.has_value()) {
                // Parallel axes are normally not a join. The one safe
                // exception is a single, almost-collinear end-to-end contact
                // caused by hand-drawn noise. Reject overlapping parallel
                // segments so nearby walls never become accidental joins.
                constexpr double collinear_tolerance_meters = 0.15;
                const auto first_length = length(first_wall->axis);
                const auto second_length = length(second_wall->axis);
                if (first_length > epsilon && second_length > epsilon) {
                    const auto first_direction = unit_direction(first_wall->axis);
                    const auto second_offset = Point2{
                        .x = second_wall->axis.start.x - first_wall->axis.start.x,
                        .y = second_wall->axis.start.y - first_wall->axis.start.y,
                    };
                    const auto parallel_error = std::abs(
                        first_direction.x * second_offset.y - first_direction.y * second_offset.x);
                    if (parallel_error <= collinear_tolerance_meters) {
                        const auto project = [&](Point2 point) {
                            return (point.x - first_wall->axis.start.x) * first_direction.x +
                                (point.y - first_wall->axis.start.y) * first_direction.y;
                        };
                        const auto first_min = 0.0;
                        const auto first_max = first_length;
                        const auto second_a = project(second_wall->axis.start);
                        const auto second_b = project(second_wall->axis.end);
                        const auto second_min = std::min(second_a, second_b);
                        const auto second_max = std::max(second_a, second_b);
                        const auto overlap = std::min(first_max, second_max) -
                            std::max(first_min, second_min);
                        std::optional<Point2> first_contact;
                        std::optional<Point2> second_contact;
                        int contact_count = 0;
                        for (const auto first_point : {first_wall->axis.start, first_wall->axis.end}) {
                            for (const auto second_point : {second_wall->axis.start, second_wall->axis.end}) {
                                if (length(Line2{.start = first_point, .end = second_point}) <=
                                    endpoint_join_tolerance_meters) {
                                    ++contact_count;
                                    first_contact = first_point;
                                    second_contact = second_point;
                                }
                            }
                        }
                        if (contact_count == 1 && overlap <= collinear_tolerance_meters &&
                            first_contact.has_value() && second_contact.has_value()) {
                            line_intersection_point = Point2{
                                .x = (first_contact->x + second_contact->x) * 0.5,
                                .y = (first_contact->y + second_contact->y) * 0.5,
                            };
                            parallel_endpoint_join = true;
                        }
                    }
                }
            }
            if (!line_intersection_point.has_value()) {
                continue;
            }

            const auto endpoint_distance = [](Point2 point, Line2 line) {
                return std::min(length(Line2{.start = point, .end = line.start}),
                                length(Line2{.start = point, .end = line.end}));
            };
            const auto first_on_segment =
                between(line_intersection_point->x, first_wall->axis.start.x, first_wall->axis.end.x) &&
                between(line_intersection_point->y, first_wall->axis.start.y, first_wall->axis.end.y);
            const auto second_on_segment =
                between(line_intersection_point->x, second_wall->axis.start.x, second_wall->axis.end.x) &&
                between(line_intersection_point->y, second_wall->axis.start.y, second_wall->axis.end.y);
            const auto first_near_endpoint = endpoint_distance(*line_intersection_point, first_wall->axis) <= endpoint_join_tolerance_meters;
            const auto second_near_endpoint = endpoint_distance(*line_intersection_point, second_wall->axis) <= endpoint_join_tolerance_meters;
            if ((!first_on_segment && !first_near_endpoint) ||
                (!second_on_segment && !second_near_endpoint)) {
                continue;
            }

            if (first_near_endpoint) {
                const auto dist_start = length(Line2{.start = first_wall->axis.start, .end = *line_intersection_point});
                const auto dist_end = length(Line2{.start = first_wall->axis.end, .end = *line_intersection_point});
                if (dist_start <= dist_end && first_wall->disallow_join_start) continue;
                if (dist_end < dist_start && first_wall->disallow_join_end) continue;
            }
            if (second_near_endpoint) {
                const auto dist_start = length(Line2{.start = second_wall->axis.start, .end = *line_intersection_point});
                const auto dist_end = length(Line2{.start = second_wall->axis.end, .end = *line_intersection_point});
                if (dist_start <= dist_end && second_wall->disallow_join_start) continue;
                if (dist_end < dist_start && second_wall->disallow_join_end) continue;
            }

            // A short authoring chord is especially sensitive to the
            // infinite-line repair above: a later arc chord can cross a long
            // straight wall just beyond its own endpoint and get pulled onto
            // that unrelated intersection. Short segments may therefore join
            // only when one of their actual endpoints is close to an endpoint
            // of the other wall. Longer hand-drawn walls retain the tolerant
            // endpoint repair and true T-junction behavior.
            const auto first_length = length(first_wall->axis);
            const auto second_length = length(second_wall->axis);
            if (first_length <= endpoint_join_tolerance_meters * 2.0 ||
                second_length <= endpoint_join_tolerance_meters * 2.0) {
                const auto short_segment_length = std::min(first_length, second_length);
                const auto short_join_tolerance = std::min(
                    endpoint_join_tolerance_meters,
                    short_segment_length * 0.5);
                const auto endpoints_are_close = [&](Line2 first_axis, Line2 second_axis) {
                    for (const auto first_point : {first_axis.start, first_axis.end}) {
                        for (const auto second_point : {second_axis.start, second_axis.end}) {
                            if (length(Line2{.start = first_point, .end = second_point}) <=
                                short_join_tolerance) {
                                return true;
                            }
                        }
                    }
                    return false;
                };
                if (!endpoints_are_close(first_wall->axis, second_wall->axis)) {
                    continue;
                }
            }

            // Two short, gently turning wall chords can still have an
            // ambiguous intersection just beyond both endpoints. The
            // endpoint-pair rule above normally filters this already; retain
            // this explicit guard for the case where both axes are short and
            // their endpoints happen to be within tolerance on opposite
            // sides of the same crossing.
            if (!first_on_segment && !second_on_segment &&
                first_length <= endpoint_join_tolerance_meters * 2.0 &&
                second_length <= endpoint_join_tolerance_meters * 2.0) {
                continue;
            }

            // Extend only the endpoint that is close to the true line
            // intersection. This is the small automatic trim that makes a
            // hand-drawn 10–15 degree corner join without changing the rest
            // of either wall.
            const auto move_nearest_endpoint = [&](Line2& axis, bool disallow_start, bool disallow_end) {
                if (first_on_segment && second_on_segment) return;
                const auto start_distance = length(Line2{.start = axis.start, .end = *line_intersection_point});
                const auto end_distance = length(Line2{.start = axis.end, .end = *line_intersection_point});
                if (start_distance <= end_distance && start_distance <= endpoint_join_tolerance_meters && !disallow_start) {
                    axis.start = *line_intersection_point;
                } else if (end_distance <= endpoint_join_tolerance_meters && !disallow_end) {
                    axis.end = *line_intersection_point;
                }
            };
            auto first_axis = first_wall->axis;
            auto second_axis = second_wall->axis;
            if (parallel_endpoint_join) {
                const auto snap_nearest_endpoint = [&](Line2& axis, bool disallow_start, bool disallow_end) {
                    const auto start_distance = length(Line2{.start = axis.start, .end = *line_intersection_point});
                    const auto end_distance = length(Line2{.start = axis.end, .end = *line_intersection_point});
                    if (start_distance <= end_distance && start_distance <= endpoint_join_tolerance_meters && !disallow_start) {
                        axis.start = *line_intersection_point;
                    } else if (end_distance <= endpoint_join_tolerance_meters && !disallow_end) {
                        axis.end = *line_intersection_point;
                    }
                };
                snap_nearest_endpoint(first_axis, first_wall->disallow_join_start, first_wall->disallow_join_end);
                snap_nearest_endpoint(second_axis, second_wall->disallow_join_start, second_wall->disallow_join_end);
            } else {
                move_nearest_endpoint(first_axis, first_wall->disallow_join_start, first_wall->disallow_join_end);
                move_nearest_endpoint(second_axis, second_wall->disallow_join_start, second_wall->disallow_join_end);
            }
            if (!(first_axis.start.x == first_wall->axis.start.x &&
                  first_axis.start.y == first_wall->axis.start.y &&
                  first_axis.end.x == first_wall->axis.end.x &&
                  first_axis.end.y == first_wall->axis.end.y)) {
                first_wall->axis = first_axis;
                mark_wall_dirty(*first);
            }
            if (!(second_axis.start.x == second_wall->axis.start.x &&
                  second_axis.start.y == second_wall->axis.start.y &&
                  second_axis.end.x == second_wall->axis.end.x &&
                  second_axis.end.y == second_wall->axis.end.y)) {
                second_wall->axis = second_axis;
                mark_wall_dirty(*second);
            }

            auto intersection = segment_intersection(first_wall->axis, second_wall->axis);
            if (!intersection.has_value() && parallel_endpoint_join) {
                intersection = line_intersection_point;
            }
            if (!intersection.has_value()) {
                continue;
            }

            const auto kind = join_kind(*intersection, first_wall->axis, second_wall->axis);
            const auto duplicate_join = [&](const std::vector<WallJoin>& joins, ElementId other_wall_id) {
                return std::any_of(joins.begin(), joins.end(), [&](const WallJoin& join) {
                    return join.other_wall_id == other_wall_id && same_point(join.point, *intersection);
                });
            };
            if (!duplicate_join(first_wall->joins, second->id())) {
                first_wall->joins.push_back(WallJoin{
                    .other_wall_id = second->id(),
                    .point = *intersection,
                    .other_axis = second_wall->axis,
                    .kind = kind,
                    .other_thickness_meters = second_wall->thickness_meters,
                });
            }
            if (!duplicate_join(second_wall->joins, first->id())) {
                second_wall->joins.push_back(WallJoin{
                    .other_wall_id = first->id(),
                    .point = *intersection,
                    .other_axis = first_wall->axis,
                    .kind = kind,
                    .other_thickness_meters = first_wall->thickness_meters,
                });
            }
            mark_wall_dirty(*first);
            mark_wall_dirty(*second);
        }
    }
}

    auto_join_structural_elements();
    invalidate_dependency_graph_cache();
}

void Document::set_automatic_wall_join_enabled(bool enabled) noexcept {
    automatic_wall_join_enabled_ = enabled;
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
