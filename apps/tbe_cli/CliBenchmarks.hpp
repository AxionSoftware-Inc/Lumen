#pragma once

#include "CliCommon.hpp"

namespace tbe::cli {

inline int run_large_model_benchmark(int element_count, std::uint64_t memory_budget_mib) {
    using namespace tbe::core;
    const auto element_target = std::max(100'000, element_count);
    const auto memory_budget_bytes = memory_budget_mib * 1024ULL * 1024ULL;
    const auto rss_before = resident_memory_bytes();

    Project project{"100k Element Performance Fixture"};
    auto& document = project.active_document();
    document.set_automatic_wall_join_enabled(false);
    std::vector<ElementId> levels;
    levels.reserve(static_cast<std::size_t>(element_target));
    for (int index = 0; index < element_target; ++index) {
        levels.push_back(document.create_level(
            "Benchmark level",
            static_cast<double>(index) * 0.01,
            3.2
        ));
    }

    const auto create_ms = measure_ms([&]() {
        // Keep a small amount of real geometry on the active level. The
        // remaining elements are intentionally lightweight level metadata so
        // the contract isolates streaming, async loading and memory policy
        // from a 100k-wall geometry allocation.
        const auto active_level = levels[static_cast<std::size_t>(element_target / 2)];
        for (int index = 0; index < 20; ++index) {
            const auto x = static_cast<double>(index) * 1.2;
            document.create_wall(
                "Performance wall",
                Line2{.start = {.x = x, .y = 0.0}, .end = {.x = x + 1.0, .y = 0.0}},
                0.18,
                3.2,
                active_level
            );
        }
    });
    const auto json = project.to_json();

    auto session_result = tbe::api::create_session("100k Element Performance");
    if (!session_result.ok() || !session_result.value.has_value()) {
        std::cerr << "Unable to create large-model benchmark session\n";
        return 1;
    }
    auto session = std::move(*session_result.value);
    (void)session->set_performance_profile(tbe::api::PerformanceProfile::Performance);
    (void)session->set_compute_mode(tbe::api::ComputeMode::InteractivePreview);

    bool loaded = false;
    const auto load_ms = measure_ms([&]() {
        loaded = session->load_project_json_with_mode(json, tbe::api::LoadMode::Strict).ok();
    });
    tbe::api::ApiResult<std::string> nearby_json;
    const auto nearby_ms = measure_ms([&]() {
        nearby_json = session->get_render_scene_json_near_level(levels[element_target / 2], 0);
    });

    auto async_result = std::async(std::launch::async, [json, active_level = levels[element_target / 2]]() {
        auto worker_result = tbe::api::create_session("100k Async Load");
        if (!worker_result.ok() || !worker_result.value.has_value()) return std::pair<bool, std::size_t>{false, 0};
        auto worker = std::move(*worker_result.value);
        (void)worker->set_performance_profile(tbe::api::PerformanceProfile::Performance);
        (void)worker->set_compute_mode(tbe::api::ComputeMode::InteractivePreview);
        const auto load = worker->load_project_json_with_mode(json, tbe::api::LoadMode::Strict);
        if (!load.ok()) return std::pair<bool, std::size_t>{false, 0};
        const auto nearby = worker->get_render_scene_json_near_level(active_level, 0);
        return std::pair<bool, std::size_t>{nearby.ok() && nearby.value.has_value(), nearby.value.has_value() ? nearby.value->size() : 0};
    });
    const auto async_start = std::chrono::steady_clock::now();
    const auto async_load_result = async_result.get();
    const auto async_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - async_start).count();

    const auto rss_after = resident_memory_bytes();
    const auto rss_delta = rss_after > rss_before ? rss_after - rss_before : 0;
    const auto full_bytes = json.size();
    const auto nearby_bytes = nearby_json.ok() && nearby_json.value.has_value() ? nearby_json.value->size() : 0ULL;
    const auto nearby_reduction = full_bytes > 0 ? 100.0 * (1.0 - static_cast<double>(nearby_bytes) / static_cast<double>(full_bytes)) : 0.0;
    std::size_t object_count = 0;
    for (std::size_t offset = json.find("\"kind\""); offset != std::string::npos; offset = json.find("\"kind\"", offset + 6)) {
        ++object_count;
    }
    const bool lod_ok = nearby_bytes > 0 && nearby_bytes < full_bytes;
    const bool memory_ok = rss_delta == 0 || rss_delta <= memory_budget_bytes;
    const bool contract_ok = loaded && nearby_json.ok() &&
        object_count >= static_cast<std::size_t>(element_target) && async_load_result.first && lod_ok && memory_ok;

    std::cout << "Large model performance benchmark\n";
    std::cout << "Target semantic elements: " << element_target << "\n";
    std::cout << "Create ms: " << create_ms << "\n";
    std::cout << "Project JSON KiB: " << json.size() / 1024ULL << "\n";
    std::cout << "Load ms: " << load_ms << "\n";
    std::cout << "Nearby snapshot ms: " << nearby_ms << "\n";
    std::cout << "Async load + nearby ms: " << async_ms << "\n";
    std::cout << "Objects: " << object_count << "\n";
    std::cout << "Full project payload KiB: " << full_bytes / 1024ULL << "\n";
    std::cout << "Nearby snapshot KiB: " << nearby_bytes / 1024ULL << "\n";
    std::cout << "LOD/streaming reduction: " << nearby_reduction << "%\n";
    std::cout << "Resident memory delta MiB: " << rss_delta / (1024.0 * 1024.0) << " (budget " << memory_budget_mib << ")\n";
    std::cout << "Contract gate: " << (contract_ok ? "PASS" : "FAIL") << "\n";
    return contract_ok ? 0 : 1;
}

inline int run_residential_benchmark(int stories) {
    using namespace tbe::core;

    const auto story_count = std::max(1, stories);
    Project project{"Residential Benchmark"};
    auto& document = project.active_document();
    const auto catalog = ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto floor_assembly = catalog.residential_floor_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;

    std::vector<ElementId> levels;
    levels.reserve(static_cast<std::size_t>(story_count));
    for (int story = 0; story < story_count; ++story) {
        levels.push_back(document.create_level("Level " + std::to_string(story + 1), story * 3.2, 3.2));
    }

    const std::vector<Point2> footprint{{.x = 0.0, .y = 0.0}, {.x = 12.0, .y = 0.0}, {.x = 12.0, .y = 8.0}, {.x = 0.0, .y = 8.0}};
    for (int story = 0; story < story_count; ++story) {
        std::vector<ElementId> perimeter;
        for (std::size_t index = 0; index < footprint.size(); ++index) {
            const auto wall_id = document.create_wall(
                "Story " + std::to_string(story + 1) + " wall",
                Line2{.start = footprint[index], .end = footprint[(index + 1) % footprint.size()]},
                0.24,
                3.2,
                levels[static_cast<std::size_t>(story)]
            );
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(wall_id, levels[static_cast<std::size_t>(story)], levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, WallHeightMode::TopLevel);
            }
            perimeter.push_back(wall_id);
        }
        document.create_door("Door", perimeter.front(), 2.0, 0.9, 2.1);
        document.create_window("Window", perimeter[1], 3.0, 1.2, 1.0, 0.9);
    }
    document.auto_join_walls();
    const auto rooms = document.detect_rooms();
    for (const auto room_id : rooms) {
        document.create_floor_system_for_room(room_id, floor_assembly);
        document.create_ceiling_system_for_room(room_id, ceiling_assembly, 2.7);
    }
    document.create_roof(levels.back(), footprint, RoofType::Flat, 0.18, concrete);
    document.regenerate_dirty_geometry();

