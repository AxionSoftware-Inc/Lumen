#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

ElementId Document::create_door(std::string name, ElementId host_wall_id, double offset_meters, double width_meters, double height_meters) {
    if (name.empty()) {
        throw std::invalid_argument("door name must not be empty");
    }
    auto& wall_element = require_wall(host_wall_id);
    const auto* wall = wall_element.wall();
    if (wall_uses_glass(*wall)) {
        throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
    }
    validate_opening(*wall, offset_meters, width_meters, height_meters);

    const auto id = allocate_id();
    const auto level_id = wall->level_id;
    elements_.emplace_back(id, ElementKind::Door, std::move(name), DoorData{
        .level_id = level_id,
        .host_wall_id = host_wall_id,
        .offset_meters = offset_meters,
        .width_meters = width_meters,
        .height_meters = height_meters,
        .level_offset_meters = 0.0,
        .vertical_offset_meters = 0.0,
        .level_locked = true,
    });
    index_element(id);

    add_opening_to_wall(host_wall_id, HostedOpening{
        .element_id = id,
        .kind = OpeningKind::Door,
        .offset_meters = offset_meters,
        .width_meters = width_meters,
        .height_meters = height_meters,
        .sill_height_meters = 0.0,
        .vertical_offset_meters = 0.0,
    });

    invalidate_dependency_graph_cache();
    return id;
}

ElementId Document::create_window(
    std::string name,
    ElementId host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    if (name.empty()) {
        throw std::invalid_argument("window name must not be empty");
    }
    if (!std::isfinite(sill_height_meters) || sill_height_meters < 0.0) {
        throw std::invalid_argument("window sill height must not be negative");
    }
    if (!std::isfinite(height_meters) || height_meters <= 0.0) {
        throw std::invalid_argument("window height must be positive");
    }

    auto& wall_element = require_wall(host_wall_id);
    const auto* wall = wall_element.wall();
    if (wall_uses_glass(*wall)) {
        throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
    }
    validate_opening(*wall, offset_meters, width_meters, height_meters + sill_height_meters);

    const auto id = allocate_id();
    const auto level_id = wall->level_id;
    elements_.emplace_back(id, ElementKind::Window, std::move(name), WindowData{
        .level_id = level_id,
        .host_wall_id = host_wall_id,
        .offset_meters = offset_meters,
        .width_meters = width_meters,
        .height_meters = height_meters,
        .sill_height_meters = sill_height_meters,
        .level_offset_meters = 0.0,
        .vertical_offset_meters = 0.0,
        .level_locked = true,
    });
    index_element(id);

    add_opening_to_wall(host_wall_id, HostedOpening{
        .element_id = id,
        .kind = OpeningKind::Window,
        .offset_meters = offset_meters,
        .width_meters = width_meters,
        .height_meters = height_meters,
        .sill_height_meters = sill_height_meters,
        .vertical_offset_meters = 0.0,
    });

    invalidate_dependency_graph_cache();
    return id;
}

void Document::move_hosted_opening(ElementId opening_id, double offset_meters) {
    auto* opening_element = find_ptr(opening_id);
    if (opening_element == nullptr) {
        throw std::invalid_argument("opening does not exist");
    }

    if (const auto* door = opening_element->door()) {
        update_hosted_opening(
            opening_id,
            offset_meters,
            door->width_meters,
            door->height_meters,
            0.0
        );
        return;
    }

    if (const auto* window = opening_element->window()) {
        update_hosted_opening(
            opening_id,
            offset_meters,
            window->width_meters,
            window->height_meters,
            window->sill_height_meters
        );
        return;
    }

    throw std::invalid_argument("opening does not exist");
}

void Document::resize_door(ElementId door_id, double width_meters, double height_meters) {
    const auto& door = require_door(door_id);
    update_hosted_opening(
        door_id,
        door.door()->offset_meters,
        width_meters,
        height_meters,
        0.0
    );
}

