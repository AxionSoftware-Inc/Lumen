#include "EngineApiTemplatesCommon.hpp"

namespace tbe::api {

Project make_residential_template(int building_count, int story_count) {
    if (building_count < 1 || building_count > 12 || story_count < 1 || story_count > 30) {
        throw std::invalid_argument("residential template supports 1-12 buildings and 1-30 stories");
    }

    const auto project_name = building_count == 1
        ? (story_count == 3 ? "Modern Residence · 3 Storey Villa" : "9 Storey Residential Tower")
        : "Residential Campus";
    Project project{project_name};
    auto& document = project.active_document();
    // Calling auto_join for every one of hundreds of walls turns a template
    // import into an O(n^3) operation. The fixture has exact endpoints and
    // explicit roof source walls, so joins and room discovery can safely be
    // deferred until the user asks for final analysis.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto exterior_wall_type = catalog.exterior_wall_type;
    const auto interior_wall_type = catalog.interior_wall_type;
    const auto floor_assembly = catalog.residential_floor_assembly;
    const auto foundation_assembly = catalog.foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    std::vector<ElementId> levels;
    // Storeys are semantic building levels; the roof has its own level above
    // the last storey so it is visible and editable as Level N+1.
    levels.reserve(static_cast<std::size_t>(story_count + 1));
    for (int story = 0; story < story_count; ++story) {
        levels.push_back(document.create_level("Level " + std::to_string(story + 1), story * 3.2, 3.2));
    }
    const auto roof_level_id = document.create_level(
        "Level " + std::to_string(story_count + 1) + " (Roof)",
        story_count * 3.2,
        3.2
    );

    constexpr double width = 12.0;
    constexpr double depth = 8.0;
    constexpr double building_pitch_x = 18.0;
    constexpr double building_pitch_y = 15.0;
    for (int building = 0; building < building_count; ++building) {
        if ((building + 1) % 10 == 0 || building == 0) {
            LOG_BENCH("Creating building %d / %d (%d storeys)...", building + 1, building_count, story_count);
        }
        const auto origin_x = static_cast<double>(building % 3) * building_pitch_x;
        const auto origin_y = static_cast<double>(building / 3) * building_pitch_y;
        // Deliberately use an orthogonal L-shaped residential footprint in
        // the bundled engine template. This exercises wall-loop ordering,
        // rooms, layered floors/ceilings and the automatic footprint roof on
        // the first screen instead of hiding those paths behind a rectangle.
        const double split_x = origin_x + 7.0;
        const double split_y = origin_y + 4.0;
        const std::vector<Point2> footprint{
            {.x = origin_x, .y = origin_y},
            {.x = origin_x + width, .y = origin_y},
            {.x = origin_x + width, .y = split_y},
            {.x = split_x, .y = split_y},
            {.x = split_x, .y = origin_y + depth},
            {.x = origin_x, .y = origin_y + depth},
        };
        // One foundation belongs to the building, not to every storey. Its
        // top is aligned with Level 1; ordinary storeys get their own floor
        // slab below.
        document.create_slab(
            levels.front(),
            footprint,
            0.33,
            concrete,
            foundation_assembly,
            -0.33
        );

        if (building_count == 1) {
            // Courtyard compound ("Hovli") site zoning:
            // 1. Full perimeter estate garden lawn (Maysazor)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-6.0, -8.0, 18.0, 14.0),
                0.12, catalog.grass_material, catalog.grass_assembly, -0.52
            );

            // 2. Driveway & Carport (Darvozaxona / Avtoturargoh)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(12.0, -8.0, 16.5, 1.2),
                0.08, catalog.asphalt_material, catalog.asphalt_floor_assembly, -0.34
            );

            // 3. Pedestrian entrance walkway from street to front portal (Piyodalar yo'lagi)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(2.40, -8.0, 5.20, 0.0),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );

            // 4. House perimeter paved apron (Otmostka yo'lak)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-1.20, -1.20, 12.0, 0.0),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-1.20, 0.0, 0.0, 9.20),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(0.0, 8.0, 7.0, 9.20),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );

            // 5. Yozgi Ayvon (Covered garden terrace in the inner L-corner)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(7.0, 4.0, 12.0, 8.5),
                0.08, catalog.paving_material, catalog.paving_assembly, -0.15
            );