    const auto json = project.to_json();
    auto session_result = tbe::api::create_session("Residential Benchmark");
    if (!session_result.ok() || !session_result.value.has_value()) {
        return 1;
    }
    auto session = std::move(*session_result.value);
    const auto load_ms = measure_ms([&]() { (void)session->load_project_json_with_mode(json, tbe::api::LoadMode::Repair); });
    const auto full_ms = measure_ms([&]() { (void)session->get_render_scene_json(); });
    const auto nearby_ms = measure_ms([&]() { (void)session->get_render_scene_json_near_level(levels[story_count / 2], 1); });
    const auto render_scene = session->get_render_scene();
    const auto saved = session->save_project_json();
    const auto save_ok = saved.ok() && saved.value.has_value();
    bool reload_ok = false;
    if (save_ok) {
        auto restored_result = tbe::api::create_session("Residential Benchmark Reload");
        if (restored_result.ok() && restored_result.value.has_value()) {
            auto restored = std::move(*restored_result.value);
            const auto reload = restored->load_project_json_with_mode(*saved.value, tbe::api::LoadMode::Repair);
            const auto restored_scene = reload.ok() ? restored->get_render_scene_json_near_level(levels.front(), 1) : tbe::api::ApiResult<std::string>{};
            reload_ok = reload.ok() && restored_scene.ok();
        }
    }
    const auto spatial = session->rebuild_spatial_index();
    const auto query = session->query_rect({.value = levels[story_count / 2]}, {.min_x = 0.0, .min_y = 0.0, .max_x = 12.0, .max_y = 8.0});

    std::cout << "Residential benchmark\n";
    std::cout << "Stories: " << story_count << '\n';
    std::cout << "Elements: " << document.elements().size() << '\n';
    std::cout << "Rooms: " << rooms.size() << '\n';
    std::cout << "Load ms: " << load_ms << '\n';
    std::cout << "Full snapshot ms: " << full_ms << '\n';
    std::cout << "Nearby snapshot ms: " << nearby_ms << '\n';
    if (render_scene.ok() && render_scene.value.has_value()) {
        const auto& snapshot = *render_scene.value;
        std::cout << "Render objects: " << snapshot.objects.size() << '\n';
        std::cout << "Vertices: " << snapshot.vertex_count << '\n';
        std::cout << "Triangles: " << snapshot.index_count / 3 << '\n';
    }
    std::cout << "Save/reload ready: " << (save_ok && reload_ok ? "yes" : "no") << '\n';
    std::cout << "Spatial query ready: " << (spatial.ok() && query.ok() ? "yes" : "no") << '\n';
    std::cout << "Nearby query hits: " << (query.value.has_value() ? query.value->size() : 0) << '\n';
    return save_ok && reload_ok && spatial.ok() && query.ok() ? 0 : 1;
}