void Document::resize_window(ElementId window_id, double width_meters, double height_meters, double sill_height_meters) {
    const auto& window = require_window(window_id);
    update_hosted_opening(
        window_id,
        window.window()->offset_meters,
        width_meters,
        height_meters,
        sill_height_meters
    );
}

void Document::update_hosted_opening(
    ElementId opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    auto* opening_element = find_ptr(opening_id);
    if (opening_element == nullptr) {
        throw std::invalid_argument("opening does not exist");
    }

    ElementId host_wall_id{};
    HostedOpening updated{};
    if (const auto* door = opening_element->door(); door != nullptr) {
        host_wall_id = door->host_wall_id;
        updated = HostedOpening{
            .element_id = opening_id,
            .kind = OpeningKind::Door,
            .offset_meters = offset_meters,
            .width_meters = width_meters,
            .height_meters = height_meters,
            .sill_height_meters = 0.0,
            .vertical_offset_meters = door->vertical_offset_meters,
        };
    } else if (const auto* window = opening_element->window(); window != nullptr) {
        host_wall_id = window->host_wall_id;
        updated = HostedOpening{
            .element_id = opening_id,
            .kind = OpeningKind::Window,
            .offset_meters = offset_meters,
            .width_meters = width_meters,
            .height_meters = height_meters,
            .sill_height_meters = sill_height_meters,
            .vertical_offset_meters = window->vertical_offset_meters,
        };
    } else {
        throw std::invalid_argument("element is not a hosted opening");
    }

    auto wall_copy = *require_wall(host_wall_id).wall();
    auto found = false;
    for (auto& opening : wall_copy.openings) {
        if (opening.element_id == opening_id) {
            opening = updated;
            found = true;
            break;
        }
    }
    if (!found) {
        throw std::invalid_argument("hosted opening does not exist on wall");
    }
    // Validate the entire resulting wall before touching either the opening
    // element or its host. This makes the compound edit all-or-nothing.
    validate_wall_openings(wall_copy);

    if (auto* door = opening_element->door(); door != nullptr) {
        door->offset_meters = offset_meters;
        door->width_meters = width_meters;
        door->height_meters = height_meters;
    } else if (auto* window = opening_element->window(); window != nullptr) {
        window->offset_meters = offset_meters;
        window->width_meters = width_meters;
        window->height_meters = height_meters;
        window->sill_height_meters = sill_height_meters;
    }
    opening_element->touch();
    update_wall_opening(host_wall_id, updated);
    invalidate_dependency_graph_cache();
}

void Document::set_opening_level_lock(ElementId opening_id, bool locked) {
    auto* element = find_ptr(opening_id);
    if (element == nullptr) {
        throw std::invalid_argument("opening does not exist");
    }
    if (auto* door_data = element->door(); door_data != nullptr) {
        door_data->level_locked = locked;
        if (locked) {
            sync_opening_level_constraint(opening_id);
        }
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }
    if (auto* window_data = element->window(); window_data != nullptr) {
        window_data->level_locked = locked;
        if (locked) {
            sync_opening_level_constraint(opening_id);
        }
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }
    throw std::invalid_argument("element is not a hosted opening");
}

void Document::set_opening_level(ElementId opening_id, ElementId level_id) {
    set_opening_level_constraint(opening_id, level_id, 0.0);
}

