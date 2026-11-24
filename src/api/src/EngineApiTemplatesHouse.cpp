#include "EngineApiTemplatesCommon.hpp"
#include <array>

namespace tbe::api {

Project make_professional_house_template() {
    Project project{"Modern Courtyard Villa · 2 Storey"};
    auto& document = project.active_document();
    // Author the whole fixture in one batch. This keeps the initial frame
    // cheap and leaves joins/room discovery deterministic after all hosts,
    // openings and reusable family instances have been added.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto exterior_wall_type = catalog.exterior_wall_type;
    const auto interior_wall_type = catalog.interior_wall_type;
    const auto floor_assembly = catalog.wood_floor_assembly;
    const auto foundation_assembly = catalog.foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    const auto level_1 = document.create_level("Level 1", 0.0, 3.2);
    const auto level_2 = document.create_level("Level 2", 3.2, 3.2);
    const auto roof_level = document.create_level("Roof", 6.4, 3.2);
    const std::vector<Point2> footprint{
        {.x = 0.0, .y = 0.0},
        {.x = 12.0, .y = 0.0},
        {.x = 12.0, .y = 10.0},
        {.x = 0.0, .y = 10.0},
    };
    const auto rectangle = [](double min_x, double min_y, double max_x, double max_y) {
        return std::vector<Point2>{
            {.x = min_x, .y = min_y},
            {.x = max_x, .y = min_y},
            {.x = max_x, .y = max_y},
            {.x = min_x, .y = max_y},
        };
    };

    // Site datum is intentionally stepped: grass, driveway and paving never
    // share a coplanar face, which avoids mobile depth-buffer shimmer.
    document.create_slab(level_1, rectangle(-4.0, -5.0, 16.0, 15.0), 0.12,
                         catalog.grass_material, catalog.grass_assembly, -0.52);
    document.create_slab(level_1, rectangle(4.6, -4.0, 7.4, 0.0), 0.08,
                         catalog.asphalt_material, catalog.asphalt_floor_assembly, -0.34);
    document.create_slab(level_1, rectangle(3.4, -1.4, 8.6, 0.0), 0.06,
                         catalog.paving_material, catalog.paving_assembly, -0.24);
    document.create_slab(level_1, rectangle(1.0, 10.2, 11.0, 12.0), 0.06,
                         catalog.paving_material, catalog.paving_assembly, -0.24);
    document.create_slab(level_1, rectangle(-0.35, -0.35, 12.35, 10.35), 0.30,
                         concrete, foundation_assembly, -0.34);

    const auto add_wall = [&](std::string name, Point2 start, Point2 end, ElementId level_id,
                              ElementId type_id, ElementId top_level_id) {
        const auto wall_id = document.create_wall(std::move(name), Line2{.start = start, .end = end},
                                                  0.20, 3.2, level_id);
        document.set_wall_type(wall_id, type_id);
        document.set_wall_level_constraints(wall_id, level_id, top_level_id, 0.0, 0.0,
                                            tbe::core::WallHeightMode::TopLevel);
        return wall_id;
    };

    const auto add_family = [&](std::string_view name, std::string_view asset_id,
                                std::string_view type_id, std::string_view type_name,
                                std::string_view category, ElementId level_id, Point2 position,
                                double width_meters, double depth_meters, double height_meters) {
        const auto instance_id = document.create_proxy(
            std::string(name), level_id, position, width_meters, depth_meters, height_meters,
            make_family_detailed_mesh(asset_id, position, width_meters, depth_meters, height_meters));
        document.set_element_family_reference(
            instance_id, std::string(asset_id), std::string(name), std::string(type_id),
            std::string(type_name), std::string(category), {}, {}, {},
            family_plan_symbol(width_meters, depth_meters, category, asset_id, name));
        return instance_id;
    };

    const auto family_type = [](std::string_view asset_id) {
        return std::string(asset_id) + "-type";
    };
    const auto add_builtin_family = [&](std::string_view name, std::string_view asset_id,
                                        std::string_view type_name, std::string_view category,
                                        ElementId level_id, Point2 position,
                                        double width_meters, double depth_meters, double height_meters) {
        const auto type_id = family_type(asset_id);
        return add_family(name, asset_id, type_id, type_name, category, level_id, position,
                          width_meters, depth_meters, height_meters);
    };

    std::vector<ElementId> top_perimeter;
    for (const auto& [story_index, level_id] : std::array<std::pair<int, ElementId>, 2>{
             std::pair{0, level_1}, std::pair{1, level_2}}) {
        const auto top_level_id = story_index == 0 ? level_2 : roof_level;
        std::vector<ElementId> perimeter;
        perimeter.reserve(4);
        for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
            perimeter.push_back(add_wall(
                story_index == 0 ? "Level 1 exterior wall" : "Level 2 exterior wall",
                footprint[edge], footprint[(edge + 1) % footprint.size()], level_id,
                exterior_wall_type, top_level_id));
        }

        // Architectural interior division forming fully enclosed, functional rooms
        // with exact joins to perimeter and spine walls:
        // West division between living and bedroom/study zones:
        (void)add_wall(
            story_index == 0 ? "Level 1 west dividing wall" : "Level 2 west dividing wall",
            {.x = 0.0, .y = 6.0}, {.x = 4.50, .y = 6.0}, level_id,
            interior_wall_type, top_level_id);
        // East division between kitchen and bathrooms/dressing zones:
        (void)add_wall(
            story_index == 0 ? "Level 1 east dividing wall" : "Level 2 east dividing wall",
            {.x = 7.50, .y = 6.0}, {.x = 12.0, .y = 6.0}, level_id,
            interior_wall_type, top_level_id);
        // Central foyer entrance walls (South zone):
        const auto wall_foyer_w = add_wall(
            story_index == 0 ? "Level 1 foyer west wall" : "Level 2 vestibule west wall",
            {.x = 4.50, .y = 0.0}, {.x = 4.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_foyer_e = add_wall(
            story_index == 0 ? "Level 1 foyer east wall" : "Level 2 vestibule east wall",
            {.x = 7.50, .y = 0.0}, {.x = 7.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_foyer_n = add_wall(
            story_index == 0 ? "Level 1 foyer north arch" : "Level 2 vestibule north wall",
            {.x = 4.50, .y = 4.0}, {.x = 7.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        // Central staircase and gallery hall walls (North zone):
        const auto wall_hall_w = add_wall(
            story_index == 0 ? "Level 1 hall west wall" : "Level 2 gallery west wall",
            {.x = 4.50, .y = 4.0}, {.x = 4.50, .y = 10.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_hall_e = add_wall(
            story_index == 0 ? "Level 1 hall east wall" : "Level 2 gallery east wall",
            {.x = 7.50, .y = 4.0}, {.x = 7.50, .y = 10.0}, level_id,
            interior_wall_type, top_level_id);
        // Bathrooms / service partition:
        (void)add_wall(
            story_index == 0 ? "Level 1 bath divider" : "Level 2 bath divider",
            {.x = 7.50, .y = 8.0}, {.x = 12.0, .y = 8.0}, level_id,
            interior_wall_type, top_level_id);

        // Interior doors connecting rooms seamlessly:
        document.create_door(story_index == 0 ? "Level 1 living room door" : "Level 2 master bed door",
                             wall_foyer_w, 2.00, 1.00, 2.10);
        document.create_door(story_index == 0 ? "Level 1 kitchen door" : "Level 2 bedroom door",
                             wall_foyer_e, 2.00, 1.00, 2.10);
        document.create_door(story_index == 0 ? "Level 1 hall portal" : "Level 2 gallery portal",
                             wall_foyer_n, 1.50, 1.10, 2.10);
        document.create_door(story_index == 0 ? "Level 1 guest room door" : "Level 2 study door",
                             wall_hall_w, 3.20, 0.90, 2.10);
        document.create_door(story_index == 0 ? "Level 1 guest bath door" : "Level 2 dressing door",
                             wall_hall_e, 2.80, 0.85, 2.10);
        document.create_door(story_index == 0 ? "Level 1 family bath door" : "Level 2 master bath door",
                             wall_hall_e, 4.80, 0.85, 2.10);

        // Exterior doors and facade windows:
        document.create_door(story_index == 0 ? "Level 1 main entrance" : "Level 2 balcony portal",
                             perimeter.front(), 6.00, 1.20, 2.20);
        document.create_door(story_index == 0 ? "Level 1 garden terrace door" : "Level 2 rear terrace door",
                             perimeter[2], 6.00, 1.20, 2.20);

        // Windows for natural illumination in all living areas:
        document.create_window(story_index == 0 ? "Level 1 living window south" : "Level 2 master window south",
                               perimeter.front(), 2.25, 2.20, 1.50, 0.80);
        document.create_window(story_index == 0 ? "Level 1 kitchen window south" : "Level 2 bedroom window south",
                               perimeter.front(), 9.75, 2.20, 1.50, 0.80);
        document.create_window(story_index == 0 ? "Level 1 living window west" : "Level 2 master window west",
                               perimeter[3], 7.50, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 study window west" : "Level 2 study window west",
                               perimeter[3], 2.50, 1.60, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 dining window east" : "Level 2 bedroom window east",
                               perimeter[1], 2.50, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 guest bath window" : "Level 2 dressing window",
                               perimeter[1], 7.00, 0.90, 0.90, 1.40);
        document.create_window(story_index == 0 ? "Level 1 guest room window north" : "Level 2 study window north",
                               perimeter[2], 9.75, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 family bath window" : "Level 2 master bath window",
                               perimeter[2], 2.25, 0.90, 0.90, 1.40);

        // Structural columns on 6.0m grid:
        document.create_column(level_id, {.x = 0.70, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 6.00, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 0.70, .y = 5.00}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 5.00}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 0.70, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 6.00, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_beam(level_id, {.x = 0.80, .y = 5.00}, {.x = 11.20, .y = 5.00}, 0.24, 0.42, concrete);
        document.create_beam(level_id, {.x = 0.80, .y = 9.30}, {.x = 11.20, .y = 9.30}, 0.24, 0.42, concrete);

        document.create_slab(level_id, footprint, 0.20, concrete, floor_assembly, 0.0);
        document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
        if (story_index == 0) {
            document.create_stair_layout(
                level_1, level_2,
                {{.x = 5.00, .y = 5.20}, {.x = 5.00, .y = 8.20}, {.x = 6.80, .y = 8.20}},
                1.15, 3.2, 18, 17, 0.90, tbe::core::StairLayoutKind::LShape, true,
                concrete, stair_assembly);
        } else {
            top_perimeter = perimeter;
        }
    }

    // Smooth entry garden terrace feature: elegant architectural curved balustrade
    // wall welcoming guests into the courtyard at the main entry portico.
    const auto arc_center = Point2{.x = 6.0, .y = -3.50};
    const auto arc_radius = std::hypot(3.0, 1.70);
    const auto arc_start = std::atan2(1.70, -3.0);
    const auto arc_end = std::atan2(1.70, 3.0);
    document.create_curved_wall(
        "Curved entrance facade", Line2{.start = {.x = 3.0, .y = -1.80}, .end = {.x = 9.0, .y = -1.80}},
        tbe::core::WallArcData{
            .center = arc_center,
            .radius_meters = arc_radius,
            .start_angle_radians = arc_start,
            .sweep_radians = arc_end - arc_start,
        }, 0.20, 1.20, level_1, 0, exterior_wall_type);

    document.create_roof(roof_level, footprint, tbe::core::RoofType::AutoFootprint, 0.20,
                         concrete, roof_assembly, 25.0, 0.60, std::move(top_perimeter));

    // Comprehensive architectural furnishings:
    // Level 1:
    // Mehmonxona (Living Room):
    add_builtin_family("Sofa · Three Seat", "builtin-sofa-three-seat-v1",
                       "Three Seat 2200 × 900 × 850", "furniture", level_1,
                       {.x = 2.25, .y = 2.00}, 2.20, 0.90, 0.85);
    add_builtin_family("Sofa · Two Seat", "builtin-sofa-two-seat-simple-v1",
                       "Two Seat 1600 × 850 × 820", "furniture", level_1,
                       {.x = 1.20, .y = 3.60}, 1.60, 0.85, 0.82);
    add_builtin_family("Armchair · Simple", "builtin-chair-armchair-simple-v1",
                       "Armchair 850 × 850 × 850", "furniture", level_1,
                       {.x = 3.40, .y = 3.60}, 0.85, 0.85, 0.85);
    add_builtin_family("Table · Coffee", "builtin-table-coffee-simple-v1",
                       "Coffee 1100 × 600 × 450", "furniture", level_1,
                       {.x = 2.25, .y = 3.20}, 1.10, 0.60, 0.45);
    add_builtin_family("Cabinet · Media Console", "builtin-storage-cabinet-v1",
                       "Modern 2560 × 750 × 2620", "casework", level_1,
                       {.x = 1.50, .y = 0.50}, 2.40, 0.50, 0.65);

    // Oshxona & Dining (Kitchen & Dining):
    add_builtin_family("Table · Dining", "builtin-table-dining-v1",
                       "Dining 1800 × 900 × 750", "furniture", level_1,
                       {.x = 9.75, .y = 2.50}, 1.80, 0.90, 0.75);
    add_builtin_family("Chair · Dining A", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 8.80, .y = 2.50}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining B", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 10.70, .y = 2.50}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining C", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 9.75, .y = 1.80}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining D", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 9.75, .y = 3.20}, 0.52, 0.55, 0.90);
    add_builtin_family("Cabinet · Kitchen Base", "builtin-kitchen-base-cabinet-v1",
                       "Base 2400 × 650 × 900", "casework", level_1,
                       {.x = 10.50, .y = 0.65}, 2.40, 0.65, 0.90);
    add_builtin_family("Table · Kitchen Island", "builtin-table-kitchen-island-v1",
                       "Island 1800 × 900 × 900", "casework", level_1,
                       {.x = 9.75, .y = 4.50}, 1.80, 0.90, 0.90);
    add_builtin_family("Appliance · Refrigerator", "builtin-appliance-refrigerator-v1",
                       "Freestanding 900 × 750 × 2050", "casework", level_1,
                       {.x = 11.20, .y = 5.20}, 0.90, 0.75, 2.05);

    // Dahliz / Foyer:
    add_builtin_family("Cabinet · Cloakroom Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_1,
                       {.x = 5.20, .y = 3.50}, 1.20, 0.60, 2.10);

    // Guest Bedroom:
    add_builtin_family("Bed · Double Guest", "builtin-bed-double-v1",
                       "Double 1800 × 2000 × 1050", "furniture", level_1,
                       {.x = 2.25, .y = 8.20}, 1.80, 2.00, 1.05);
    add_builtin_family("Nightstand · Guest Left", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_1,
                       {.x = 1.00, .y = 8.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Nightstand · Guest Right", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_1,
                       {.x = 3.50, .y = 8.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Table · Desk Guest", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_1,
                       {.x = 3.60, .y = 6.60}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Guest", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_1,
                       {.x = 3.60, .y = 7.10}, 0.60, 0.60, 0.95);
    add_builtin_family("Wardrobe · Guest", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_1,
                       {.x = 0.60, .y = 6.60}, 1.20, 0.60, 2.10);

    // Bathrooms Level 1:
    add_builtin_family("Fixture · Toilet Guest", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_1,
                       {.x = 8.40, .y = 6.80}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Guest", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_1,
                       {.x = 10.50, .y = 6.80}, 0.90, 0.55, 0.85);
    add_builtin_family("Fixture · Bathtub Family", "builtin-fixture-bathtub-v1",
                       "Standard 1700 × 750 × 600", "genericModel", level_1,
                       {.x = 10.50, .y = 9.10}, 1.70, 0.75, 0.60);
    add_builtin_family("Fixture · Toilet Family", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_1,
                       {.x = 8.40, .y = 9.10}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Family", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_1,
                       {.x = 8.40, .y = 8.30}, 0.90, 0.55, 0.85);

    // Columns:
    add_builtin_family("Column · Exterior Classic West", "builtin-exterior-column-v1",
                       "Classic 620 × 620 × 3120", "column", level_1,
                       {.x = 3.20, .y = -0.80}, 0.62, 0.62, 3.12);
    add_builtin_family("Column · Exterior Classic East", "builtin-exterior-column-v1",
                       "Classic 620 × 620 × 3120", "column", level_1,
                       {.x = 8.80, .y = -0.80}, 0.62, 0.62, 3.12);

    // Level 2 Furnishings:
    // Master Bedroom Suite:
    add_builtin_family("Bed · Double Master", "builtin-bed-double-v1",
                       "Double 1800 × 2000 × 1050", "furniture", level_2,
                       {.x = 2.25, .y = 2.80}, 1.80, 2.00, 1.05);
    add_builtin_family("Nightstand · Master Left", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 1.00, .y = 2.80}, 0.50, 0.45, 0.55);
    add_builtin_family("Nightstand · Master Right", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 3.50, .y = 2.80}, 0.50, 0.45, 0.55);
    add_builtin_family("Armchair · Master Lounge", "builtin-chair-armchair-simple-v1",
                       "Armchair 850 × 850 × 850", "furniture", level_2,
                       {.x = 1.20, .y = 1.20}, 0.85, 0.85, 0.85);
    add_builtin_family("Wardrobe · Master", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 3.60, .y = 5.20}, 1.20, 0.60, 2.10);

    // Children Bedroom:
    add_builtin_family("Bed · Single Children A", "builtin-bed-single-v1",
                       "Single 1000 × 2000 × 950", "furniture", level_2,
                       {.x = 8.50, .y = 2.20}, 1.00, 2.00, 0.95);
    add_builtin_family("Bed · Single Children B", "builtin-bed-single-v1",
                       "Single 1000 × 2000 × 950", "furniture", level_2,
                       {.x = 11.00, .y = 2.20}, 1.00, 2.00, 0.95);
    add_builtin_family("Nightstand · Children", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 9.75, .y = 2.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Table · Desk Children", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_2,
                       {.x = 9.75, .y = 5.20}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Children", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_2,
                       {.x = 9.75, .y = 4.60}, 0.60, 0.60, 0.95);
    add_builtin_family("Bookshelf · Children", "builtin-bookshelf-open-simple-v1",
                       "Bookshelf 1200 × 350 × 1800", "furniture", level_2,
                       {.x = 11.30, .y = 4.00}, 1.20, 0.35, 1.80);

    // Home Office / Study:
    add_builtin_family("Table · Desk Study", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_2,
                       {.x = 2.25, .y = 8.50}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Study", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_2,
                       {.x = 2.25, .y = 7.80}, 0.60, 0.60, 0.95);
    add_builtin_family("Bookshelf · Study", "builtin-bookshelf-open-simple-v1",
                       "Bookshelf 1200 × 350 × 1800", "furniture", level_2,
                       {.x = 0.60, .y = 8.50}, 1.20, 0.35, 1.80);
    add_builtin_family("Sofa · Study Lounge", "builtin-sofa-two-seat-simple-v1",
                       "Two Seat 1600 × 850 × 820", "furniture", level_2,
                       {.x = 3.50, .y = 7.50}, 1.60, 0.85, 0.82);

    // Walk-in Dressing:
    add_builtin_family("Wardrobe · Dressing A", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 8.50, .y = 6.80}, 1.20, 0.60, 2.10);
    add_builtin_family("Wardrobe · Dressing B", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 10.50, .y = 6.80}, 1.20, 0.60, 2.10);

    // Bathrooms Level 2:
    add_builtin_family("Fixture · Bathtub Master", "builtin-fixture-bathtub-v1",
                       "Standard 1700 × 750 × 600", "genericModel", level_2,
                       {.x = 10.50, .y = 9.10}, 1.70, 0.75, 0.60);
    add_builtin_family("Fixture · Toilet Master", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_2,
                       {.x = 8.40, .y = 9.10}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Master", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_2,
                       {.x = 8.40, .y = 8.30}, 0.90, 0.55, 0.85);

    // Railing for upper gallery:
    add_builtin_family("Railing · Gallery Glass", "builtin-railing-glass-modern-v1",
                       "Glass Railing 2000 × 100 × 1000", "genericModel", level_2,
                       {.x = 5.00, .y = 7.00}, 2.00, 0.10, 1.00);

    // Courtyard compound site elements: driveway vehicle, gates, fencing and lighting
    add_builtin_family("Sedan Vehicle · Driveway", "builtin-vehicle-car-sedan-v1",
                       "Sedan 1850 × 4800 × 1450", "genericModel", level_1,
                       {.x = 6.00, .y = -2.50}, 1.85, 4.80, 1.45);
    add_builtin_family("Courtyard Swing Gate", "builtin-gate-courtyard-swing-v1",
                       "Swing Gate 3600 × 200 × 2400", "genericModel", level_1,
                       {.x = 6.00, .y = -4.20}, 3.60, 0.20, 2.40);
    add_builtin_family("Pedestrian Wicket Gate", "builtin-gate-wicket-pedestrian-v1",
                       "Wicket Gate 1000 × 140 × 2200", "genericModel", level_1,
                       {.x = 3.60, .y = -4.20}, 1.00, 0.14, 2.20);
    add_builtin_family("Boundary Fence Panel West", "builtin-fence-perimeter-panel-v1",
                       "Slat Fence Panel 2500 × 80 × 1800", "genericModel", level_1,
                       {.x = 0.50, .y = -4.20}, 2.50, 0.08, 1.80);
    add_builtin_family("Boundary Fence Panel East", "builtin-fence-perimeter-panel-v1",
                       "Slat Fence Panel 2500 × 80 × 1800", "genericModel", level_1,
                       {.x = 10.50, .y = -4.20}, 2.50, 0.08, 1.80);
    add_builtin_family("Garden Bollard Light 1", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 3.00, .y = -1.20}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 2", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 9.00, .y = -1.20}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 3", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 0.80, .y = 10.50}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 4", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 11.20, .y = 10.50}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Terrace Dining Table", "builtin-table-dining-v1",
                       "Dining 1800 × 900 × 750", "furniture", level_1,
                       {.x = 6.00, .y = 11.10}, 1.80, 0.90, 0.75);
    add_builtin_family("Garden Terrace Dining Chair A", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 4.90, .y = 11.10}, 0.52, 0.55, 0.90);
    add_builtin_family("Garden Terrace Dining Chair B", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 7.10, .y = 11.10}, 0.52, 0.55, 0.90);

