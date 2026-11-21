// Generated from apps/viewer_flutter/assets/families/*.bimfamily
#pragma once

#include <tbe/core/Element.hpp>
#include <string_view>
#include <vector>
#include <unordered_map>
#include <algorithm>

#include "BuiltinFamilyMeshesPart1.hpp"
#include "BuiltinFamilyMeshesPart2.hpp"
#include "BuiltinFamilyMeshesPart3.hpp"

namespace tbe::api {

struct FamilyMeshTemplate {
    double default_w;
    double default_d;
    double default_h;
    const double* vertices; // 3 floats per vertex: vx, vy (height), vz (depth)
    std::size_t vertex_count;
    const uint32_t* indices; // 3 indices per triangle
    std::size_t index_count;
};

inline const FamilyMeshTemplate* find_family_mesh_template(std::string_view asset_id) {
    if (asset_id == "builtin-appliance-refrigerator-v1") {
        static const FamilyMeshTemplate tmpl{0.9000, 0.7500, 2.0500, builtin_appliance_refrigerator_v1_verts, 40, builtin_appliance_refrigerator_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-bed-double-v1") {
        static const FamilyMeshTemplate tmpl{1.8000, 2.0000, 1.0500, builtin_bed_double_v1_verts, 24, builtin_bed_double_v1_indices, 108};
        return &tmpl;
    }
    if (asset_id == "builtin-bed-single-v1") {
        static const FamilyMeshTemplate tmpl{1.0000, 2.0000, 0.9500, builtin_bed_single_v1_verts, 24, builtin_bed_single_v1_indices, 108};
        return &tmpl;
    }
    if (asset_id == "builtin-bookshelf-open-simple-v1") {
        static const FamilyMeshTemplate tmpl{0.9000, 0.3200, 1.8000, builtin_bookshelf_open_simple_v1_verts, 64, builtin_bookshelf_open_simple_v1_indices, 288};
        return &tmpl;
    }
    if (asset_id == "builtin-kitchen-base-cabinet-v1") {
        static const FamilyMeshTemplate tmpl{2.4000, 0.6500, 0.9000, builtin_kitchen_base_cabinet_v1_verts, 40, builtin_kitchen_base_cabinet_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-storage-cabinet-v1") {
        static const FamilyMeshTemplate tmpl{2.5600, 0.7500, 2.6200, builtin_storage_cabinet_v1_verts, 104, builtin_storage_cabinet_v1_indices, 468};
        return &tmpl;
    }
    if (asset_id == "builtin-chair-armchair-simple-v1") {
        static const FamilyMeshTemplate tmpl{0.8500, 0.8000, 0.8000, builtin_chair_armchair_simple_v1_verts, 40, builtin_chair_armchair_simple_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-chair-dining-v1") {
        static const FamilyMeshTemplate tmpl{0.5200, 0.5500, 0.9000, builtin_chair_dining_v1_verts, 48, builtin_chair_dining_v1_indices, 216};
        return &tmpl;
    }
    if (asset_id == "builtin-chair-office-v1") {
        static const FamilyMeshTemplate tmpl{0.6800, 0.6800, 1.0500, builtin_chair_office_v1_verts, 40, builtin_chair_office_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-column-concrete-v1") {
        static const FamilyMeshTemplate tmpl{0.4000, 0.4000, 3.2000, builtin_column_concrete_v1_verts, 24, builtin_column_concrete_v1_indices, 108};
        return &tmpl;
    }
    if (asset_id == "builtin-door-double-glazed-v1") {
        static const FamilyMeshTemplate tmpl{1.6000, 0.2000, 2.2000, builtin_door_double_glazed_v1_verts, 144, builtin_door_double_glazed_v1_indices, 648};
        return &tmpl;
    }
    if (asset_id == "builtin-door-single-flush-v1") {
        static const FamilyMeshTemplate tmpl{0.9000, 0.2000, 2.1000, builtin_door_single_flush_v1_verts, 88, builtin_door_single_flush_v1_indices, 396};
        return &tmpl;
    }
    if (asset_id == "builtin-fence-perimeter-panel-v1") {
        static const FamilyMeshTemplate tmpl{2.5000, 0.0800, 1.8000, builtin_fence_perimeter_panel_v1_verts, 112, builtin_fence_perimeter_panel_v1_indices, 504};
        return &tmpl;
    }
    if (asset_id == "builtin-fixture-bathtub-v1") {
        static const FamilyMeshTemplate tmpl{1.7000, 0.7500, 0.6000, builtin_fixture_bathtub_v1_verts, 24, builtin_fixture_bathtub_v1_indices, 108};
        return &tmpl;
    }
    if (asset_id == "builtin-fixture-toilet-v1") {
        static const FamilyMeshTemplate tmpl{0.4000, 0.7000, 0.4500, builtin_fixture_toilet_v1_verts, 24, builtin_fixture_toilet_v1_indices, 108};
        return &tmpl;
    }
    if (asset_id == "builtin-fixture-vanity-v1") {
        static const FamilyMeshTemplate tmpl{0.9000, 0.5500, 0.8500, builtin_fixture_vanity_v1_verts, 32, builtin_fixture_vanity_v1_indices, 144};
        return &tmpl;
    }
    if (asset_id == "builtin-gate-courtyard-swing-v1") {
        static const FamilyMeshTemplate tmpl{3.6000, 0.2000, 2.4000, builtin_gate_courtyard_swing_v1_verts, 256, builtin_gate_courtyard_swing_v1_indices, 1152};
        return &tmpl;
    }
    if (asset_id == "builtin-gate-wicket-pedestrian-v1") {
        static const FamilyMeshTemplate tmpl{1.0000, 0.1400, 2.2000, builtin_gate_wicket_pedestrian_v1_verts, 112, builtin_gate_wicket_pedestrian_v1_indices, 504};
        return &tmpl;
    }
    if (asset_id == "builtin-lighting-garden-bollard-v1") {
        static const FamilyMeshTemplate tmpl{0.1800, 0.1800, 0.8500, builtin_lighting_garden_bollard_v1_verts, 32, builtin_lighting_garden_bollard_v1_indices, 144};
        return &tmpl;
    }
    if (asset_id == "builtin-nightstand-bedside-simple-v1") {
        static const FamilyMeshTemplate tmpl{0.4500, 0.4000, 0.5000, builtin_nightstand_bedside_simple_v1_verts, 40, builtin_nightstand_bedside_simple_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-railing-glass-modern-v1") {
        static const FamilyMeshTemplate tmpl{2.0000, 0.0800, 1.0000, builtin_railing_glass_modern_v1_verts, 56, builtin_railing_glass_modern_v1_indices, 252};
        return &tmpl;
    }
    if (asset_id == "builtin-railing-steel-slat-v1") {
        static const FamilyMeshTemplate tmpl{2.0000, 0.0800, 1.0000, builtin_railing_steel_slat_v1_verts, 120, builtin_railing_steel_slat_v1_indices, 540};
        return &tmpl;
    }
    if (asset_id == "builtin-sofa-sectional-v1") {
        static const FamilyMeshTemplate tmpl{2.6000, 1.8000, 0.8500, builtin_sofa_sectional_v1_verts, 40, builtin_sofa_sectional_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-sofa-three-seat-v1") {
        static const FamilyMeshTemplate tmpl{2.2000, 0.9000, 0.8500, builtin_sofa_three_seat_v1_verts, 40, builtin_sofa_three_seat_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-sofa-two-seat-simple-v1") {
        static const FamilyMeshTemplate tmpl{1.5000, 0.8000, 0.8000, builtin_sofa_two_seat_simple_v1_verts, 40, builtin_sofa_two_seat_simple_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-stair-l-shaped-v1") {
        static const FamilyMeshTemplate tmpl{2.4000, 3.6000, 3.2000, builtin_stair_l_shaped_v1_verts, 104, builtin_stair_l_shaped_v1_indices, 468};
        return &tmpl;
    }
    if (asset_id == "builtin-stair-straight-v1") {
        static const FamilyMeshTemplate tmpl{1.2000, 4.8000, 3.2000, builtin_stair_straight_v1_verts, 96, builtin_stair_straight_v1_indices, 432};
        return &tmpl;
    }
    if (asset_id == "builtin-table-coffee-simple-v1") {
        static const FamilyMeshTemplate tmpl{1.0000, 0.5000, 0.4200, builtin_table_coffee_simple_v1_verts, 48, builtin_table_coffee_simple_v1_indices, 216};
        return &tmpl;
    }
    if (asset_id == "builtin-table-desk-simple-v1") {
        static const FamilyMeshTemplate tmpl{1.2000, 0.6000, 0.7500, builtin_table_desk_simple_v1_verts, 48, builtin_table_desk_simple_v1_indices, 216};
        return &tmpl;
    }
    if (asset_id == "builtin-table-dining-v1") {
        static const FamilyMeshTemplate tmpl{1.8000, 0.9000, 0.7500, builtin_table_dining_v1_verts, 40, builtin_table_dining_v1_indices, 180};
        return &tmpl;
    }
    if (asset_id == "builtin-table-kitchen-island-v1") {
        static const FamilyMeshTemplate tmpl{2.2000, 0.9000, 0.9500, builtin_table_kitchen_island_v1_verts, 32, builtin_table_kitchen_island_v1_indices, 144};
        return &tmpl;
    }
    if (asset_id == "builtin-vehicle-car-sedan-v1") {
        static const FamilyMeshTemplate tmpl{1.8500, 4.8000, 1.4500, builtin_vehicle_car_sedan_v1_verts, 80, builtin_vehicle_car_sedan_v1_indices, 360};
        return &tmpl;
    }
    if (asset_id == "builtin-wall-sweep-belt-v1") {
        static const FamilyMeshTemplate tmpl{3.0000, 0.0600, 0.2400, builtin_wall_sweep_belt_v1_verts, 8, builtin_wall_sweep_belt_v1_indices, 36};
        return &tmpl;
    }
    if (asset_id == "builtin-wardrobe-two-door-simple-v1") {
        static const FamilyMeshTemplate tmpl{1.0000, 0.6000, 2.0000, builtin_wardrobe_two_door_simple_v1_verts, 72, builtin_wardrobe_two_door_simple_v1_indices, 324};
        return &tmpl;
    }
    if (asset_id == "builtin-window-single-casement-v1") {
        static const FamilyMeshTemplate tmpl{1.2000, 0.1800, 1.4000, builtin_window_single_casement_v1_verts, 88, builtin_window_single_casement_v1_indices, 396};
        return &tmpl;
    }
    if (asset_id == "builtin-window-wide-picture-v1") {
        static const FamilyMeshTemplate tmpl{2.4000, 0.1800, 1.5000, builtin_window_wide_picture_v1_verts, 88, builtin_window_wide_picture_v1_indices, 396};
        return &tmpl;
    }
    return nullptr;
}


inline tbe::core::MeshBuffer make_family_detailed_mesh(
    std::string_view asset_id,
    tbe::core::Point2 center,
    double width_meters,
    double depth_meters,
    double height_meters
) {
    const auto* tmpl = find_family_mesh_template(asset_id);
    if (tmpl == nullptr) {
        std::string lower;
        for (char c : asset_id) lower += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        for (const auto& [prefix, fallback_id] : std::initializer_list<std::pair<std::string_view, std::string_view>>{
            {"sofa-three", "builtin-sofa-three-seat-v1"},
            {"sofa-two", "builtin-sofa-two-seat-simple-v1"},
            {"sofa", "builtin-sofa-three-seat-v1"},
            {"couch", "builtin-sofa-three-seat-v1"},
            {"divan", "builtin-sofa-three-seat-v1"},
            {"bed-double", "builtin-bed-double-v1"},
            {"bed-single", "builtin-bed-single-v1"},
            {"bed", "builtin-bed-double-v1"},
            {"karavot", "builtin-bed-double-v1"},
            {"bathtub", "builtin-fixture-bathtub-v1"},
            {"vanna", "builtin-fixture-bathtub-v1"},
            {"toilet", "builtin-fixture-toilet-v1"},
            {"unitaz", "builtin-fixture-toilet-v1"},
            {"vanity", "builtin-fixture-vanity-v1"},
            {"sink", "builtin-fixture-vanity-v1"},
            {"dining", "builtin-table-dining-v1"},
            {"coffee", "builtin-table-coffee-simple-v1"},
            {"desk", "builtin-table-desk-simple-v1"},
            {"table", "builtin-table-dining-v1"},
            {"stol", "builtin-table-dining-v1"},
            {"armchair", "builtin-chair-armchair-simple-v1"},
            {"chair", "builtin-chair-dining-v1"},
            {"stul", "builtin-chair-dining-v1"},
            {"wardrobe", "builtin-wardrobe-two-door-simple-v1"},
            {"bookshelf", "builtin-bookshelf-open-simple-v1"},
            {"storage", "builtin-storage-cabinet-v1"},
            {"shkaf", "builtin-wardrobe-two-door-simple-v1"},
            {"kitchen", "builtin-kitchen-base-cabinet-v1"},
            {"cabinet", "builtin-kitchen-base-cabinet-v1"},
            {"refrigerator", "builtin-appliance-refrigerator-v1"},
            {"muzlatgich", "builtin-appliance-refrigerator-v1"},
            {"sedan", "builtin-vehicle-car-sedan-v1"},
            {"car", "builtin-vehicle-car-sedan-v1"},
            {"avto", "builtin-vehicle-car-sedan-v1"},
            {"bollard", "builtin-lighting-garden-bollard-v1"},
        }) {
            if (lower.find(prefix) != std::string::npos) {
                tmpl = find_family_mesh_template(fallback_id);
                if (tmpl != nullptr) break;
            }
        }
    }

    if (tmpl == nullptr || tmpl->vertex_count == 0 || tmpl->index_count == 0) {
        const auto x0 = center.x - (width_meters * 0.5);
        const auto x1 = center.x + (width_meters * 0.5);
        const auto y0 = center.y - (depth_meters * 0.5);
        const auto y1 = center.y + (depth_meters * 0.5);
        tbe::core::MeshBuffer mesh;
        mesh.vertices = {
            {.x = x0, .y = y0, .z = 0.0},
            {.x = x1, .y = y0, .z = 0.0},
            {.x = x1, .y = y1, .z = 0.0},
            {.x = x0, .y = y1, .z = 0.0},
            {.x = x0, .y = y0, .z = height_meters},
            {.x = x1, .y = y0, .z = height_meters},
            {.x = x1, .y = y1, .z = height_meters},
            {.x = x0, .y = y1, .z = height_meters},
        };
        mesh.indices = {
            0, 3, 2, 0, 2, 1,
            4, 5, 6, 4, 6, 7,
            0, 1, 5, 0, 5, 4,
            1, 2, 6, 1, 6, 5,
            2, 3, 7, 2, 7, 6,
            3, 0, 4, 3, 4, 7,
        };
        return mesh;
    }

    const double sx = (tmpl->default_w > 1e-4) ? (width_meters / tmpl->default_w) : 1.0;
    const double sz = (tmpl->default_d > 1e-4) ? (depth_meters / tmpl->default_d) : 1.0;
    const double sy = (tmpl->default_h > 1e-4) ? (height_meters / tmpl->default_h) : 1.0;

    tbe::core::MeshBuffer mesh;
    mesh.vertices.reserve(tmpl->vertex_count);
    for (std::size_t i = 0; i < tmpl->vertex_count; ++i) {
        const double vx = tmpl->vertices[i * 3 + 0];
        const double vy = tmpl->vertices[i * 3 + 1];
        const double vz = tmpl->vertices[i * 3 + 2];
        mesh.vertices.push_back(tbe::core::Point3{
            .x = center.x + vx * sx,
            .y = center.y + vz * sz,
            .z = vy * sy,
        });
    }

    mesh.indices.assign(tmpl->indices, tmpl->indices + tmpl->index_count);
    return mesh;
}

} // namespace tbe::api