void Document::set_opening_level_constraint(
    ElementId opening_id,
    ElementId level_id,
    double level_offset_meters
) {
    (void)require_level(level_id);
    auto* element = find_ptr(opening_id);
    if (element == nullptr) {
        throw std::invalid_argument("opening does not exist");
    }

    // Helper: find candidate wall on target level that aligns with the current host wall.
    // If the opening no longer fits the current wall after level change (or target wall is on target level),
    // we rehost the opening to that wall.
    auto find_target_wall = [&](const WallData& current_host, double opening_offset, ElementId current_host_id) -> const Element* {
        // Calculate world 2D center of the opening on the current host wall
        const auto dx = current_host.axis.end.x - current_host.axis.start.x;
        const auto dy = current_host.axis.end.y - current_host.axis.start.y;
        const auto len = std::sqrt(dx * dx + dy * dy);
        Point2 world_pos = current_host.axis.start;
        if (len > epsilon) {
            world_pos.x += (dx / len) * opening_offset;
            world_pos.y += (dy / len) * opening_offset;
        }

        const Element* best_wall_elem = nullptr;
        double best_dist = 1.0; // max 1m perpendicular tolerance

        for (const auto& el : elements_) {
            if (el.kind() != ElementKind::Wall || el.id() == current_host_id) continue;
            const auto* w = el.wall();
            if (w == nullptr || wall_uses_glass(*w)) continue;
            if (w->level_id != level_id && w->base_level_id != level_id) continue;

            const auto wdx = w->axis.end.x - w->axis.start.x;
            const auto wdy = w->axis.end.y - w->axis.start.y;
            const auto wlen = std::sqrt(wdx * wdx + wdy * wdy);
            if (wlen <= epsilon) continue;

            // Project world_pos onto w->axis
            const auto u = ((world_pos.x - w->axis.start.x) * wdx + (world_pos.y - w->axis.start.y) * wdy) / (wlen * wlen);
            if (u < -0.05 || u > 1.05) continue; // must be along the wall length

            const auto proj_x = w->axis.start.x + u * wdx;
            const auto proj_y = w->axis.start.y + u * wdy;
            const auto perp_dist = std::hypot(world_pos.x - proj_x, world_pos.y - proj_y);
            if (perp_dist < best_dist) {
                best_dist = perp_dist;
                best_wall_elem = &el;
            }
        }
        return best_wall_elem;
    };

    if (auto* door_data = element->door(); door_data != nullptr) {
        auto* host = find_ptr(door_data->host_wall_id);
        auto* host_wall = host == nullptr ? nullptr : host->wall();
        if (host_wall == nullptr) {
            throw std::invalid_argument("opening host wall does not exist");
        }

        auto offset = level_elevation(level_id) + level_offset_meters - resolved_wall_base_elevation(*host_wall);
        bool fits_current = (offset >= -epsilon) &&
            ((door_data->height_meters + offset) <= resolved_wall_height(*host_wall) + epsilon);

        ElementId target_host_id = door_data->host_wall_id;
        double target_wall_offset = door_data->offset_meters;

        if (!fits_current) {
            const auto* new_host_elem = find_target_wall(*host_wall, door_data->offset_meters, door_data->host_wall_id);
            if (new_host_elem != nullptr && new_host_elem->wall() != nullptr) {
                target_host_id = new_host_elem->id();
                host = const_cast<Element*>(new_host_elem);
                host_wall = const_cast<WallData*>(new_host_elem->wall());

                // Recompute offset along new host wall axis
                const auto wdx = host_wall->axis.end.x - host_wall->axis.start.x;
                const auto wdy = host_wall->axis.end.y - host_wall->axis.start.y;
                const auto wlen = std::sqrt(wdx * wdx + wdy * wdy);
                // World position of door
                const auto old_host = find_ptr(door_data->host_wall_id)->wall();
                const auto old_dx = old_host->axis.end.x - old_host->axis.start.x;
                const auto old_dy = old_host->axis.end.y - old_host->axis.start.y;
                const auto old_len = std::sqrt(old_dx * old_dx + old_dy * old_dy);
                const auto wx = old_host->axis.start.x + (old_dx / old_len) * door_data->offset_meters;
                const auto wy = old_host->axis.start.y + (old_dy / old_len) * door_data->offset_meters;

                target_wall_offset = std::clamp(
                    ((wx - host_wall->axis.start.x) * wdx + (wy - host_wall->axis.start.y) * wdy) / wlen,
                    door_data->width_meters / 2.0,
                    wlen - door_data->width_meters / 2.0
                );
                offset = level_elevation(level_id) + level_offset_meters - resolved_wall_base_elevation(*host_wall);
            }
        }

        auto updated = HostedOpening{
            .element_id = opening_id,
            .kind = OpeningKind::Door,
            .offset_meters = target_wall_offset,
            .width_meters = door_data->width_meters,
            .height_meters = door_data->height_meters,
            .sill_height_meters = 0.0,
            .vertical_offset_meters = offset,
        };

        if (target_host_id != door_data->host_wall_id) {
            // Remove from old host
            remove_hosted_opening(door_data->host_wall_id, opening_id);
            // Add to new host
            add_opening_to_wall(target_host_id, updated);
            door_data->host_wall_id = target_host_id;
            door_data->offset_meters = target_wall_offset;
        } else {
            auto wall_copy = *host_wall;
            for (auto& opening : wall_copy.openings) {
                if (opening.element_id == opening_id) {
                    opening = updated;
                }
            }
            validate_wall_openings(wall_copy);
            update_wall_opening(door_data->host_wall_id, updated);
        }

        door_data->level_id = level_id;
        door_data->level_offset_meters = level_offset_meters;
        door_data->level_locked = true;
        door_data->vertical_offset_meters = offset;
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }

    if (auto* window_data = element->window(); window_data != nullptr) {
        auto* host = find_ptr(window_data->host_wall_id);
        auto* host_wall = host == nullptr ? nullptr : host->wall();
        if (host_wall == nullptr) {
            throw std::invalid_argument("opening host wall does not exist");
        }

        auto offset = level_elevation(level_id) + level_offset_meters - resolved_wall_base_elevation(*host_wall);
        bool fits_current = (offset >= -epsilon) &&
            ((window_data->height_meters + window_data->sill_height_meters + offset) <= resolved_wall_height(*host_wall) + epsilon);

        ElementId target_host_id = window_data->host_wall_id;
        double target_wall_offset = window_data->offset_meters;

        if (!fits_current) {
            const auto* new_host_elem = find_target_wall(*host_wall, window_data->offset_meters, window_data->host_wall_id);
            if (new_host_elem != nullptr && new_host_elem->wall() != nullptr) {
                target_host_id = new_host_elem->id();
                host = const_cast<Element*>(new_host_elem);
                host_wall = const_cast<WallData*>(new_host_elem->wall());

                const auto wdx = host_wall->axis.end.x - host_wall->axis.start.x;
                const auto wdy = host_wall->axis.end.y - host_wall->axis.start.y;
                const auto wlen = std::sqrt(wdx * wdx + wdy * wdy);

                const auto old_host = find_ptr(window_data->host_wall_id)->wall();
                const auto old_dx = old_host->axis.end.x - old_host->axis.start.x;
                const auto old_dy = old_host->axis.end.y - old_host->axis.start.y;
                const auto old_len = std::sqrt(old_dx * old_dx + old_dy * old_dy);
                const auto wx = old_host->axis.start.x + (old_dx / old_len) * window_data->offset_meters;
                const auto wy = old_host->axis.start.y + (old_dy / old_len) * window_data->offset_meters;

                target_wall_offset = std::clamp(
                    ((wx - host_wall->axis.start.x) * wdx + (wy - host_wall->axis.start.y) * wdy) / wlen,
                    window_data->width_meters / 2.0,
                    wlen - window_data->width_meters / 2.0
                );
                offset = level_elevation(level_id) + level_offset_meters - resolved_wall_base_elevation(*host_wall);
            }
        }

        auto updated = HostedOpening{
            .element_id = opening_id,
            .kind = OpeningKind::Window,
            .offset_meters = target_wall_offset,
            .width_meters = window_data->width_meters,
            .height_meters = window_data->height_meters,
            .sill_height_meters = window_data->sill_height_meters,
            .vertical_offset_meters = offset,
        };

        if (target_host_id != window_data->host_wall_id) {
            remove_hosted_opening(window_data->host_wall_id, opening_id);
            add_opening_to_wall(target_host_id, updated);
            window_data->host_wall_id = target_host_id;
            window_data->offset_meters = target_wall_offset;
        } else {
            auto wall_copy = *host_wall;
            for (auto& opening : wall_copy.openings) {
                if (opening.element_id == opening_id) {
                    opening = updated;
                }
            }
            validate_wall_openings(wall_copy);
            update_wall_opening(window_data->host_wall_id, updated);
        }

        window_data->level_id = level_id;
        window_data->level_offset_meters = level_offset_meters;
        window_data->level_locked = true;
        window_data->vertical_offset_meters = offset;
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }

    throw std::invalid_argument("element is not a hosted opening");
}

