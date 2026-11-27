#include "EngineApiTemplatesCommon.hpp"

namespace tbe::api {

Project make_structural_building_template(bool with_infill_walls) {
    const std::string name = with_infill_walls
        ? "Structural Concrete Frame + Infill Walls"
        : "Complete Structural Concrete Frame";
    Project project{name};
    auto& doc = project.active_document();
    doc.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(doc);
    const auto concrete_b25 = doc.create_material(
        "Reinforced Concrete B25",
        tbe::core::MaterialCategory::Structural,
        2500.0,
        120.0,
        {{"standard", "GOST 26633"}, {"compressive_strength", "25 MPa"}},
        "#8E9AA8"
    );

    const auto lvl_found = doc.create_level("Level -1 (Poydevor)", -2.00, 2.00);
    const auto lvl_fl1   = doc.create_level("Level 1 (1-qavat)",    0.00, 3.30);
    const auto lvl_fl2   = doc.create_level("Level 2 (2-qavat)",    3.30, 3.30);
    const auto lvl_roof  = doc.create_level("Level 3 (Tom)",        6.60, 2.50);

    const std::vector<double> grid_x = {0.0, 6.0, 12.0};
    const std::vector<double> grid_y = {0.0, 6.0, 12.0};

    // Deep / Shallow foundations and stub columns
    for (size_t ix = 0; ix < grid_x.size(); ++ix) {
        for (size_t iy = 0; iy < grid_y.size(); ++iy) {
            const double x = grid_x[ix];
            const double y = grid_y[iy];

            MeshBuffer footing_mesh{};
            const double h = 0.9;
            // Level -1 elevation is -2.00m. In level-local coordinates, the 0.60m thick isolated
            // footing spans from z = -0.60m up to z = 0.00m so its top surface sits flush at world z = -2.00m,
            // directly supporting the column bottom and tie beams with zero gap.
            footing_mesh.vertices = {
                {x - h, y - h, -0.60}, {x + h, y - h, -0.60}, {x + h, y + h, -0.60}, {x - h, y + h, -0.60},
                {x - h, y - h,  0.00}, {x + h, y - h,  0.00}, {x + h, y + h,  0.00}, {x - h, y + h,  0.00}
            };
            footing_mesh.indices = {
                0,1,2, 0,2,3, 4,6,5, 4,7,6,
                0,4,5, 0,5,1, 1,5,6, 1,6,2,
                2,6,7, 2,7,3, 3,7,4, 3,4,0
            };
            const auto fid = doc.create_proxy(
                "Footing " + std::to_string(ix+1) + "-" + std::to_string(iy+1),
                lvl_found, {x, y}, 1.80, 1.80, 0.60, std::move(footing_mesh)
            );
            doc.set_element_family_reference(
                fid, "builtin-foundation-isolated-footing-v1", "Footing", "1800x1800", "1800x1800x600", "structural"
            );

            doc.create_column(lvl_found, {x, y}, 0.50, 0.50, 2.00, concrete_b25);
        }
    }

    // Tie Beams at Foundation level: frame into the stub columns from Z = -2.00m up to Z = -1.40m
    // (resting on the foundation datum, intersecting the 0.50x0.50m column base directly).
    for (double y : grid_y) {
        doc.create_beam(lvl_found, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc.create_beam(lvl_found, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_found, {x, 0.0}, {x, 6.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc.create_beam(lvl_found, {x, 6.0}, {x, 12.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }

    // 1st Floor Frame (Ground Floor 0.00m)
    // Slabs are at 0.00m. Beams supporting 2nd floor (Level 2: 3.30m) hang down from Level 2!
    const std::vector<Point2> slab_poly = {{0.0, 0.0}, {12.0, 0.0}, {12.0, 12.0}, {0.0, 12.0}};
    doc.create_slab(lvl_fl1, slab_poly, 0.20, concrete_b25);

    for (double x : grid_x) {
        for (double y : grid_y) {
            doc.create_column(lvl_fl1, {x, y}, 0.40, 0.40, 3.30, concrete_b25);
        }
    }
    // Floor 1 framing beams are hosted on Level 2 (3.30m) and hang down into Level 1 ceiling
    for (double y : grid_y) {
        doc.create_beam(lvl_fl2, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25);
        doc.create_beam(lvl_fl2, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_fl2, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_fl2, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25);
    }

    // 2nd Floor Frame (Level 2: 3.30m)
    doc.create_slab(lvl_fl2, slab_poly, 0.22, concrete_b25);
    for (double x : grid_x) {
        for (double y : grid_y) {
            doc.create_column(lvl_fl2, {x, y}, 0.40, 0.40, 3.30, concrete_b25);
        }
    }
    // Roof framing beams are hosted on Level 3 (Roof: 6.60m) and hang down into Level 2 ceiling
    for (double y : grid_y) {
        doc.create_beam(lvl_roof, {0.0, y}, {6.0, y}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_roof, {6.0, y}, {12.0, y}, 0.30, 0.50, concrete_b25);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_roof, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_roof, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25);
    }

    // Roof (Level 3: 6.60m)
    const std::vector<Point2> roof_poly = {{-0.5, -0.5}, {12.5, -0.5}, {12.5, 12.5}, {-0.5, 12.5}};
    doc.create_roof(lvl_roof, roof_poly, tbe::core::RoofType::Flat, 0.20, concrete_b25);

    // If requested, add architectural infill walls and hosted openings
    // Infill walls fit perfectly between columns and underneath beams (H = 3.30m - 0.60m beam = 2.70m)
    if (with_infill_walls) {
        const auto w1_south = doc.create_wall("Ground South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 2.70, lvl_fl1);
        const auto w1_inner = doc.create_wall("Ground Inner Wall", Line2{{0.0, 6.0}, {12.0, 6.0}}, 0.20, 2.70, lvl_fl1);

        (void)doc.create_wall("Upper South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 2.80, lvl_fl2);

        // Door (H=2.10m) fits under 2.70m infill wall with 0.60m concrete lintel/beam above
        doc.create_door("Entry Door", w1_south, 3.0, 1.00, 2.10);
        doc.create_window("Facade Window", w1_south, 8.5, 1.50, 1.40, 0.9);
        doc.create_door("Interior Door", w1_inner, 3.0, 0.90, 2.10);
    }

    doc.auto_join_walls();
    doc.set_automatic_wall_join_enabled(true);
    doc.auto_join_structural_elements();
    doc.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}


// make_showcase_template_impl — the parametric factory for showcase/large-scale
// templates (kinds 0, 1, 2, 4, 7, 8).  It is called from TemplateRegistry.cpp
// through the fwd_showcase lambda; TemplateRegistry now owns the dispatch for
// kinds 3, 5 and 6, so they are no longer forwarded here.
//
// The old name (make_showcase_template) is gone; TemplateRegistry::global()
// is the single entry point for all showcase dispatch.
Project make_showcase_template_impl(int template_kind) {
    if (template_kind < 0 || template_kind > 8) {
        throw std::invalid_argument("showcase template kind must be 0..8");
    }

    const auto is_campus = template_kind == 2;
    const auto is_town = template_kind == 4;
    const auto is_megatown = template_kind == 7;
    const auto is_megacity = template_kind == 8;
    const auto is_town_network = is_town || is_megatown || is_megacity;
    const auto building_count = (is_megatown || is_megacity) ? 100 : (is_town ? 12 : (is_campus ? 6 : 1));
    const auto story_count = is_megacity ? 90 : (template_kind == 0 ? 3 : 9);
    const auto project_name = template_kind == 0
        ? "Modern Glass Courtyard House"
        : template_kind == 1
            ? "Modern Glass Residential Tower"
            : is_megacity
                ? "Arvela Megacity · 100 Skyscrapers × 90 Storeys"
                : is_megatown
                    ? "Arvela Megatown · 100 Buildings × 9 Storeys"
                    : is_town
                        ? "Arvela Meadow Town"
                        : "Modern Glass Courtyard Campus";
    Project project{project_name};
    auto& document = project.active_document();
    // The showcase fixture is intentionally authored as one deterministic
    // transaction. Joins and room discovery run once after all buildings and
    // site elements exist, so each building remains easy to edit afterwards.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto asphalt = catalog.asphalt_material;
    const auto paving = catalog.paving_material;
    const auto grass = catalog.grass_material;
    const auto glass_wall_type = catalog.exterior_glass_wall_type;
    const auto structural_wall_type = catalog.concrete_core_wall_type;
    const auto glass_partition_type = catalog.interior_glass_wall_type;
    const auto interior_floor_assembly = catalog.wood_floor_assembly;
    const auto asphalt_assembly = catalog.asphalt_floor_assembly;
    const auto paving_assembly = catalog.paving_assembly;
    const auto lawn_assembly = catalog.grass_assembly;
    const auto foundation_assembly = catalog.showcase_foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    std::vector<ElementId> levels;
    levels.reserve(static_cast<std::size_t>(story_count + 1));
    for (int story = 0; story < story_count; ++story) {
        levels.push_back(document.create_level(
            "Showcase Level " + std::to_string(story + 1),
            story * 3.2,
            3.2));
    }
    const auto roof_level_id = document.create_level(
        "Showcase Roof",
        story_count * 3.2,
        3.2);

    constexpr double width = 14.0;
    constexpr double depth = 10.0;
    constexpr double pitch_x = 24.0;
    constexpr double pitch_y = 20.0;
    constexpr double margin_x = 4.0;
    constexpr double margin_y = 5.0;
    const auto columns = (is_megatown || is_megacity) ? 10 : (is_town ? 4 : (is_campus ? 3 : 1));
    const auto rows = (is_megatown || is_megacity) ? 10 : (is_town ? 3 : (is_campus ? 2 : 1));
    const auto max_building_width = is_town_network ? 19.0 : width;
    const auto max_building_depth = is_town_network ? 12.0 : depth;
    const auto site_min_x = -margin_x;
    const auto site_min_y = -margin_y;
    const auto site_max_x = is_campus
        ? 5.0 + (columns - 1) * pitch_x + width + margin_x
        : is_town_network
            ? 5.0 + (columns - 1) * pitch_x + max_building_width + margin_x
        : 5.0 + width + margin_x;
    const auto site_max_y = is_campus
        ? (rows - 1) * pitch_y + depth + margin_y
        : is_town_network
            ? (rows - 1) * pitch_y + max_building_depth + margin_y
        : depth + margin_y;
    const auto rectangle = [](double min_x, double min_y, double max_x, double max_y) {
        return std::vector<Point2>{
            {.x = min_x, .y = min_y},
            {.x = max_x, .y = min_y},
            {.x = max_x, .y = max_y},
            {.x = min_x, .y = max_y},
        };
    };

    // Site vertical datum: building floors finish at z=0. The lawn, road and
    // paving are stepped below that datum so their coplanar borders never
    // compete in the depth buffer on mobile GPUs.
    document.create_slab(
        levels.front(), rectangle(site_min_x, site_min_y, site_max_x, site_max_y),
        0.12, grass, lawn_assembly, -0.46);
    // Asphalt is kept in simple, non-overlapping bands so it reads as a road
    // and parking surface in both solid and shaded viewport modes.
    document.create_slab(
        levels.front(), rectangle(site_min_x, 0.8, site_max_x, 2.0),
        0.08, asphalt, asphalt_assembly, -0.34);
    if (is_campus) {
        document.create_slab(
            levels.front(), rectangle(site_min_x, 18.2, site_max_x, 22.0),
            0.08, asphalt, asphalt_assembly, -0.34);
    }
    if (is_town_network) {
        // A town/city reads better as a connected street network than as a
        // grid of isolated towers. Split the north/south roads at each
        // east/west road so their coplanar intersections never shimmer on
        // mobile depth buffers.
        std::vector<double> horizontal_road_starts;
        for (int row = 0; row < rows - 1; ++row) {
            const auto road_start = 5.0 + ((row + 1) * pitch_y) - 6.8;
            horizontal_road_starts.push_back(road_start);
            document.create_slab(
                levels.front(), rectangle(site_min_x, road_start, site_max_x, road_start + 3.8),
                0.08, asphalt, asphalt_assembly, -0.34);
        }
        for (int column = 1; column < columns; ++column) {
            const auto road_start = 5.0 + (column * pitch_x) - 2.2;
            auto segment_start = site_min_y;
            for (const auto road_y : horizontal_road_starts) {
                document.create_slab(
                    levels.front(), rectangle(road_start, segment_start, road_start + 2.2, road_y),
                    0.08, asphalt, asphalt_assembly, -0.34);
                segment_start = road_y + 3.8;
            }
            document.create_slab(
                levels.front(), rectangle(road_start, segment_start, road_start + 2.2, site_max_y),
                0.08, asphalt, asphalt_assembly, -0.34);
        }
        const auto plaza_col = is_megatown || is_megacity ? 4.5 : 1.5;
        const auto plaza_row = is_megatown || is_megacity ? 4.5 : 1.0;
        const auto plaza_x = 5.0 + (plaza_col * pitch_x);
        const auto plaza_y = 5.0 + (plaza_row * pitch_y) - 5.5;
        document.create_slab(
            levels.front(), rectangle(plaza_x, plaza_y, plaza_x + 9.0, plaza_y + 5.0),
            0.06, paving, paving_assembly, -0.25);
    }
    for (int building = 0; building < building_count; ++building) {
        if ((building + 1) % 10 == 0 || building == 0) {
            LOG_BENCH("Creating building %d / %d (%d storeys)...", building + 1, building_count, story_count);
        }
        const auto column = building % columns;
        const auto row = building / columns;
        const auto origin_x = 5.0 + static_cast<double>(column) * pitch_x;
        const auto origin_y = 5.0 + static_cast<double>(row) * pitch_y;
        const auto variant = is_town_network ? building % 4 : 0;
        const auto is_office = is_town_network && (building % 5 == 0 || building % 5 == 3);
        const auto width = is_town_network
            ? (variant == 3 ? 19.0 : (variant == 1 ? 16.0 : (variant == 2 ? 13.0 : 12.0)))
            : 14.0;
        const auto depth = is_town_network
            ? (variant == 3 ? 8.0 : (variant == 1 ? 10.0 : (variant == 2 ? 12.0 : 9.0)))
            : 10.0;
        const auto building_label = std::string(is_office ? "Office " : (is_megacity ? "Skyscraper " : "Residential ")) +
            std::to_string(building + 1) + " ";
        const std::vector<Point2> footprint = is_town_network && variant == 2
            ? std::vector<Point2>{
                {.x = origin_x, .y = origin_y},
                {.x = origin_x + width, .y = origin_y},
                {.x = origin_x + width, .y = origin_y + depth * 0.50},
                {.x = origin_x + width * 0.58, .y = origin_y + depth * 0.50},
                {.x = origin_x + width * 0.58, .y = origin_y + depth},
                {.x = origin_x, .y = origin_y + depth},
            }
            : rectangle(origin_x, origin_y, origin_x + width, origin_y + depth);

        // Each entrance gets a short paving apron. The walk stays outside the
        // footprint, so the site never fights the building's floor slabs.
        document.create_slab(
            levels.front(), rectangle(origin_x + width * 0.5 - 2.0, origin_y - 3.0,
                                      origin_x + width * 0.5 + 2.0, origin_y - 1.1),
            0.06, paving, paving_assembly, -0.26);
        document.create_slab(
            levels.front(), rectangle(origin_x - 1.0, origin_y - 1.1,
                                      origin_x + width + 1.0, origin_y),
            0.06, paving, paving_assembly, -0.26);

        document.create_slab(
            levels.front(), footprint, 0.34, concrete, foundation_assembly, -0.34);
        std::vector<ElementId> top_perimeter;
        for (int story = 0; story < story_count; ++story) {
            const auto level_id = levels[static_cast<std::size_t>(story)];
            std::vector<ElementId> perimeter;
            perimeter.reserve(4);
            for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
                const auto wall_id = document.create_wall(
                    building_label + "curtain wall",
                    Line2{.start = footprint[edge], .end = footprint[(edge + 1) % footprint.size()]},
                    is_town ? (is_office ? 0.30 : 0.28) : 0.24,
                    3.2,
                    level_id);
                // Keep the entrance and facade glazing on solid host walls.
                // The long side elevations are uninterrupted curtain walls;
                // they are intentionally not valid opening hosts.
                document.set_wall_type(wall_id, edge == 1 || edge == 3
                    ? glass_wall_type
                    : structural_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(
                        wall_id, level_id, levels[static_cast<std::size_t>(story + 1)],
                        0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
                perimeter.push_back(wall_id);
            }

            // The core is deliberately centered and fully inside the footprint:
            // the stair and core door can never land on a facade corner.
            const auto core_min_x = origin_x + 5.2;
            const auto core_max_x = origin_x + 8.8;
            const auto core_min_y = origin_y + 2.3;
            const auto core_max_y = origin_y + 7.7;
            const std::vector<Line2> core_axes{
                Line2{.start = {.x = core_min_x, .y = core_min_y}, .end = {.x = core_max_x, .y = core_min_y}},
                Line2{.start = {.x = core_max_x, .y = core_min_y}, .end = {.x = core_max_x, .y = core_max_y}},
                Line2{.start = {.x = core_max_x, .y = core_max_y}, .end = {.x = core_min_x, .y = core_max_y}},
                Line2{.start = {.x = core_min_x, .y = core_max_y}, .end = {.x = core_min_x, .y = core_min_y}},
            };
            ElementId front_core_wall_id{};
            for (std::size_t edge = 0; edge < core_axes.size(); ++edge) {
                const auto core_wall = document.create_wall(
                    "Building " + std::to_string(building + 1) + " service core",
                    core_axes[edge], 0.18, 3.2, level_id);
                if (edge == 0) {
                    front_core_wall_id = core_wall;
                }
                document.set_wall_type(
                    core_wall, edge == 1 ? glass_partition_type : structural_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(
                        core_wall, level_id, levels[static_cast<std::size_t>(story + 1)],
                        0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
            }
            // Both door and window offsets have a 0.80 m corner clearance.
            // The town's compact/L-shaped variants keep a single robust main
            // entry; the facade windows are added only to the regular campus
            // rectangles where their host intervals are deterministic.
            if (!is_town && !is_megatown && !is_megacity) {
                document.create_door(
                    "Building " + std::to_string(building + 1) + " core door",
                    front_core_wall_id,
                    1.30, 1.0, 2.1);

                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.5 - 0.65, 1.30, 2.20);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front glazing",
                    perimeter.front(), 2.40, 1.80, 1.45, 0.90);
                if (!(variant == 2)) {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear glazing",
                        perimeter[2], 4.20, 2.20, 1.45, 0.90);
                }
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window A",
                    perimeter.front(), 9.20, 1.60, 1.35, 1.00);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window B",
                    perimeter.front(), width >= 14.0 ? width - 2.60 : 7.20, 1.60, 1.35, 1.00);
                if (variant == 2) {
                    // The L-wing's short rear edge cannot host the same offsets as
                    // a rectangle. Use its long return edge instead and keep both
                    // openings comfortably away from the corners.
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window A",
                        perimeter[4], 1.00, 1.60, 1.20, 1.00);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window B",
                        perimeter[4], 4.40, 1.60, 1.20, 1.00);
                } else {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window A",
                        perimeter[2], 1.50, 1.60, 1.35, 1.00);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window B",
                        perimeter[2], std::max(1.0, width - 5.00), 1.60, 1.35, 1.00);
                }
            } else if (is_megatown || is_megacity) {
                // Symmetrically spaced and robust doors and windows for mega-grid architectures
                document.create_door(
                    "Building " + std::to_string(building + 1) + " core door",
                    front_core_wall_id,
                    1.80, 1.0, 2.1);

                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.50, 1.20, 2.20);

                // Front windows placed symmetrically around entry
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window left",
                    perimeter.front(), width * 0.22, 1.40, 1.40, 0.90);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window right",
                    perimeter.front(), width * 0.78, 1.40, 1.40, 0.90);

                // Rear windows
                if (variant == 2) {
                    const auto rear_len = width * 0.58;
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window",
                        perimeter[4], rear_len * 0.50, 1.40, 1.30, 0.90);
                } else {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window left",
                        perimeter[2], width * 0.28, 1.40, 1.30, 0.90);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window right",
                        perimeter[2], width * 0.72, 1.40, 1.30, 0.90);
                }
            } else {
                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.5 - 0.65, 1.30, 2.20);
            }

            document.create_column(level_id, {.x = origin_x + 1.2, .y = origin_y + 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + width - 1.2, .y = origin_y + 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + 1.2, .y = origin_y + depth - 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + width - 1.2, .y = origin_y + depth - 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_beam(level_id, {.x = origin_x + 1.0, .y = origin_y + 5.0}, {.x = origin_x + width - 1.0, .y = origin_y + 5.0}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = origin_x + 7.0, .y = origin_y + 1.0}, {.x = origin_x + 7.0, .y = origin_y + depth - 1.0}, 0.24, 0.42, concrete);

            if (story + 1 < story_count) {
                document.create_stair(
                    level_id, levels[static_cast<std::size_t>(story + 1)],
                    {.x = core_min_x + 0.40, .y = core_min_y + 0.50},
                    {.x = 0.0, .y = 1.0}, 1.20, 3.2, 3.8, 18, 17,
                    concrete, stair_assembly);
            }
            document.create_slab(level_id, footprint, 0.198, concrete, interior_floor_assembly, 0.0);
            document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
            if (story + 1 == story_count) {
                top_perimeter = perimeter;
            }
        }
        document.create_roof(
            roof_level_id, footprint, tbe::core::RoofType::Flat, 0.20,
            concrete, roof_assembly, std::nullopt, 0.35, std::move(top_perimeter));
    }

    if (template_kind == 0) {
        // Modern Glass Courtyard House site & interior architectural furnishings
        add_template_builtin_family(
            document, "Sedan Vehicle · Driveway", "builtin-vehicle-car-sedan-v1",
            "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
            levels[0], {.x = 3.50, .y = 1.40}, 1.85, 4.80, 1.45
        );
        add_template_builtin_family(
            document, "Terrace Dining Table", "builtin-table-dining-v1",
            "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
            levels[0], {.x = 12.00, .y = -2.00}, 1.80, 0.90, 0.75
        );
        add_template_builtin_family(
            document, "Terrace Dining Chair A", "builtin-chair-dining-v1",
            "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
            levels[0], {.x = 12.00, .y = -2.85}, 0.52, 0.55, 0.90
        );
        add_template_builtin_family(
            document, "Terrace Dining Chair B", "builtin-chair-dining-v1",
            "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
            levels[0], {.x = 12.00, .y = -1.15}, 0.52, 0.55, 0.90
        );
        add_template_builtin_family(
            document, "Living Room Sectional Sofa", "builtin-sofa-sectional-v1",
            "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
            levels[0], {.x = 2.50, .y = 5.00}, 2.60, 1.80, 0.85
        );
        add_template_builtin_family(
            document, "Living Room Coffee Table", "builtin-table-coffee-simple-v1",
            "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
            levels[0], {.x = 2.50, .y = 6.20}, 1.00, 0.60, 0.42
        );
        add_template_builtin_family(
            document, "Living Room Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[0], {.x = 4.20, .y = 5.50}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Living Room Open Bookshelf", "builtin-bookshelf-open-simple-v1",
            "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 350 × 1800", "casework",
            levels[0], {.x = 0.80, .y = 7.50}, 0.90, 0.35, 1.80
        );
        add_template_builtin_family(
            document, "Kitchen Base Cabinets", "builtin-kitchen-base-cabinet-v1",
            "builtin-kitchen-base-cabinet-v1-type", "Base 2400 × 650 × 900", "casework",
            levels[0], {.x = 12.80, .y = 5.00}, 2.40, 0.65, 0.90
        );
        add_template_builtin_family(
            document, "Kitchen Refrigerator", "builtin-appliance-refrigerator-v1",
            "builtin-appliance-refrigerator-v1-type", "Freestanding Refrigerator", "casework",
            levels[0], {.x = 13.00, .y = 8.50}, 0.90, 0.75, 2.05
        );
        add_template_builtin_family(
            document, "Master Suite Double Bed", "builtin-bed-double-v1",
            "builtin-bed-double-v1-type", "Double Bed 1800 × 2000 × 1050", "furniture",
            levels[1], {.x = 2.50, .y = 5.00}, 1.80, 2.00, 1.05
        );
        add_template_builtin_family(
            document, "Master Suite Nightstand Left", "builtin-nightstand-bedside-simple-v1",
            "builtin-nightstand-bedside-simple-v1-type", "Nightstand 500 × 450 × 500", "casework",
            levels[1], {.x = 1.30, .y = 5.00}, 0.50, 0.45, 0.50
        );
        add_template_builtin_family(
            document, "Master Suite Nightstand Right", "builtin-nightstand-bedside-simple-v1",
            "builtin-nightstand-bedside-simple-v1-type", "Nightstand 500 × 450 × 500", "casework",
            levels[1], {.x = 3.70, .y = 5.00}, 0.50, 0.45, 0.50
        );
        add_template_builtin_family(
            document, "Master Suite Wardrobe", "builtin-wardrobe-two-door-simple-v1",
            "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
            levels[1], {.x = 4.60, .y = 8.50}, 1.00, 0.60, 2.00
        );
        add_template_builtin_family(
            document, "Master Suite Study Desk", "builtin-table-desk-simple-v1",
            "builtin-table-desk-simple-v1-type", "Desk 1200 × 650 × 750", "furniture",
            levels[1], {.x = 4.60, .y = 5.00}, 1.20, 0.65, 0.75
        );
        add_template_builtin_family(
            document, "Master Suite Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[1], {.x = 4.60, .y = 6.20}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Bathtub", "builtin-fixture-bathtub-v1",
            "builtin-fixture-bathtub-v1-type", "Standard Bathtub 1700 × 750 × 600", "genericModel",
            levels[1], {.x = 2.50, .y = 8.50}, 1.70, 0.75, 0.60
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Vanity", "builtin-fixture-vanity-v1",
            "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
            levels[1], {.x = 1.00, .y = 8.50}, 0.90, 0.55, 0.85
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Toilet", "builtin-fixture-toilet-v1",
            "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
            levels[1], {.x = 1.00, .y = 7.20}, 0.40, 0.70, 0.45
        );
        add_template_builtin_family(
            document, "Penthouse Lounge Sofa", "builtin-sofa-three-seat-v1",
            "builtin-sofa-three-seat-v1-type", "Three Seat Sofa", "furniture",
            levels[2], {.x = 2.50, .y = 5.00}, 2.20, 0.90, 0.85
        );
        add_template_builtin_family(
            document, "Penthouse Coffee Table", "builtin-table-coffee-simple-v1",
            "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
            levels[2], {.x = 2.50, .y = 6.20}, 1.00, 0.60, 0.42
        );
        add_template_builtin_family(
            document, "Penthouse Two-Seat Sofa", "builtin-sofa-two-seat-simple-v1",
            "builtin-sofa-two-seat-simple-v1-type", "Two Seat Sofa 1500 × 850 × 800", "furniture",
            levels[2], {.x = 4.20, .y = 5.00}, 1.50, 0.85, 0.80
        );
        add_template_builtin_family(
            document, "Penthouse Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[2], {.x = 0.80, .y = 5.00}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Penthouse Desk", "builtin-table-dining-v1",
            "builtin-table-dining-v1-type", "Executive Desk", "furniture",
            levels[2], {.x = 11.50, .y = 5.00}, 1.80, 0.90, 0.75
        );
        add_template_builtin_family(
            document, "Penthouse Open Bookshelf", "builtin-bookshelf-open-simple-v1",
            "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 350 × 1800", "casework",
            levels[2], {.x = 11.50, .y = 7.00}, 0.90, 0.35, 1.80
        );
        add_template_builtin_family(
            document, "Penthouse Storage Wardrobe", "builtin-wardrobe-two-door-simple-v1",
            "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
            levels[2], {.x = 13.00, .y = 7.00}, 1.00, 0.60, 2.00
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 1", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 5.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 2", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 9.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 3", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 13.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
    } else if (is_megatown || is_megacity) {
        // Furnish representative units and ground-floor lobbies with full architecture
        const auto furnished_buildings = std::min(building_count, 16);
        for (int b = 0; b < furnished_buildings; ++b) {
            const auto col = b % columns;
            const auto rw = b / columns;
            const auto bx = 5.0 + static_cast<double>(col) * pitch_x;
            const auto by = 5.0 + static_cast<double>(rw) * pitch_y;
            // Car in driveway
            add_template_builtin_family(
                document, "Vehicle · Building " + std::to_string(b + 1), "builtin-vehicle-car-sedan-v1",
                "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
                levels[0], {.x = bx + 2.0, .y = by - 3.50}, 1.85, 4.80, 1.45
            );
            // Living room sectional sofa
            add_template_builtin_family(
                document, "Sectional Sofa · Building " + std::to_string(b + 1), "builtin-sofa-sectional-v1",
                "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
                levels[0], {.x = bx + 2.50, .y = by + 4.80}, 2.60, 1.80, 0.85
            );
            // Coffee table
            add_template_builtin_family(
                document, "Coffee Table · Building " + std::to_string(b + 1), "builtin-table-coffee-simple-v1",
                "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
                levels[0], {.x = bx + 2.50, .y = by + 6.00}, 1.00, 0.60, 0.42
            );
            // Conference / dining table
            add_template_builtin_family(
                document, "Dining Table · Building " + std::to_string(b + 1), "builtin-table-dining-v1",
                "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
                levels[0], {.x = bx + 10.00, .y = by + 2.20}, 1.80, 0.90, 0.75
            );
            // Office study desk
            add_template_builtin_family(
                document, "Work Desk · Building " + std::to_string(b + 1), "builtin-table-desk-simple-v1",
                "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                levels[0], {.x = bx + 1.40, .y = by + 1.40}, 1.20, 0.60, 0.75
            );
            // Wardrobe cabinet
            add_template_builtin_family(
                document, "Wardrobe Cabinet · Building " + std::to_string(b + 1), "builtin-wardrobe-two-door-simple-v1",
                "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1200 × 600 × 2100", "casework",
                levels[0], {.x = bx + 0.80, .y = by + 7.20}, 1.20, 0.60, 2.10
            );
        }
    }

    LOG_BENCH("All buildings generated. Starting auto_join_walls...");
    document.auto_join_walls();
    LOG_BENCH("auto_join_walls done. Starting auto_join_structural_elements...");
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    LOG_BENCH("auto_join_structural_elements done. Starting room detection...");
    // Room-derived systems exercise the same authoring path users will use
    // after opening a template, while manual slabs remain visible as the
    // structural floor plates. Multi-building templates already have floor plates.
    if (is_megatown || is_megacity) {
        (void)document.detect_rooms_for_levels({levels.front()});
    } else {
        (void)document.detect_rooms();
    }
    LOG_BENCH("Room detection done. Generating floor/ceiling systems if applicable...");
    if (!is_campus && !is_town && !is_megatown && !is_megacity) {
        (void)document.generate_floor_systems_for_all_rooms(interior_floor_assembly);
        (void)document.generate_ceiling_systems_for_all_rooms(ceiling_assembly, 2.85);
    }
    document.clear_dirty_room_requests();
    LOG_BENCH("Starting regenerate_dirty_geometry(Envelope)...");
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    LOG_BENCH("regenerate_dirty_geometry done! Showcase project is ready.");
    return project;
}

} // namespace tbe::api