            // Shaded Ayvon columns
            document.create_column(levels.front(), {.x = 7.30, .y = 8.20}, 0.28, 0.28, 3.2, concrete);
            document.create_column(levels.front(), {.x = 11.70, .y = 8.20}, 0.28, 0.28, 3.2, concrete);
            document.create_column(levels.front(), {.x = 11.70, .y = 4.30}, 0.28, 0.28, 3.2, concrete);

            // Ayvon outdoor dining
            add_template_builtin_family(
                document, "Ayvon Outdoor Dining Table", "builtin-table-dining-v1",
                "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
                levels.front(), {.x = 9.50, .y = 6.25}, 1.80, 0.90, 0.75
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair North", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 9.50, .y = 7.15}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair South", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 9.50, .y = 5.35}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair West", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 8.25, .y = 6.25}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair East", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 10.75, .y = 6.25}, 0.52, 0.55, 0.90
            );

            // Carport parked vehicle (Sedan car)
            add_template_builtin_family(
                document, "Family Car · Sedan", "builtin-vehicle-car-sedan-v1",
                "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
                levels.front(), {.x = 14.25, .y = -3.50}, 1.85, 4.80, 1.45
            );

            // Courtyard double swing gate (Darvoza)
            add_template_builtin_family(
                document, "Courtyard Vehicle Swing Gate", "builtin-gate-courtyard-swing-v1",
                "builtin-gate-courtyard-swing-v1-3600", "Swing Gate 3600 × 200 × 2400", "genericModel",
                levels.front(), {.x = 14.25, .y = -8.00}, 3.60, 0.20, 2.40
            );

            // Pedestrian entrance wicket gate (Darvoza eshigi / Piyodalar darvozasi)
            add_template_builtin_family(
                document, "Pedestrian Wicket Gate", "builtin-gate-wicket-pedestrian-v1",
                "builtin-gate-wicket-pedestrian-v1-1000", "Wicket Gate 1000 × 140 × 2200", "genericModel",
                levels.front(), {.x = 3.80, .y = -8.00}, 1.00, 0.14, 2.20
            );

            // Perimeter boundary fence panels
            const std::vector<Point2> fence_posts{
                {-4.75, -8.0}, {-2.25, -8.0}, {0.25, -8.0}, // Front West
                {6.45, -8.0}, {8.95, -8.0}, {11.45, -8.0},  // Front Middle (between wicket and car gate)
                {17.05, -8.0},                               // Front East
            };
            for (std::size_t i = 0; i < fence_posts.size(); ++i) {
                add_template_builtin_family(
                    document, "Front Fence Panel " + std::to_string(i + 1), "builtin-fence-perimeter-panel-v1",
                    "builtin-fence-perimeter-panel-v1-1800", "Slat Fence Panel 2500 × 80 × 1800", "genericModel",
                    levels.front(), fence_posts[i], 2.50, 0.08, 1.80
                );
            }

            // Garden bollard luminaires
            const std::vector<Point2> bollard_positions{
                {2.10, -2.50}, {2.10, -6.00}, {5.50, -2.50}, {5.50, -6.00}, // Pathway
                {6.60, 8.80}, {12.40, 8.80}, {17.0, 0.0}, {17.0, 6.0},      // Garden & Terrace
            };
            for (std::size_t i = 0; i < bollard_positions.size(); ++i) {
                add_template_builtin_family(
                    document, "Garden Bollard Light " + std::to_string(i + 1), "builtin-lighting-garden-bollard-v1",
                    "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
                    levels.front(), bollard_positions[i], 0.18, 0.18, 0.85
                );
            }

            // Interior Furniture - Level 1
            add_template_builtin_family(
                document, "Living Room Sectional Sofa", "builtin-sofa-sectional-v1",
                "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
                levels[0], {.x = 4.80, .y = 6.00}, 2.60, 1.80, 0.85
            );
            add_template_builtin_family(
                document, "Living Room Coffee Table", "builtin-table-coffee-simple-v1",
                "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 500 × 420", "furniture",
                levels[0], {.x = 4.80, .y = 4.70}, 1.00, 0.50, 0.42
            );
            add_template_builtin_family(
                document, "Living Room Armchair", "builtin-chair-armchair-simple-v1",
                "builtin-chair-armchair-simple-v1-type", "Armchair 850 × 800 × 800", "furniture",
                levels[0], {.x = 6.40, .y = 6.00}, 0.85, 0.80, 0.80
            );
            add_template_builtin_family(
                document, "Living Room Bookshelf", "builtin-bookshelf-open-simple-v1",
                "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 320 × 1800", "casework",
                levels[0], {.x = 3.20, .y = 7.40}, 0.90, 0.32, 1.80
            );
            add_template_builtin_family(
                document, "Kitchen Base Cabinets", "builtin-kitchen-base-cabinet-v1",
                "builtin-kitchen-base-cabinet-v1-type", "Base 2400 × 650 × 900", "casework",
                levels[0], {.x = 10.20, .y = 0.50}, 2.40, 0.65, 0.90
            );
            add_template_builtin_family(
                document, "Kitchen Refrigerator", "builtin-appliance-refrigerator-v1",
                "builtin-appliance-refrigerator-v1-type", "Freestanding Refrigerator", "casework",
                levels[0], {.x = 11.35, .y = 3.40}, 0.90, 0.75, 2.05
            );
            add_template_builtin_family(
                document, "Kitchen Island Table", "builtin-table-kitchen-island-v1",
                "builtin-table-kitchen-island-v1-type", "Kitchen Island 2200 × 900 × 950", "furniture",
                levels[0], {.x = 9.40, .y = 2.00}, 2.20, 0.90, 0.95
            );
            add_template_builtin_family(
                document, "Guest WC Toilet", "builtin-fixture-toilet-v1",
                "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
                levels[0], {.x = 1.40, .y = 0.80}, 0.40, 0.70, 0.45
            );
            add_template_builtin_family(
                document, "Guest WC Vanity", "builtin-fixture-vanity-v1",
                "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
                levels[0], {.x = 2.20, .y = 0.80}, 0.90, 0.55, 0.85
            );
            add_template_builtin_family(
                document, "Boiler & Laundry Storage", "builtin-storage-cabinet-v1",
                "builtin-storage-cabinet-v1-type", "Storage Cabinet 2560 × 750 × 2620", "casework",
                levels[0], {.x = 1.40, .y = 3.00}, 2.56, 0.75, 2.62
            );
            add_template_builtin_family(
                document, "Study Home Office Desk", "builtin-table-desk-simple-v1",
                "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                levels[0], {.x = 1.40, .y = 4.50}, 1.20, 0.60, 0.75
            );

            // Interior Furniture - Level 2 (if story_count >= 2)
            if (story_count >= 2) {
                add_template_builtin_family(
                    document, "Master Suite Double Bed", "builtin-bed-double-v1",
                    "builtin-bed-double-v1-type", "Double Bed 1800 × 2000 × 1050", "furniture",
                    levels[1], {.x = 9.50, .y = 2.00}, 1.80, 2.00, 1.05
                );
                add_template_builtin_family(
                    document, "Master Suite Nightstand Left", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 8.30, .y = 2.00}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Master Suite Nightstand Right", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 10.70, .y = 2.00}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Master Suite Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1200 × 600 × 2100", "casework",
                    levels[1], {.x = 11.20, .y = 3.60}, 1.20, 0.60, 2.10
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Single Bed", "builtin-bed-single-v1",
                    "builtin-bed-single-v1-type", "Single Bed 1000 × 2000 × 950", "furniture",
                    levels[1], {.x = 1.40, .y = 6.50}, 1.00, 2.00, 0.95
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Nightstand", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 0.60, .y = 6.50}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Study Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                    levels[1], {.x = 1.40, .y = 4.80}, 1.20, 0.60, 0.75
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
                    levels[1], {.x = 2.40, .y = 4.80}, 1.00, 0.60, 2.00
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Single Bed", "builtin-bed-single-v1",
                    "builtin-bed-single-v1-type", "Single Bed 1000 × 2000 × 950", "furniture",
                    levels[1], {.x = 4.80, .y = 6.50}, 1.00, 2.00, 0.95
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Nightstand", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 4.00, .y = 6.50}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Study Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                    levels[1], {.x = 4.80, .y = 4.80}, 1.20, 0.60, 0.75
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
                    levels[1], {.x = 5.80, .y = 4.80}, 1.00, 0.60, 2.00
                );
                add_template_builtin_family(
                    document, "Family Bathroom Bathtub", "builtin-fixture-bathtub-v1",
                    "builtin-fixture-bathtub-v1-type", "Standard Bathtub 1700 × 750 × 600", "genericModel",
                    levels[1], {.x = 1.40, .y = 1.10}, 1.70, 0.75, 0.60
                );
                add_template_builtin_family(
                    document, "Family Bathroom Toilet", "builtin-fixture-toilet-v1",
                    "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
                    levels[1], {.x = 2.20, .y = 1.10}, 0.40, 0.70, 0.45
                );
                add_template_builtin_family(
                    document, "Family Bathroom Vanity", "builtin-fixture-vanity-v1",
                    "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
                    levels[1], {.x = 2.20, .y = 2.20}, 0.90, 0.55, 0.85
                );
            }

            // Interior Furniture - Level 3 (if story_count >= 3)
            if (story_count >= 3) {
                add_template_builtin_family(
                    document, "Penthouse Lounge Three-Seat Sofa", "builtin-sofa-three-seat-v1",
                    "builtin-sofa-three-seat-v1-type", "Three Seat Sofa", "furniture",
                    levels[2], {.x = 4.50, .y = 6.00}, 2.20, 0.90, 0.85
                );
                add_template_builtin_family(
                    document, "Penthouse Lounge Coffee Table", "builtin-table-coffee-simple-v1",
                    "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 500 × 420", "furniture",
                    levels[2], {.x = 4.50, .y = 4.80}, 1.00, 0.50, 0.42
                );
                add_template_builtin_family(
                    document, "Penthouse Two-Seat Sofa", "builtin-sofa-two-seat-simple-v1",
                    "builtin-sofa-two-seat-simple-v1-type", "Two Seat 1500 × 800 × 800", "furniture",
                    levels[2], {.x = 6.20, .y = 6.00}, 1.50, 0.80, 0.80
                );
                add_template_builtin_family(
                    document, "Penthouse Armchair", "builtin-chair-armchair-simple-v1",
                    "builtin-chair-armchair-simple-v1-type", "Armchair 850 × 800 × 800", "furniture",
                    levels[2], {.x = 2.80, .y = 6.00}, 0.85, 0.80, 0.80
                );
                add_template_builtin_family(
                    document, "Penthouse Executive Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1400 × 700 × 750", "furniture",
                    levels[2], {.x = 9.50, .y = 2.00}, 1.40, 0.70, 0.75
                );
                add_template_builtin_family(
                    document, "Penthouse Open Bookshelf", "builtin-bookshelf-open-simple-v1",
                    "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 320 × 1800", "casework",
                    levels[2], {.x = 9.50, .y = 3.20}, 0.90, 0.32, 1.80
                );
                add_template_builtin_family(
                    document, "Penthouse Library Cabinet", "builtin-storage-cabinet-v1",
                    "builtin-storage-cabinet-v1-type", "Storage Cabinet", "casework",
                    levels[2], {.x = 1.40, .y = 6.00}, 2.56, 0.75, 2.62
                );
            }
        }
        std::vector<ElementId> top_perimeter;
        for (int story = 0; story < story_count; ++story) {
            const auto level_id = levels[static_cast<std::size_t>(story)];
            std::vector<ElementId> perimeter;
            perimeter.reserve(footprint.size());
            for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
                const auto wall_id = document.create_wall(
                    "Building " + std::to_string(building + 1) + " exterior wall",
                    Line2{.start = footprint[edge], .end = footprint[(edge + 1) % footprint.size()]},
                    0.24,
                    3.2,
                    level_id
                );
                document.set_wall_type(wall_id, exterior_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(wall_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
                perimeter.push_back(wall_id);
            }

            // Clean architectural floor plan zoning with watertight wall junctions:
            // 1. East wing divider separating Wing B (Kitchen/Dining on L1, Master Suite on L2) from the central core
            const auto wing_partition_id = document.create_wall(
                story == 0 ? "Level 1 East Wing Divider · Kitchen & Dining"
                           : ("Level " + std::to_string(story + 1) + " East Wing Divider"),
                Line2{.start = {.x = split_x, .y = origin_y}, .end = {.x = split_x, .y = split_y}},
                0.16,
                3.2,
                level_id
            );
            document.set_wall_type(wing_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(wing_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 2. Main cross partition separating northern living quarters from southern foyer/stair hall
            const auto cross_partition_id = document.create_wall(
                story == 0 ? "Level 1 Main Cross Partition · Living Room"
                           : ("Level " + std::to_string(story + 1) + " Main Cross Partition"),
                Line2{.start = {.x = origin_x, .y = split_y}, .end = {.x = split_x, .y = split_y}},
                0.16,
                3.2,
                level_id
            );
            document.set_wall_type(cross_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(cross_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 3. North wing partition separating grand salon from study/guest bedroom
            const auto north_partition_id = document.create_wall(
                story == 0 ? "Level 1 North Partition · Salon & Study"
                           : ("Level " + std::to_string(story + 1) + " North Partition"),
                Line2{.start = {.x = origin_x + 2.80, .y = split_y}, .end = {.x = origin_x + 2.80, .y = origin_y + depth}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(north_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(north_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 4. South wing partition separating entrance vestibule/bath from central stair hall
            const auto south_partition_id = document.create_wall(
                story == 0 ? "Level 1 South Partition · Foyer & Service"
                           : ("Level " + std::to_string(story + 1) + " South Partition"),
                Line2{.start = {.x = origin_x + 2.80, .y = origin_y}, .end = {.x = origin_x + 2.80, .y = split_y}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(south_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(south_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 5. West service divider separating powder room/WC from boiler & laundry room
            const auto service_divider_id = document.create_wall(
                story == 0 ? "Level 1 Service Divider · WC & Laundry"
                           : ("Level " + std::to_string(story + 1) + " Service Divider"),
                Line2{.start = {.x = origin_x, .y = origin_y + 2.00}, .end = {.x = origin_x + 2.80, .y = origin_y + 2.00}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(service_divider_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(service_divider_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // Doors: 8 architectural doors per storey with generous clearances to all wall intersections
            // 1. Exterior main entrance / balcony door (South facade)
            document.create_door(
                story == 0 ? "Main Entrance Portal Door" : ("Level " + std::to_string(story + 1) + " Balcony Door"),
                perimeter[0], 3.80, story == 0 ? 1.00 : 0.90, 2.20
            );

            // 2. Exterior garden terrace door (East facade)
            document.create_door(
                story == 0 ? "Garden Patio Terrace Door" : ("Level " + std::to_string(story + 1) + " Terrace Door"),
                perimeter[1], 2.00, 0.90, 2.10
            );

            // 3. Guest powder room / bathroom door
            document.create_door(
                story == 0 ? "Guest Powder Room Door" : ("Level " + std::to_string(story + 1) + " Bathroom Door"),
                service_divider_id, 1.40, 0.80, 2.10
            );

            // 4. Boiler & laundry / dressing room door
            document.create_door(
                story == 0 ? "Boiler & Laundry Room Door" : ("Level " + std::to_string(story + 1) + " Dressing Room Door"),
                south_partition_id, 3.00, 0.80, 2.10
            );

            // 5. Kitchen & dining portal door
            document.create_door(
                story == 0 ? "Kitchen & Dining Portal Door" : ("Level " + std::to_string(story + 1) + " East Wing Suite Door"),
                wing_partition_id, 2.00, 1.00, 2.20
            );

            // 6. Living room grand portal door
            document.create_door(
                story == 0 ? "Living Room Grand Portal Door" : ("Level " + std::to_string(story + 1) + " Bedroom 1 Door"),
                cross_partition_id, 4.90, 1.20, 2.20
            );

            // 7. Study / ground floor guest room door
            document.create_door(
                story == 0 ? "Study / Guest Bedroom Door" : ("Level " + std::to_string(story + 1) + " Bedroom 2 Door"),
                north_partition_id, 1.50, 0.85, 2.10
            );

            // 8. Foyer vestibule circulation door
            document.create_door(
                story == 0 ? "Foyer Vestibule Inner Door" : ("Level " + std::to_string(story + 1) + " Gallery Hall Door"),
                south_partition_id, 1.00, 0.85, 2.10
            );

            // Facade Windows: Daylight for all rooms with realistic sill heights and generous proportions
            document.create_window("Kitchen South Daylight Window", perimeter[0], 9.80, 1.80, 1.40, 0.90);
            document.create_window("Stair Hall South Window", perimeter[0], 6.20, 1.40, 1.40, 0.90);
            document.create_window("Dining Patio Panorama Window", perimeter[2], 2.50, 1.60, 1.50, 0.80);
            document.create_window("Living Room Courtyard Window", perimeter[3], 2.00, 1.60, 1.50, 0.80);
            document.create_window("Living Room North Panorama Window", perimeter[4], 2.40, 2.00, 1.50, 0.80);
            document.create_window("Study / Bedroom West Daylight Window", perimeter[5], 2.00, 1.60, 1.40, 0.90);
            document.create_window("Service & Sanitary Ventilation Window", perimeter[5], 6.00, 0.80, 0.80, 1.40);

            // Structural concrete columns at primary grid nodes
            document.create_column(level_id, {.x = origin_x + 2.80, .y = split_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = split_x, .y = split_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + 2.80, .y = origin_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = split_x, .y = origin_y}, 0.28, 0.28, 3.2, concrete);

            // Structural load-bearing beams along primary grid axes
            document.create_beam(level_id, {.x = origin_x, .y = split_y}, {.x = origin_x + width, .y = split_y}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = origin_x + 2.80, .y = origin_y}, {.x = origin_x + 2.80, .y = origin_y + depth}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = split_x, .y = origin_y}, {.x = split_x, .y = origin_y + depth}, 0.24, 0.42, concrete);

            // Circulation stairs inside the stair hall with generous clearances to partitions
            if (story + 1 < story_count) {
                document.create_stair_layout(
                    level_id,
                    levels[static_cast<std::size_t>(story + 1)],
                    {
                        {.x = origin_x + 5.75, .y = origin_y + 0.40},
                        {.x = origin_x + 5.75, .y = origin_y + 3.20}
                    },
                    1.05, 3.2, 18, 17, 0.0,
                    tbe::core::StairLayoutKind::Straight, true,
                    concrete, stair_assembly
                );
            }

            document.create_slab(
                level_id,
                footprint,
                0.242,
                concrete,
                floor_assembly,
                0.0
            );
            document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
            if (story + 1 == story_count) {
                top_perimeter = perimeter;
            }
        }
        // The starter model demonstrates the same automatic footprint path
        // used by authoring: an L-shaped boundary, slope and overhang are
        // resolved in the C++ engine and remain linked to source walls.
        document.create_roof(roof_level_id, footprint, tbe::core::RoofType::AutoFootprint, 0.20, concrete, roof_assembly, 25.0, 0.50, std::move(top_perimeter));
    }
    // Resolve the template's perimeter and partition intersections once all
    // walls exist.  This gives the starter buildings real mitered/corner
    // joins while avoiding repeated work during creation of each wall.
    document.auto_join_walls();
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    (void)document.detect_rooms();
    document.clear_dirty_room_requests();
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}


} // namespace tbe::api