void Document::add_opening_to_wall(ElementId host_wall_id, HostedOpening opening) {
    auto& wall_element = require_wall(host_wall_id);
    auto* wall = wall_element.wall();
    if (wall_uses_glass(*wall)) {
        throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
    }
    wall->openings.push_back(opening);
    validate_wall_openings(*wall);
    mark_wall_dirty(wall_element);
}

void Document::validate_opening(const WallData& wall, double offset_meters, double width_meters, double height_meters) const {
    if (wall_uses_glass(wall)) {
        throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
    }
    if (!std::isfinite(offset_meters) ||
        !std::isfinite(width_meters) ||
        !std::isfinite(height_meters) ||
        offset_meters < 0.0 || width_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("opening dimensions must be positive");
    }

    if (height_meters > resolved_wall_height(wall) + epsilon) {
        throw std::invalid_argument("opening is taller than host wall");
    }

    const auto wall_length = wall_centerline_length(wall);
    const auto half_width = width_meters / 2.0;
    if ((offset_meters - half_width) < 0.0 || (offset_meters + half_width) > wall_length) {
        throw std::invalid_argument("opening must stay inside host wall");
    }

    for (const auto& opening : wall.openings) {
        if (openings_overlap(offset_meters, width_meters, opening.offset_meters, opening.width_meters)) {
            const auto op_bottom = opening.sill_height_meters + opening.vertical_offset_meters;
            const auto op_top = op_bottom + opening.height_meters;
            const auto vertical_overlap = (0.0 < op_top - epsilon) && (op_bottom < height_meters - epsilon);
            if (vertical_overlap) {
                if (opening.kind == OpeningKind::StructuralVoid) {
                    throw std::invalid_argument(
                        "Bu joyda strukturaviy element (ustun/balka) bor: structural conflict"
                    );
                }
                throw std::invalid_argument("opening overlaps an existing hosted opening");
            }
        }
    }
}