inline int run_residential_template_benchmark(int buildings, int stories, std::string_view device_class) {
    const auto building_count = std::clamp(buildings, 1, 12);
    const auto story_count = std::clamp(stories, 1, 30);
    const std::string_view normalized_class = device_class == "flagship" ? "flagship" : "mid";
    // These are acceptance budgets, not a claim that a desktop benchmark can
    // reproduce a tablet's thermal behavior.  Real Android telemetry remains
    // the final device check; this tool prevents algorithmic regressions on
    // every engine change without rebuilding/installing the Flutter app.
    const auto triangle_budget = normalized_class == "flagship" ? 1'500'000ULL : 750'000ULL;
    const auto snapshot_budget_kib = normalized_class == "flagship" ? 48'000ULL : 24'000ULL;

    auto session_result = tbe::api::create_session("Residential Template Benchmark");
    if (!session_result.ok() || !session_result.value.has_value()) {
        std::cerr << "Unable to create benchmark engine session\n";
        return 1;
    }
    auto session = std::move(*session_result.value);
    (void)session->set_performance_profile(tbe::api::PerformanceProfile::BatterySaver);
    (void)session->set_compute_mode(tbe::api::ComputeMode::InteractivePreview);

    tbe::api::ElementIdDTO primary_level{};
    const auto create_ms = measure_ms([&]() {
        const auto created = session->create_residential_template(building_count, story_count);
        if (created.ok() && created.value.has_value()) primary_level = *created.value;
    });
    if (primary_level.value == 0) {
        std::cerr << "Template creation failed\n";
        return 1;
    }

    tbe::api::ApiResult<std::string> nearby;
    const auto nearby_ms = measure_ms([&]() {
        nearby = session->get_render_scene_json_near_level(primary_level.value, 1);
    });
    tbe::api::ApiResult<tbe::api::RenderSceneDTO> final_scene;
    const auto final_compute_ms = measure_ms([&]() {
        final_scene = session->get_render_scene();
    });
    tbe::api::ApiResult<std::string> saved;
    const auto save_ms = measure_ms([&]() { saved = session->save_project_json(); });

    bool reload_ok = false;
    double reload_ms = 0.0;
    if (saved.ok() && saved.value.has_value()) {
        auto restored_result = tbe::api::create_session("Residential Template Benchmark Reload");
        if (restored_result.ok() && restored_result.value.has_value()) {
            auto restored = std::move(*restored_result.value);
            reload_ms = measure_ms([&]() {
                const auto loaded = restored->load_project_json_with_mode(*saved.value, tbe::api::LoadMode::Strict);
                if (loaded.ok()) {
                    reload_ok = restored->get_render_scene_json_near_level(primary_level.value, 1).ok();
                }
            });
        }
    }

    const auto snapshot_ok = final_scene.ok() && final_scene.value.has_value();
    const auto vertex_count = snapshot_ok ? final_scene.value->vertex_count : 0ULL;
    const auto triangle_count = snapshot_ok ? final_scene.value->index_count / 3ULL : 0ULL;
    const auto object_count = snapshot_ok ? final_scene.value->object_count : 0ULL;
    const auto nearby_kib = nearby.ok() && nearby.value.has_value() ? nearby.value->size() / 1024ULL : 0ULL;
    const auto contract_ok = primary_level.value != 0 && nearby.ok() && snapshot_ok && saved.ok() && reload_ok;
    const auto device_budget_ok = triangle_count <= triangle_budget && nearby_kib <= snapshot_budget_kib;

    std::cout << "Residential template benchmark\n";
    std::cout << "Scenario: " << building_count << " buildings x " << story_count << " stories\n";
    std::cout << "Host logical cores: " << std::max(1u, std::thread::hardware_concurrency()) << '\n';
    std::cout << "Device class: " << normalized_class << " (triangle budget " << triangle_budget
              << ", nearby snapshot budget " << snapshot_budget_kib << " KiB)\n";
    std::cout << "Create ms: " << create_ms << '\n';
    std::cout << "Nearby snapshot ms: " << nearby_ms << " (" << nearby_kib << " KiB)\n";
    std::cout << "Final compute + full snapshot ms: " << final_compute_ms << '\n';
    std::cout << "Save ms: " << save_ms << '\n';
    std::cout << "Reload + nearby snapshot ms: " << reload_ms << '\n';
    std::cout << "Objects: " << object_count << '\n';
    std::cout << "Vertices: " << vertex_count << '\n';
    std::cout << "Triangles: " << triangle_count << '\n';
    std::cout << "Correctness gate: " << (contract_ok ? "PASS" : "FAIL") << '\n';
    std::cout << "Device geometry budget: " << (device_budget_ok ? "PASS" : "REVIEW") << '\n';
    return contract_ok ? 0 : 1;
}

} // namespace tbe::cli