    document.auto_join_walls();
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    const auto room_ids = document.detect_rooms();
    for (const auto room_id : room_ids) {
        const auto* elem = document.find_ptr(room_id);
        if (elem == nullptr || elem->room() == nullptr) continue;
        const auto* room = elem->room();
        const auto& poly = !room->interior_boundary_polygon.empty()
            ? room->interior_boundary_polygon
            : room->centerline_boundary_polygon;
        if (poly.empty()) continue;
        double cx = 0.0, cy = 0.0;
        for (const auto& pt : poly) {
            cx += pt.x;
            cy += pt.y;
        }
        cx /= poly.size();
        cy /= poly.size();

        if (room->level_id == level_1) {
            if (cx < 4.5 && cy < 6.0) {
                document.update_room(room_id, "Mehmonxona (Living Room)", "101");
            } else if (cx > 7.5 && cy < 6.0) {
                document.update_room(room_id, "Oshxona va Oshxona zali (Kitchen & Dining)", "102");
            } else if (cx >= 4.5 && cx <= 7.5 && cy < 4.0) {
                document.update_room(room_id, "Dahliz / Kirish (Entrance Foyer)", "103");
            } else if (cx >= 4.5 && cx <= 7.5 && cy >= 4.0) {
                document.update_room(room_id, "Asosiy Pillapoya zali (Staircase Hall)", "104");
            } else if (cx < 4.5 && cy >= 6.0) {
                document.update_room(room_id, "Mehmonlar xonasi (Guest Bedroom)", "105");
            } else if (cx > 7.5 && cy >= 6.0 && cy < 8.0) {
                document.update_room(room_id, "Mehmonlar sanuzeli (Guest Powder Room)", "106");
            } else if (cx > 7.5 && cy >= 8.0) {
                document.update_room(room_id, "Katta hammom (Family Bathroom)", "107");
            }
        } else if (room->level_id == level_2) {
            if (cx < 4.5 && cy < 6.0) {
                document.update_room(room_id, "Master yotoqxona (Master Bedroom Suite)", "201");
            } else if (cx > 7.5 && cy < 6.0) {
                document.update_room(room_id, "Bolalar yotoqxonasi (Children's Bedroom)", "202");
            } else if (cx >= 4.5 && cx <= 7.5 && cy < 4.0) {
                document.update_room(room_id, "Balkon vestibyuli (Balcony Foyer)", "203");
            } else if (cx >= 4.5 && cx <= 7.5 && cy >= 4.0) {
                document.update_room(room_id, "2-qavat Galereyasi (Upper Gallery)", "204");
            } else if (cx < 4.5 && cy >= 6.0) {
                document.update_room(room_id, "Shaxsiy ish kabineti (Home Office & Study)", "205");
            } else if (cx > 7.5 && cy >= 6.0 && cy < 8.0) {
                document.update_room(room_id, "Kiyinish xonasi (Walk-in Dressing)", "206");
            } else if (cx > 7.5 && cy >= 8.0) {
                document.update_room(room_id, "2-qavat Master hammomi (Upper Master Bath)", "207");
            }
        }
    }
    (void)document.generate_floor_systems_for_all_rooms(floor_assembly);
    (void)document.generate_ceiling_systems_for_all_rooms(ceiling_assembly, 2.85);
    document.clear_dirty_room_requests();
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}


} // namespace tbe::api