void Document::validate_wall_openings(const WallData& wall, std::optional<ElementId> ignored_opening_id) const {
    if (!wall.openings.empty() && wall_uses_glass(wall)) {
        throw std::invalid_argument("doors and windows cannot be hosted by glass walls");
    }
    for (std::size_t index = 0; index < wall.openings.size(); ++index) {
        const auto& opening = wall.openings[index];
        if (ignored_opening_id.has_value() && opening.element_id == *ignored_opening_id) {
            continue;
        }
        if (!std::isfinite(opening.offset_meters) ||
            !std::isfinite(opening.width_meters) ||
            !std::isfinite(opening.height_meters) ||
            !std::isfinite(opening.sill_height_meters) ||
            !std::isfinite(opening.vertical_offset_meters) ||
            opening.offset_meters < 0.0 || opening.width_meters <= 0.0 ||
            opening.height_meters <= 0.0 || opening.sill_height_meters < 0.0) {
            throw std::invalid_argument("opening dimensions must be positive");
        }
        if (opening.vertical_offset_meters < 0.0) {
            throw std::invalid_argument("opening vertical offset must not be negative");
        }
        if ((opening.height_meters + opening.sill_height_meters + opening.vertical_offset_meters) > resolved_wall_height(wall) + epsilon) {
            throw std::invalid_argument(
                "opening is taller than host wall: opening=" +
                std::to_string(opening.element_id) + " required=" +
                std::to_string(opening.height_meters + opening.sill_height_meters + opening.vertical_offset_meters) +
                " host=" + std::to_string(resolved_wall_height(wall))
            );
        }
        const auto wall_length = wall_centerline_length(wall);
        const auto half_width = opening.width_meters / 2.0;
        if ((opening.offset_meters - half_width) < 0.0 || (opening.offset_meters + half_width) > wall_length) {
            throw std::invalid_argument("opening must stay inside host wall");
        }

        for (std::size_t other = index + 1; other < wall.openings.size(); ++other) {
            const auto& candidate = wall.openings[other];
            if (ignored_opening_id.has_value() && candidate.element_id == *ignored_opening_id) {
                continue;
            }

            // Check horizontal overlap
            if (openings_overlap(opening.offset_meters, opening.width_meters, candidate.offset_meters, candidate.width_meters)) {
                // If both openings have distinct vertical spans (e.g. transom window above door or beam cut above door),
                // they do not clash in 3D.
                const auto op1_bottom = opening.sill_height_meters + opening.vertical_offset_meters;
                const auto op1_top = op1_bottom + opening.height_meters;
                const auto op2_bottom = candidate.sill_height_meters + candidate.vertical_offset_meters;
                const auto op2_top = op2_bottom + candidate.height_meters;

                const auto vertical_overlap = (op1_bottom < op2_top - epsilon) && (op2_bottom < op1_top - epsilon);
                if (vertical_overlap) {
                    if (opening.kind == OpeningKind::StructuralVoid ||
                        candidate.kind == OpeningKind::StructuralVoid) {
                        throw std::invalid_argument(
                            "Bu joyda strukturaviy element (ustun/balka) bor: structural conflict"
                        );
                    }
                    throw std::invalid_argument("opening overlaps an existing hosted opening");
                }
            }
        }
    }
}

