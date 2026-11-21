#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <cmath>
#include <numeric>
#include <stdexcept>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

void Document::regenerate_dirty_geometry(GeometryDetail detail) {
    GeometryService geometry;
    for (auto& element : elements_) {
        auto* wall = element.wall();
        if (wall != nullptr) {
            auto resolved = *wall;
            resolved.height_meters = resolved_wall_height(*wall);
            const auto* wall_assembly = wall->assembly_id == 0 ? nullptr : get_layered_assembly(wall->assembly_id);
            const auto* wall_type = wall->wall_type_id == 0 ? nullptr : get_wall_type(wall->wall_type_id);
            // WallTypeData is authoritative whenever a malformed/legacy
            // record happens to carry both references. Normal project loads
            // remove the second reference, but regeneration must remain safe
            // for raw documents too.
            const auto* layers = wall_type != nullptr
                ? &wall_type->layers
                : (wall_assembly != nullptr ? &wall_assembly->layers : nullptr);
            const auto assembly_revision = cache_assembly_revision(wall_assembly);
            if (layers != nullptr && !layers->empty()) {
                resolved.thickness_meters = std::accumulate(layers->begin(), layers->end(), 0.0, [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                });
            }

            if (detail == GeometryDetail::Envelope) {
                const auto envelope_needs_rebuild = wall->geometry.dirty || wall->geometry_is_layered;
                if (envelope_needs_rebuild) {
                    wall->geometry = geometry.build_wall_geometry(
                        resolved,
                        element.revision(),
                        {}
                    );
                    wall->geometry_is_layered = false;
                }
                if (layers != nullptr && !layers->empty() &&
                    !wall->geometry.mesh.indices.empty()) {
                    // One proxy material slot keeps the envelope
                    // material-aware without expanding the viewport mesh
                    // into every compound layer. Refresh the slot even when
                    // only layer metadata changed and the envelope vertices
                    // were reusable.
                    const auto triangle_count = wall->geometry.mesh.indices.size() / 3;
                    const auto material_changed =
                        wall->geometry.mesh.triangle_material_ids.size() != triangle_count ||
                        std::any_of(
                            wall->geometry.mesh.triangle_material_ids.begin(),
                            wall->geometry.mesh.triangle_material_ids.end(),
                            [&](ElementId material_id) {
                                return material_id != layers->front().material_id;
                            }
                        );
                    if (material_changed) {
                        wall->geometry.mesh.triangle_material_ids.assign(
                            triangle_count,
                            layers->front().material_id
                        );
                    }
                }
            } else if (wall->layered_geometry.dirty ||
                       wall->layered_geometry.assembly_revision != assembly_revision) {
                wall->layered_geometry = geometry.build_wall_geometry(
                    resolved,
                    element.revision(),
                    layers == nullptr ? std::vector<WallAssemblyLayer>{} : *layers
                );
                wall->layered_geometry.assembly_revision = assembly_revision;
            }
            if (detail == GeometryDetail::Layered) {
                // Keep the historical geometry field as the requested active
                // detail for callers that explicitly ask for Layered. The
                // envelope cache remains available for the next interactive
                // preview without rebuilding the compound mesh.
                wall->geometry = wall->layered_geometry;
                wall->geometry_is_layered = true;
            }
        }

        auto* slab = element.slab();
        if (slab != nullptr) {
            const auto needs_recompute = slab->generated_geometry_dirty;
            const auto* slab_assembly = slab->assembly_id == 0 ? nullptr : get_layered_assembly(slab->assembly_id);
            const auto assembly_revision = cache_assembly_revision(slab_assembly);
            const auto thickness = slab_assembly == nullptr
                ? slab->thickness_meters
                : layered_assembly_total_thickness(*slab_assembly);
            if (needs_recompute) {
                slab->area_square_meters = detail::polygon_area(slab->boundary_polygon);
                slab->thickness_meters = thickness;
                slab->volume_cubic_meters = slab->area_square_meters * thickness;
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = extrude_polygon_mesh(
                    slab->boundary_polygon,
                    thickness,
                    slab->elevation_offset_meters
                );
                if (slab_assembly != nullptr && !slab_assembly->layers.empty() &&
                    !envelope_mesh.indices.empty()) {
                    envelope_mesh.triangle_material_ids.assign(
                        envelope_mesh.indices.size() / 3,
                        slab_assembly->layers.front().material_id
                    );
                }
                slab->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                slab->mesh = slab->envelope_geometry.mesh;
                slab->geometry_is_layered = false;
                slab->layered_geometry.dirty = slab_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    slab->envelope_geometry,
                    slab->mesh,
                    slab->geometry_is_layered,
                    slab_assembly
                );
            };
            if (!slab->envelope_geometry.dirty &&
                slab->envelope_geometry.assembly_revision != assembly_revision) {
                // Rebind only material metadata when the shared assembly
                // changed without changing its total thickness. This keeps
                // imported/exact vertices intact and avoids a full rebuild.
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || slab->geometry_is_layered ||
                    slab->envelope_geometry.dirty) {
                    if (!needs_recompute && !slab->envelope_geometry.dirty &&
                        !slab->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        slab->mesh = slab->envelope_geometry.mesh;
                        slab->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (slab_assembly != nullptr &&
                       (needs_recompute || slab->layered_geometry.dirty ||
                        slab->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = build_layered_slab_mesh(
                    slab->boundary_polygon,
                    *slab_assembly,
                    slab->elevation_offset_meters
                );
                slab->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                slab->mesh = slab->layered_geometry.mesh;
                slab->geometry_is_layered = true;
            } else if (slab_assembly == nullptr && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                slab->generated_geometry_dirty = false;
            }
        }

        auto* roof = element.roof();
        if (roof != nullptr) {
            const auto needs_recompute = roof->generated_geometry_dirty;
            const auto* roof_assembly = roof->assembly_id == 0 ? nullptr : get_layered_assembly(roof->assembly_id);
            const auto assembly_revision = cache_assembly_revision(roof_assembly);
            if (needs_recompute && !roof->source_wall_ids.empty()) {
                // A wall can be moved through a short invalid intermediate
                // state while the user drags it.  Retain the last valid roof
                // footprint until all source walls close into a loop again.
                try {
                    auto refreshed = detail::build_pick_wall_loop(*this, roof->source_wall_ids);
                    if (!detail::cyclic_polygon_equal(roof->boundary_polygon, refreshed.polygon)) {
                        roof->boundary_polygon = std::move(refreshed.polygon);
                        element.touch();
                    }
                    roof->source_wall_ids = std::move(refreshed.ordered_wall_ids);
                } catch (const std::invalid_argument&) {
                    // Keep the previously valid boundary; the wall edit itself
                    // remains authoritative and can be completed or repaired.
                }
            }
            const auto thickness = roof_assembly != nullptr
                ? layered_assembly_total_thickness(*roof_assembly)
                : roof->thickness_meters;
            if (needs_recompute) {
                roof->thickness_meters = thickness;
                roof->area_square_meters = roof->roof_type == RoofType::Flat
                    ? detail::roof_plan_area(*roof)
                    : detail::roof_surface_area(RoofData{
                        .boundary_polygon = roof->boundary_polygon,
                        .roof_type = roof->roof_type,
                        .thickness_meters = thickness,
                        .slope_degrees = roof->slope_degrees,
                        .overhang_meters = roof->overhang_meters,
                    });
                roof->volume_cubic_meters = roof->area_square_meters * thickness;
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = roof->roof_type == RoofType::Flat
                    ? extrude_polygon_mesh(detail::resolve_roof_boundary(*roof), thickness, 0.0)
                    : roof->roof_type == RoofType::SimpleGable
                        ? detail::build_gable_roof_mesh(*roof, thickness)
                        : detail::build_auto_footprint_roof_mesh(*roof, thickness);
                if (envelope_mesh.indices.empty()) {
                    envelope_mesh = extrude_polygon_mesh(detail::resolve_roof_boundary(*roof), thickness, 0.0);
                }
                if (roof_assembly != nullptr && !roof_assembly->layers.empty() &&
                    !envelope_mesh.indices.empty()) {
                    assign_cache_material(envelope_mesh, roof_assembly->layers.front().material_id);
                }
                roof->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                roof->mesh = roof->envelope_geometry.mesh;
                roof->geometry_is_layered = false;
                roof->layered_geometry.dirty = roof_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    roof->envelope_geometry,
                    roof->mesh,
                    roof->geometry_is_layered,
                    roof_assembly
                );
            };
            if (!roof->envelope_geometry.dirty &&
                roof->envelope_geometry.assembly_revision != assembly_revision) {
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || roof->geometry_is_layered ||
                    roof->envelope_geometry.dirty || roof->mesh.indices.empty()) {
                    if (!needs_recompute && !roof->envelope_geometry.dirty &&
                        !roof->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        roof->mesh = roof->envelope_geometry.mesh;
                        roof->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (const auto* assembly = roof->assembly_id == 0
                           ? nullptr
                           : get_layered_assembly(roof->assembly_id);
                       assembly != nullptr &&
                       (needs_recompute || roof->layered_geometry.dirty ||
                        roof->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = detail::build_layered_roof_mesh(*roof, *assembly);
                roof->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                roof->mesh = roof->layered_geometry.mesh;
                roof->geometry_is_layered = true;
            } else if (roof->assembly_id == 0 && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                roof->generated_geometry_dirty = false;
            }
        }

        auto* column = element.column();
        if (column != nullptr && column->generated_geometry_dirty) {
            column->volume_cubic_meters = column->width_meters * column->depth_meters * column->height_meters;
            column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
            if (column->material_id != 0 && !column->mesh.indices.empty()) {
                column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
            }
            column->generated_geometry_dirty = false;
        }

        auto* beam = element.beam();
        if (beam != nullptr && beam->generated_geometry_dirty) {
            beam->length_meters = length(Line2{.start = beam->start, .end = beam->end});
            beam->volume_cubic_meters = beam->length_meters * beam->width_meters * beam->height_meters;
            beam->mesh = detail::extrude_beam_mesh(
                beam->start,
                beam->end,
                beam->width_meters,
                beam->height_meters,
                beam->elevation_offset_meters,
                beam->start_cutback_meters,
                beam->end_cutback_meters,
                beam->vertical_justification
            );
            if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
                beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
            }
            beam->generated_geometry_dirty = false;
        }

        auto* stair = element.stair();
        if (stair != nullptr) {
            const auto needs_recompute = stair->generated_geometry_dirty;
            const auto* stair_assembly = stair->assembly_id == 0 ? nullptr : get_layered_assembly(stair->assembly_id);
            const auto assembly_revision = cache_assembly_revision(stair_assembly);

            if (needs_recompute) {
                // Legacy/unconnected stairs may carry their own rise with
                // base and top set to the same level. Only a distinct top
                // level is a live vertical constraint.
                if (stair->top_level_id != 0 && stair->top_level_id != stair->base_level_id) {
                    const auto* base_element = find_ptr(stair->base_level_id);
                    const auto* top_element = find_ptr(stair->top_level_id);
                    const auto* base = base_element == nullptr ? nullptr : base_element->level();
                    const auto* top = top_element == nullptr ? nullptr : top_element->level();
                    if (base != nullptr && top != nullptr) {
                        stair->total_rise_meters = std::max(
                            epsilon, top->elevation_meters - base->elevation_meters);
                    }
                }
                stair->footprint_area_square_meters = stair->width_meters * stair->total_run_meters;
                stair->volume_cubic_meters = stair->footprint_area_square_meters * (stair->total_rise_meters / 2.0);
            }

            const auto build_envelope = [&]() {
                auto envelope_mesh = detail::build_stair_mesh(*stair);
                if (stair_assembly != nullptr && !stair_assembly->layers.empty()) {
                    assign_cache_material(envelope_mesh, stair_assembly->layers.front().material_id);
                }
                stair->envelope_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(envelope_mesh),
                };
                stair->mesh = stair->envelope_geometry.mesh;
                stair->geometry_is_layered = false;
                stair->layered_geometry.dirty = stair_assembly != nullptr;
            };

            const auto refresh_envelope_material = [&]() {
                (void)rebind_envelope_material(
                    stair->envelope_geometry,
                    stair->mesh,
                    stair->geometry_is_layered,
                    stair_assembly
                );
            };
            if (!stair->envelope_geometry.dirty &&
                stair->envelope_geometry.assembly_revision != assembly_revision) {
                refresh_envelope_material();
            }

            if (detail == GeometryDetail::Envelope) {
                if (needs_recompute || stair->geometry_is_layered ||
                    stair->envelope_geometry.dirty) {
                    if (!needs_recompute && !stair->envelope_geometry.dirty &&
                        !stair->envelope_geometry.mesh.indices.empty()) {
                        refresh_envelope_material();
                        stair->mesh = stair->envelope_geometry.mesh;
                        stair->geometry_is_layered = false;
                    } else {
                        build_envelope();
                    }
                }
            } else if (stair_assembly != nullptr &&
                       (needs_recompute || stair->layered_geometry.dirty ||
                        stair->layered_geometry.assembly_revision != assembly_revision)) {
                auto layered_mesh = detail::build_layered_stair_mesh(*stair, *stair_assembly);
                stair->layered_geometry = GeneratedMeshCache{
                    .dirty = false,
                    .source_revision = element.revision(),
                    .assembly_revision = assembly_revision,
                    .mesh = std::move(layered_mesh),
                };
                stair->mesh = stair->layered_geometry.mesh;
                stair->geometry_is_layered = true;
            } else if (stair_assembly == nullptr && needs_recompute) {
                build_envelope();
            }
            if (needs_recompute) {
                stair->generated_geometry_dirty = false;
            }
        }
    }
}

DependencyGraph Document::build_dependency_graph() const {
    DependencyGraph graph;

    for (const auto& element : elements_) {
        if (const auto* wall = element.wall()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());

            for (const auto& join : wall->joins) {
                append_unique(graph.connected_walls_by_wall[element.id()], join.other_wall_id);
            }
            for (const auto& opening : wall->openings) {
                append_unique(graph.openings_by_wall[element.id()], opening.element_id);
                append_unique(graph.geometry_by_element[opening.element_id], element.id());
            }
        } else if (const auto* slab = element.slab()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[slab->level_id], element.id());
        } else if (const auto* roof = element.roof()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[roof->level_id], element.id());
            for (const auto wall_id : roof->source_wall_ids) {
                append_unique(graph.geometry_by_element[wall_id], element.id());
            }
        } else if (const auto* column = element.column()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[column->level_id], element.id());
        } else if (const auto* beam = element.beam()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[beam->level_id], element.id());
        } else if (const auto* stair = element.stair()) {
            auto& geometry = graph.geometry_by_element[element.id()];
            append_unique(geometry, element.id());
            append_unique(graph.geometry_by_element[stair->base_level_id], element.id());
            if (stair->top_level_id != 0) {
                append_unique(graph.geometry_by_element[stair->top_level_id], element.id());
            }
        } else if (const auto* room = element.room()) {
            for (const auto boundary_id : room->boundary_wall_ids) {
                append_unique(graph.rooms_by_wall[boundary_id], element.id());
                append_unique(graph.geometry_by_element[boundary_id], element.id());
            }
            for (const auto& [system_id, system] : floor_systems_) {
                if (system.room_id == element.id()) {
                    append_unique(graph.geometry_by_element[element.id()], system_id);
                }
            }
            for (const auto& [system_id, system] : ceiling_systems_) {
                if (system.room_id == element.id()) {
                    append_unique(graph.geometry_by_element[element.id()], system_id);
                }
            }
        }
    }

    return graph;
}

const DependencyGraph& Document::dependency_graph() const {
    if (dependency_graph_dirty_) {
        dependency_graph_cache_ = build_dependency_graph();
        dependency_graph_dirty_ = false;
        ++dependency_graph_version_;
    }
    return dependency_graph_cache_;
}

Revision Document::dependency_graph_version() const noexcept {
    return dependency_graph_version_;
}

void Document::invalidate_dependency_graph_cache() noexcept {
    dependency_graph_dirty_ = true;
}

} // namespace tbe::core
