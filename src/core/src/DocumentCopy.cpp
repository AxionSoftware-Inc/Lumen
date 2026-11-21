#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>
#include <vector>

namespace tbe::core {

std::vector<ElementId> Document::copy_level_elements(
    ElementId source_level_id,
    const std::vector<ElementId>& target_level_ids
) {
    if (find_ptr(source_level_id) == nullptr) {
        throw std::invalid_argument("source level not found");
    }
    std::vector<ElementId> source_element_ids;
    for (const auto& element : elements_) {
        if (element.kind() == ElementKind::Level || element.kind() == ElementKind::Room) {
            continue;
        }
        bool belongs = false;
        if (const auto* wall = element.wall()) {
            belongs = (wall->level_id == source_level_id || wall->base_level_id == source_level_id);
        } else if (const auto* door = element.door()) {
            belongs = (door->level_id == source_level_id);
        } else if (const auto* window = element.window()) {
            belongs = (window->level_id == source_level_id);
        } else if (const auto* slab = element.slab()) {
            belongs = (slab->level_id == source_level_id);
        } else if (const auto* roof = element.roof()) {
            belongs = (roof->level_id == source_level_id);
        } else if (const auto* col = element.column()) {
            belongs = (col->level_id == source_level_id);
        } else if (const auto* beam = element.beam()) {
            belongs = (beam->level_id == source_level_id);
        } else if (const auto* stair = element.stair()) {
            belongs = (stair->base_level_id == source_level_id);
        } else if (const auto* proxy = element.proxy()) {
            belongs = (proxy->level_id == source_level_id);
        }
        if (belongs) {
            source_element_ids.push_back(element.id());
        }
    }
    return copy_elements_to_levels(source_element_ids, target_level_ids);
}

namespace {

struct CopiedWallSnapshot {
    ElementId source_id{};
    std::string name{};
    Line2 axis{};
    double thickness_meters{};
    double height_meters{};
    ElementId wall_type_id{};
    ElementId assembly_id{};
    double base_offset_meters{};
    double top_offset_meters{};
    WallHeightMode height_mode{};
    bool has_top_level{};
    std::optional<WallArcData> arc{};
    bool disallow_join_start{};
    bool disallow_join_end{};
    MetadataMap metadata{};
};

struct CopiedOpeningSnapshot {
    ElementId source_id{};
    OpeningKind kind{};
    std::string name{};
    ElementId host_wall_id{};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
    double sill_height_meters{};
    double level_offset_meters{};
    bool level_locked{};
    MeshBuffer mesh{};
    MetadataMap metadata{};
};

struct CopiedSlabSnapshot {
    std::vector<Point2> polygon{};
    double thickness_meters{};
    ElementId material_id{};
    ElementId assembly_id{};
    double elevation_offset{};
    MetadataMap metadata{};
};

struct CopiedRoofSnapshot {
    std::vector<Point2> polygon{};
    RoofType roof_type{};
    double thickness_meters{};
    ElementId material_id{};
    ElementId assembly_id{};
    std::optional<double> slope_degrees{};
    std::optional<double> overhang_meters{};
    std::vector<ElementId> source_wall_ids{};
    MetadataMap metadata{};
};

struct CopiedColumnSnapshot {
    Point2 position{};
    double width{};
    double depth{};
    double height{};
    ElementId material_id{};
    MetadataMap metadata{};
};

struct CopiedBeamSnapshot {
    Point2 start{};
    Point2 end{};
    double width{};
    double height{};
    ElementId material_id{};
    double elevation_offset{};
    double start_cutback{};
    double end_cutback{};
    BeamVerticalJustification vertical_justification{BeamVerticalJustification::Top};
    MetadataMap metadata{};
};

struct CopiedStairSnapshot {
    std::vector<Point2> path_points{};
    double width{};
    double total_rise{};
    int riser_count{};
    int tread_count{};
    double landing_depth{};
    StairLayoutKind layout_kind{};
    bool railing_enabled{};
    ElementId material_id{};
    ElementId assembly_id{};
    MetadataMap metadata{};
};

struct CopiedProxySnapshot {
    std::string name{};
    Point2 position{};
    double width{};
    double depth{};
    double height{};
    MeshBuffer mesh{};
    MetadataMap metadata{};
};

} // namespace

std::vector<ElementId> Document::copy_elements_to_levels(
    const std::vector<ElementId>& element_ids,
    const std::vector<ElementId>& target_level_ids
) {
    if (target_level_ids.empty() || element_ids.empty()) {
        return {};
    }
    for (const auto target_id : target_level_ids) {
        const auto* target_elem = find_ptr(target_id);
        if (target_elem == nullptr || target_elem->level() == nullptr) {
            throw std::invalid_argument("target level id " + std::to_string(target_id) + " not found or is not a level");
        }
    }

    std::vector<CopiedWallSnapshot> walls_to_copy;
    std::vector<CopiedOpeningSnapshot> openings_to_copy;
    std::vector<CopiedSlabSnapshot> slabs_to_copy;
    std::vector<CopiedRoofSnapshot> roofs_to_copy;
    std::vector<CopiedColumnSnapshot> columns_to_copy;
    std::vector<CopiedBeamSnapshot> beams_to_copy;
    std::vector<CopiedStairSnapshot> stairs_to_copy;
    std::vector<CopiedProxySnapshot> proxies_to_copy;

    std::set<ElementId> requested_wall_ids;
    std::set<ElementId> requested_opening_ids;

    for (const auto id : element_ids) {
        const auto* elem = find_ptr(id);
        if (elem == nullptr) continue;
        if (const auto* w = elem->wall()) {
            requested_wall_ids.insert(id);
            walls_to_copy.push_back(CopiedWallSnapshot{
                .source_id = id,
                .name = std::string(elem->name()),
                .axis = w->axis,
                .thickness_meters = w->thickness_meters,
                .height_meters = w->height_meters,
                .wall_type_id = w->wall_type_id,
                .assembly_id = w->assembly_id,
                .base_offset_meters = w->base_offset_meters,
                .top_offset_meters = w->top_offset_meters,
                .height_mode = w->height_mode,
                .has_top_level = (w->top_level_id != 0),
                .arc = w->arc,
                .disallow_join_start = w->disallow_join_start,
                .disallow_join_end = w->disallow_join_end,
                .metadata = elem->metadata(),
            });
        } else if (const auto* d = elem->door()) {
            requested_opening_ids.insert(id);
            openings_to_copy.push_back(CopiedOpeningSnapshot{
                .source_id = id,
                .kind = OpeningKind::Door,
                .name = std::string(elem->name()),
                .host_wall_id = d->host_wall_id,
                .offset_meters = d->offset_meters,
                .width_meters = d->width_meters,
                .height_meters = d->height_meters,
                .sill_height_meters = 0.0,
                .level_offset_meters = d->level_offset_meters,
                .level_locked = d->level_locked,
                .mesh = d->mesh,
                .metadata = elem->metadata(),
            });
        } else if (const auto* win = elem->window()) {
            requested_opening_ids.insert(id);
            openings_to_copy.push_back(CopiedOpeningSnapshot{
                .source_id = id,
                .kind = OpeningKind::Window,
                .name = std::string(elem->name()),
                .host_wall_id = win->host_wall_id,
                .offset_meters = win->offset_meters,
                .width_meters = win->width_meters,
                .height_meters = win->height_meters,
                .sill_height_meters = win->sill_height_meters,
                .level_offset_meters = win->level_offset_meters,
                .level_locked = win->level_locked,
                .mesh = win->mesh,
                .metadata = elem->metadata(),
            });
        } else if (const auto* sl = elem->slab()) {
            slabs_to_copy.push_back(CopiedSlabSnapshot{
                .polygon = sl->boundary_polygon,
                .thickness_meters = sl->thickness_meters,
                .material_id = sl->material_id,
                .assembly_id = sl->assembly_id,
                .elevation_offset = sl->elevation_offset_meters,
                .metadata = elem->metadata(),
            });
        } else if (const auto* r = elem->roof()) {
            roofs_to_copy.push_back(CopiedRoofSnapshot{
                .polygon = r->boundary_polygon,
                .roof_type = r->roof_type,
                .thickness_meters = r->thickness_meters,
                .material_id = r->material_id,
                .assembly_id = r->assembly_id,
                .slope_degrees = r->slope_degrees,
                .overhang_meters = r->overhang_meters,
                .source_wall_ids = r->source_wall_ids,
                .metadata = elem->metadata(),
            });
        } else if (const auto* col = elem->column()) {
            columns_to_copy.push_back(CopiedColumnSnapshot{
                .position = col->position,
                .width = col->width_meters,
                .depth = col->depth_meters,
                .height = col->height_meters,
                .material_id = col->material_id,
                .metadata = elem->metadata(),
            });
        } else if (const auto* b = elem->beam()) {
            beams_to_copy.push_back(CopiedBeamSnapshot{
                .start = b->start,
                .end = b->end,
                .width = b->width_meters,
                .height = b->height_meters,
                .material_id = b->material_id,
                .elevation_offset = b->elevation_offset_meters,
                .start_cutback = b->start_cutback_meters,
                .end_cutback = b->end_cutback_meters,
                .vertical_justification = b->vertical_justification,
                .metadata = elem->metadata(),
            });
        } else if (const auto* st = elem->stair()) {
            stairs_to_copy.push_back(CopiedStairSnapshot{
                .path_points = st->path_points,
                .width = st->width_meters,
                .total_rise = st->total_rise_meters,
                .riser_count = st->riser_count,
                .tread_count = st->tread_count,
                .landing_depth = st->landing_depth_meters,
                .layout_kind = st->layout_kind,
                .railing_enabled = st->railing_enabled,
                .material_id = st->material_id,
                .assembly_id = st->assembly_id,
                .metadata = elem->metadata(),
            });
        } else if (const auto* p = elem->proxy()) {
            proxies_to_copy.push_back(CopiedProxySnapshot{
                .name = std::string(elem->name()),
                .position = p->position,
                .width = p->width_meters,
                .depth = p->depth_meters,
                .height = p->height_meters,
                .mesh = p->mesh,
                .metadata = elem->metadata(),
            });
        }
    }

    // Automatically copy any unselected hosted openings on copied walls
    for (const auto& elem : elements_) {
        if (requested_opening_ids.contains(elem.id())) continue;
        if (const auto* d = elem.door()) {
            if (requested_wall_ids.contains(d->host_wall_id)) {
                openings_to_copy.push_back(CopiedOpeningSnapshot{
                    .source_id = elem.id(),
                    .kind = OpeningKind::Door,
                    .name = std::string(elem.name()),
                    .host_wall_id = d->host_wall_id,
                    .offset_meters = d->offset_meters,
                    .width_meters = d->width_meters,
                    .height_meters = d->height_meters,
                    .sill_height_meters = 0.0,
                    .level_offset_meters = d->level_offset_meters,
                    .level_locked = d->level_locked,
                    .mesh = d->mesh,
                    .metadata = elem.metadata(),
                });
            }
        } else if (const auto* win = elem.window()) {
            if (requested_wall_ids.contains(win->host_wall_id)) {
                openings_to_copy.push_back(CopiedOpeningSnapshot{
                    .source_id = elem.id(),
                    .kind = OpeningKind::Window,
                    .name = std::string(elem.name()),
                    .host_wall_id = win->host_wall_id,
                    .offset_meters = win->offset_meters,
                    .width_meters = win->width_meters,
                    .height_meters = win->height_meters,
                    .sill_height_meters = win->sill_height_meters,
                    .level_offset_meters = win->level_offset_meters,
                    .level_locked = win->level_locked,
                    .mesh = win->mesh,
                    .metadata = elem.metadata(),
                });
            }
        }
    }

    const auto find_next_higher_level = [this](ElementId base_id) -> ElementId {
        const auto* base_elem = find_ptr(base_id);
        if (base_elem == nullptr || base_elem->level() == nullptr) return 0;
        const auto base_elev = base_elem->level()->elevation_meters;
        double best_elev = std::numeric_limits<double>::infinity();
        ElementId best_id = 0;
        for (const auto& elem : elements_) {
            if (const auto* lvl = elem.level()) {
                if (lvl->elevation_meters > base_elev + 1e-6 && lvl->elevation_meters < best_elev) {
                    best_elev = lvl->elevation_meters;
                    best_id = elem.id();
                }
            }
        }
        return best_id;
    };

    std::vector<ElementId> all_created_ids;

    for (const auto target_level_id : target_level_ids) {
        const auto target_top_level_id = find_next_higher_level(target_level_id);
        std::map<ElementId, ElementId> old_wall_to_new_wall;

        // Pass 1: Copy Walls
        for (const auto& wall : walls_to_copy) {
            ElementId new_wall_id = 0;
            if (wall.arc.has_value()) {
                new_wall_id = create_curved_wall(
                    wall.name,
                    wall.axis,
                    *wall.arc,
                    wall.thickness_meters,
                    wall.height_meters,
                    target_level_id,
                    wall.assembly_id,
                    wall.wall_type_id
                );
            } else {
                new_wall_id = create_wall(
                    wall.name,
                    wall.axis,
                    wall.thickness_meters,
                    wall.height_meters,
                    target_level_id,
                    wall.assembly_id,
                    wall.wall_type_id
                );
            }
            if (auto* new_elem = find_ptr(new_wall_id)) {
                new_elem->metadata() = wall.metadata;
                if (auto* new_wall = new_elem->wall()) {
                    new_wall->base_offset_meters = wall.base_offset_meters;
                    new_wall->top_offset_meters = wall.top_offset_meters;
                    new_wall->height_mode = wall.height_mode;
                    new_wall->disallow_join_start = wall.disallow_join_start;
                    new_wall->disallow_join_end = wall.disallow_join_end;
                    if (wall.has_top_level && target_top_level_id != 0) {
                        new_wall->top_level_id = target_top_level_id;
                    }
                }
            }
            old_wall_to_new_wall[wall.source_id] = new_wall_id;
            all_created_ids.push_back(new_wall_id);
        }

        // Pass 2: Copy Doors & Windows
        for (const auto& op : openings_to_copy) {
            const auto it = old_wall_to_new_wall.find(op.host_wall_id);
            if (it == old_wall_to_new_wall.end()) continue;

            if (op.kind == OpeningKind::Door) {
                const auto new_door_id = create_door(
                    op.name,
                    it->second,
                    op.offset_meters,
                    op.width_meters,
                    op.height_meters
                );
                if (auto* new_elem = find_ptr(new_door_id)) {
                    new_elem->metadata() = op.metadata;
                    if (auto* new_door = new_elem->door()) {
                        new_door->level_offset_meters = op.level_offset_meters;
                        new_door->level_locked = op.level_locked;
                        new_door->mesh = op.mesh;
                    }
                }
                all_created_ids.push_back(new_door_id);
            } else if (op.kind == OpeningKind::Window) {
                const auto new_win_id = create_window(
                    op.name,
                    it->second,
                    op.offset_meters,
                    op.width_meters,
                    op.height_meters,
                    op.sill_height_meters
                );
                if (auto* new_elem = find_ptr(new_win_id)) {
                    new_elem->metadata() = op.metadata;
                    if (auto* new_win = new_elem->window()) {
                        new_win->level_offset_meters = op.level_offset_meters;
                        new_win->level_locked = op.level_locked;
                        new_win->mesh = op.mesh;
                    }
                }
                all_created_ids.push_back(new_win_id);
            }
        }

        // Pass 3: Slabs, Roofs, Columns, Beams, Stairs, Proxies
        for (const auto& sl : slabs_to_copy) {
            const auto new_id = create_slab(
                target_level_id,
                sl.polygon,
                sl.thickness_meters,
                sl.material_id,
                sl.assembly_id,
                sl.elevation_offset
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = sl.metadata;
            }
            all_created_ids.push_back(new_id);
        }

        for (const auto& rf : roofs_to_copy) {
            std::vector<ElementId> mapped_sources;
            for (const auto sid : rf.source_wall_ids) {
                const auto it = old_wall_to_new_wall.find(sid);
                if (it != old_wall_to_new_wall.end()) mapped_sources.push_back(it->second);
            }
            const auto new_id = create_roof(
                target_level_id,
                rf.polygon,
                rf.roof_type,
                rf.thickness_meters,
                rf.material_id,
                rf.assembly_id,
                rf.slope_degrees,
                rf.overhang_meters,
                mapped_sources
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = rf.metadata;
            }
            all_created_ids.push_back(new_id);
        }

        for (const auto& col : columns_to_copy) {
            const auto new_id = create_column(
                target_level_id,
                col.position,
                col.width,
                col.depth,
                col.height,
                col.material_id
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = col.metadata;
            }
            all_created_ids.push_back(new_id);
        }

        for (const auto& bm : beams_to_copy) {
            const auto new_id = create_beam(
                target_level_id,
                bm.start,
                bm.end,
                bm.width,
                bm.height,
                bm.material_id,
                bm.elevation_offset,
                bm.start_cutback,
                bm.end_cutback,
                bm.vertical_justification
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = bm.metadata;
            }
            all_created_ids.push_back(new_id);
        }

        for (const auto& st : stairs_to_copy) {
            const auto new_id = create_stair_layout(
                target_level_id,
                target_top_level_id != 0 ? target_top_level_id : target_level_id,
                st.path_points,
                st.width,
                st.total_rise,
                st.riser_count,
                st.tread_count,
                st.landing_depth,
                st.layout_kind,
                st.railing_enabled,
                st.material_id,
                st.assembly_id
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = st.metadata;
            }
            all_created_ids.push_back(new_id);
        }

        for (const auto& px : proxies_to_copy) {
            const auto new_id = create_proxy(
                px.name,
                target_level_id,
                px.position,
                px.width,
                px.depth,
                px.height,
                px.mesh
            );
            if (auto* new_elem = find_ptr(new_id)) {
                new_elem->metadata() = px.metadata;
            }
            all_created_ids.push_back(new_id);
        }
    }

    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }

    return all_created_ids;
}

} // namespace tbe::core