void Document::update_wall_opening(ElementId host_wall_id, const HostedOpening& opening) {
    auto& wall_element = require_wall(host_wall_id);
    auto* wall = wall_element.wall();
    auto found = false;
    for (auto& candidate : wall->openings) {
        if (candidate.element_id == opening.element_id) {
            candidate = opening;
            found = true;
            break;
        }
    }
    if (!found) {
        throw std::invalid_argument("hosted opening does not exist on wall");
    }
    validate_wall_openings(*wall);
    mark_wall_dirty(wall_element);
}

void Document::sync_opening_level_constraint(ElementId opening_id) {
    auto* opening_element = find_ptr(opening_id);
    if (opening_element == nullptr) {
        throw std::invalid_argument("opening does not exist");
    }

    const auto sync = [&](auto* data, OpeningKind kind, double sill_height_meters) {
        const auto* host_element = find_ptr(data->host_wall_id);
        const auto* host_wall = host_element == nullptr ? nullptr : host_element->wall();
        if (host_wall == nullptr) {
            throw std::invalid_argument("opening host wall does not exist");
        }
        const auto vertical_offset = level_elevation(data->level_id) +
            data->level_offset_meters - resolved_wall_base_elevation(*host_wall);
        HostedOpening updated{
            .element_id = opening_id,
            .kind = kind,
            .offset_meters = data->offset_meters,
            .width_meters = data->width_meters,
            .height_meters = data->height_meters,
            .sill_height_meters = sill_height_meters,
            .vertical_offset_meters = vertical_offset,
        };
        auto wall_copy = *host_wall;
        for (auto& opening : wall_copy.openings) {
            if (opening.element_id == opening_id) {
                opening = updated;
            }
        }
        validate_wall_openings(wall_copy);
        data->vertical_offset_meters = vertical_offset;
        update_wall_opening(data->host_wall_id, updated);
    };

    if (auto* door = opening_element->door(); door != nullptr) {
        sync(door, OpeningKind::Door, 0.0);
        return;
    }
    if (auto* window = opening_element->window(); window != nullptr) {
        sync(window, OpeningKind::Window, window->sill_height_meters);
        return;
    }
    throw std::invalid_argument("element is not a hosted opening");
}

void Document::remove_hosted_opening(ElementId host_wall_id, ElementId opening_id) {
    auto& wall_element = require_wall(host_wall_id);
    auto* wall = wall_element.wall();
    wall->openings.erase(std::remove_if(wall->openings.begin(), wall->openings.end(), [opening_id](const HostedOpening& opening) {
        return opening.element_id == opening_id;
    }), wall->openings.end());
    mark_wall_dirty(wall_element);
}

} // namespace tbe::core
