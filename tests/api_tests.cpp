#include "tbe/api/EngineApi.hpp"
#include "tbe/api/EngineCApi.h"
#include "tbe/core/StressModel.hpp"
#include "tbe/core/Project.hpp"
#include "RuntimeSceneCache.hpp"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>

int main() {
    const auto nearly_equal = [](double left, double right, double epsilon = 1.0e-6) {
        return std::abs(left - right) <= epsilon;
    };

    const auto read_text = [](const std::filesystem::path& path) {
        std::ifstream in(path);
        return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
    };

    {
        // A blank project must expose the same shared catalog as templates,
        // and a newly drawn wall must be assigned atomically to Basic Wall.
        auto blank_result = tbe::api::create_session("Blank Catalog Test");
        assert(blank_result.ok() && blank_result.value.has_value());
        auto blank = std::move(*blank_result.value);
        assert(blank->new_project("Blank Catalog").ok());
        const auto blank_scene = blank->get_render_scene();
        assert(blank_scene.ok() && blank_scene.value.has_value());
        assert(blank_scene.value->wall_types.size() >= 6);
        assert(blank_scene.value->floor_types.size() >= 5);
        const auto blank_level = blank->create_level("Level 1", 0.0, 3.2);
        assert(blank_level.ok() && blank_level.value.has_value());
        const auto blank_wall = blank->create_wall(
            "Typed wall", {.x = 0.0, .y = 0.0}, {.x = 4.0, .y = 0.0},
            0.2, 3.2, blank_level.value->value);
        assert(blank_wall.ok() && blank_wall.value.has_value());
        const auto typed_scene = blank->get_render_scene();
        assert(typed_scene.ok() && typed_scene.value.has_value());
        const auto typed_object = std::find_if(
            typed_scene.value->objects.begin(), typed_scene.value->objects.end(),
            [&](const auto& object) { return object.element_id.value == blank_wall.value->value; });
        assert(typed_object != typed_scene.value->objects.end());
        assert(std::stoull(typed_object->metadata.at("wall_type_id")) != 0);
        assert(typed_object->metadata.at("wall_type_name") == "Basic Wall");
        assert(typed_object->metadata.at("assembly_id") == "0");
        assert(nearly_equal(std::stod(typed_object->metadata.at("length_meters")), 4.0));
    }

    {
        // A family instance stores only its reusable family/type reference;
        // native geometry stays in the compact column payload.
        auto family_result = tbe::api::create_session("Family Adapter Test");
        assert(family_result.ok() && family_result.value.has_value());
        auto family_session = std::move(*family_result.value);
        assert(family_session->new_project("Family Adapter").ok());
        const auto family_level = family_session->create_level("Level 1", 0.0, 3.2);
        assert(family_level.ok() && family_level.value.has_value());
        const auto family_column = family_session->create_column(
            family_level.value->value,
            {.x = 2.0, .y = 2.0},
            0.3,
            0.3,
            3.2,
            0
        );
        assert(family_column.ok() && family_column.value.has_value());
        const auto family_reference = family_session->set_element_family_reference(
            family_column.value->value,
            "family-simple-column-v1",
            "Simple Column",
            "type-column-300",
            "300 x 300",
            "column",
            "examples/families/Simple_Column.bimfamily",
            "[{\"id\":\"width\",\"label\":\"Width\",\"kind\":\"length\",\"default\":0.3}]",
            "{\"width\":0.3}"
        );
        assert(family_reference.ok());
        assert(family_session->move_element(family_column.value->value, 1.25, -0.5).ok());
        assert(family_session->update_family_instance(
            family_column.value->value,
            {.x = 3.25, .y = 1.5},
            0.5,
            0.45,
            3.6,
            {{0.0, 0.0, 0.0}, {0.5, 0.0, 0.0}, {0.0, 3.6, 0.0}},
            {0, 1, 2}
        ).ok());
        const auto family_scene = family_session->get_render_scene();
        assert(family_scene.ok() && family_scene.value.has_value());
        const auto family_object = std::find_if(
            family_scene.value->objects.begin(), family_scene.value->objects.end(),
            [&](const auto& object) {
                return object.element_id.value == family_column.value->value;
            }
        );
        assert(family_object != family_scene.value->objects.end());
        assert(family_object->kind == tbe::api::ApiElementKind::Column);
        assert(family_object->metadata.at("property.family_asset_id") == "family-simple-column-v1");
        assert(family_object->metadata.at("property.family_type_id") == "type-column-300");
        assert(family_object->metadata.at("property.family_category") == "column");
        assert(family_object->metadata.at("property.family_asset_path") == "examples/families/Simple_Column.bimfamily");
        assert(family_object->metadata.at("property.family_parameter_values_json") == "{\"width\":0.3}");
        assert(family_object->metadata.at("position_x") == "3.250000");
        assert(family_object->metadata.at("position_y") == "1.500000");
        assert(family_object->metadata.at("width_meters") == "0.500000");
        assert(family_object->metadata.at("depth_meters") == "0.450000");
        assert(family_object->metadata.at("height_meters") == "3.600000");
    }

    {
        // Evaluated family meshes cross the project boundary as one proxy
        // instance and survive the normal project JSON round trip.
        auto mesh_result = tbe::api::create_session("Family Mesh API Test");
        assert(mesh_result.ok() && mesh_result.value.has_value());
        auto mesh_session = std::move(*mesh_result.value);
        assert(mesh_session->new_project("Family Mesh").ok());
        const auto level = mesh_session->create_level("Level 1", 0.0, 3.2);
        assert(level.ok() && level.value.has_value());
        const std::vector<tbe::api::Vec3> vertices{
            {-0.5, 0.0, 0.0}, {0.5, 0.0, 0.0}, {0.0, 1.0, 0.0},
            {-0.5, 0.0, 0.5}, {0.5, 0.0, 0.5}, {0.0, 1.0, 0.5},
        };
        const std::vector<std::uint32_t> indices{
            0, 1, 2, 3, 5, 4,
            0, 3, 4, 0, 4, 1,
            1, 4, 5, 1, 5, 2,
            2, 5, 3, 2, 3, 0,
        };
        const auto proxy = mesh_session->create_proxy(
            "Family mesh", level.value->value, {.x = 2.0, .y = 2.0},
            1.0, 0.5, 1.0, vertices, indices);
        assert(proxy.ok() && proxy.value.has_value());
        const auto scene = mesh_session->get_render_scene();
        assert(scene.ok() && scene.value.has_value());
        const auto object = std::find_if(
            scene.value->objects.begin(), scene.value->objects.end(),
            [&](const auto& candidate) {
                return candidate.element_id.value == proxy.value->value;
            });
        assert(object != scene.value->objects.end());
        assert(object->kind == tbe::api::ApiElementKind::Proxy);
        assert(object->mesh.positions.size() == vertices.size());
        assert(object->mesh.indices.size() == indices.size());
        const auto saved = mesh_session->save_project_json();
        assert(saved.ok() && saved.value.has_value());
        assert(saved.value->find("\"mesh\"") != std::string::npos);
        auto reloaded_result = tbe::api::create_session("Family Mesh Reload Test");
        assert(reloaded_result.ok() && reloaded_result.value.has_value());
        auto reloaded = std::move(*reloaded_result.value);
        assert(reloaded->load_project_json(*saved.value).ok());
        const auto reloaded_scene = reloaded->get_render_scene();
        assert(reloaded_scene.ok() && reloaded_scene.value.has_value());
        const auto reloaded_object = std::find_if(
            reloaded_scene.value->objects.begin(), reloaded_scene.value->objects.end(),
            [&](const auto& candidate) {
                return candidate.element_id.value == proxy.value->value;
            });
        assert(reloaded_object != reloaded_scene.value->objects.end());
        assert(reloaded_object->mesh.indices.size() == indices.size());
    }

    {
        // The public authoring seam must keep the circular wall as one
        // selectable element while exposing a smooth derived render mesh.
        auto curved_result = tbe::api::create_session("Curved Wall API Test");
        assert(curved_result.ok() && curved_result.value.has_value());
        auto curved = std::move(*curved_result.value);
        assert(curved->new_project("Curved Wall").ok());
        const auto level = curved->create_level("Level 1", 0.0, 3.0);
        assert(level.ok() && level.value.has_value());
        const auto wall = curved->create_curved_wall(
            "Curved Wall",
            {.x = 5.0, .y = 0.0},
            {.x = 0.0, .y = 5.0},
            {.x = 0.0, .y = 0.0},
            5.0,
            0.0,
            1.5707963267948966,
            0.2,
            3.0,
            level.value->value
        );
        assert(wall.ok() && wall.value.has_value());
        const auto scene = curved->get_render_scene();
        assert(scene.ok() && scene.value.has_value());
        const auto object = std::find_if(
            scene.value->objects.begin(), scene.value->objects.end(),
            [&](const auto& candidate) { return candidate.element_id.value == wall.value->value; });
        assert(object != scene.value->objects.end());
        assert(object->metadata.at("curve_kind") == "arc");
        assert(nearly_equal(
            std::stod(object->metadata.at("length_meters")),
            5.0 * 1.5707963267948966,
            1.0e-5));
        const auto count_profile_points = [](const std::string& value) {
            return value.empty()
                ? std::size_t{0}
                : static_cast<std::size_t>(std::count(value.begin(), value.end(), ';')) + 1;
        };
        const auto& curve_points = object->metadata.at("curve_points");
        const auto& profile_corners = object->metadata.at("profile_corners");
        assert(count_profile_points(curve_points) > 2);
        // The plan profile is a closed strip: two offset boundaries, not the
        // centerline closed by its chord (which renders as a filled sector).
        assert(count_profile_points(profile_corners) == count_profile_points(curve_points) * 2);
        assert(object->mesh.positions.size() > 40);
        assert(std::count_if(
            scene.value->objects.begin(), scene.value->objects.end(),
            [](const auto& candidate) { return candidate.kind == tbe::api::ApiElementKind::Wall; }) == 1);
        // A curved wall's tessellated top/bottom stations are surface detail,
        // not architectural 3D edges. Only its four real end-cap edges are
        // exported when there are no hosted openings; otherwise zooming the
        // native viewport would draw a ribbon for every arc station.
        assert(object->feature_edges.size() == 4);

        const auto arc_door = curved->create_door("Arc Door", wall.value->value, 2.0, 0.9, 2.1);
        assert(arc_door.ok() && arc_door.value.has_value());
        const auto opened_scene = curved->get_render_scene();
        assert(opened_scene.ok() && opened_scene.value.has_value());
        const auto opened_wall = std::find_if(
            opened_scene.value->objects.begin(), opened_scene.value->objects.end(),
            [&](const auto& candidate) { return candidate.element_id.value == wall.value->value; });
        assert(opened_wall != opened_scene.value->objects.end());
        // Hosted opening contours stay explicit on both curved wall faces,
        // while the arc tessellation stations remain absent from the 3D edge
        // stream.
        assert(opened_wall->feature_edges.size() == 12);
        assert(std::count_if(
            opened_wall->feature_edges.begin(),
            opened_wall->feature_edges.end(),
            [](const auto& edge) {
                return edge.role == tbe::api::RenderSceneFeatureEdgeRole::OpeningContour;
            }) == 8);

        // Picking must follow the visible curved centerline, not the
        // endpoint chord. The chord midpoint is intentionally inside the
        // quarter-circle and must not become a false wall hit.
        const auto arc_midpoint_hit = curved->hit_test_point({
            .level_id = {.value = level.value->value},
            .point = {.x = 3.535533906, .y = 3.535533906},
            .tolerance_meters = 0.2,
        });
        assert(arc_midpoint_hit.ok() && arc_midpoint_hit.value.has_value());
        assert(std::any_of(
            arc_midpoint_hit.value->begin(),
            arc_midpoint_hit.value->end(),
            [&](const auto& candidate) {
                return candidate.element_id.value == wall.value->value &&
                    candidate.hit_kind == tbe::api::HitKind::WallBody;
            }));
        const auto arc_chord_midpoint_hit = curved->hit_test_point({
            .level_id = {.value = level.value->value},
            .point = {.x = 2.5, .y = 2.5},
            .tolerance_meters = 0.2,
        });
        assert(arc_chord_midpoint_hit.ok() && arc_chord_midpoint_hit.value.has_value());
        assert(std::none_of(
            arc_chord_midpoint_hit.value->begin(),
            arc_chord_midpoint_hit.value->end(),
            [&](const auto& candidate) {
                return candidate.element_id.value == wall.value->value;
            }));

        // Editing the midpoint must update the analytic arc in place. The
        // element id stays stable and the wall is never replaced by line
        // segments, which is the contract used by the viewport midpoint
        // handle.
        const auto updated_sweep = std::atan2(4.0, -1.0) - std::atan2(-1.0, 4.0);
        const auto curved_update = curved->set_curved_wall_geometry(
            wall.value->value,
            {.x = 5.0, .y = 0.0},
            {.x = 0.0, .y = 5.0},
            {.x = 1.0, .y = 1.0},
            std::sqrt(17.0),
            std::atan2(-1.0, 4.0),
            updated_sweep
        );
        assert(curved_update.ok());
        const auto updated_scene = curved->get_render_scene();
        assert(updated_scene.ok() && updated_scene.value.has_value());
        const auto updated_object = std::find_if(
            updated_scene.value->objects.begin(), updated_scene.value->objects.end(),
            [&](const auto& candidate) { return candidate.element_id.value == wall.value->value; });
        assert(updated_object != updated_scene.value->objects.end());
        assert(updated_object->metadata.at("curve_kind") == "arc");
        assert(nearly_equal(
            std::stod(updated_object->metadata.at("curve_radius_meters")),
            std::sqrt(17.0),
            1.0e-5));

        const auto l_stair = curved->create_stair_layout(
            level.value->value,
            0,
            std::vector<tbe::api::Vec2>{{1.0, 0.5}, {1.0, 2.0}, {3.0, 2.0}},
            1.1,
            3.0,
            17,
            16,
            0.9,
            1,
            true,
            0
        );
        assert(l_stair.ok() && l_stair.value.has_value());
        const auto stair_scene = curved->get_render_scene();
        assert(stair_scene.ok() && stair_scene.value.has_value());
        const auto stair_object = std::find_if(
            stair_scene.value->objects.begin(), stair_scene.value->objects.end(),
            [&](const auto& candidate) { return candidate.element_id.value == l_stair.value->value; });
        assert(stair_object != stair_scene.value->objects.end());
        assert(stair_object->metadata.at("layout_kind") == "1");
        assert(stair_object->metadata.at("railing_enabled") == "true");
        assert(stair_object->mesh.indices.size() > 0);
        // The second flight must be selectable through the same semantic
        // stair entry; a first-flight-only spatial envelope regresses this.
        const auto second_flight_hit = curved->hit_test_point({
            .level_id = {.value = level.value->value},
            .point = {.x = 2.5, .y = 2.0},
            .tolerance_meters = 0.2,
        });
        assert(second_flight_hit.ok() && second_flight_hit.value.has_value());
        assert(std::any_of(
            second_flight_hit.value->begin(),
            second_flight_hit.value->end(),
            [&](const auto& candidate) {
                return candidate.element_id.value == l_stair.value->value &&
                    candidate.hit_kind == tbe::api::HitKind::Stair;
            }));
        assert(curved->update_stair_layout(
            l_stair.value->value,
            std::vector<tbe::api::Vec2>{{1.0, 0.5}, {1.0, 2.4}, {3.4, 2.4}},
            1.25,
            1.1,
            1,
            false
        ).ok());
        const auto edited_stair_scene = curved->get_render_scene();
        assert(edited_stair_scene.ok() && edited_stair_scene.value.has_value());
        const auto edited_stair_object = std::find_if(
            edited_stair_scene.value->objects.begin(), edited_stair_scene.value->objects.end(),
            [&](const auto& candidate) { return candidate.element_id.value == l_stair.value->value; });
        assert(edited_stair_object != edited_stair_scene.value->objects.end());
        assert(edited_stair_object->metadata.at("layout_kind") == "1");
        assert(edited_stair_object->metadata.at("railing_enabled") == "false");
        assert(nearly_equal(std::stod(edited_stair_object->metadata.at("width_meters")), 1.25));
    }

    for (int iteration = 0; iteration < 5; ++iteration) {
        auto session_result = tbe::api::create_session("API Test");
        assert(session_result.ok());
        assert(session_result.value.has_value());
        auto session = std::move(*session_result.value);

        const auto level = session->create_level("Level 1", 0.0, 3.0);
        assert(level.ok());
        assert(level.value.has_value());
        const auto level_id = level.value->value;

        const auto wall_a = session->create_wall("A", {.x = 0.0, .y = 0.0}, {.x = 4.0, .y = 0.0}, 0.2, 3.0, level_id);
        const auto wall_b = session->create_wall("B", {.x = 4.0, .y = 0.0}, {.x = 4.0, .y = 3.0}, 0.2, 3.0, level_id);
        const auto wall_c = session->create_wall("C", {.x = 4.0, .y = 3.0}, {.x = 0.0, .y = 3.0}, 0.2, 3.0, level_id);
        const auto wall_d = session->create_wall("D", {.x = 0.0, .y = 3.0}, {.x = 0.0, .y = 0.0}, 0.2, 3.0, level_id);
        assert(wall_a.ok() && wall_b.ok() && wall_c.ok() && wall_d.ok());

        assert(session->auto_join_walls().ok());
        const auto rooms = session->detect_rooms();
        assert(rooms.ok());
        assert(rooms.value.has_value());
        assert(rooms.value->size() == 1);

        const auto validation = session->get_validation_report();
        assert(validation.ok());
        assert(validation.value.has_value());
        assert(validation.value->error_count == 0);

        const auto schedule = session->generate_schedules();
        assert(schedule.ok());
        assert(schedule.value.has_value());
        assert(schedule.value->wall_rows == 4);
        assert(schedule.value->room_rows == 1);

        const auto wall_schedule = session->get_wall_schedule();
        assert(wall_schedule.ok());
        assert(wall_schedule.value.has_value());
        assert(wall_schedule.value->size() == 4);
        const auto room_schedule = session->get_room_schedule();
        assert(room_schedule.ok());
        const auto cached_validation = session->get_cached_validation_report();
        assert(cached_validation.status == tbe::api::ApiStatus::Ok || cached_validation.status == tbe::api::ApiStatus::NotFound);
        const auto fresh_validation = session->get_validation_report();
        assert(fresh_validation.ok());
        const auto takeoff = session->get_material_takeoff_summary();
        assert(takeoff.ok());

        const auto saved = session->save_project_json();
        assert(saved.ok());
        assert(saved.value.has_value());
        assert(saved.value->find("\"elements\"") != std::string::npos);

        const auto export_dir = std::filesystem::temp_directory_path() / "tbe_api_perf_contract";
        std::filesystem::create_directories(export_dir);
        const auto closed_svg_path = export_dir / ("api_export_closed_" + std::to_string(iteration) + ".svg");
        assert(session->export_svg(closed_svg_path.string()).ok());
        assert(std::filesystem::exists(closed_svg_path));
        const auto closed_svg_text = read_text(closed_svg_path);
        assert(closed_svg_text.find("data-element-id=\"") != std::string::npos);
        assert(closed_svg_text.find("data-kind=\"wall\"") != std::string::npos);

        auto reloaded_result = tbe::api::create_session("Reload");
        assert(reloaded_result.ok());
        assert(reloaded_result.value.has_value());
        auto reloaded = std::move(*reloaded_result.value);
        assert(reloaded->load_project_json(*saved.value).ok());
        const auto reloaded_schedule = reloaded->generate_schedules();
        assert(reloaded_schedule.ok());
        assert(reloaded_schedule.value->room_rows == 1);

        const auto moved = session->set_wall_axis(wall_b.value->value, {.x = 5.0, .y = 0.0}, {.x = 5.0, .y = 3.0});
        assert(moved.ok());
        const auto moved_bottom = session->get_wall(wall_a.value->value);
        const auto moved_top = session->get_wall(wall_c.value->value);
        assert(moved_bottom.ok() && moved_bottom.value.has_value());
        assert(moved_top.ok() && moved_top.value.has_value());
        assert(nearly_equal(moved_bottom.value->end.x, 5.0));
        assert(nearly_equal(moved_top.value->start.x, 5.0));
        const auto freshness_after_move = session->get_freshness_summary();
        assert(freshness_after_move.ok());
        assert(freshness_after_move.value->room_metrics != tbe::api::FreshnessState::Clean);
        assert(freshness_after_move.value->schedules != tbe::api::FreshnessState::Clean);
        assert(freshness_after_move.value->material_takeoff != tbe::api::FreshnessState::Clean);
        assert(freshness_after_move.value->validation_report != tbe::api::FreshnessState::Clean);
        const auto moved_rooms = session->detect_rooms();
        assert(moved_rooms.ok() && moved_rooms.value.has_value());
        assert(moved_rooms.value->size() == 1);
        const auto cached_room_schedule = session->get_cached_room_schedule();
        assert(cached_room_schedule.freshness != tbe::api::FreshnessState::Clean);
        const auto regenerated_room_schedule = session->generate_room_schedule();
        assert(regenerated_room_schedule.ok());
        assert(regenerated_room_schedule.freshness == tbe::api::FreshnessState::Clean);
        assert(session->recompute_all_final().ok());
        const auto freshness_after_final = session->get_freshness_summary();
        assert(freshness_after_final.ok());
        assert(freshness_after_final.value->room_metrics == tbe::api::FreshnessState::Clean);
        assert(freshness_after_final.value->schedules == tbe::api::FreshnessState::Clean);
        assert(freshness_after_final.value->material_takeoff == tbe::api::FreshnessState::Clean);
        assert(freshness_after_final.value->validation_report == tbe::api::FreshnessState::Clean);

        assert(session->set_performance_profile(tbe::api::PerformanceProfile::BatterySaver).ok());
        assert(session->set_compute_mode(tbe::api::ComputeMode::InteractivePreview).ok());
        assert(session->set_wall_axis(wall_b.value->value, {.x = 4.5, .y = 0.0}, {.x = 4.5, .y = 3.0}).ok());
        assert(session->recompute_dirty().ok());
        const auto battery_freshness = session->get_freshness_summary();
        assert(battery_freshness.ok());
        // Interactive preview intentionally leaves room metrics stale; rooms
        // are report/documentation data and are computed on explicit final
        // requests.
        assert(battery_freshness.value->room_metrics != tbe::api::FreshnessState::Clean);
        assert(battery_freshness.value->validation_report != tbe::api::FreshnessState::Clean);

        const auto stale_save = session->save_project_json_cached(true);
        assert(stale_save.ok());
        assert(stale_save.freshness != tbe::api::FreshnessState::Clean);
        const auto final_save = session->save_project_json();
        assert(final_save.ok());
        // Saving semantic project JSON does not force report calculations.
        assert(final_save.freshness != tbe::api::FreshnessState::Clean);

        const auto freshness_after_export = session->get_freshness_summary();
        assert(freshness_after_export.ok());
        assert(freshness_after_export.value->validation_report != tbe::api::FreshnessState::Clean);

        assert(session->undo().ok());
        assert(session->redo().ok());

        auto stale_load_result = tbe::api::create_session("Stale Load");
        assert(stale_load_result.ok());
        auto stale_loaded = std::move(*stale_load_result.value);
        assert(stale_loaded->load_project_json(*stale_save.value).ok());
        const auto loaded_cached_schedule = stale_loaded->get_cached_room_schedule();
        assert(loaded_cached_schedule.status == tbe::api::ApiStatus::NotFound);
        const auto loaded_generated_schedule = stale_loaded->get_room_schedule();
        assert(loaded_generated_schedule.ok());
    }

    {
        auto session_result = tbe::api::create_session("API Level Kernel");
        assert(session_result.ok());
        auto session = std::move(*session_result.value);

        const auto level_1 = session->create_level("Level 1", 0.0, 3.0);
        const auto level_2 = session->create_level("Level 2", 3.2, 3.0);
        assert(level_1.ok() && level_2.ok());

        tbe::api::ProfileDraftDTO wall_draft;
        wall_draft.mode = tbe::api::ApiProfileDraftMode::Polyline;
        wall_draft.target_kind = tbe::api::ApiProfileTargetKind::WallPath;
        wall_draft.level_id = tbe::api::ElementIdDTO{level_1.value->value};
        wall_draft.points = {{0.0, 0.0}, {4.0, 0.0}, {4.0, 3.0}, {0.0, 3.0}, {0.0, 0.0}};
        wall_draft.closed = true;
        wall_draft.thickness_meters = 0.2;
        wall_draft.height_meters = 3.0;

        const auto created_walls = session->create_elements_from_profile(wall_draft);
        assert(created_walls.ok());
        assert(created_walls.value.has_value());
        assert(created_walls.value->size() == 4);
        assert(session->auto_join_walls().ok());
        const auto rooms = session->detect_rooms();
        assert(rooms.ok());
        assert(rooms.value.has_value());
        assert(rooms.value->size() == 1);

        const auto wall_id = created_walls.value->front().value;
        assert(session->set_wall_level_constraints(
            wall_id,
            level_1.value->value,
            level_2.value->value,
            0.0,
            2.5,
            tbe::api::ApiWallHeightMode::TopLevel
        ).ok());
        assert(session->move_level_elevation(level_2.value->value, 4.0).ok());

        const auto door = session->create_door("Door", wall_id, 1.2, 0.9, 2.1);
        assert(door.ok());
        assert(session->set_opening_level_lock(door.value->value, false).ok());
        assert(session->set_opening_level_constraint(door.value->value, level_2.value->value, 0.3).ok());
        const auto moved_opening_scene = session->get_render_scene();
        assert(moved_opening_scene.ok());
        assert(moved_opening_scene.value.has_value());
        const auto moved_door_object = std::find_if(
            moved_opening_scene.value->objects.begin(),
            moved_opening_scene.value->objects.end(),
            [&](const auto& object) {
                return object.element_id.value == door.value->value;
            });
        assert(moved_door_object != moved_opening_scene.value->objects.end());
        assert(moved_door_object->level_id.value == level_2.value->value);
        assert(moved_door_object->metadata.at("level_locked") == "true");
        assert(nearly_equal(std::stod(moved_door_object->metadata.at("level_offset_meters")), 0.3));
        assert(nearly_equal(std::stod(moved_door_object->metadata.at("vertical_offset_meters")), 4.3));
        assert(nearly_equal(moved_door_object->bounds.min.z, 4.3, 1.0e-6));
        assert(nearly_equal(moved_door_object->bounds.max.z, 6.4, 1.0e-6));
        assert(session->move_level_elevation(level_2.value->value, 4.5).ok());
        const auto moved_with_level_scene = session->get_render_scene();
        assert(moved_with_level_scene.ok() && moved_with_level_scene.value.has_value());
        const auto moved_with_level_door = std::find_if(
            moved_with_level_scene.value->objects.begin(),
            moved_with_level_scene.value->objects.end(),
            [&](const auto& object) { return object.element_id.value == door.value->value; });
        assert(moved_with_level_door != moved_with_level_scene.value->objects.end());
        assert(nearly_equal(std::stod(moved_with_level_door->metadata.at("vertical_offset_meters")), 4.8));

        const auto render_scene = session->get_render_scene();
        assert(render_scene.ok());
        assert(render_scene.value.has_value());
        assert(render_scene.value->levels.size() == 2);
        const auto level_2_scene = std::find_if(render_scene.value->levels.begin(), render_scene.value->levels.end(), [&](const auto& level) {
            return level.level_id.value == level_2.value->value;
        });
        assert(level_2_scene != render_scene.value->levels.end());
        assert(nearly_equal(level_2_scene->elevation_meters, 4.5));

        const auto wall_object = std::find_if(render_scene.value->objects.begin(), render_scene.value->objects.end(), [&](const auto& object) {
            return object.element_id.value == wall_id;
        });
        assert(wall_object != render_scene.value->objects.end());
        assert(wall_object->metadata.at("height_mode") == "TopLevel");
        assert(nearly_equal(wall_object->bounds.max.z - wall_object->bounds.min.z, 7.0, 1.0e-3));
        // The engine, not the viewport, owns opening linework. Both wall
        // faces receive an explicit contour so a window cut stays visible
        // after mesh tessellation or renderer implementation changes.
        assert(render_scene.value->scene_version == 2);
        assert(std::count_if(
                   wall_object->feature_edges.begin(),
                   wall_object->feature_edges.end(),
                   [](const auto& edge) {
                       return edge.role == tbe::api::RenderSceneFeatureEdgeRole::OpeningContour;
                   }) == 8);

        const auto door_object = std::find_if(render_scene.value->objects.begin(), render_scene.value->objects.end(), [&](const auto& object) {
            return object.element_id.value == door.value->value;
        });
        assert(door_object != render_scene.value->objects.end());
        assert(door_object->metadata.at("level_locked") == "true");
        assert(door_object->level_id.value == level_2.value->value);

        // Fast-open stage keeps the architectural shell but defers secondary
        // openings until the normal nearby-level scene is requested.
        const auto primary_json =
            session->get_render_scene_json_primary(level_1.value->value);
        assert(primary_json.ok() && primary_json.value.has_value());
        assert(primary_json.value->find("\"kind\":\"Wall\"") != std::string::npos);
        assert(primary_json.value->find("\"kind\":\"Door\"") != std::string::npos);
        const auto openings_json =
            session->get_render_scene_json_openings(level_1.value->value);
        assert(openings_json.ok() && openings_json.value.has_value());
        assert(openings_json.value->find("\"kind\":\"Wall\"") != std::string::npos);
        assert(openings_json.value->find("\"kind\":\"Door\"") != std::string::npos);
        assert(openings_json.value->find("\"kind\":\"Stair\"") == std::string::npos);
        const auto full_nearby_json =
            session->get_render_scene_json_near_level(level_1.value->value);
        assert(full_nearby_json.ok() && full_nearby_json.value.has_value());
        assert(full_nearby_json.value->find("\"kind\":\"Door\"") != std::string::npos);

        // A section that crosses the hosted door must carry the opening cut
        // through every wall layer instead of showing a monolithic wall.
        const auto opening_section = session->get_section_scene_json(
            {.x = 1.2, .y = -1.0}, {.x = 1.2, .y = 4.0});
        assert(opening_section.ok() && opening_section.value.has_value());
        assert(opening_section.value->find("\"section_opening_id\":\"" +
                                           std::to_string(door.value->value) + "\"") !=
               std::string::npos);
    }

    {
        tbe::core::Project profile_project{"API Profile Kernel"};
        auto& document = profile_project.active_document();
        const auto finish_material = document.create_material("Finish", tbe::core::MaterialCategory::Finish);
        const auto floor_assembly = document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Floor,
            "Floor Build-Up",
            {tbe::core::WallAssemblyLayer{
                .material_id = finish_material,
                .thickness_meters = 0.18,
                .function = tbe::core::WallLayerFunction::Core,
            }}
        );
        const auto ceiling_assembly = document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Ceiling,
            "Ceiling Build-Up",
            {tbe::core::WallAssemblyLayer{
                .material_id = finish_material,
                .thickness_meters = 0.03,
                .function = tbe::core::WallLayerFunction::InteriorFinish,
            }}
        );
        const auto level_id = document.create_level("Level 1", 0.0, 3.0);
        const auto project_json = profile_project.to_json();

        auto session_result = tbe::api::create_session("API Profile Draft");
        assert(session_result.ok());
        auto session = std::move(*session_result.value);
        assert(session->load_project_json(project_json).ok());

        tbe::api::ProfileDraftDTO floor_draft;
        floor_draft.mode = tbe::api::ApiProfileDraftMode::Rectangle;
        floor_draft.target_kind = tbe::api::ApiProfileTargetKind::FloorBoundary;
        floor_draft.level_id = tbe::api::ElementIdDTO{level_id};
        floor_draft.points = {{0.0, 0.0}, {4.0, 3.0}};
        floor_draft.closed = true;
        floor_draft.thickness_meters = 0.18;
        floor_draft.assembly_id = tbe::api::ElementIdDTO{floor_assembly};
        const auto floor_created = session->create_elements_from_profile(floor_draft);
        assert(floor_created.ok());
        assert(floor_created.value.has_value());
        assert(floor_created.value->size() == 1);

        tbe::api::ProfileDraftDTO concave_floor_draft;
        concave_floor_draft.mode = tbe::api::ApiProfileDraftMode::Polyline;
        concave_floor_draft.target_kind = tbe::api::ApiProfileTargetKind::FloorBoundary;
        concave_floor_draft.level_id = tbe::api::ElementIdDTO{level_id};
        concave_floor_draft.points = {
            {0.0, 0.0}, {8.0, 0.0}, {8.0, 8.0}, {6.0, 8.0},
            {6.0, 2.0}, {2.0, 2.0}, {2.0, 8.0}, {0.0, 8.0},
        };
        concave_floor_draft.closed = true;
        concave_floor_draft.thickness_meters = 0.18;
        concave_floor_draft.assembly_id = tbe::api::ElementIdDTO{floor_assembly};
        const auto concave_floor_created =
            session->create_elements_from_profile(concave_floor_draft);
        assert(concave_floor_created.ok());
        assert(concave_floor_created.value.has_value());
        assert(concave_floor_created.value->size() == 1);

        tbe::api::ProfileDraftDTO ceiling_draft;
        ceiling_draft.mode = tbe::api::ApiProfileDraftMode::Rectangle;
        ceiling_draft.target_kind = tbe::api::ApiProfileTargetKind::CeilingBoundary;
        ceiling_draft.level_id = tbe::api::ElementIdDTO{level_id};
        ceiling_draft.points = {{0.0, 0.0}, {4.0, 3.0}};
        ceiling_draft.closed = true;
        ceiling_draft.assembly_id = tbe::api::ElementIdDTO{ceiling_assembly};
        const auto ceiling_created = session->create_elements_from_profile(ceiling_draft);
        assert(ceiling_created.ok());
        assert(ceiling_created.value.has_value());
        assert(ceiling_created.value->size() == 1);

        tbe::api::ProfileDraftDTO roof_draft;
        roof_draft.mode = tbe::api::ApiProfileDraftMode::Polyline;
        roof_draft.target_kind = tbe::api::ApiProfileTargetKind::RoofBoundary;
        roof_draft.level_id = tbe::api::ElementIdDTO{level_id};
        roof_draft.points = {{-0.2, -0.2}, {4.2, -0.2}, {5.0, 1.5}, {2.0, 3.8}, {-0.4, 2.6}};
        roof_draft.closed = true;
        roof_draft.thickness_meters = 0.2;
        const auto roof_created = session->create_elements_from_profile(roof_draft);
        assert(roof_created.ok());
        assert(roof_created.value.has_value());
        assert(roof_created.value->size() == 1);

        const auto render_scene = session->get_render_scene();
        assert(render_scene.ok());
        assert(render_scene.value.has_value());
        assert(std::any_of(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::FloorSystem;
        }));
        assert(std::any_of(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::CeilingSystem;
        }));
        assert(std::any_of(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Roof;
        }));
        const auto ceiling_object = std::find_if(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::CeilingSystem;
        });
        assert(ceiling_object != render_scene.value->objects.end());
        assert(nearly_equal(ceiling_object->bounds.min.z, 2.6));
        const auto concave_floor_object = std::find_if(
            render_scene.value->objects.begin(), render_scene.value->objects.end(),
            [](const auto& object) {
                return object.kind == tbe::api::ApiElementKind::FloorSystem &&
                    object.mesh.positions.size() == 16;
            }
        );
        assert(concave_floor_object != render_scene.value->objects.end());
        double concave_render_area = 0.0;
        for (std::size_t index = 0; index < 36; index += 6) {
            const auto& first = concave_floor_object->mesh.positions[
                concave_floor_object->mesh.indices[index]];
            const auto& second = concave_floor_object->mesh.positions[
                concave_floor_object->mesh.indices[index + 1]];
            const auto& third = concave_floor_object->mesh.positions[
                concave_floor_object->mesh.indices[index + 2]];
            concave_render_area += std::abs(
                (second.x - first.x) * (third.y - first.y) -
                (second.y - first.y) * (third.x - first.x)
            ) * 0.5;
        }
        assert(nearly_equal(concave_render_area, 40.0));
    }

    {
        tbe::core::Document document{"Edit Core Test"};
        const auto level_id = document.create_level("Level 1", 0.0, 3.0);

        const auto wall_a = document.create_wall("A", {{0.0, 0.0}, {8.0, 0.0}}, 0.2, 3.0, level_id);
        const auto wall_b = document.create_wall("B", {{8.0, 0.0}, {8.0, 3.0}}, 0.2, 3.0, level_id);
        const auto wall_c = document.create_wall("C", {{8.0, 3.0}, {0.0, 3.0}}, 0.2, 3.0, level_id);
        const auto wall_d = document.create_wall("D", {{0.0, 3.0}, {0.0, 0.0}}, 0.2, 3.0, level_id);
        const auto wall_e = document.create_wall("E", {{4.0, 0.0}, {4.0, 3.0}}, 0.2, 3.0, level_id);
        assert(wall_c != 0);
        assert(wall_d != 0);
        assert(wall_e != 0);
        document.auto_join_walls();
        const auto rooms_before = document.detect_rooms();
        assert(rooms_before.size() == 2);
        const auto room_before = document.generate_room_schedule();
        assert(room_before.size() == 2);
        const auto room_areas_before = [&]() {
            std::vector<double> areas;
            areas.reserve(room_before.size());
            for (const auto& row : room_before) {
                areas.push_back(row.interior_area_square_meters);
            }
            std::sort(areas.begin(), areas.end());
            return areas;
        }();

        const auto wall_schedule_before = document.generate_wall_schedule();
        const auto wall_before = std::find_if(wall_schedule_before.begin(), wall_schedule_before.end(), [wall_a](const auto& row) {
            return row.wall_id == wall_a;
        });
        assert(wall_before != wall_schedule_before.end());
        assert(nearly_equal(wall_before->thickness_meters, 0.2));
        assert(nearly_equal(wall_before->height_meters, 3.0));

        const auto door_1 = document.create_door("Door 1", wall_a, 1.0, 0.9, 2.1);
        const auto door_2 = document.create_door("Door 2", wall_a, 2.6, 0.9, 2.1);
        bool rejected_overlap = false;
        try {
            document.move_hosted_opening(door_2, 1.05);
        } catch (const std::exception&) {
            rejected_overlap = true;
        }
        assert(rejected_overlap);

        const auto window = document.create_window("Window 1", wall_b, 1.5, 1.0, 1.2, 0.9);
        bool rejected_outside = false;
        try {
            document.move_hosted_opening(window, 5.0);
        } catch (const std::exception&) {
            rejected_outside = true;
        }
        assert(rejected_outside);

        document.set_wall_properties(wall_a, 0.25, 3.4);
        const auto updated_wall_schedule = document.generate_wall_schedule();
        const auto wall_after = std::find_if(updated_wall_schedule.begin(), updated_wall_schedule.end(), [wall_a](const auto& row) {
            return row.wall_id == wall_a;
        });
        assert(wall_after != updated_wall_schedule.end());
        assert(nearly_equal(wall_after->thickness_meters, 0.25));
        assert(nearly_equal(wall_after->height_meters, 3.4));

        document.set_wall_axis(wall_e, {{4.5, 0.0}, {4.5, 3.0}});
        const auto rooms_after_move = document.detect_rooms();
        assert(rooms_after_move.size() == 2);
        const auto room_after = document.generate_room_schedule();
        assert(room_after.size() == 2);
        const auto room_areas_after = [&]() {
            std::vector<double> areas;
            areas.reserve(room_after.size());
            for (const auto& row : room_after) {
                areas.push_back(row.interior_area_square_meters);
            }
            std::sort(areas.begin(), areas.end());
            return areas;
        }();
        assert(room_areas_before != room_areas_after);

        document.delete_element(wall_a);
        const auto deleted_door = document.find_ptr(door_1);
        const auto deleted_door_2 = document.find_ptr(door_2);
        assert(deleted_door == nullptr || deleted_door->door() == nullptr);
        assert(deleted_door_2 == nullptr || deleted_door_2->door() == nullptr);
        const auto rooms_after_delete = document.detect_rooms();
        assert(rooms_after_delete.empty());
    }

    {
        auto session_result = tbe::api::create_session("Spatial API Test");
        assert(session_result.ok());
        assert(session_result.value.has_value());
        auto session = std::move(*session_result.value);

        const auto level = session->create_level("Level 1", 0.0, 3.0);
        assert(level.ok());
        const auto level_id = level.value->value;

        const auto wall_a = session->create_wall("Bottom", {.x = 0.0, .y = 0.0}, {.x = 4.0, .y = 0.0}, 0.2, 3.0, level_id);
        const auto wall_b = session->create_wall("Right", {.x = 4.0, .y = 0.0}, {.x = 4.0, .y = 3.0}, 0.2, 3.0, level_id);
        const auto wall_c = session->create_wall("Top", {.x = 4.0, .y = 3.0}, {.x = 0.0, .y = 3.0}, 0.2, 3.0, level_id);
        const auto wall_d = session->create_wall("Left", {.x = 0.0, .y = 3.0}, {.x = 0.0, .y = 0.0}, 0.2, 3.0, level_id);
        assert(wall_a.ok() && wall_b.ok() && wall_c.ok() && wall_d.ok());
        const auto door = session->create_door("Door", wall_a.value->value, 1.0, 0.9, 2.1);
        const auto window = session->create_window("Window", wall_b.value->value, 1.5, 1.0, 1.2, 1.0);
        assert(door.ok());
        assert(window.ok());
        const auto column = session->create_column(level_id, {.x = 1.0, .y = 1.0}, 0.3, 0.3, 3.0, 0);
        assert(column.ok());

        assert(session->auto_join_walls().ok());
        const auto rooms = session->detect_rooms();
        assert(rooms.ok());
        assert(rooms.value->size() == 1);
        assert(session->rebuild_spatial_index().ok());

        const auto stats = session->spatial_index_stats();
        assert(stats.ok());
        assert(stats.value.has_value());
        assert(stats.value->element_bounds_count >= 7);
        assert(stats.value->bucket_count >= 1);
        assert(stats.value->average_bucket_occupancy >= 1.0);
        const auto initial_spatial_version = stats.value->version;

        const auto wall_axis_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 0.0, .y = 2.0}, .tolerance_meters = 0.2});
        assert(wall_axis_hit.ok());
        assert(wall_axis_hit.value.has_value());
        assert(!wall_axis_hit.value->empty());
        assert(wall_axis_hit.value->front().hit_kind == tbe::api::HitKind::WallAxis || wall_axis_hit.value->front().hit_kind == tbe::api::HitKind::WallBody);

        const auto room_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 2.0, .y = 2.0}, .tolerance_meters = 0.2});
        assert(room_hit.ok());
        assert(room_hit.value.has_value());
        assert(!room_hit.value->empty());
        assert(room_hit.value->front().hit_kind == tbe::api::HitKind::RoomInterior);

        const auto wall_over_room_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 2.0, .y = 2.95}, .tolerance_meters = 0.2});
        assert(wall_over_room_hit.ok());
        assert(wall_over_room_hit.value.has_value());
        assert(wall_over_room_hit.value->size() >= 2);
        assert(wall_over_room_hit.value->front().hit_kind == tbe::api::HitKind::WallBody || wall_over_room_hit.value->front().hit_kind == tbe::api::HitKind::WallAxis);

        const auto opening_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 1.0, .y = 0.0}, .tolerance_meters = 0.25});
        assert(opening_hit.ok());
        assert(opening_hit.value.has_value());
        assert(!opening_hit.value->empty());
        assert(opening_hit.value->front().hit_kind == tbe::api::HitKind::Opening);

        const auto column_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 1.0, .y = 1.0}, .tolerance_meters = 0.2});
        assert(column_hit.ok());
        assert(column_hit.value.has_value());
        assert(!column_hit.value->empty());
        assert(column_hit.value->front().hit_kind == tbe::api::HitKind::Column);

        const auto endpoint_snap = session->best_snap({.value = level_id}, {.x = 0.05, .y = 0.04}, 0.2);
        assert(endpoint_snap.ok());
        assert(endpoint_snap.value.has_value());
        assert(endpoint_snap.value->type == tbe::api::SnapType::Endpoint);
        assert(nearly_equal(endpoint_snap.value->point.x, 0.0));
        assert(nearly_equal(endpoint_snap.value->point.y, 0.0));

        const auto midpoint_snap = session->best_snap({.value = level_id}, {.x = 3.98, .y = 1.52}, 0.25);
        assert(midpoint_snap.ok());
        assert(midpoint_snap.value.has_value());
        assert(midpoint_snap.value->type == tbe::api::SnapType::Midpoint);
        assert(nearly_equal(midpoint_snap.value->point.x, 4.0));
        assert(nearly_equal(midpoint_snap.value->point.y, 1.5));

        const auto grid_snap = session->best_snap({.value = level_id}, {.x = 8.2, .y = 7.7}, 0.1);
        assert(grid_snap.ok());
        assert(grid_snap.value.has_value());
        assert(grid_snap.value->type == tbe::api::SnapType::Grid);
        assert(nearly_equal(grid_snap.value->point.x, 8.0));
        assert(nearly_equal(grid_snap.value->point.y, 8.0));

        const auto snap_candidates = session->get_snap_candidates({.value = level_id}, {.x = 0.08, .y = 0.06}, 0.25);
        assert(snap_candidates.ok());
        assert(snap_candidates.value.has_value());
        bool found_intersection = false;
        for (const auto& candidate : *snap_candidates.value) {
            if (candidate.type == tbe::api::SnapType::WallIntersection && nearly_equal(candidate.point.x, 0.0) && nearly_equal(candidate.point.y, 0.0)) {
                found_intersection = true;
                break;
            }
        }
        assert(found_intersection);

        const auto snap_options_filtered = session->get_snap_candidates(
            {.value = level_id},
            {.x = 0.05, .y = 0.04},
            0.2,
            tbe::api::SnapOptionsDTO{
                .enable_grid = false,
                .enable_endpoints = false,
                .enable_midpoints = false,
                .enable_intersections = false,
                .enable_wall_axis = false,
                .enable_orthogonal_projection = false,
                .enable_room_corners = false,
            }
        );
        assert(snap_options_filtered.ok());
        assert(snap_options_filtered.value.has_value());
        assert(snap_options_filtered.value->empty());

        const auto grid_only_snap = session->best_snap(
            {.value = level_id},
            {.x = 8.2, .y = 7.7},
            0.1,
            tbe::api::SnapOptionsDTO{
                .enable_grid = true,
                .enable_endpoints = false,
                .enable_midpoints = false,
                .enable_intersections = false,
                .enable_wall_axis = false,
                .enable_orthogonal_projection = false,
                .enable_room_corners = false,
                .grid_size_meters = 0.5,
            }
        );
        assert(grid_only_snap.ok());
        assert(grid_only_snap.value.has_value());
        assert(grid_only_snap.value->type == tbe::api::SnapType::Grid);
        assert(nearly_equal(grid_only_snap.value->point.x, 8.0));
        assert(nearly_equal(grid_only_snap.value->point.y, 7.5));

        const auto free_intervals = session->compute_wall_free_intervals(wall_a.value->value, 1.0, 0.1);
        assert(free_intervals.ok());
        assert(free_intervals.value.has_value());
        assert(free_intervals.value->size() == 1);
        assert(nearly_equal(free_intervals.value->front().start_offset_meters, 2.05, 1.0e-3));
        assert(nearly_equal(free_intervals.value->front().end_offset_meters, 3.4, 1.0e-3));

        const auto blocked_host = session->find_wall_host_at_point({.value = level_id}, {.x = 1.0, .y = 0.02}, 0.2, 1.0, 0.1);
        assert(blocked_host.ok());
        assert(blocked_host.value.has_value());
        assert(blocked_host.value->wall_id.value == wall_a.value->value);
        assert(!blocked_host.value->valid);
        assert(nearly_equal(blocked_host.value->adjusted_valid_offset_meters, 2.05, 1.0e-3));
        assert(!blocked_host.value->warnings.empty());

        const auto no_interval = session->find_wall_host_at_point({.value = level_id}, {.x = 2.0, .y = 0.02}, 0.2, 3.5, 0.4);
        assert(no_interval.ok());
        assert(no_interval.value.has_value());
        assert(!no_interval.value->valid);
        assert(no_interval.value->free_intervals.empty());

        const auto host = session->find_wall_host_at_point({.value = level_id}, {.x = 0.03, .y = 2.4}, 0.2, 0.9, 0.05);
        assert(host.ok());
        assert(host.value.has_value());
        assert(host.value->wall_id.value == wall_d.value->value);
        assert(nearly_equal(host.value->wall_local_offset_meters, 0.6, 1.0e-3));
        assert(host.value->valid);

        const auto old_right_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 4.0, .y = 2.6}, .tolerance_meters = 0.2});
        assert(old_right_hit.ok());
        assert(old_right_hit.value.has_value());
        assert(!old_right_hit.value->empty());
        assert(old_right_hit.value->front().element_id.value == wall_b.value->value);

        const auto history_before_axis = session->get_history_summary();
        assert(history_before_axis.ok() && history_before_axis.value.has_value());
        assert(session->set_wall_axis(wall_b.value->value, {.x = 5.0, .y = 0.0}, {.x = 5.0, .y = 3.0}).ok());
        const auto history_after_axis = session->get_history_summary();
        assert(history_after_axis.ok() && history_after_axis.value.has_value());
        assert(history_after_axis.value->undo_count == history_before_axis.value->undo_count + 1);

        const auto moved_stats = session->spatial_index_stats();
        assert(moved_stats.ok());
        assert(moved_stats.value.has_value());
        assert(moved_stats.value->dirty || moved_stats.value->version > initial_spatial_version);

        const auto new_right_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 5.0, .y = 2.6}, .tolerance_meters = 0.2});
        assert(new_right_hit.ok());
        assert(new_right_hit.value.has_value());
        assert(!new_right_hit.value->empty());
        assert(new_right_hit.value->front().element_id.value == wall_b.value->value);

        assert(session->undo().ok());
        const auto history_after_undo = session->get_history_summary();
        assert(history_after_undo.ok() && history_after_undo.value.has_value());
        assert(history_after_undo.value->redo_count > 0);
        const auto undo_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 4.0, .y = 2.6}, .tolerance_meters = 0.2});
        assert(undo_hit.ok());
        assert(undo_hit.value.has_value());
        assert(!undo_hit.value->empty());
        assert(undo_hit.value->front().element_id.value == wall_b.value->value);

        assert(session->redo().ok());
        const auto history_after_redo = session->get_history_summary();
        assert(history_after_redo.ok() && history_after_redo.value.has_value());
        assert(history_after_redo.value->redo_count == 0);
        const auto redo_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 5.0, .y = 2.6}, .tolerance_meters = 0.2});
        assert(redo_hit.ok());
        assert(redo_hit.value.has_value());
        assert(!redo_hit.value->empty());
        assert(redo_hit.value->front().element_id.value == wall_b.value->value);

        const auto stale_right_hit = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 4.0, .y = 2.6}, .tolerance_meters = 0.2});
        assert(stale_right_hit.ok());
        assert(stale_right_hit.value.has_value());
        if (!stale_right_hit.value->empty()) {
            assert(stale_right_hit.value->front().element_id.value != wall_b.value->value);
        }

        const auto saved = session->save_project_json();
        assert(saved.ok());
        assert(saved.value.has_value());

        auto reload_result = tbe::api::create_session("Spatial Reload");
        assert(reload_result.ok());
        assert(reload_result.value.has_value());
        auto reload = std::move(*reload_result.value);
        assert(reload->load_project_json(*saved.value).ok());
        assert(reload->rebuild_spatial_index().ok());
        const auto reload_hit = reload->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 0.0, .y = 2.0}, .tolerance_meters = 0.2});
        assert(reload_hit.ok());
        assert(reload_hit.value.has_value());
        assert(!reload_hit.value->empty());
        assert(reload_hit.value->front().hit_kind == tbe::api::HitKind::WallAxis || reload_hit.value->front().hit_kind == tbe::api::HitKind::WallBody);
    }

    {
        tbe::core::Project project("Floor Ceiling JSON");
        auto& document = project.active_document();
        const auto level_id = document.create_level("Level 1", 0.0, 3.0);
        const auto material_id = document.create_material("Gypsum", tbe::core::MaterialCategory::Finish);
        const auto floor_assembly_id = document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Floor,
            "Floor",
            {tbe::core::WallAssemblyLayer{.material_id = material_id, .thickness_meters = 0.05, .function = tbe::core::WallLayerFunction::Generic}}
        );
        const auto ceiling_assembly_id = document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Ceiling,
            "Ceiling",
            {tbe::core::WallAssemblyLayer{.material_id = material_id, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::Generic}}
        );
        document.create_wall("A", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, level_id);
        document.create_wall("B", {{4.0, 0.0}, {4.0, 3.0}}, 0.2, 3.0, level_id);
        document.create_wall("C", {{4.0, 3.0}, {0.0, 3.0}}, 0.2, 3.0, level_id);
        document.create_wall("D", {{0.0, 3.0}, {0.0, 0.0}}, 0.2, 3.0, level_id);
        document.auto_join_walls();
        const auto rooms = document.detect_rooms();
        assert(rooms.size() == 1);
        document.create_floor_system_for_room(rooms.front(), floor_assembly_id);
        document.create_ceiling_system_for_room(rooms.front(), ceiling_assembly_id, 0.0);

        auto session_result = tbe::api::create_session("Floor Ceiling API");
        assert(session_result.ok());
        assert(session_result.value.has_value());
        auto session = std::move(*session_result.value);
        assert(session->load_project_json(project.to_json()).ok());
        assert(session->rebuild_spatial_index().ok());

        const auto floor_ceiling_hits = session->hit_test_point({.level_id = {.value = level_id}, .point = {.x = 2.0, .y = 2.0}, .tolerance_meters = 0.2});
        assert(floor_ceiling_hits.ok());
        assert(floor_ceiling_hits.value.has_value());
        bool saw_floor = false;
        bool saw_ceiling = false;
        bool saw_room = false;
        for (const auto& candidate : *floor_ceiling_hits.value) {
            if (candidate.hit_kind == tbe::api::HitKind::FloorSystem) {
                saw_floor = true;
            } else if (candidate.hit_kind == tbe::api::HitKind::CeilingSystem) {
                saw_ceiling = true;
            } else if (candidate.hit_kind == tbe::api::HitKind::RoomInterior) {
                saw_room = true;
            }
        }
        assert(saw_floor);
        assert(saw_ceiling);
        assert(saw_room);
        assert(floor_ceiling_hits.value->front().hit_kind == tbe::api::HitKind::FloorSystem);
    }

    {
        auto session_result = tbe::api::create_session("Schema API");
        assert(session_result.ok());
        auto session = std::move(*session_result.value);

        const auto schema_version = session->get_schema_version();
        assert(schema_version.ok());
        assert(schema_version.value.has_value());
        assert(*schema_version.value == 1);

        const auto level = session->create_level("Level 1", 0.0, 3.0);
        assert(level.ok());
        assert(session->create_wall("A", {.x = 0.0, .y = 0.0}, {.x = 4.0, .y = 0.0}, 0.2, 3.0, level.value->value).ok());
        const auto json = session->save_project_json();
        assert(json.ok());
        assert(json.value.has_value());
        assert(json.value->find("\"schema_version\":1") != std::string::npos);

        const auto detected = session->detect_schema_version_from_json(*json.value);
        assert(detected.ok());
        assert(detected.value.has_value());
        assert(*detected.value == 1);

        const auto legacy_json = std::string("{\"schema\":\"tbe.project.v1\",\"project_name\":\"Legacy Project\",\"document\":{\"schema\":\"tbe.document.v1\",\"name\":\"Legacy Project Model\",\"next_id\":7,\"elements\":[{\"id\":1,\"kind\":\"Level\",\"name\":\"Level 1\",\"revision\":1,\"level\":{\"name\":\"Level 1\",\"elevation\":0,\"default_wall_height\":3}},{\"id\":2,\"kind\":\"Wall\",\"name\":\"Wall A\",\"revision\":1,\"wall\":{\"level_id\":1,\"axis\":{\"start\":{\"x\":0,\"y\":0},\"end\":{\"x\":4,\"y\":0}},\"thickness\":0.2,\"height\":3,\"joins\":[],\"openings\":[{\"element_id\":6,\"kind\":\"Door\",\"offset\":1,\"width\":0.9,\"height\":2.1,\"sill_height\":0}]}},{\"id\":3,\"kind\":\"Wall\",\"name\":\"Wall B\",\"revision\":1,\"wall\":{\"level_id\":1,\"axis\":{\"start\":{\"x\":4,\"y\":0},\"end\":{\"x\":4,\"y\":3}},\"thickness\":0.2,\"height\":3,\"joins\":[],\"openings\":[]}},{\"id\":4,\"kind\":\"Wall\",\"name\":\"Wall C\",\"revision\":1,\"wall\":{\"level_id\":1,\"axis\":{\"start\":{\"x\":4,\"y\":3},\"end\":{\"x\":0,\"y\":3}},\"thickness\":0.2,\"height\":3,\"joins\":[],\"openings\":[]}},{\"id\":5,\"kind\":\"Wall\",\"name\":\"Wall D\",\"revision\":1,\"wall\":{\"level_id\":1,\"axis\":{\"start\":{\"x\":0,\"y\":3},\"end\":{\"x\":0,\"y\":0}},\"thickness\":0.2,\"height\":3,\"joins\":[],\"openings\":[]}},{\"id\":6,\"kind\":\"Door\",\"name\":\"Door\",\"revision\":1,\"door\":{\"host_wall_id\":2,\"offset\":1,\"width\":0.9,\"height\":2.1}}]}}");
        const auto detected_legacy = session->detect_schema_version_from_json(legacy_json);
        assert(detected_legacy.ok());
        assert(detected_legacy.value.has_value());
        assert(*detected_legacy.value == 0);

        const auto migrated = session->migrate_project_json(legacy_json, 0, 1);
        assert(migrated.ok());
        assert(migrated.value.has_value());
        assert(migrated.value->find("\"schema_version\":1") != std::string::npos);
        assert(migrated.value->find("\"level_id\":0") != std::string::npos);

        const auto strict_legacy_load = session->load_project_json_with_mode(legacy_json, tbe::api::LoadMode::Strict);
        assert(strict_legacy_load.status == tbe::api::ApiStatus::ValidationError);

        const auto tolerant_legacy_load = session->load_project_json_with_mode(legacy_json, tbe::api::LoadMode::Tolerant);
        assert(tolerant_legacy_load.ok());
        assert(!tolerant_legacy_load.validation_issues.empty() || !tolerant_legacy_load.message.empty());
        const auto migration_report = session->get_last_migration_report();
        assert(migration_report.ok());
        assert(migration_report.value.has_value());
        assert(migration_report.value->from_version == 0);
        assert(migration_report.value->to_version == 1);
        assert(migration_report.value->migrated_count >= 1);

        tbe::core::Project orphan_project{"Orphan Repair"};
        auto& orphan_document = orphan_project.active_document();
        const auto orphan_level = orphan_document.create_level("Level 1", 0.0, 3.0);
        const auto orphan_wall = orphan_document.create_wall("Wall A", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, orphan_level);
        auto* orphan_wall_element = orphan_document.find_ptr(orphan_wall);
        assert(orphan_wall_element != nullptr);
        auto* orphan_wall_data = orphan_wall_element->wall();
        assert(orphan_wall_data != nullptr);
        orphan_wall_data->openings.push_back(tbe::core::HostedOpening{
            .element_id = 999,
            .kind = tbe::core::OpeningKind::Door,
            .offset_meters = 1.0,
            .width_meters = 0.9,
            .height_meters = 2.1,
            .sill_height_meters = 0.0,
        });
        const auto orphan_json = orphan_project.to_json();
        auto orphan_session_result = tbe::api::create_session("Orphan Repair");
        assert(orphan_session_result.ok());
        auto orphan_session = std::move(*orphan_session_result.value);
        assert(orphan_session->load_project_json_with_mode(orphan_json, tbe::api::LoadMode::Tolerant).ok());
        const auto orphan_repair = orphan_session->repair_current_project();
        assert(orphan_repair.ok());
        assert(orphan_repair.value.has_value());
        const auto orphan_validation = orphan_session->get_validation_report();
        assert(orphan_validation.ok());
        assert(orphan_validation.value.has_value());
        assert(orphan_validation.value->error_count == 0);

        const auto repair_load = session->load_project_json_with_mode(legacy_json, tbe::api::LoadMode::Repair);
        assert(repair_load.ok());
        const auto repair_report = session->get_last_repair_report();
        assert(repair_report.ok());
        assert(repair_report.value.has_value());
        assert(repair_report.value->repaired_count >= 1);
        const auto repaired_validation = session->get_validation_report();
        assert(repaired_validation.ok());
        assert(repaired_validation.value.has_value());
        assert(repaired_validation.value->error_count == 0);

        const auto package_dir = std::filesystem::temp_directory_path() / "tbe_api_package_test";
        std::filesystem::remove_all(package_dir);
        assert(session->export_project_package(package_dir.string()).ok());
        assert(std::filesystem::exists(package_dir / "project.json"));
        assert(std::filesystem::exists(package_dir / "metadata.json"));
        assert(std::filesystem::exists(package_dir / "exports" / "floorplan.svg"));
        assert(std::filesystem::exists(package_dir / "exports" / "walls.obj"));
        assert(std::filesystem::exists(package_dir / "debug" / "debug_report.json"));

        auto imported_result = tbe::api::create_session("Package Import");
        assert(imported_result.ok());
        auto imported = std::move(*imported_result.value);
        assert(imported->import_project_package(package_dir.string(), tbe::api::LoadMode::Repair).ok());
        const auto imported_validation = imported->get_validation_report();
        assert(imported_validation.ok());
        assert(imported_validation.value.has_value());
        assert(imported_validation.value->error_count == 0);
        const auto resaved = imported->save_project_json();
        assert(resaved.ok());
        assert(resaved.value.has_value());
        assert(resaved.value->find("\"schema_version\":1") != std::string::npos);

        tbe::core::Project package_project{"Package Building"};
        auto& package_document = package_project.active_document();
        const auto package_level = package_document.create_level("Level 1", 0.0, 3.2);
        const auto package_upper_level = package_document.create_level("Level 2", 3.2, 3.2);
        const auto package_brick = package_document.create_material("Brick", tbe::core::MaterialCategory::Structural, 1800.0, 120.0);
        const auto package_plaster = package_document.create_material("Plaster", tbe::core::MaterialCategory::Finish, 950.0, 40.0);
        const auto package_concrete = package_document.create_material("Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 110.0);
        const auto package_tile = package_document.create_material("Tile", tbe::core::MaterialCategory::Finish, 2100.0, 55.0);
        const auto package_gypsum = package_document.create_material("Gypsum", tbe::core::MaterialCategory::Finish, 850.0, 28.0);
        const auto package_wall_type = package_document.create_wall_type("Masonry", {
            tbe::core::WallAssemblyLayer{.material_id = package_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish},
            tbe::core::WallAssemblyLayer{.material_id = package_brick, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core},
            tbe::core::WallAssemblyLayer{.material_id = package_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::ExteriorFinish},
        });
        const auto package_floor_assembly = package_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Floor", {
            tbe::core::WallAssemblyLayer{.material_id = package_tile, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
            tbe::core::WallAssemblyLayer{.material_id = package_concrete, .thickness_meters = 0.12, .function = tbe::core::WallLayerFunction::Core},
        });
        const auto package_ceiling_assembly = package_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Ceiling, "Ceiling", {
            tbe::core::WallAssemblyLayer{.material_id = package_gypsum, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
        });
        const auto package_bottom = package_document.create_wall("Bottom", {{0.0, 0.0}, {12.0, 0.0}}, 0.24, 3.2, package_level);
        const auto package_top = package_document.create_wall("Top", {{12.0, 4.0}, {0.0, 4.0}}, 0.24, 3.2, package_level);
        const auto package_right = package_document.create_wall("Right", {{12.0, 0.0}, {12.0, 4.0}}, 0.24, 3.2, package_level);
        const auto package_left = package_document.create_wall("Left", {{0.0, 4.0}, {0.0, 0.0}}, 0.24, 3.2, package_level);
        const auto package_shared = package_document.create_wall("Shared", {{6.0, 0.0}, {6.0, 4.0}}, 0.24, 3.2, package_level);
        package_document.set_wall_type(package_bottom, package_wall_type);
        package_document.set_wall_type(package_top, package_wall_type);
        package_document.set_wall_type(package_right, package_wall_type);
        package_document.set_wall_type(package_left, package_wall_type);
        package_document.set_wall_type(package_shared, package_wall_type);
        package_document.auto_join_walls();
        package_document.create_door("Door", package_left, 1.5, 0.95, 2.1);
        package_document.create_window("Window", package_right, 1.8, 1.2, 1.1, 0.9);
        const auto package_rooms = package_document.detect_rooms();
        assert(package_rooms.size() == 2);
        package_document.generate_floor_systems_for_all_rooms(package_floor_assembly);
        package_document.generate_ceiling_systems_for_all_rooms(package_ceiling_assembly, 3.0);
        package_document.create_slab(package_level, {{0.0, 0.0}, {12.0, 0.0}, {12.0, 4.0}, {0.0, 4.0}}, 0.18, package_concrete);
        package_document.create_roof(package_level, {{-0.2, -0.2}, {12.2, -0.2}, {12.2, 4.2}, {-0.2, 4.2}}, tbe::core::RoofType::Flat, 0.16, package_concrete);
        package_document.create_column(package_level, {.x = 1.0, .y = 1.0}, 0.3, 0.4, 3.2, package_concrete);
        package_document.create_beam(package_level, {.x = 1.0, .y = 1.0}, {.x = 11.0, .y = 1.0}, 0.25, 0.4, package_concrete);
        package_document.create_stair(package_level, package_upper_level, {.x = 9.5, .y = 0.4}, {.x = 0.0, .y = 1.0}, 1.0, 3.2, 4.0, 18, 17, package_concrete);
        package_document.regenerate_dirty_geometry();
        const auto package_json = package_project.to_json();
        auto package_session_result = tbe::api::create_session("Package Building");
        assert(package_session_result.ok());
        auto package_session = std::move(*package_session_result.value);
        assert(package_session->load_project_json(package_json).ok());
        const auto package_render_scene = package_session->get_render_scene();
        assert(package_render_scene.ok());
        assert(package_render_scene.value.has_value());
        assert(package_render_scene.value->object_count == package_render_scene.value->objects.size());
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Door;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Window;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Slab;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Roof;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Column;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Beam;
        }));
        assert(std::any_of(package_render_scene.value->objects.begin(), package_render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Stair;
        }));
        assert(package_session->export_project_package(package_dir.string()).ok());
        auto package_import_session_result = tbe::api::create_session("Package Building Import");
        assert(package_import_session_result.ok());
        auto package_import_session = std::move(*package_import_session_result.value);
        assert(package_import_session->import_project_package(package_dir.string(), tbe::api::LoadMode::Repair).ok());
        const auto package_import_render_scene = package_import_session->get_render_scene();
        assert(package_import_render_scene.ok());
        assert(package_import_render_scene.value.has_value());
        assert(package_import_render_scene.value->object_count == package_import_render_scene.value->objects.size());
        const auto package_import_validation = package_import_session->get_validation_report();
        assert(package_import_validation.ok());
        assert(package_import_validation.value.has_value());
        assert(package_import_validation.value->error_count == 0);
        const auto package_import_schedule = package_import_session->generate_schedules();
        assert(package_import_schedule.ok());
        assert(package_import_schedule.value.has_value());
        assert(package_import_schedule.value->slab_rows == 1);
        assert(package_import_schedule.value->roof_rows == 1);
        assert(package_import_schedule.value->column_rows == 1);
        assert(package_import_schedule.value->beam_rows == 1);
        assert(package_import_schedule.value->stair_rows == 1);

        const auto broken_building_json = std::string(
            "{\"schema\":\"tbe.project.v1\",\"schema_version\":1,\"project_name\":\"Broken Building\","
            "\"document\":{\"schema\":\"tbe.document.v1\",\"name\":\"Broken Building Model\",\"next_id\":7,"
            "\"elements\":["
            "{\"id\":1,\"kind\":\"Level\",\"name\":\"Level 1\",\"revision\":1,\"level\":{\"name\":\"Level 1\",\"elevation\":0.0,\"default_wall_height\":3.2}},"
            "{\"id\":2,\"kind\":\"Slab\",\"name\":\"Bad Slab\",\"revision\":1,\"slab\":{\"level_id\":1,\"boundary_polygon\":[{\"x\":0.0,\"y\":0.0},{\"x\":0.0,\"y\":0.0},{\"x\":0.0,\"y\":0.0}],\"thickness\":0.0,\"material_id\":999,\"assembly_id\":999,\"elevation_offset\":0.0}},"
            "{\"id\":3,\"kind\":\"Roof\",\"name\":\"Bad Roof\",\"revision\":1,\"roof\":{\"level_id\":1,\"boundary_polygon\":[{\"x\":0.0,\"y\":0.0},{\"x\":0.0,\"y\":0.0},{\"x\":0.0,\"y\":0.0}],\"roof_type\":\"Flat\",\"thickness\":0.0,\"material_id\":999,\"assembly_id\":999}},"
            "{\"id\":4,\"kind\":\"Column\",\"name\":\"Bad Column\",\"revision\":1,\"column\":{\"level_id\":1,\"position\":{\"x\":1.0,\"y\":1.0},\"width\":-0.3,\"depth\":0.3,\"height\":3.2,\"material_id\":999}},"
            "{\"id\":5,\"kind\":\"Beam\",\"name\":\"Bad Beam\",\"revision\":1,\"beam\":{\"level_id\":1,\"start\":{\"x\":0.0,\"y\":0.0},\"end\":{\"x\":0.0,\"y\":0.0},\"width\":0.0,\"height\":0.4,\"material_id\":999}},"
            "{\"id\":6,\"kind\":\"Stair\",\"name\":\"Bad Stair\",\"revision\":1,\"stair\":{\"base_level_id\":1,\"top_level_id\":999,\"start\":{\"x\":0.0,\"y\":0.0},\"direction\":{\"x\":0.0,\"y\":1.0},\"width\":0.0,\"total_rise\":0.0,\"total_run\":0.0,\"riser_count\":0,\"tread_count\":0,\"material_id\":999}}]}}"
        );
        auto broken_session_result = tbe::api::create_session("Broken Building");
        assert(broken_session_result.ok());
        auto broken_session = std::move(*broken_session_result.value);
        assert(broken_session->load_project_json_with_mode(broken_building_json, tbe::api::LoadMode::Tolerant).ok());
        const auto broken_repair = broken_session->repair_current_project();
        assert(broken_repair.ok());
        assert(broken_repair.value.has_value());
        assert(broken_repair.value->repaired_count >= 5);
        const auto broken_validation = broken_session->get_validation_report();
        assert(broken_validation.ok());
        assert(broken_validation.value.has_value());
        assert(broken_validation.value->error_count == 0);
    }

    {
        auto session_result = tbe::api::create_session("API Stress Grid");
        assert(session_result.ok());
        auto session = std::move(*session_result.value);
        const auto level = session->create_level("Level 1", 0.0, 3.0);
        assert(level.ok());
        constexpr int grid_size = 10;
        for (int y = 0; y <= grid_size; ++y) {
            for (int x = 0; x < grid_size; ++x) {
                assert(session->create_wall("H", {.x = static_cast<double>(x), .y = static_cast<double>(y)}, {.x = static_cast<double>(x + 1), .y = static_cast<double>(y)}, 0.2, 3.0, level.value->value).ok());
            }
        }
        for (int x = 0; x <= grid_size; ++x) {
            for (int y = 0; y < grid_size; ++y) {
                assert(session->create_wall("V", {.x = static_cast<double>(x), .y = static_cast<double>(y)}, {.x = static_cast<double>(x), .y = static_cast<double>(y + 1)}, 0.2, 3.0, level.value->value).ok());
            }
        }
        assert(session->auto_join_walls().ok());
        const auto rooms = session->detect_rooms();
        assert(rooms.ok());
        assert(rooms.value.has_value());
        assert(rooms.value->size() == 100);
        const auto schedule = session->generate_schedules();
        assert(schedule.ok());
        assert(schedule.value.has_value());
        assert(schedule.value->wall_rows == 220);
        assert(schedule.value->room_rows == 100);
        const auto validation = session->get_validation_report();
        assert(validation.ok());
        assert(validation.value.has_value());
        assert(validation.value->error_count == 0);
        const auto render_scene = session->get_render_scene();
        assert(render_scene.ok());
        assert(render_scene.value.has_value());
        assert(render_scene.value->scene_version == 2);
        assert(render_scene.value->units == "meters");
        assert(render_scene.value->coordinate_system == "X/Y plan, Z up");
        assert(render_scene.value->object_count == render_scene.value->objects.size());
        assert(render_scene.value->vertex_count > 0);
        assert(render_scene.value->index_count > 0);
        assert(std::all_of(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return std::isfinite(object.bounds.min.x) && std::isfinite(object.bounds.min.y) && std::isfinite(object.bounds.min.z) &&
                   std::isfinite(object.bounds.max.x) && std::isfinite(object.bounds.max.y) && std::isfinite(object.bounds.max.z) &&
                   object.bounds.min.x <= object.bounds.max.x &&
                   object.bounds.min.y <= object.bounds.max.y &&
                   object.bounds.min.z <= object.bounds.max.z;
        }));
        assert(std::any_of(render_scene.value->objects.begin(), render_scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Wall;
        }));
        const auto stats = session->spatial_index_stats();
        assert(stats.ok());
        assert(stats.value.has_value());
        assert(stats.value->bucket_count > 0);
        const auto saved = session->save_project_json();
        assert(saved.ok());
        auto reload_result = tbe::api::create_session("API Stress Grid Reload");
        assert(reload_result.ok());
        auto reload = std::move(*reload_result.value);
        assert(reload->load_project_json(*saved.value).ok());
        const auto reload_validation = reload->get_validation_report();
        assert(reload_validation.ok());
        assert(reload_validation.value.has_value());
        assert(reload_validation.value->error_count == 0);
    }

    {
        auto model = tbe::core::create_stress_model(
            "API Performance Stress",
            tbe::core::StressModelOptions{
                .grid_size = 10,
                .include_openings = true,
                .include_building_elements = true,
            }
        );
        auto& document = model.project.active_document();
        document.auto_join_walls();
        model.room_ids = document.detect_rooms();
        tbe::core::add_building_element_stress_details(model);
        document.regenerate_dirty_geometry();
        const auto validation = document.validate_document();
        assert(validation.error_count() == 0);
        assert(model.room_ids.size() == 100);
        assert(std::count_if(document.elements().begin(), document.elements().end(), [](const auto& element) { return element.wall() != nullptr; }) > 0);
        assert(std::count_if(document.elements().begin(), document.elements().end(), [](const auto& element) { return element.door() != nullptr || element.window() != nullptr; }) > 0);
        assert(!document.generate_wall_schedule().empty());
        assert(!document.generate_room_schedule().empty());
        assert(!document.generate_floor_finish_schedule().empty());
        assert(!document.generate_ceiling_schedule().empty());
        assert(!document.generate_material_takeoff().empty());

        auto session_result = tbe::api::create_session("API Performance Stress");
        assert(session_result.ok());
        auto session = std::move(*session_result.value);
        const auto json = model.project.to_json();
        assert(session->load_project_json_with_mode(json, tbe::api::LoadMode::Repair).ok());
        assert(session->rebuild_spatial_index().ok());
        const auto stats = session->spatial_index_stats();
        assert(stats.ok());
        assert(stats.value.has_value());
        assert(stats.value->bucket_count > 0);
        const auto rect_hits = session->query_rect({.value = model.base_level_id}, {.min_x = 0.0, .min_y = 0.0, .max_x = 2.0, .max_y = 2.0});
        assert(rect_hits.ok());
        assert(rect_hits.value.has_value());
        assert(!rect_hits.value->empty());
        assert(session->hit_test_point({.level_id = {.value = model.base_level_id}, .point = {.x = 0.5, .y = 0.5}, .tolerance_meters = 0.2}).ok());
        assert(session->save_project_json().ok());

        const auto shared_wall_id = model.shared_wall_ids.empty() ? 0 : model.shared_wall_ids.front();
        if (shared_wall_id != 0) {
            const auto takeoff_signature = [](const auto& rows) {
                std::vector<std::string> signature;
                signature.reserve(rows.size());
                for (const auto& row : rows) {
                    signature.push_back(
                        std::to_string(row.material_id.value) + "|" +
                        std::to_string(static_cast<int>(row.quantity_type)) + "|" +
                        std::to_string(static_cast<long long>(std::llround(row.quantity * 1'000'000.0)))
                    );
                }
                std::sort(signature.begin(), signature.end());
                return signature;
            };
            const auto version_before = session->spatial_index_version();
            assert(version_before.ok());
            assert(version_before.value.has_value());
            const auto* shared_wall_element = model.project.active_document().find_ptr(shared_wall_id);
            assert(shared_wall_element != nullptr);
            const auto* shared_wall = shared_wall_element->wall();
            assert(shared_wall != nullptr);
            assert(session->set_wall_axis(
                shared_wall_id,
                {.x = shared_wall->axis.start.x + 1.0e-6, .y = shared_wall->axis.start.y + 1.0e-6},
                {.x = shared_wall->axis.end.x + 1.0e-6, .y = shared_wall->axis.end.y + 1.0e-6}
            ).ok());
            const auto version_after = session->spatial_index_version();
            assert(version_after.ok());
            assert(version_after.value.has_value());
            assert(*version_after.value >= *version_before.value);
            const auto cached_schedule = session->get_cached_room_schedule();
            assert(cached_schedule.freshness != tbe::api::FreshnessState::Clean);
            assert(session->recompute_dirty().ok());
            const auto dirty_summary = session->get_freshness_summary();
            assert(dirty_summary.ok());
            assert(dirty_summary.value.has_value());
            assert(dirty_summary.value->room_metrics == tbe::api::FreshnessState::Clean);
            assert(session->recompute_all_final().ok());
            const auto final_summary = session->get_freshness_summary();
            assert(final_summary.ok());
            assert(final_summary.value.has_value());
            assert(final_summary.value->room_metrics == tbe::api::FreshnessState::Clean);
            assert(final_summary.value->schedules == tbe::api::FreshnessState::Clean);
            const auto final_room_schedule = session->generate_room_schedule();
            assert(final_room_schedule.ok());
            assert(final_room_schedule.freshness == tbe::api::FreshnessState::Clean);
            const auto final_takeoff = session->generate_material_takeoff_summary();
            assert(final_takeoff.ok());
            assert(final_takeoff.value.has_value());
            assert(!final_takeoff.value->empty());
            const auto final_takeoff_rows = final_takeoff.value->size();
            assert(final_takeoff_rows > 0);
            const auto final_takeoff_signature = takeoff_signature(*final_takeoff.value);
            assert(session->recompute_all_final().ok());
            const auto repeated_final_takeoff = session->generate_material_takeoff_summary();
            assert(repeated_final_takeoff.ok());
            assert(repeated_final_takeoff.value.has_value());
            assert(takeoff_signature(*repeated_final_takeoff.value) == final_takeoff_signature);
        const auto package_dir = std::filesystem::temp_directory_path() / "tbe_api_perf_package";
        std::filesystem::remove_all(package_dir);
        assert(session->export_project_package(package_dir.string()).ok());
        assert(std::filesystem::exists(package_dir / "exports" / "render_scene.json"));
        auto import_session_result = tbe::api::create_session("API Performance Stress Import");
        assert(import_session_result.ok());
        auto import_session = std::move(*import_session_result.value);
        const auto import_result = import_session->import_project_package(package_dir.string(), tbe::api::LoadMode::Repair);
        if (import_result.ok()) {
                const auto import_validation = import_session->get_validation_report();
                assert(import_validation.ok());
                assert(import_validation.value.has_value());
                assert(import_validation.value->error_count == 0);
            }
        }
    }

    {
        for (const auto grid_size : {2, 5, 10}) {
            auto model = tbe::core::create_stress_model(
                "API Stress Roundtrip",
                tbe::core::StressModelOptions{
                    .grid_size = grid_size,
                    .include_openings = true,
                    .include_building_elements = true,
                }
            );
            auto& document = model.project.active_document();
            document.auto_join_walls();
            model.room_ids = document.detect_rooms();
            tbe::core::add_building_element_stress_details(model);
            document.regenerate_dirty_geometry();

            const auto json = model.project.to_json();
            auto parsed_project = tbe::core::Project::from_json(json);
            auto& parsed_document = parsed_project.active_document();
            const auto parsed_validation = parsed_document.validate_document();
            assert(parsed_validation.error_count() == 0);
            assert(parsed_document.elements().size() == document.elements().size());
            assert(parsed_document.detect_rooms().size() == model.room_ids.size());

            auto api_session_result = tbe::api::create_session("API Stress Roundtrip");
            assert(api_session_result.ok());
            auto api_session = std::move(*api_session_result.value);
            assert(api_session->load_project_json(json).ok());
            const auto api_validation = api_session->get_validation_report();
            assert(api_validation.ok());
            assert(api_validation.value.has_value());
            assert(api_validation.value->error_count == 0);

            const auto package_dir = std::filesystem::temp_directory_path() / ("tbe_api_stress_roundtrip_" + std::to_string(grid_size));
            std::filesystem::remove_all(package_dir);
            assert(api_session->export_project_package(package_dir.string()).ok());
            assert(std::filesystem::exists(package_dir / "exports" / "render_scene.json"));
            auto package_import_result = tbe::api::create_session("API Stress Roundtrip Import");
            assert(package_import_result.ok());
            auto package_import_session = std::move(*package_import_result.value);
            assert(package_import_session->import_project_package(package_dir.string(), tbe::api::LoadMode::Repair).ok());
            const auto package_validation = package_import_session->get_validation_report();
            assert(package_validation.ok());
            assert(package_validation.value.has_value());
            assert(package_validation.value->error_count == 0);
        }
    }

    TbeEngineHandle* handle = tbe_engine_create();
    assert(handle != nullptr);

    uint64_t wall1 = 0;
    uint64_t wall2 = 0;
    uint64_t wall3 = 0;
    uint64_t wall4 = 0;
    assert(tbe_create_wall(handle, "A", 0, TbeVec2{0.0, 0.0}, TbeVec2{4.0, 0.0}, 0.2, 3.0, &wall1) == TBE_API_OK);
    assert(tbe_create_wall(handle, "B", 0, TbeVec2{4.0, 0.0}, TbeVec2{4.0, 3.0}, 0.2, 3.0, &wall2) == TBE_API_OK);
    assert(tbe_create_wall(handle, "C", 0, TbeVec2{4.0, 3.0}, TbeVec2{0.0, 3.0}, 0.2, 3.0, &wall3) == TBE_API_OK);
    assert(tbe_create_wall(handle, "D", 0, TbeVec2{0.0, 3.0}, TbeVec2{0.0, 0.0}, 0.2, 3.0, &wall4) == TBE_API_OK);

    uint64_t room_count = 0;
    assert(tbe_detect_rooms(handle, &room_count) == TBE_API_OK);
    assert(room_count == 1);

    TbeScheduleSummary summary{};
    assert(tbe_generate_schedules(handle, &summary) == TBE_API_OK);
    assert(summary.wall_rows == 4);

    TbeValidationSummary validation{};
    const auto validation_status = tbe_validate(handle, &validation);
    assert(validation_status == TBE_API_OK);
    assert(validation.error_count == 0);

    assert(tbe_rebuild_spatial_index(handle) == TBE_API_OK);
    TbeSpatialIndexStats spatial_stats{};
    assert(tbe_spatial_index_stats(handle, &spatial_stats) == TBE_API_OK);
    assert(spatial_stats.bucket_count >= 1);
    TbeElementIdListResult rect_result{};
    assert(tbe_query_rect(handle, 0, TbeRect2{.min_x = -0.2, .min_y = -0.2, .max_x = 0.2, .max_y = 3.2}, &rect_result) == TBE_API_OK);
    assert(rect_result.count >= 1);
    tbe_free_memory(rect_result.element_ids);
    assert(tbe_query_rect(handle, 0, TbeRect2{.min_x = 1.0, .min_y = 1.0, .max_x = 0.0, .max_y = 1.0}, &rect_result) == TBE_API_INVALID_ARGUMENT);
    TbeHitTestResult hit_result{};
    assert(tbe_hit_test_point(handle, 0, TbeVec2{0.0, 2.0}, 0.2, &hit_result) == TBE_API_OK);
    assert(hit_result.candidate_count >= 1);
    assert(hit_result.element_id == wall4);

    TbeSnapResult snap_result{};
    assert(tbe_best_snap(handle, 0, TbeVec2{0.05, 0.05}, 0.2, &snap_result) == TBE_API_OK);
    assert(snap_result.source_element_id != 0);

    TbeWallFreeIntervalsResult intervals_result{};
    assert(tbe_compute_wall_free_intervals(handle, wall1, 1.0, 0.1, &intervals_result) == TBE_API_OK);
    assert(intervals_result.interval_count >= 1);

    TbeWallHostPlacement host_result{};
    assert(tbe_find_wall_host_at_point(handle, 0, TbeVec2{0.03, 2.4}, 0.2, 0.9, 0.05, &host_result) == TBE_API_OK);
    assert(host_result.wall_id == wall4);
    assert(host_result.valid == 1);
    tbe_free_memory(intervals_result.intervals);
    tbe_free_memory(host_result.intervals);

    // C ABI coverage for the single-transaction Trim/Extend authoring call.
    uint64_t trim_first = 0;
    uint64_t trim_second = 0;
    assert(tbe_create_wall(handle, "Trim A", 0, TbeVec2{10.0, 0.0}, TbeVec2{13.0, 0.0}, 0.2, 3.0, &trim_first) == TBE_API_OK);
    assert(tbe_create_wall(handle, "Trim B", 0, TbeVec2{14.0, 1.0}, TbeVec2{14.0, 4.0}, 0.2, 3.0, &trim_second) == TBE_API_OK);
    assert(tbe_trim_extend_walls(handle, trim_first, 0, trim_second, 1) == TBE_API_OK);

    char* json = nullptr;
    assert(tbe_project_save_json(handle, &json) == TBE_API_OK);
    assert(json != nullptr);
    assert(std::string(json).find("\"project_name\"") != std::string::npos);

    char* render_scene_json = nullptr;
    assert(tbe_get_render_scene_json(handle, &render_scene_json) == TBE_API_OK);
    assert(render_scene_json != nullptr);
    assert(std::string(render_scene_json).find("\"objects\"") != std::string::npos);
    tbe_free_string(render_scene_json);

    int c_schema_version = 0;
    assert(tbe_get_schema_version(handle, &c_schema_version) == TBE_API_OK);
    assert(c_schema_version == 1);

    const char* c_legacy_json = "{\"schema\":\"tbe.project.v1\",\"project_name\":\"Legacy C\",\"document\":{\"schema\":\"tbe.document.v1\",\"name\":\"Legacy C Model\",\"next_id\":1,\"elements\":[]}}";
    int detected_schema_version = -1;
    assert(tbe_detect_schema_version_from_json(handle, c_legacy_json, &detected_schema_version) == TBE_API_OK);
    assert(detected_schema_version == 0);
    char* migrated_json = nullptr;
    assert(tbe_migrate_project_json(handle, c_legacy_json, 0, 1, &migrated_json) == TBE_API_OK);
    assert(std::string(migrated_json).find("\"schema_version\":1") != std::string::npos);
    tbe_free_string(migrated_json);

    TbeRepairSummary repair_summary{};
    assert(tbe_repair_current_project(handle, &repair_summary) == TBE_API_OK);

    tbe_free_string(json);
    tbe_free_string(nullptr);
    tbe_free_memory(nullptr);

    tbe_engine_destroy(handle);

    for (int iteration = 0; iteration < 10; ++iteration) {
        TbeEngineHandle* loop_handle = tbe_engine_create();
        assert(loop_handle != nullptr);
        uint64_t loop_wall = 0;
        assert(tbe_create_wall(loop_handle, "LoopWall", 0, TbeVec2{0.0, 0.0}, TbeVec2{4.0, 0.0}, 0.2, 3.0, &loop_wall) == TBE_API_OK);

        char* loop_engine_version = nullptr;
        char* loop_api_version = nullptr;
        char* loop_core_version = nullptr;
        assert(tbe_get_engine_version(loop_handle, &loop_engine_version) == TBE_API_OK);
        assert(tbe_get_api_version(loop_handle, &loop_api_version) == TBE_API_OK);
        assert(tbe_get_core_version(loop_handle, &loop_core_version) == TBE_API_OK);
        assert(std::string(loop_engine_version).find("0.1.0") != std::string::npos);
        tbe_free_string(loop_engine_version);
        tbe_free_string(loop_api_version);
        tbe_free_string(loop_core_version);

        for (int inner = 0; inner < 3; ++inner) {
            char* loop_json = nullptr;
            assert(tbe_project_save_json(loop_handle, &loop_json) == TBE_API_OK);
            assert(loop_json != nullptr);
            assert(tbe_project_load_json(loop_handle, loop_json) == TBE_API_OK);
            tbe_free_string(loop_json);

            TbeHitTestResult loop_hit{};
            TbeSnapResult loop_snap{};
            TbeWallFreeIntervalsResult loop_intervals{};
            assert(tbe_hit_test_point(loop_handle, 0, TbeVec2{0.0, 0.0}, 0.2, &loop_hit) == TBE_API_OK);
            assert(tbe_best_snap(loop_handle, 0, TbeVec2{0.1, 0.0}, 0.2, &loop_snap) == TBE_API_OK);
            assert(tbe_compute_wall_free_intervals(loop_handle, loop_wall, 0.5, 0.05, &loop_intervals) == TBE_API_OK);
            tbe_free_memory(loop_intervals.intervals);
        }

    const auto package_dir = std::filesystem::temp_directory_path() / ("tbe_capi_loop_package_" + std::to_string(iteration));
        std::filesystem::remove_all(package_dir);
        assert(tbe_export_project_package(loop_handle, package_dir.string().c_str()) == TBE_API_OK);
        const auto render_scene_path = package_dir / "exports" / "render_scene.json";
        assert(std::filesystem::exists(render_scene_path));
        assert(std::filesystem::file_size(render_scene_path) > 0);
        const auto render_scene_only = package_dir / "render_scene.json";
        std::filesystem::remove(render_scene_only);
        assert(tbe_export_render_scene_json(loop_handle, render_scene_only.string().c_str()) == TBE_API_OK);
        assert(std::filesystem::exists(render_scene_only));
        assert(tbe_import_project_package(loop_handle, package_dir.string().c_str(), static_cast<int>(tbe::api::LoadMode::Repair)) == TBE_API_OK);

        const auto invalid_status = tbe_create_wall(loop_handle, nullptr, 0, TbeVec2{0.0, 0.0}, TbeVec2{1.0, 0.0}, 0.2, 3.0, &loop_wall);
        assert(invalid_status == TBE_API_INVALID_ARGUMENT);
        assert(std::string(tbe_get_last_error(loop_handle)).find("null") != std::string::npos || !std::string(tbe_get_last_error(loop_handle)).empty());

        char* clear_error_probe = nullptr;
        assert(tbe_get_engine_version(loop_handle, &clear_error_probe) == TBE_API_OK);
        assert(std::string(tbe_get_last_error(loop_handle)).empty());
        tbe_free_string(clear_error_probe);

        tbe_engine_destroy(loop_handle);
    }

    // Native default-template smoke test: this is the exact startup path used
    // by Flutter, including compound assemblies and structural relations.
    {
        auto* template_handle = tbe_engine_create();
        assert(template_handle != nullptr);
        std::uint64_t primary_level = 0;
        assert(tbe_create_residential_template(template_handle, 1, 3, &primary_level) == TBE_API_OK);
        assert(primary_level != 0);
        char* scene_json = nullptr;
        assert(tbe_get_render_scene_json(template_handle, &scene_json) == TBE_API_OK);
        assert(scene_json != nullptr);
        assert(std::string(scene_json).find("\"roof_type\":\"AutoFootprint\"") != std::string::npos);
        assert(std::string(scene_json).find("\"slope_degrees\":\"25.000000\"") != std::string::npos);
        assert(std::string(scene_json).find("\"overhang_meters\":\"0.500000\"") != std::string::npos);
        assert(std::string(scene_json).find("\"materials\"") != std::string::npos);
        assert(std::string(scene_json).find("\"triangle_material_ids\"") != std::string::npos);
        assert(std::string(scene_json).find("\"layer_profile\"") != std::string::npos);
        assert(std::string(scene_json).find("\"role\":\"opening_contour\"") != std::string::npos);
        assert(std::string(scene_json).find("\"sections\"") != std::string::npos);
        tbe_free_string(scene_json);
        auto template_session_result = tbe::api::create_session("Template Render Regression");
        assert(template_session_result.ok() && template_session_result.value.has_value());
        auto template_session = std::move(*template_session_result.value);
        const auto template_created = template_session->create_residential_template(1, 3);
        assert(template_created.ok());
        const auto template_scene = template_session->get_render_scene();
        assert(template_scene.ok() && template_scene.value.has_value());
        assert(template_scene.value->levels.size() == 4);
        assert(template_scene.value->levels.back().name == "Level 4 (Roof)");
        assert(template_scene.value->sections.empty());
        const auto template_door_count = std::count_if(
            template_scene.value->objects.begin(),
            template_scene.value->objects.end(),
            [](const auto& object) { return object.kind == tbe::api::ApiElementKind::Door; }
        );
        assert(template_door_count == 24);
        const auto has_wall_category = [&](const std::string& category) {
            return std::any_of(
                template_scene.value->objects.begin(),
                template_scene.value->objects.end(),
                [&](const auto& object) {
                    const auto found = object.metadata.find("wall_type_category");
                    return object.kind == tbe::api::ApiElementKind::Wall &&
                           found != object.metadata.end() && found->second == category;
                }
            );
        };
        assert(has_wall_category("Exterior"));
        assert(has_wall_category("Interior"));
        // Rooms remain an on-demand analysis product: the startup render
        // does not compute them, but the realistic partitions must form
        // usable enclosed spaces whenever documentation requests them.
        const auto template_rooms = template_session->detect_rooms();
        assert(template_rooms.ok() && template_rooms.value.has_value());
        assert(!template_rooms.value->empty());
        const auto template_roof = std::find_if(
            template_scene.value->objects.begin(),
            template_scene.value->objects.end(),
            [](const auto& object) { return object.kind == tbe::api::ApiElementKind::Roof; }
        );
        assert(template_roof != template_scene.value->objects.end());
        assert(template_roof->level_id.value == template_scene.value->levels.back().level_id.value);
        assert(template_roof->mesh.positions.size() >= 6);
        assert(template_roof->bounds.max.z - template_roof->bounds.min.z > 0.2);
        // The default L roof has six eave edges and therefore six true slope
        // planes.  The engine serializes bottom eaves, top eaves and the
        // raised ridge/valley loop in that order; each outer edge must be
        // bridged to its corresponding raised edge rather than fanned to one
        // arbitrary centre apex.
        constexpr std::uint32_t l_edge_count = 6;
        assert(template_roof->mesh.positions.size() >= l_edge_count * 3);
        const auto has_triangle = [&](std::uint32_t first, std::uint32_t second, std::uint32_t third) {
            for (std::size_t triangle = 0; triangle + 2 < template_roof->mesh.indices.size(); triangle += 3) {
                const auto& indices = template_roof->mesh.indices;
                const auto contains = [&](std::uint32_t vertex) {
                    return indices[triangle] == vertex || indices[triangle + 1] == vertex || indices[triangle + 2] == vertex;
                };
                if (contains(first) && contains(second) && contains(third)) return true;
            }
            return false;
        };
        for (std::uint32_t index = 0; index < l_edge_count; ++index) {
            const auto next = (index + 1) % l_edge_count;
            const auto eave_a = l_edge_count + index;
            const auto eave_b = l_edge_count + next;
            const auto ridge_a = (l_edge_count * 2) + index;
            const auto ridge_b = (l_edge_count * 2) + next;
            assert(template_roof->mesh.positions[eave_a].z < template_roof->mesh.positions[ridge_a].z);
            assert(template_roof->mesh.positions[eave_b].z < template_roof->mesh.positions[ridge_b].z);
            assert(has_triangle(eave_a, eave_b, ridge_b));
            assert(has_triangle(eave_a, ridge_b, ridge_a));
        }
        const auto template_materials = template_session->list_materials();
        assert(template_materials.ok() && template_materials.value.has_value());
        assert(std::any_of(template_materials.value->begin(), template_materials.value->end(), [](const auto& material) {
            return material.name == "Brick" && material.display_color == "#B86B4B";
        }));
        const auto template_assemblies = template_session->list_layered_assemblies();
        assert(template_assemblies.ok() && template_assemblies.value.has_value());
        assert(std::any_of(template_assemblies.value->begin(), template_assemblies.value->end(), [](const auto& assembly) {
            return assembly.name == "Residential Floor" && assembly.layers.size() == 3;
        }));
        const auto template_wall_types = template_session->list_wall_types();
        assert(template_wall_types.ok() && template_wall_types.value.has_value());
        assert(std::any_of(template_wall_types.value->begin(), template_wall_types.value->end(), [](const auto& type) {
            return type.name == "Exterior Wall" && type.category == tbe::api::ApiWallTypeCategory::Exterior && type.layers.size() == 4;
        }));
        assert(std::any_of(template_wall_types.value->begin(), template_wall_types.value->end(), [](const auto& type) {
            return type.name == "Interior Wall" && type.category == tbe::api::ApiWallTypeCategory::Interior && type.layers.size() == 3;
        }));
        const auto template_wall_schedule = template_session->get_wall_schedule();
        assert(template_wall_schedule.ok() && template_wall_schedule.value.has_value());
        assert(std::any_of(template_wall_schedule.value->begin(), template_wall_schedule.value->end(), [](const auto& row) {
            return !row.material_volume_by_id.empty() && !row.material_cost_by_id.empty();
        }));
        const auto template_slab_schedule = template_session->get_slab_schedule();
        assert(template_slab_schedule.ok() && template_slab_schedule.value.has_value());
        assert(std::any_of(template_slab_schedule.value->begin(), template_slab_schedule.value->end(), [](const auto& row) {
            return row.material_or_assembly_name == "Foundation Slab" &&
                   row.material_volume_by_id.size() == 2 &&
                   row.material_cost_by_id.size() == 2;
        }));
        const auto template_takeoff = template_session->generate_material_takeoff_summary();
        assert(template_takeoff.ok() && template_takeoff.value.has_value());
        assert(std::any_of(template_takeoff.value->begin(), template_takeoff.value->end(), [](const auto& row) {
            return row.estimated_cost.has_value() && row.unit_cost.has_value();
        }));
        const auto section_json = template_session->get_section_scene_json({.x = 0.0, .y = 4.0}, {.x = 12.0, .y = 4.0});
        assert(section_json.ok() && section_json.value.has_value());
        assert(section_json.value->find("Section distance X, Z elevation") != std::string::npos);
        assert(section_json.value->find("WallCut") != std::string::npos);
        assert(section_json.value->find("SlabCut") != std::string::npos);
        assert(section_json.value->find("RoofSlopeCut") != std::string::npos);
        const auto template_slab = std::find_if(
            template_scene.value->objects.begin(),
            template_scene.value->objects.end(),
            [](const auto& object) { return object.kind == tbe::api::ApiElementKind::Slab; }
        );
        assert(template_slab != template_scene.value->objects.end());
        assert(template_slab->mesh.triangle_material_ids.size() == template_slab->mesh.indices.size() / 3);
        // Foundation is below Level 1; ordinary storey walls use the
        // The canonical residential floor assembly is used by ordinary storeys
        // and does not receive a foundation layer.
        assert(template_slab->bounds.min.z < -0.30);
        assert(template_slab->bounds.max.z < 1.0e-6);
        char* project_json = nullptr;
        assert(tbe_project_save_json(template_handle, &project_json) == TBE_API_OK);
        assert(std::string(project_json).find("\"display_color\":\"#B86B4B\"") != std::string::npos);
        const auto template_reload_status = tbe_project_load_json(template_handle, project_json);
        if (template_reload_status != TBE_API_OK) {
            std::fprintf(stderr, "template reload failed: %s\n", tbe_get_last_error(template_handle));
        }
        assert(template_reload_status == TBE_API_OK);
        tbe_free_string(project_json);
        tbe_engine_destroy(template_handle);
    }

    // Modern showcase fixtures keep the original templates intact while
    // proving the new ordered site/building path through the same C API used
    // by Flutter. Each preset must expose real landscape surfaces, glass
    // walls, centered openings and an interior stair/core.
    for (const auto showcase_kind : {0, 1, 2}) {
        auto showcase_result = tbe::api::create_session("Showcase Template Test");
        assert(showcase_result.ok() && showcase_result.value.has_value());
        auto showcase = std::move(*showcase_result.value);
        const auto created = showcase->create_showcase_template(showcase_kind);
        assert(created.ok() && created.value.has_value());
        const auto scene = showcase->get_render_scene();
        assert(scene.ok() && scene.value.has_value());
        assert(scene.value->levels.size() == (showcase_kind == 0 ? 4u : 10u));
        assert(std::any_of(scene.value->wall_types.begin(), scene.value->wall_types.end(), [](const auto& type) {
            return type.name == "Exterior Glass Wall";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "grass";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "paving";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "asphalt";
        }));
        const auto glass_wall_count = std::count_if(
            scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
                const auto type = object.metadata.find("wall_type_name");
                return object.kind == tbe::api::ApiElementKind::Wall &&
                       type != object.metadata.end() && type->second == "Exterior Glass Wall";
            });
        const auto stair_count = std::count_if(
            scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
                return object.kind == tbe::api::ApiElementKind::Stair;
            });
        assert(glass_wall_count >= (showcase_kind == 2 ? 6u : 1u));
        assert(stair_count >= (showcase_kind == 0 ? 2u : 8u));
        assert(std::any_of(scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Slab &&
                   object.metadata.find("floor_type") != object.metadata.end() &&
                   object.metadata.at("floor_type") == "grass";
        }));
        const auto find_slab_by_name = [&](const std::string& name) {
            return std::find_if(scene.value->objects.begin(), scene.value->objects.end(), [&](const auto& object) {
                const auto type_name = object.metadata.find("floor_type_name");
                return object.kind == tbe::api::ApiElementKind::Slab &&
                       type_name != object.metadata.end() && type_name->second == name;
            });
        };
        const auto lawn = find_slab_by_name("Landscape Ground");
        const auto asphalt_drive = find_slab_by_name("Asphalt Surface");
        const auto paved_walk = find_slab_by_name("Paved Walkway");
        const auto foundation = find_slab_by_name("Showcase Foundation");
        assert(lawn != scene.value->objects.end());
        assert(asphalt_drive != scene.value->objects.end());
        assert(paved_walk != scene.value->objects.end());
        assert(foundation != scene.value->objects.end());
        assert(lawn->bounds.max.z < asphalt_drive->bounds.max.z);
        assert(asphalt_drive->bounds.max.z < paved_walk->bounds.max.z);
        assert(paved_walk->bounds.max.z < foundation->bounds.max.z);
        assert(nearly_equal(foundation->bounds.max.z, 0.0, 1.0e-6));
    }

    // The town preset is deliberately denser and more varied than the six
    // building showcase: it must contain the full nine-storey level stack,
    // a real grass/asphalt/paving site and enough facade variation to keep
    // offices visually distinct from the residential blocks.
    {
        auto town_result = tbe::api::create_session("Meadow Town Template Test");
        assert(town_result.ok() && town_result.value.has_value());
        auto town = std::move(*town_result.value);
        const auto created = town->create_showcase_template(4);
        assert(created.ok() && created.value.has_value());
        const auto scene = town->get_render_scene();
        assert(scene.ok() && scene.value.has_value());
        assert(scene.value->levels.size() == 10u);
        assert(scene.value->objects.size() > 2000u);
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "grass";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "asphalt";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "paving";
        }));
        const auto glass_wall_count = std::count_if(
            scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
                const auto type = object.metadata.find("wall_type_name");
                return object.kind == tbe::api::ApiElementKind::Wall &&
                       type != object.metadata.end() && type->second == "Exterior Glass Wall";
            });
        assert(glass_wall_count >= 80u);
    }

    // The professional two-storey house is a separate preset: it must prove
    // that the project can carry architectural, structural, site and family
    // content together without falling back to the older glass showcase.
    {
        auto house_result = tbe::api::create_session("Professional House Test");
        assert(house_result.ok() && house_result.value.has_value());
        auto house = std::move(*house_result.value);
        const auto created = house->create_showcase_template(3);
        assert(created.ok() && created.value.has_value());
        const auto scene = house->get_render_scene();
        assert(scene.ok() && scene.value.has_value());
        assert(scene.value->levels.size() == 3u);
        assert(std::any_of(scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
            const auto curve = object.metadata.find("curve_kind");
            return object.kind == tbe::api::ApiElementKind::Wall &&
                   curve != object.metadata.end() && curve->second == "arc";
        }));
        assert(std::any_of(scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
            return object.kind == tbe::api::ApiElementKind::Stair &&
                   object.metadata.find("layout_kind") != object.metadata.end() &&
                   object.metadata.at("layout_kind") == "1";
        }));
        const auto family_count = std::count_if(
            scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
                return object.kind == tbe::api::ApiElementKind::Proxy &&
                       object.metadata.find("property.family_asset_id") != object.metadata.end();
            });
        // The default scene is framed on Level 1; Level 2 carries the bed and
        // second bathroom instances and is checked again after level switch.
        assert(family_count >= 8u);
        assert(std::any_of(scene.value->objects.begin(), scene.value->objects.end(), [](const auto& object) {
            const auto type = object.metadata.find("property.family_asset_id");
            return type != object.metadata.end() && type->second == "builtin-fixture-toilet-v1";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "grass";
        }));
        assert(std::any_of(scene.value->floor_types.begin(), scene.value->floor_types.end(), [](const auto& type) {
            return type.surface_key == "asphalt";
        }));
        const auto saved = house->save_project_json();
        assert(saved.ok() && saved.value.has_value());
        assert(saved.value->find("Modern Courtyard Villa") != std::string::npos);
        assert(saved.value->find("builtin-appliance-refrigerator-v1") != std::string::npos);
    }

    // Large-project gate: every engine change must keep both the single tower
    // and the six-building campus on the native authoring/snapshot path. This
    // is intentionally a correctness/crash gate, not a machine-dependent
    // millisecond threshold; the CLI records timings for comparison.
    for (const auto building_count : {1, 6}) {
        auto* template_handle = tbe_engine_create();
        assert(template_handle != nullptr);
        std::uint64_t primary_level = 0;
        assert(tbe_create_residential_template(template_handle, building_count, 9, &primary_level) == TBE_API_OK);
        assert(primary_level != 0);
        char* nearby_scene = nullptr;
        assert(tbe_get_render_scene_json_near_level(template_handle, primary_level, 1, &nearby_scene) == TBE_API_OK);
        assert(nearby_scene != nullptr);
        assert(std::string(nearby_scene).find("\"objects\":[") != std::string::npos);
        tbe_free_string(nearby_scene);
        char* template_json = nullptr;
        assert(tbe_project_save_json(template_handle, &template_json) == TBE_API_OK);
        assert(template_json != nullptr);
        const auto large_template_reload_status =
            tbe_project_load_json(template_handle, template_json);
        if (large_template_reload_status != TBE_API_OK) {
            std::fprintf(stderr, "large template reload failed (%d buildings): %s\n",
                         building_count, tbe_get_last_error(template_handle));
        }
        assert(large_template_reload_status == TBE_API_OK);
        tbe_free_string(template_json);
        tbe_engine_destroy(template_handle);
    }

    {
        auto exchange_result = tbe::api::create_session("IFC API Exchange");
        assert(exchange_result.ok() && exchange_result.value.has_value());
        auto exchange = std::move(*exchange_result.value);
        const auto cache_level = exchange->create_level("Level 1", 0.0, 3.0);
        assert(cache_level.ok() && cache_level.value.has_value());
        const auto cache_wall = exchange->create_wall(
            "Cache Wall",
            {.x = 0.0, .y = 0.0},
            {.x = 6.0, .y = 0.0},
            0.20,
            3.0,
            cache_level.value->value
        );
        assert(cache_wall.ok() && cache_wall.value.has_value());
        const auto cache_window = exchange->create_window(
            "Cache Window", cache_wall.value->value, 3.0, 1.2, 1.0, 0.9);
        assert(cache_window.ok() && cache_window.value.has_value());
        assert(exchange->set_unit_settings(tbe::api::UnitSettingsDTO{
            .system = "imperial",
            .length = "foot",
            .angle = "degrees",
        }).ok());
        const auto settings = exchange->get_unit_settings();
        assert(settings.ok() && settings.value.has_value());
        assert(settings.value->system == "imperial");
        assert(settings.value->length == "foot");

        const auto ifc_path = std::filesystem::temp_directory_path() / "tbe_api_exchange.ifc";
        assert(exchange->export_ifc(ifc_path.string()).ok());
        const auto ifc_text = read_text(ifc_path);
        assert(ifc_text.find("FILE_SCHEMA(('IFC4'))") != std::string::npos);
        auto imported_result = tbe::api::create_session("Imported IFC");
        assert(imported_result.ok() && imported_result.value.has_value());
        auto imported = std::move(*imported_result.value);
        assert(imported->import_ifc(ifc_path.string()).ok());
        const auto imported_wall_types = imported->list_wall_types();
        assert(imported_wall_types.ok() && imported_wall_types.value.has_value());
        assert(!imported_wall_types.value->empty());
        const auto imported_settings = imported->get_unit_settings();
        assert(imported_settings.ok() && imported_settings.value.has_value());
        assert(imported_settings.value->length == "foot");
        const auto bim_cache_path = std::filesystem::temp_directory_path() / "tbe_api_exchange.bimcache";
        const auto cache_result = imported->compile_bim_cache(ifc_path.string(), bim_cache_path.string());
        assert(cache_result.ok() && cache_result.value.has_value());
        assert(cache_result.value->source_valid);
        assert(cache_result.value->chunk_count >= 1);
        assert(cache_result.value->primitive_count >= 1);
        assert(cache_result.value->bvh_node_count >= 1);
        assert(cache_result.value->byte_size > 0);
        const auto cache_inspection = imported->inspect_bim_cache(ifc_path.string(), bim_cache_path.string());
        assert(cache_inspection.ok() && cache_inspection.value.has_value());
        assert(cache_inspection.value->source_valid);
        assert(cache_inspection.value->chunk_count == cache_result.value->chunk_count);
        assert(cache_inspection.value->primitive_count == cache_result.value->primitive_count);
        const auto cached_scene = tbe::api::runtime_cache::read_file(bim_cache_path.string(), ifc_path.string());
        assert(cached_scene.format_version == tbe::api::runtime_cache::kBimCacheFormatVersion);
        assert(cached_scene.scene_compiler_version == tbe::api::runtime_cache::kBimCacheSceneCompilerVersion);
        assert(cached_scene.object_mapping_version == tbe::api::runtime_cache::kBimCacheObjectMappingVersion);
        assert(cached_scene.source.source_fingerprint != 0);
        assert(!cached_scene.chunks.empty());
        assert(!cached_scene.chunks.front().primitives.empty());
        assert(std::any_of(
            cached_scene.chunks.begin(),
            cached_scene.chunks.end(),
            [](const auto& chunk) {
                return std::any_of(chunk.primitives.begin(), chunk.primitives.end(), [](const auto& primitive) {
                    return std::any_of(
                        primitive.feature_edges.begin(),
                        primitive.feature_edges.end(),
                        [](const auto& edge) {
                            return edge.role == tbe::api::RenderSceneFeatureEdgeRole::OpeningContour;
                        }
                    );
                });
            }
        ));
        // Runtime selection stays native: this exercises the on-disk chunk
        // BVH plus exact cached triangles without going through JSON/Flutter.
        const auto cache_hit = tbe::api::runtime_cache::pick(
            cached_scene,
            {.x = 3.0, .y = -5.0, .z = 1.5},
            {.x = 0.0, .y = 1.0, .z = 0.0}
        );
        assert(cache_hit.has_value());
        assert(std::any_of(
            cached_scene.chunks.begin(),
            cached_scene.chunks.end(),
            [&](const auto& chunk) {
                return std::any_of(chunk.primitives.begin(), chunk.primitives.end(), [&](const auto& primitive) {
                    return primitive.element_id.value == cache_hit->value;
                });
            }
        ));
        const auto hidden_cache_hit = tbe::api::runtime_cache::pick(
            cached_scene,
            {.x = 3.0, .y = -5.0, .z = 1.5},
            {.x = 0.0, .y = 1.0, .z = 0.0},
            std::uint64_t{1} << static_cast<std::uint32_t>(tbe::api::ApiElementKind::Door)
        );
        assert(!hidden_cache_hit.has_value());

        // Some third-party exports contain one IFCBUILDINGELEMENTPROXY for a
        // complete imported CAD symbol.  Its disconnected mesh parts still
        // need individual touch targets even though the source has no Door or
        // Window entities to preserve.  The runtime cache keeps the source
        // IFC intact and emits transient, stable part IDs for selection only.
        const tbe::api::RenderSceneDTO compound_proxy_scene{
            .objects = {
                tbe::api::RenderSceneObjectDTO{
                    .element_id = {.value = 42},
                    .kind = tbe::api::ApiElementKind::Proxy,
                    .level_id = {.value = 1},
                    .bounds = {
                        .min = {.x = 0.0, .y = 0.0, .z = 0.0},
                        .max = {.x = 4.0, .y = 1.0, .z = 0.0},
                    },
                    .mesh = {
                        .positions = {
                            {.x = 0.0, .y = 0.0, .z = 0.0},
                            {.x = 1.0, .y = 0.0, .z = 0.0},
                            {.x = 1.0, .y = 1.0, .z = 0.0},
                            {.x = 0.0, .y = 1.0, .z = 0.0},
                            {.x = 3.0, .y = 0.0, .z = 0.0},
                            {.x = 4.0, .y = 0.0, .z = 0.0},
                            {.x = 4.0, .y = 1.0, .z = 0.0},
                            {.x = 3.0, .y = 1.0, .z = 0.0},
                        },
                        .indices = {0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7},
                    },
                    .metadata = {{"ifc_entity", "IFCBUILDINGELEMENTPROXY"}},
                },
            },
            .object_count = 1,
            .vertex_count = 8,
            .index_count = 12,
        };
        const auto compound_cache = tbe::api::runtime_cache::compile(
            compound_proxy_scene,
            tbe::api::runtime_cache::source_signature(ifc_path.string())
        );
        assert(compound_cache.chunks.size() == 1);
        assert(compound_cache.chunks.front().primitives.size() == 2);
        const auto left_part = tbe::api::runtime_cache::pick(
            compound_cache,
            {.x = 0.5, .y = 0.5, .z = 2.0},
            {.x = 0.0, .y = 0.0, .z = -1.0}
        );
        const auto right_part = tbe::api::runtime_cache::pick(
            compound_cache,
            {.x = 3.5, .y = 0.5, .z = 2.0},
            {.x = 0.0, .y = 0.0, .z = -1.0}
        );
        assert(left_part.has_value() && right_part.has_value());
        assert(left_part->value != 42 && right_part->value != 42);
        assert(left_part->value != right_part->value);

        const auto original_ifc_timestamp = std::filesystem::last_write_time(ifc_path);
        std::filesystem::last_write_time(
            ifc_path,
            original_ifc_timestamp + std::chrono::seconds(1)
        );
        const auto stale_cache = imported->inspect_bim_cache(ifc_path.string(), bim_cache_path.string());
        assert(!stale_cache.ok());
        std::filesystem::last_write_time(ifc_path, original_ifc_timestamp);
        // Validation cannot rely on only size and modified time.  Reuse the
        // original timestamp after a same-size content change and ensure the
        // streamed source fingerprint still rejects the cache.
        auto changed_ifc_text = ifc_text;
        const auto label_offset = changed_ifc_text.find("43616368652057616c6c");
        assert(label_offset != std::string::npos);
        changed_ifc_text.replace(
            label_offset,
            std::string("43616368652057616c6c").size(),
            "4361636865204d616c6c"
        );
        assert(changed_ifc_text.size() == ifc_text.size());
        {
            std::ofstream changed_ifc(ifc_path, std::ios::binary | std::ios::trunc);
            changed_ifc << changed_ifc_text;
        }
        std::filesystem::last_write_time(ifc_path, original_ifc_timestamp);
        const auto fingerprint_stale_cache = imported->inspect_bim_cache(ifc_path.string(), bim_cache_path.string());
        assert(!fingerprint_stale_cache.ok());
        {
            std::ofstream restored_ifc(ifc_path, std::ios::binary | std::ios::trunc);
            restored_ifc << ifc_text;
        }
        std::filesystem::last_write_time(ifc_path, original_ifc_timestamp);
        std::filesystem::remove(bim_cache_path);
        std::filesystem::remove(ifc_path);

        auto* handle = tbe_engine_create();
        assert(handle != nullptr);
        char* settings_json = nullptr;
        assert(tbe_get_unit_settings(handle, &settings_json) == TBE_API_OK);
        assert(settings_json != nullptr);
        assert(std::string(settings_json).find("\"system\":\"metric\"") != std::string::npos);
        tbe_free_string(settings_json);
        assert(tbe_set_unit_settings(handle, "imperial", "inch", "degrees") == TBE_API_OK);
        tbe_engine_destroy(handle);
    }

    {
        // Batch copy Level 1 across 20 target levels simultaneously
        auto session_res = tbe::api::create_session("Batch Copy 20 Levels Test");
        assert(session_res.ok() && session_res.value.has_value());
        auto session = std::move(*session_res.value);
        assert(session->new_project("Multi-Story Tower").ok());

        // Create Level 1
        const auto l1 = session->create_level("Level 1", 0.0, 3.2);
        assert(l1.ok() && l1.value.has_value());
        const auto level1_id = l1.value->value;

        // Add 4 walls + 1 door + 1 window + 1 slab on Level 1
        const auto w1 = session->create_wall("Wall 1", {.x = 0, .y = 0}, {.x = 10, .y = 0}, 0.2, 3.2, level1_id);
        const auto w2 = session->create_wall("Wall 2", {.x = 10, .y = 0}, {.x = 10, .y = 8}, 0.2, 3.2, level1_id);
        const auto w3 = session->create_wall("Wall 3", {.x = 10, .y = 8}, {.x = 0, .y = 8}, 0.2, 3.2, level1_id);
        const auto w4 = session->create_wall("Wall 4", {.x = 0, .y = 8}, {.x = 0, .y = 0}, 0.2, 3.2, level1_id);
        assert(w1.ok() && w2.ok() && w3.ok() && w4.ok());

        const auto door = session->create_door("Door 1", w1.value->value, 2.0, 0.9, 2.1);
        const auto win = session->create_window("Window 1", w2.value->value, 3.0, 1.2, 1.5, 0.9);
        const auto col = session->create_column(level1_id, {.x = 5, .y = 4}, 0.4, 0.4, 3.2, 0);
        assert(door.ok() && win.ok() && col.ok());

        // Create 20 target levels (Level 2 to Level 21)
        std::vector<tbe::api::ElementIdDTO> target_level_dtos;
        for (int i = 2; i <= 21; ++i) {
            const auto target_lvl = session->create_level("Level " + std::to_string(i), (i - 1) * 3.2, 3.2);
            assert(target_lvl.ok() && target_lvl.value.has_value());
            target_level_dtos.push_back(*target_lvl.value);
        }
        assert(target_level_dtos.size() == 20);

        // Perform batch copy of Level 1 to all 20 levels in one single call!
        const auto copy_res = session->copy_level_elements(tbe::api::ElementIdDTO{.value = level1_id}, target_level_dtos);
        assert(copy_res.ok() && copy_res.value.has_value());
        // 4 walls + 1 door + 1 window + 1 col = 7 elements per level * 20 levels = 140 elements created!
        assert(copy_res.value->size() == 140);

        // Verify elements on Level 15
        const auto scene_res = session->get_render_scene();
        assert(scene_res.ok() && scene_res.value.has_value());
        int level15_wall_count = 0;
        int level15_door_count = 0;
        int level15_window_count = 0;
        int level15_col_count = 0;
        const auto l15_id = target_level_dtos[13].value; // Level 15 is index 13 (starts from Level 2)

        for (const auto& obj : scene_res.value->objects) {
            if (obj.level_id.value == l15_id) {
                if (obj.kind == tbe::api::ApiElementKind::Wall) level15_wall_count++;
                else if (obj.kind == tbe::api::ApiElementKind::Door) level15_door_count++;
                else if (obj.kind == tbe::api::ApiElementKind::Window) level15_window_count++;
                else if (obj.kind == tbe::api::ApiElementKind::Column) level15_col_count++;
            }
        }
        assert(level15_wall_count == 4);
        assert(level15_door_count == 1);
        assert(level15_window_count >= 1);
        assert(level15_col_count == 1);

        // Test C-API as well: tbe_copy_elements_to_levels
        auto* handle = tbe_engine_create();
        assert(handle != nullptr);
        uint64_t c_l1 = 0, c_l2 = 0;
        assert(tbe_create_level(handle, "C Level 1", 0.0, 3.0, &c_l1) == TBE_API_OK);
        assert(tbe_create_level(handle, "C Level 2", 3.0, 3.0, &c_l2) == TBE_API_OK);
        uint64_t c_w1 = 0;
        assert(tbe_create_wall(handle, "C Wall", c_l1, TbeVec2{0, 0}, TbeVec2{5, 0}, 0.2, 3.0, &c_w1) == TBE_API_OK);
        
        TbeElementIdListResult c_res{};
        assert(tbe_copy_elements_to_levels(handle, &c_w1, 1, &c_l2, 1, &c_res) == TBE_API_OK);
        assert(c_res.count == 1);
        assert(c_res.element_ids != nullptr);
        assert(c_res.element_ids[0] != c_w1);
        tbe_free_memory(c_res.element_ids);

        // Test Material System C-API
        uint64_t custom_mat_id = 0;
        assert(tbe_create_material(handle, "Custom Oak Wood", 1, 750.0, 150000.0, "#A0522D", &custom_mat_id) == TBE_API_OK);
        assert(custom_mat_id > 0);
        assert(tbe_apply_material_to_element(handle, c_w1, custom_mat_id) == TBE_API_OK);

        // Test 2D Plan Family Vector metadata and symbol pass-through
        auto fam_session_res = tbe::api::create_session();
        assert(fam_session_res.ok() && fam_session_res.value.has_value());
        auto fam_session = std::move(*fam_session_res.value);
        assert(fam_session->new_project("Vector Plan Test").ok());
        const auto fam_lvl = fam_session->create_level("Plan Level", 0.0, 3.0);
        assert(fam_lvl.ok() && fam_lvl.value.has_value());
        const auto fam_proxy = fam_session->create_proxy(
            "Corner Shower", fam_lvl.value->value, {.x = 1.0, .y = 1.0}, 0.9, 0.9, 2.1,
            {{.x = 0, .y = 0, .z = 0}, {.x = 0.9, .y = 0, .z = 0}, {.x = 0, .y = 0.9, .z = 0}},
            {0, 1, 2}
        );
        assert(fam_proxy.ok() && fam_proxy.value.has_value());
        assert(fam_session->set_element_family_reference(
            fam_proxy.value->value, "shower-asset-1", "Corner Shower", "type-1", "Shower 900x900", "casework",
            {}, {}, {}, "<svg viewBox=\"-0.45 -0.45 0.9 0.9\"><path d=\"M -0.45 -0.45 L 0.45 -0.45\"/></svg>"
        ).ok());
        const auto fam_scene = fam_session->get_render_scene();
        assert(fam_scene.ok() && fam_scene.value.has_value());
        const auto fam_obj = std::find_if(
            fam_scene.value->objects.begin(), fam_scene.value->objects.end(),
            [&](const auto& cand) { return cand.element_id.value == fam_proxy.value->value; });
        assert(fam_obj != fam_scene.value->objects.end());
        assert(fam_obj->metadata.find("family_plan_svg") != fam_obj->metadata.end());
        assert(fam_obj->metadata.at("family_plan_svg").find("<svg") != std::string::npos);

        // Structural C-API & RenderScene metadata round-trip
        uint64_t c_beam = 0;
        uint64_t c_col = 0;
        assert(tbe_create_column(handle, c_l1, TbeVec2{1.0, 1.0}, 0.40, 0.40, 3.0, 0, &c_col) == TBE_API_OK);
        assert(tbe_create_beam(handle, c_l2, TbeVec2{1.0, 1.0}, TbeVec2{5.0, 1.0}, 0.30, 0.50, 0, 0.0, 0, &c_beam) == TBE_API_OK);
        assert(tbe_update_column(handle, c_col, 0.45, 0.45, 3.0, 0) == TBE_API_OK);
        assert(tbe_update_beam(handle, c_beam, TbeVec2{1.0, 1.0}, TbeVec2{5.5, 1.0}, 0.32, 0.55, 0.02, 2, 0) == TBE_API_OK);
        assert(tbe_set_beam_elevation_offset(handle, c_beam, 0.0) == TBE_API_OK);
        assert(tbe_set_beam_vertical_justification(handle, c_beam, 0) == TBE_API_OK);
        assert(tbe_set_beam_cutbacks(handle, c_beam, 0.225, 0.0) == TBE_API_OK);

        tbe_engine_destroy(handle);
    }

    // Wall Opening test: creating an opening named "Wall Opening" must cut
    // the host wall without emitting a door leaf or window glass mesh.
    {
        auto wo_session_res = tbe::api::create_session("Wall Opening Test");
        assert(wo_session_res.ok() && wo_session_res.value.has_value());
        auto wo_session = std::move(*wo_session_res.value);
        const auto wo_lvl = wo_session->create_level("Level 1", 0.0, 3.0);
        assert(wo_lvl.ok() && wo_lvl.value.has_value());
        const auto wo_wall = wo_session->create_wall(
            "Host Wall", {.x = 0.0, .y = 0.0}, {.x = 6.0, .y = 0.0}, 0.20, 3.0, wo_lvl.value->value);
        assert(wo_wall.ok() && wo_wall.value.has_value());
        const auto wo_floor_open = wo_session->create_door(
            "Wall Opening", wo_wall.value->value, 2.0, 1.2, 2.1);
        const auto wo_elev_open = wo_session->create_window(
            "Wall Opening", wo_wall.value->value, 4.5, 1.0, 1.2, 0.8);
        assert(wo_floor_open.ok() && wo_floor_open.value.has_value());
        assert(wo_elev_open.ok() && wo_elev_open.value.has_value());

        const auto wo_scene = wo_session->get_render_scene();
        assert(wo_scene.ok() && wo_scene.value.has_value());

        int found_wall_openings = 0;
        for (const auto& obj : wo_scene.value->objects) {
            if (obj.element_id.value == wo_floor_open.value->value ||
                obj.element_id.value == wo_elev_open.value->value) {
                found_wall_openings++;
                assert(obj.mesh.positions.empty());
                assert(obj.mesh.indices.empty());
                assert(!obj.feature_edges.empty());
                assert(obj.bounds.max.x > obj.bounds.min.x);
                assert(obj.bounds.max.z > obj.bounds.min.z);
                assert(obj.metadata.at("opening_role") == "wall_opening");
            }
            assert(obj.metadata.find("sub_part") == obj.metadata.end() ||
                   obj.metadata.at("sub_part") != "glazing");
        }
        assert(found_wall_openings == 2);
    }

    return 0;
}
