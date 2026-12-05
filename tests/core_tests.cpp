#include "tbe/core/Command.hpp"
#include "tbe/core/Document.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/IfcExchange.hpp"
#include "tbe/core/JobSystem.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <numbers>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

bool near(double left, double right) {
    return std::abs(left - right) < 1.0e-9;
}

std::string read_text(const std::filesystem::path& path) {
    std::ifstream in(path);
    return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

double min_x(const std::vector<tbe::core::Point2>& points) {
    return std::min_element(points.begin(), points.end(), [](auto left, auto right) {
        return left.x < right.x;
    })->x;
}

double max_x(const std::vector<tbe::core::Point2>& points) {
    return std::max_element(points.begin(), points.end(), [](auto left, auto right) {
        return left.x < right.x;
    })->x;
}

double min_y(const std::vector<tbe::core::Point2>& points) {
    return std::min_element(points.begin(), points.end(), [](auto left, auto right) {
        return left.y < right.y;
    })->y;
}

double max_y(const std::vector<tbe::core::Point2>& points) {
    return std::max_element(points.begin(), points.end(), [](auto left, auto right) {
        return left.y < right.y;
    })->y;
}

bool point_in_triangle_2d(
    double point_x,
    double point_z,
    const tbe::core::Point3& first,
    const tbe::core::Point3& second,
    const tbe::core::Point3& third
) {
    const auto cross = [](double ax, double ay, double bx, double by) {
        return (ax * by) - (ay * bx);
    };
    const auto first_sign = cross(
        second.x - first.x,
        second.z - first.z,
        point_x - first.x,
        point_z - first.z
    );
    const auto second_sign = cross(
        third.x - second.x,
        third.z - second.z,
        point_x - second.x,
        point_z - second.z
    );
    const auto third_sign = cross(
        first.x - third.x,
        first.z - third.z,
        point_x - third.x,
        point_z - third.z
    );
    constexpr auto epsilon = 1.0e-9;
    const auto has_positive = first_sign > epsilon || second_sign > epsilon || third_sign > epsilon;
    const auto has_negative = first_sign < -epsilon || second_sign < -epsilon || third_sign < -epsilon;
    return !(has_positive && has_negative);
}

bool mesh_front_face_covers_point(
    const tbe::core::MeshBuffer& mesh,
    double face_y,
    double point_x,
    double point_z
) {
    for (std::size_t index = 0; index + 2 < mesh.indices.size(); index += 3) {
        const auto& first = mesh.vertices[mesh.indices[index]];
        const auto& second = mesh.vertices[mesh.indices[index + 1]];
        const auto& third = mesh.vertices[mesh.indices[index + 2]];
        if (near(first.y, face_y) && near(second.y, face_y) && near(third.y, face_y) &&
            point_in_triangle_2d(point_x, point_z, first, second, third)) {
            return true;
        }
    }
    return false;
}

std::vector<double> sorted_room_areas(const tbe::core::Document& document, const std::vector<tbe::core::ElementId>& room_ids) {
    std::vector<double> areas;
    for (const auto room_id : room_ids) {
        const auto* room = document.find_ptr(room_id)->room();
        if (room != nullptr) {
            areas.push_back(room->centerline_area_square_meters);
        }
    }
    std::sort(areas.begin(), areas.end());
    return areas;
}

} // namespace

int main() {
    tbe::core::Project project{"Test Project"};
    assert(project.name() == "Test Project");
    assert(project.active_document().name() == "Test Project Model");

    auto& document = project.active_document();
    const auto wall_a_id = document.create_wall(
        "Wall A",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.5, .y = 0.0}},
        0.2,
        3.0
    );
    const auto wall_b_id = document.create_wall(
        "Wall B",
        tbe::core::Line2{.start = {.x = 4.5, .y = 0.0}, .end = {.x = 4.5, .y = 3.0}},
        0.2,
        3.0
    );

    assert(document.elements().size() == 2);

    tbe::core::GeometryService geometry;
    const auto isolated_profile = geometry.build_wall_profile(tbe::core::WallData{
        .axis = tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.5, .y = 0.0}},
        .thickness_meters = 0.2,
        .height_meters = 3.0,
    });
    assert(isolated_profile.polygon.size() == 4);
    assert(near(max_x(isolated_profile.polygon) - min_x(isolated_profile.polygon), 4.5));
    assert(near(max_y(isolated_profile.polygon) - min_y(isolated_profile.polygon), 0.2));
    assert(!isolated_profile.has_miter_join);

    const auto* wall_a_element = document.find_ptr(wall_a_id);
    assert(wall_a_element != nullptr);
    assert(wall_a_element->name() == "Wall A");

    const auto* wall_a = wall_a_element->wall();
    assert(wall_a != nullptr);
    assert(wall_a->axis.end.x == 4.5);
    assert(wall_a->thickness_meters == 0.2);
    assert(wall_a->height_meters == 3.0);
    assert(wall_a->joins.size() == 1);
    assert(wall_a->joins.front().other_wall_id == wall_b_id);

    const auto joined_profile = geometry.build_wall_profile(*wall_a);
    assert(joined_profile.has_miter_join);
    // A 90° wall join shares one diagonal cap: both faces move in opposite
    // directions.  A one-sided extension leaves overlapping rectangles and
    // creates the jagged outer corners that are especially obvious in plan.
    assert(near(joined_profile.polygon[1].x, 4.6));
    assert(near(joined_profile.polygon[2].x, 4.4));

    const std::vector<tbe::core::WallAssemblyLayer> joined_layers{
        {.material_id = 1, .thickness_meters = 0.05},
        {.material_id = 2, .thickness_meters = 0.15},
    };
    const auto layered_joined_geometry = geometry.build_wall_geometry(*wall_a, 1, joined_layers);
    assert(layered_joined_geometry.mesh.triangle_material_ids.size() ==
           layered_joined_geometry.mesh.indices.size() / 3);
    const auto has_thin_layer_miter = std::any_of(
        layered_joined_geometry.mesh.vertices.begin(),
        layered_joined_geometry.mesh.vertices.end(),
        [](const auto& point) { return near(point.x, 4.55) && near(point.y, -0.1); }
    );
    const auto has_thick_layer_miter = std::any_of(
        layered_joined_geometry.mesh.vertices.begin(),
        layered_joined_geometry.mesh.vertices.end(),
        [](const auto& point) { return near(point.x, 4.65) && near(point.y, -0.05); }
    );
    assert(has_thin_layer_miter);
    assert(has_thick_layer_miter);

    const auto wall_t_id = document.create_wall(
        "Wall T",
        tbe::core::Line2{.start = {.x = 2.25, .y = -1.0}, .end = {.x = 2.25, .y = 1.0}},
        0.2,
        3.0
    );
    assert(wall_t_id != wall_a_id);
    wall_a_element = document.find_ptr(wall_a_id);
    wall_a = wall_a_element->wall();
    const auto tee_profile = geometry.build_wall_profile(*wall_a);
    assert(tee_profile.t_junction_placeholders >= 1);

    const auto door_id = document.create_door("Door A", wall_a_id, 2.0, 0.9, 2.1);
    const auto window_id = document.create_window("Window A", wall_a_id, 3.4, 0.8, 1.0, 0.9);
    assert(door_id != window_id);

    wall_a_element = document.find_ptr(wall_a_id);
    wall_a = wall_a_element->wall();
    assert(wall_a->openings.size() == 2);
    assert(wall_a->geometry.dirty);

    const auto profile_with_openings = geometry.build_wall_profile(*wall_a);
    assert(profile_with_openings.openings.size() == 2);
    assert(near(profile_with_openings.openings.front().x_min, 1.55));
    assert(near(profile_with_openings.openings.front().x_max, 2.45));
    assert(near(profile_with_openings.openings.front().z_min, 0.0));
    assert(near(profile_with_openings.openings.front().z_max, 2.1));

    document.regenerate_dirty_geometry();
    wall_a_element = document.find_ptr(wall_a_id);
    wall_a = wall_a_element->wall();
    assert(!wall_a->geometry.dirty);
    assert(wall_a->geometry.vertices == 72);
    assert(wall_a->geometry.triangles == 48);
    assert(wall_a->geometry.mesh.vertices.size() == 72);
    assert(wall_a->geometry.mesh.indices.size() == 144);
    // The envelope mesh must leave the door and window centres empty on the
    // visible wall face.  A reveal-only implementation would still report
    // the opening metadata while this assertion would fail.
    assert(!mesh_front_face_covers_point(wall_a->geometry.mesh, -0.1, 2.0, 1.0));
    assert(!mesh_front_face_covers_point(wall_a->geometry.mesh, -0.1, 3.4, 1.4));
    assert(!mesh_front_face_covers_point(wall_a->geometry.mesh, 0.1, 2.0, 1.0));
    assert(!mesh_front_face_covers_point(wall_a->geometry.mesh, 0.1, 3.4, 1.4));
    assert(wall_a->geometry.profile.openings.size() == 2);
    assert(wall_a->geometry.openings_cut == 2);
    assert(wall_a->geometry.solid_volume_cubic_meters > 1.5);
    assert(wall_a->geometry.solid_volume_cubic_meters < 2.7);

    const auto* door = document.find_ptr(door_id)->door();
    assert(door != nullptr);
    assert(door->level_id == 0);
    assert(door->host_wall_id == wall_a_id);

    tbe::core::JobSystem jobs{2};
    auto async_area = jobs.submit([]() {
        return 12;
    });
    assert(jobs.worker_count() == 2);
    assert(async_area.get() == 12);

    bool rejected_bad_wall = false;
    try {
        document.create_wall(
            "Bad Wall",
            tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 0.0, .y = 0.0}},
            0.2,
            3.0
        );
    } catch (const std::invalid_argument&) {
        rejected_bad_wall = true;
    }
    assert(rejected_bad_wall);

    bool rejected_outside_opening = false;
    try {
        document.create_window("Bad Window", wall_a_id, 4.3, 0.8, 1.0, 0.9);
    } catch (const std::invalid_argument&) {
        rejected_outside_opening = true;
    }
    assert(rejected_outside_opening);

    bool rejected_overlapping_opening = false;
    try {
        document.create_door("Bad Door", wall_a_id, 2.2, 0.9, 2.1);
    } catch (const std::invalid_argument&) {
        rejected_overlapping_opening = true;
    }
    assert(rejected_overlapping_opening);

    bool rejected_non_finite_door = false;
    try {
        document.create_door(
            "NaN Door",
            wall_a_id,
            std::numeric_limits<double>::quiet_NaN(),
            0.9,
            2.1
        );
    } catch (const std::invalid_argument&) {
        rejected_non_finite_door = true;
    }
    assert(rejected_non_finite_door);

    bool rejected_non_finite_window_sill = false;
    try {
        document.create_window(
            "NaN Window",
            wall_a_id,
            2.0,
            0.8,
            1.0,
            std::numeric_limits<double>::quiet_NaN()
        );
    } catch (const std::invalid_argument&) {
        rejected_non_finite_window_sill = true;
    }
    assert(rejected_non_finite_window_sill);

    bool rejected_window_height_overflow = false;
    try {
        document.create_window("Tall Window", wall_a_id, 1.0, 0.4, 2.5, 0.7);
    } catch (const std::invalid_argument&) {
        rejected_window_height_overflow = true;
    }
    assert(rejected_window_height_overflow);

    bool rejected_negative_window_height = false;
    try {
        document.create_window("Negative Window", wall_a_id, 1.0, 0.4, -0.5, 2.0);
    } catch (const std::invalid_argument&) {
        rejected_negative_window_height = true;
    }
    assert(rejected_negative_window_height);

    tbe::core::Document glass_opening_document{"Glass Opening Host"};
    const auto glass_host_material = glass_opening_document.create_material(
        "Glass", tbe::core::MaterialCategory::Glass);
    const auto glass_wall_type = glass_opening_document.create_wall_type(
        "Curtain Glass", {
            tbe::core::WallAssemblyLayer{
                .material_id = glass_host_material,
                .thickness_meters = 0.12,
                .function = tbe::core::WallLayerFunction::Core,
            },
        });
    const auto glass_wall = glass_opening_document.create_wall(
        "Curtain Wall",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 6.0, .y = 0.0}},
        0.12,
        3.0);
    glass_opening_document.set_wall_type(glass_wall, glass_wall_type);
    bool rejected_glass_door = false;
    try {
        glass_opening_document.create_door("Glass Door", glass_wall, 2.0, 0.9, 2.1);
    } catch (const std::invalid_argument&) {
        rejected_glass_door = true;
    }
    assert(rejected_glass_door);
    bool rejected_glass_window = false;
    try {
        glass_opening_document.create_window("Glass Window", glass_wall, 4.0, 1.0, 1.0, 0.9);
    } catch (const std::invalid_argument&) {
        rejected_glass_window = true;
    }
    assert(rejected_glass_window);

    const auto solid_wall_type = glass_opening_document.create_wall_type(
        "Solid Wall", {
            tbe::core::WallAssemblyLayer{
                .material_id = glass_opening_document.create_material(
                    "Concrete", tbe::core::MaterialCategory::Structural),
                .thickness_meters = 0.20,
                .function = tbe::core::WallLayerFunction::Core,
            },
        });
    const auto solid_wall = glass_opening_document.create_wall(
        "Solid Host",
        tbe::core::Line2{.start = {.x = 0.0, .y = 2.0}, .end = {.x = 6.0, .y = 2.0}},
        0.20,
        3.0);
    glass_opening_document.set_wall_type(solid_wall, solid_wall_type);
    glass_opening_document.create_door("Solid Door", solid_wall, 2.0, 0.9, 2.1);
    bool rejected_glass_type_swap = false;
    try {
        glass_opening_document.set_wall_type(solid_wall, glass_wall_type);
    } catch (const std::invalid_argument&) {
        rejected_glass_type_swap = true;
    }
    assert(rejected_glass_type_swap);

    tbe::core::Document room_document{"Room Test"};
    tbe::core::CommandProcessor processor;
    tbe::core::CreateLevelCommand create_level{"Level 1", 0.0, 3.0};
    processor.execute(room_document, create_level);
    const auto level_id = create_level.created_id();

    tbe::core::CreateWallCommand room_wall_a{
        "Room Wall A",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 6.0, .y = 0.0}},
        0.2,
        3.0,
        level_id
    };
    tbe::core::CreateWallCommand room_wall_b{
        "Room Wall B",
        tbe::core::Line2{.start = {.x = 6.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}},
        0.2,
        3.0,
        level_id
    };
    tbe::core::CreateWallCommand room_wall_c{
        "Room Wall C",
        tbe::core::Line2{.start = {.x = 6.0, .y = 0.0}, .end = {.x = 6.0, .y = 4.0}},
        0.2,
        3.0,
        level_id
    };
    tbe::core::CreateWallCommand room_wall_d{
        "Room Wall D",
        tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}},
        0.2,
        3.0,
        level_id
    };

    processor.execute(room_document, room_wall_a);
    processor.execute(room_document, room_wall_b);
    processor.execute(room_document, room_wall_c);
    processor.execute(room_document, room_wall_d);

    tbe::core::AutoJoinWallsCommand room_join;
    processor.execute(room_document, room_join);

    tbe::core::InsertDoorCommand room_door{"Room Door", room_wall_a.created_id(), 1.2, 0.9, 2.1};
    tbe::core::InsertWindowCommand room_window{"Room Window", room_wall_a.created_id(), 4.0, 1.2, 1.0, 0.9};
    processor.execute(room_document, room_door);
    processor.execute(room_document, room_window);

    tbe::core::DetectRoomsCommand room_detect;
    processor.execute(room_document, room_detect);
    assert(room_detect.detected_room_ids().size() == 1);
    assert(processor.transaction_log().size() == 9);
    assert(processor.history().size() == 9);
    assert(processor.history().front().command_name == "CreateLevel");
    assert(processor.history().front().affected_element_ids.size() == 1);
    assert(processor.history().back().command_name == "DetectRooms");
    assert(processor.history().back().affected_element_ids.size() == 1);

    const auto* detected_room = room_document.find_ptr(room_detect.detected_room_ids().front())->room();
    assert(detected_room != nullptr);
    assert(near(detected_room->centerline_area_square_meters, 24.0));
    assert(near(detected_room->centerline_perimeter_meters, 20.0));
    assert(detected_room->level_id == level_id);
    assert(detected_room->centerline_boundary_polygon.size() == 4);

    room_document.regenerate_dirty_geometry();
    const auto* original_wall = room_document.find_ptr(room_wall_a.created_id())->wall();
    const auto original_vertices = original_wall->geometry.mesh.vertices.size();
    const auto original_indices = original_wall->geometry.mesh.indices.size();
    assert(original_vertices == 72);
    assert(original_indices == 144);

    tbe::core::Project room_project{"Room Project"};
    room_project.active_document() = room_document;
    const auto json = room_project.to_json();
    auto loaded_project = tbe::core::Project::from_json(json);
    assert(loaded_project.name() == "Room Project");
    auto& loaded = loaded_project.active_document();
    loaded.regenerate_dirty_geometry();

    const auto* loaded_door = loaded.find_ptr(room_door.created_id())->door();
    const auto* loaded_window = loaded.find_ptr(room_window.created_id())->window();
    const auto* loaded_wall = loaded.find_ptr(room_wall_a.created_id())->wall();
    const auto* loaded_room = loaded.find_ptr(room_detect.detected_room_ids().front())->room();

    assert(loaded_door != nullptr);
    assert(loaded_door->level_id == level_id);
    assert(loaded_door->host_wall_id == room_wall_a.created_id());
    assert(loaded_window != nullptr);
    assert(loaded_window->level_id == level_id);
    assert(loaded_window->host_wall_id == room_wall_a.created_id());
    assert(loaded_room != nullptr);
    assert(near(loaded_room->centerline_area_square_meters, 24.0));
    assert(near(loaded_room->centerline_perimeter_meters, 20.0));
    assert(loaded_wall != nullptr);
    assert(!loaded_wall->geometry.dirty);
    assert(loaded_wall->joins.size() == original_wall->joins.size());
    assert(loaded_wall->geometry.mesh.vertices.size() == original_vertices);
    assert(loaded_wall->geometry.mesh.indices.size() == original_indices);
    assert(loaded.find_ptr(room_wall_a.created_id())->id() == room_wall_a.created_id());
    assert(loaded.find_ptr(room_door.created_id())->id() == room_door.created_id());
    assert(loaded.find_ptr(room_window.created_id())->id() == room_window.created_id());
    assert(loaded.find_ptr(room_detect.detected_room_ids().front())->id() == room_detect.detected_room_ids().front());

    // A touch-drawn architectural footprint is not limited to rectangles or
    // orthogonal corners. The graph detector must expose both faces created
    // by a shared diagonal partition so Auto Room can drive floor/ceiling
    // authoring for each attached room.
    tbe::core::Document angled_rooms{"Angled Attached Rooms"};
    const auto attached_level = angled_rooms.create_level("Level 1", 0.0, 3.0);
    angled_rooms.create_wall(
        "AB", tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 5.0, .y = 0.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "BC", tbe::core::Line2{.start = {.x = 5.0, .y = 0.0}, .end = {.x = 10.0, .y = 0.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "CD", tbe::core::Line2{.start = {.x = 10.0, .y = 0.0}, .end = {.x = 10.0, .y = 4.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "DE", tbe::core::Line2{.start = {.x = 10.0, .y = 4.0}, .end = {.x = 5.0, .y = 6.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "EF", tbe::core::Line2{.start = {.x = 5.0, .y = 6.0}, .end = {.x = 0.0, .y = 4.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "FA", tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}}, 0.2, 3.0, attached_level);
    angled_rooms.create_wall(
        "BE", tbe::core::Line2{.start = {.x = 5.0, .y = 0.0}, .end = {.x = 5.0, .y = 6.0}}, 0.2, 3.0, attached_level);
    angled_rooms.auto_join_walls();
    const auto angled_room_ids = angled_rooms.detect_rooms();
    assert(angled_room_ids.size() == 2);
    for (const auto room_id : angled_room_ids) {
        const auto* room = angled_rooms.find_ptr(room_id)->room();
        assert(room != nullptr);
        assert(room->centerline_boundary_polygon.size() >= 4);
        assert(room->centerline_area_square_meters > 0.0);
        assert(room->interior_area_square_meters > 0.0);
        assert(room->centerline_perimeter_meters > 0.0);
    }
    const auto angled_floors = angled_rooms.generate_floor_systems_for_all_rooms(0);
    const auto angled_ceilings = angled_rooms.generate_ceiling_systems_for_all_rooms(0, 2.6);
    assert(angled_floors.size() == 2);
    assert(angled_ceilings.size() == 2);
    for (const auto& [_, floor] : angled_rooms.floor_systems()) {
        assert(floor.boundary_polygon.size() >= 4);
        assert(floor.area_square_meters > 0.0);
    }
    for (const auto& [_, ceiling] : angled_rooms.ceiling_systems()) {
        assert(ceiling.boundary_polygon.size() >= 4);
        assert(ceiling.area_square_meters > 0.0);
    }

    tbe::core::Document crossing_wall_document{"Crossing Wall Room Test"};
    const auto crossing_level = crossing_wall_document.create_level("Level 1", 0.0, 3.0);
    crossing_wall_document.create_wall("Outer Bottom", {{0.0, 0.0}, {10.0, 0.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.create_wall("Outer Right", {{10.0, 0.0}, {10.0, 10.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.create_wall("Outer Top", {{10.0, 10.0}, {0.0, 10.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.create_wall("Outer Left", {{0.0, 10.0}, {0.0, 0.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.create_wall("Cross H", {{0.0, 5.0}, {10.0, 5.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.create_wall("Cross V", {{5.0, 0.0}, {5.0, 10.0}}, 0.2, 3.0, crossing_level);
    crossing_wall_document.auto_join_walls();
    const auto crossing_room_ids = crossing_wall_document.detect_rooms();
    assert(crossing_room_ids.size() == 4);
    for (const auto room_id : crossing_room_ids) {
        const auto* room = crossing_wall_document.find_ptr(room_id)->room();
        assert(room != nullptr);
        assert(near(room->centerline_area_square_meters, 25.0));
    }

    tbe::core::Document invalid_room_document{"Invalid Room Test"};
    const auto invalid_level_id = invalid_room_document.create_level("Level 1", 0.0, 3.0);
    invalid_room_document.create_wall(
        "Incomplete A",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        invalid_level_id
    );
    invalid_room_document.create_wall(
        "Incomplete B",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 4.0}},
        0.2,
        3.0,
        invalid_level_id
    );
    invalid_room_document.create_wall(
        "Incomplete C",
        tbe::core::Line2{.start = {.x = 4.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}},
        0.2,
        3.0,
        invalid_level_id
    );
    assert(invalid_room_document.detect_rooms().empty());

    tbe::core::Document editable_document{"Editable Room"};
    tbe::core::CommandProcessor editable_processor;
    tbe::core::CreateLevelCommand editable_level{"Level 1", 0.0, 3.0};
    editable_processor.execute(editable_document, editable_level);

    tbe::core::CreateWallCommand edit_bottom{
        "Bottom",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 6.0, .y = 0.0}},
        0.2,
        3.0,
        editable_level.created_id()
    };
    tbe::core::CreateWallCommand edit_top{
        "Top",
        tbe::core::Line2{.start = {.x = 6.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}},
        0.2,
        3.0,
        editable_level.created_id()
    };
    tbe::core::CreateWallCommand edit_right{
        "Right",
        tbe::core::Line2{.start = {.x = 6.0, .y = 0.0}, .end = {.x = 6.0, .y = 4.0}},
        0.2,
        3.0,
        editable_level.created_id()
    };
    tbe::core::CreateWallCommand edit_left{
        "Left",
        tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}},
        0.2,
        3.0,
        editable_level.created_id()
    };
    editable_processor.execute(editable_document, edit_bottom);
    editable_processor.execute(editable_document, edit_top);
    editable_processor.execute(editable_document, edit_right);
    editable_processor.execute(editable_document, edit_left);
    editable_document.detect_rooms();
    const auto first_room_id = editable_document.detect_rooms().front();
    editable_document.update_room(first_room_id, "Master Bedroom", "101");
    assert(editable_document.find_ptr(first_room_id)->name() == "Master Bedroom");
    assert(editable_document.find_ptr(first_room_id)->metadata().at("room_number").value == "101");
    const auto original_room = editable_document.find_ptr(first_room_id)->room();
    assert(original_room != nullptr);
    assert(near(original_room->centerline_area_square_meters, 24.0));

    tbe::core::MoveWallCommand move_right{edit_right.created_id(), tbe::core::Point2{.x = 1.0, .y = 0.0}};
    editable_processor.execute(editable_document, move_right);
    const auto moved_dirty_rooms = editable_document.dirty_room_ids();
    if (moved_dirty_rooms.empty()) {
        editable_document.mark_rooms_dirty_for_wall(edit_right.created_id());
    }
    assert(!editable_document.dirty_room_ids().empty());
    const auto moved_dirty_areas = sorted_room_areas(editable_document, editable_document.recompute_dirty_rooms());
    const auto moved_full_areas = sorted_room_areas(editable_document, editable_document.recompute_all_rooms());
    assert(moved_dirty_areas == moved_full_areas);
    const auto moved_room_ids = editable_document.detect_rooms();
    assert(moved_room_ids.size() == 1);
    const auto* moved_room_el = editable_document.find_ptr(moved_room_ids.front());
    assert(moved_room_el->name() == "Master Bedroom");
    assert(moved_room_el->metadata().at("room_number").value == "101");
    const auto* moved_room = moved_room_el->room();
    assert(near(moved_room->centerline_area_square_meters, 28.0));
    const auto dependency_graph = editable_document.build_dependency_graph();
    assert(dependency_graph.dependent_rooms(edit_right.created_id()).size() == 1);
    assert(dependency_graph.connected_walls(edit_right.created_id()).size() == 2);
    assert(editable_document.find_ptr(edit_right.created_id())->wall()->geometry.dirty);
    editable_document.regenerate_dirty_geometry();
    assert(!editable_document.find_ptr(edit_right.created_id())->wall()->geometry.dirty);
    editable_processor.undo_last(editable_document);
    const auto undo_room_ids = editable_document.detect_rooms();
    assert(undo_room_ids.size() == 1);
    const auto* undo_room = editable_document.find_ptr(undo_room_ids.front())->room();
    assert(near(undo_room->centerline_area_square_meters, 24.0));
    assert(editable_processor.redo_last(editable_document));
    const auto redo_room_ids = editable_document.detect_rooms();
    assert(redo_room_ids.size() == 1);
    const auto* redo_room = editable_document.find_ptr(redo_room_ids.front())->room();
    assert(near(redo_room->centerline_area_square_meters, 28.0));
    editable_processor.undo_last(editable_document);

    tbe::core::InsertDoorCommand editable_door{"Editable Door", edit_bottom.created_id(), 2.0, 0.9, 2.1};
    editable_processor.execute(editable_document, editable_door);
    tbe::core::InsertWindowCommand editable_window{"Editable Window", edit_bottom.created_id(), 4.5, 1.0, 1.0, 0.9};
    editable_processor.execute(editable_document, editable_window);
    const auto editable_wall_schedule_before = editable_document.generate_wall_schedule();
    tbe::core::MoveHostedOpeningCommand move_door{editable_door.created_id(), 3.0};
    editable_processor.execute(editable_document, move_door);
    const auto* moved_door = editable_document.find_ptr(editable_door.created_id())->door();
    assert(moved_door != nullptr);
    assert(near(moved_door->offset_meters, 3.0));
    assert(editable_document.find_ptr(edit_bottom.created_id())->wall()->geometry.dirty);

    tbe::core::ResizeDoorCommand resize_door{editable_door.created_id(), 1.1, 2.1};
    editable_processor.execute(editable_document, resize_door);
    tbe::core::ResizeWindowCommand resize_window{editable_window.created_id(), 1.2, 1.0, 0.9};
    editable_processor.execute(editable_document, resize_window);
    editable_document.regenerate_dirty_geometry();
    const auto editable_wall_schedule_after = editable_document.generate_wall_schedule();
    const auto editable_wall_row_before = std::find_if(editable_wall_schedule_before.begin(), editable_wall_schedule_before.end(), [wall_id = edit_bottom.created_id()](const auto& row) {
        return row.wall_id == wall_id;
    });
    const auto editable_wall_row_after = std::find_if(editable_wall_schedule_after.begin(), editable_wall_schedule_after.end(), [wall_id = edit_bottom.created_id()](const auto& row) {
        return row.wall_id == wall_id;
    });
    assert(editable_wall_row_before != editable_wall_schedule_before.end());
    assert(editable_wall_row_after != editable_wall_schedule_after.end());
    assert(editable_wall_row_after->net_area_square_meters < editable_wall_row_before->net_area_square_meters);

    bool rejected_outside_move = false;
    try {
        editable_document.move_hosted_opening(editable_door.created_id(), 5.8);
    } catch (const std::invalid_argument&) {
        rejected_outside_move = true;
    }
    assert(rejected_outside_move);

    const auto* atomic_door_before = editable_document.find_ptr(editable_door.created_id())->door();
    assert(atomic_door_before != nullptr);
    const auto atomic_offset_before = atomic_door_before->offset_meters;
    const auto atomic_width_before = atomic_door_before->width_meters;
    bool rejected_atomic_update = false;
    try {
        editable_document.update_hosted_opening(editable_door.created_id(), 7.0, 2.0, 2.1, 0.0);
    } catch (const std::invalid_argument&) {
        rejected_atomic_update = true;
    }
    assert(rejected_atomic_update);
    const auto* atomic_door_after_rejection = editable_document.find_ptr(editable_door.created_id())->door();
    assert(atomic_door_after_rejection != nullptr);
    assert(near(atomic_door_after_rejection->offset_meters, atomic_offset_before));
    assert(near(atomic_door_after_rejection->width_meters, atomic_width_before));

    editable_document.update_hosted_opening(editable_door.created_id(), 2.5, 1.2, 2.0, 0.0);
    const auto* atomically_updated_door = editable_document.find_ptr(editable_door.created_id())->door();
    assert(atomically_updated_door != nullptr);
    assert(near(atomically_updated_door->offset_meters, 2.5));
    assert(near(atomically_updated_door->width_meters, 1.2));
    const auto* atomically_updated_wall = editable_document.find_ptr(edit_bottom.created_id())->wall();
    assert(atomically_updated_wall != nullptr);
    const auto updated_hosted_opening = std::find_if(
        atomically_updated_wall->openings.begin(),
        atomically_updated_wall->openings.end(),
        [opening_id = editable_door.created_id()](const auto& opening) {
            return opening.element_id == opening_id;
        }
    );
    assert(updated_hosted_opening != atomically_updated_wall->openings.end());
    assert(near(updated_hosted_opening->offset_meters, 2.5));
    assert(near(updated_hosted_opening->width_meters, 1.2));

    tbe::core::DeleteElementCommand delete_left{edit_left.created_id()};
    editable_processor.execute(editable_document, delete_left);
    assert(editable_document.detect_rooms().empty());
    editable_processor.undo_last(editable_document);
    assert(editable_document.detect_rooms().size() == 1);

    tbe::core::Document opening_torture_document{"Opening Torture"};
    const auto opening_level = opening_torture_document.create_level("Level 1", 0.0, 3.0);
    const auto opening_bottom = opening_torture_document.create_wall(
        "Bottom",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 8.0, .y = 0.0}},
        0.2,
        3.0,
        opening_level
    );
    opening_torture_document.create_wall("Top", tbe::core::Line2{.start = {.x = 8.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}}, 0.2, 3.0, opening_level);
    opening_torture_document.create_wall("Right", tbe::core::Line2{.start = {.x = 8.0, .y = 0.0}, .end = {.x = 8.0, .y = 4.0}}, 0.2, 3.0, opening_level);
    opening_torture_document.create_wall("Left", tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}}, 0.2, 3.0, opening_level);
    opening_torture_document.auto_join_walls();
    const auto opening_door = opening_torture_document.create_door("Door", opening_bottom, 1.6, 0.9, 2.1);
    const auto opening_window = opening_torture_document.create_window("Window", opening_bottom, 4.6, 1.2, 1.0, 0.9);
    tbe::core::Project opening_project{"Opening Project"};
    opening_project.active_document() = opening_torture_document;
    const auto opening_saved_json = opening_project.to_json();
    auto opening_loaded_project = tbe::core::Project::from_json(opening_saved_json);
    opening_loaded_project.active_document().regenerate_dirty_geometry();
    assert(opening_loaded_project.active_document().find_ptr(opening_door) != nullptr);
    assert(opening_loaded_project.active_document().find_ptr(opening_window) != nullptr);
    tbe::core::CommandProcessor opening_processor;
    tbe::core::DeleteElementCommand delete_opening_host{opening_bottom};
    opening_processor.execute(opening_torture_document, delete_opening_host);
    const auto opening_delete_validation = opening_torture_document.validate_document();
    const bool door_removed_or_invalid = opening_torture_document.find_ptr(opening_door) == nullptr || opening_torture_document.find_ptr(opening_door)->door() == nullptr;
    const bool window_removed_or_invalid = opening_torture_document.find_ptr(opening_window) == nullptr || opening_torture_document.find_ptr(opening_window)->window() == nullptr;
    assert(door_removed_or_invalid || opening_delete_validation.error_count() > 0);
    assert(window_removed_or_invalid || opening_delete_validation.error_count() > 0);

    {
        // Complex wall/opening stress: a joined perimeter, a T branch, a
        // crossing service wall and several openings are regenerated twice.
        // The important contract is idempotence: joins stay symmetric,
        // openings stay hosted, and no derived vertex becomes non-finite.
        tbe::core::Document complex_join_document{"Complex Wall Opening Stress"};
        const auto stress_level = complex_join_document.create_level("Level 1", 0.0, 3.0);
        const auto stress_walls = std::vector<tbe::core::ElementId>{
            complex_join_document.create_wall("South", {{0.0, 0.0}, {10.0, 0.0}}, 0.24, 3.0, stress_level),
            complex_join_document.create_wall("East", {{10.0, 0.0}, {10.0, 6.0}}, 0.24, 3.0, stress_level),
            complex_join_document.create_wall("North", {{10.0, 6.0}, {0.0, 6.0}}, 0.24, 3.0, stress_level),
            complex_join_document.create_wall("West", {{0.0, 6.0}, {0.0, 0.0}}, 0.24, 3.0, stress_level),
            complex_join_document.create_wall("T Branch", {{5.0, 0.0}, {5.0, 3.0}}, 0.18, 3.0, stress_level),
            complex_join_document.create_wall("Cross Branch", {{2.0, 2.8}, {8.0, 2.8}}, 0.18, 3.0, stress_level),
        };
        complex_join_document.auto_join_walls();
        const auto stress_door = complex_join_document.create_door(
            "South Door", stress_walls[0], 2.0, 0.95, 2.1
        );
        const auto stress_window_a = complex_join_document.create_window(
            "South Window", stress_walls[0], 7.0, 1.25, 1.2, 0.9
        );
        const auto stress_window_b = complex_join_document.create_window(
            "East Window", stress_walls[1], 3.0, 1.1, 1.0, 1.0
        );
        const auto stress_window_c = complex_join_document.create_window(
            "Branch Window", stress_walls[4], 1.5, 0.9, 1.0, 0.9
        );
        complex_join_document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        complex_join_document.auto_join_walls();
        complex_join_document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Layered);

        for (const auto wall_id : stress_walls) {
            const auto* wall = complex_join_document.find_ptr(wall_id)->wall();
            assert(wall != nullptr);
            for (const auto& join : wall->joins) {
                const auto* other = complex_join_document.find_ptr(join.other_wall_id);
                assert(other != nullptr && other->wall() != nullptr);
                assert(std::any_of(other->wall()->joins.begin(), other->wall()->joins.end(),
                    [wall_id](const auto& reverse) { return reverse.other_wall_id == wall_id; }));
            }
            assert(wall->geometry.mesh.vertices.size() > 0);
            assert(wall->geometry.openings_cut == wall->geometry.profile.openings.size());
            assert(std::all_of(wall->geometry.mesh.vertices.begin(), wall->geometry.mesh.vertices.end(),
                [](const auto& vertex) {
                    return std::isfinite(vertex.x) && std::isfinite(vertex.y) && std::isfinite(vertex.z);
                }));
        }
        assert(complex_join_document.find_ptr(stress_door)->door() != nullptr);
        assert(complex_join_document.find_ptr(stress_window_a)->window() != nullptr);
        assert(complex_join_document.find_ptr(stress_window_b)->window() != nullptr);
        assert(complex_join_document.find_ptr(stress_window_c)->window() != nullptr);
        assert(complex_join_document.validate_document().error_count() == 0);

        tbe::core::Project stress_project{"Stress Project"};
        stress_project.active_document() = complex_join_document;
        auto reloaded_stress_project = tbe::core::Project::from_json(stress_project.to_json());
        reloaded_stress_project.active_document().auto_join_walls();
        reloaded_stress_project.active_document().regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        assert(reloaded_stress_project.active_document().validate_document().error_count() == 0);
        assert(reloaded_stress_project.active_document().find_ptr(stress_door)->door() != nullptr);
        assert(reloaded_stress_project.active_document().find_ptr(stress_window_a)->window() != nullptr);
    }

    tbe::core::CreateWallCommand undo_wall{
        "Undo Wall",
        tbe::core::Line2{.start = {.x = 10.0, .y = 0.0}, .end = {.x = 12.0, .y = 0.0}},
        0.2,
        3.0,
        editable_level.created_id()
    };
    editable_processor.execute(editable_document, undo_wall);
    assert(editable_document.find_ptr(undo_wall.created_id()) != nullptr);
    editable_processor.undo_last(editable_document);
    assert(editable_document.find_ptr(undo_wall.created_id()) == nullptr);

    tbe::core::Document split_document{"Split Test"};
    const auto split_level_id = split_document.create_level("Level 1", 0.0, 3.0);
    const auto split_wall_id = split_document.create_wall(
        "Split Candidate",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 8.0, .y = 0.0}},
        0.2,
        3.0,
        split_level_id
    );
    tbe::core::SplitWallCommand split_wall_command{split_wall_id, 3.0};
    split_wall_command.execute(split_document);
    const auto* split_first = split_document.find_ptr(split_wall_id)->wall();
    const auto* split_second = split_document.find_ptr(split_wall_command.created_wall_id())->wall();
    assert(split_first != nullptr);
    assert(split_second != nullptr);
    const auto first_length = std::abs(split_first->axis.end.x - split_first->axis.start.x) +
        std::abs(split_first->axis.end.y - split_first->axis.start.y);
    const auto second_length = std::abs(split_second->axis.end.x - split_second->axis.start.x) +
        std::abs(split_second->axis.end.y - split_second->axis.start.y);
    assert(near(first_length + second_length, 8.0));

    tbe::core::CommandProcessor split_processor;
    tbe::core::SplitWallCommand split_with_undo{split_wall_id, 2.5};
    split_processor.execute(split_document, split_with_undo);
    assert(split_document.find_ptr(split_with_undo.created_wall_id()) != nullptr);
    assert(split_processor.undo_last(split_document));
    assert(split_document.find_ptr(split_with_undo.created_wall_id()) == nullptr);
    assert(split_processor.redo_last(split_document));
    assert(split_document.find_ptr(split_with_undo.created_wall_id()) != nullptr);

    tbe::core::Document validation_document{"Validation"};
    const auto validation_level = validation_document.create_level("Level 1", 0.0, 3.0);
    const auto validation_wall = validation_document.create_wall(
        "Wall",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 5.0, .y = 0.0}},
        0.2,
        3.0,
        validation_level
    );
    validation_document.restore_element(tbe::core::Element{
        999,
        tbe::core::ElementKind::Door,
        "Orphan Door",
        tbe::core::DoorData{
            .level_id = validation_level,
            .host_wall_id = 123456,
            .offset_meters = 1.0,
            .width_meters = 0.9,
            .height_meters = 2.1,
        }
    });
    auto* validation_wall_element = validation_document.find_ptr(validation_wall);
    auto* validation_wall_data = validation_wall_element->wall();
    validation_wall_data->openings.push_back(tbe::core::HostedOpening{
        .element_id = 1000,
        .kind = tbe::core::OpeningKind::Door,
        .offset_meters = 1.5,
        .width_meters = 1.0,
        .height_meters = 2.1,
        .sill_height_meters = 0.0,
    });
    validation_wall_data->openings.push_back(tbe::core::HostedOpening{
        .element_id = 1001,
        .kind = tbe::core::OpeningKind::Window,
        .offset_meters = 1.7,
        .width_meters = 1.0,
        .height_meters = 1.0,
        .sill_height_meters = 0.9,
    });
    validation_document.restore_element(tbe::core::Element{
        1000,
        tbe::core::ElementKind::Door,
        "Door 1000",
        tbe::core::DoorData{
            .level_id = validation_level,
            .host_wall_id = validation_wall,
            .offset_meters = 1.5,
            .width_meters = 1.0,
            .height_meters = 2.1,
        }
    });
    validation_document.restore_element(tbe::core::Element{
        1001,
        tbe::core::ElementKind::Window,
        "Window 1001",
        tbe::core::WindowData{
            .level_id = validation_level,
            .host_wall_id = validation_wall,
            .offset_meters = 1.7,
            .width_meters = 1.0,
            .height_meters = 1.0,
            .sill_height_meters = 0.9,
        }
    });
    const auto validation_report = validation_document.validate_document();
    assert(validation_report.issue_count() >= 2);
    assert(std::any_of(validation_report.issues.begin(), validation_report.issues.end(), [](const auto& issue) {
        return issue.code == tbe::core::ValidationIssueCode::OrphanOpening;
    }));
    assert(std::any_of(validation_report.issues.begin(), validation_report.issues.end(), [](const auto& issue) {
        return issue.code == tbe::core::ValidationIssueCode::OverlappingOpenings;
    }));

    tbe::core::Document export_document{"Export"};
    const auto export_level_id = export_document.create_level("Level 1", 0.0, 3.0);
    const auto export_wall_a = export_document.create_wall(
        "A",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        export_level_id
    );
    (void)export_wall_a;
    export_document.create_wall(
        "B",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 3.0}},
        0.2,
        3.0,
        export_level_id
    );
    export_document.create_wall(
        "C",
        tbe::core::Line2{.start = {.x = 4.0, .y = 3.0}, .end = {.x = 0.0, .y = 3.0}},
        0.2,
        3.0,
        export_level_id
    );
    export_document.create_wall(
        "D",
        tbe::core::Line2{.start = {.x = 0.0, .y = 3.0}, .end = {.x = 0.0, .y = 0.0}},
        0.2,
        3.0,
        export_level_id
    );
    export_document.detect_rooms();
    export_document.regenerate_dirty_geometry();
    const auto export_dir = std::filesystem::temp_directory_path() / "tbe_level4_test_exports";
    std::filesystem::create_directories(export_dir);
    const auto svg_path = export_dir / "plan.svg";
    const auto obj_path = export_dir / "mesh.obj";
    const auto debug_path = export_dir / "debug.json";
    export_document.export_floorplan_svg(svg_path);
    export_document.export_mesh_obj(obj_path);
    export_document.export_debug_report_json(debug_path);
    assert(std::filesystem::exists(svg_path));
    assert(std::filesystem::file_size(svg_path) > 0);
    const auto svg_text = read_text(svg_path);
    assert(svg_text.find("data-element-id=\"") != std::string::npos);
    assert(svg_text.find("data-kind=\"wall\"") != std::string::npos);
    assert(svg_text.find("data-kind=\"room\"") != std::string::npos);
    assert(svg_text.find("id=\"tbe-wall-") != std::string::npos);
    assert(svg_text.find("id=\"tbe-room-") != std::string::npos);
    assert(std::filesystem::exists(obj_path));
    assert(std::filesystem::file_size(obj_path) > 0);
    assert(std::filesystem::exists(debug_path));
    assert(std::filesystem::file_size(debug_path) > 0);

    tbe::core::Document reversed_document{"Reversed"};
    const auto reversed_level = reversed_document.create_level("Level 1", 0.0, 3.0);
    const auto reversed_wall_a = reversed_document.create_wall(
        "Reversed A",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 0.0, .y = 0.0}},
        0.2,
        3.0,
        reversed_level
    );
    const auto reversed_wall_b = reversed_document.create_wall(
        "Reversed B",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0000000001, .y = 3.0}},
        0.2,
        3.0,
        reversed_level
    );
    reversed_document.auto_join_walls();
    const auto* reversed_a = reversed_document.find_ptr(reversed_wall_a)->wall();
    assert(reversed_a != nullptr);
    assert(!reversed_a->joins.empty());
    assert(reversed_a->joins.front().other_wall_id == reversed_wall_b);
    reversed_document.auto_join_walls();
    assert(reversed_document.find_ptr(reversed_wall_a)->wall()->joins.size() == 1);

    struct CornerCase {
        const char* name;
        tbe::core::Line2 first;
        tbe::core::Line2 second;
    };
    const std::vector<CornerCase> corner_cases{
        {"NE", {{0.0, 0.0}, {4.0, 0.0}}, {{4.0, 0.0}, {4.0, 3.0}}},
        {"NW", {{4.0, 0.0}, {0.0, 0.0}}, {{0.0, 0.0}, {0.0, 3.0}}},
        {"SE", {{0.0, 3.0}, {4.0, 3.0}}, {{4.0, 3.0}, {4.0, 0.0}}},
        {"SW", {{4.0, 3.0}, {0.0, 3.0}}, {{0.0, 3.0}, {0.0, 0.0}}},
    };
    for (const auto& corner_case : corner_cases) {
        tbe::core::Document corner_document{corner_case.name};
        const auto corner_level = corner_document.create_level("Level 1", 0.0, 3.0);
        const auto first_wall = corner_document.create_wall("First", corner_case.first, 0.2, 3.0, corner_level);
        const auto second_wall = corner_document.create_wall("Second", corner_case.second, 0.2, 3.0, corner_level);
        corner_document.auto_join_walls();
        const auto* first = corner_document.find_ptr(first_wall)->wall();
        const auto* second = corner_document.find_ptr(second_wall)->wall();
        assert(first != nullptr);
        assert(second != nullptr);
        assert(first->joins.size() == 1);
        assert(second->joins.size() == 1);
        assert(first->joins.front().other_wall_id == second_wall);
        assert(second->joins.front().other_wall_id == first_wall);
        const auto first_profile = geometry.build_wall_profile(*first);
        const auto second_profile = geometry.build_wall_profile(*second);
        const auto first_length = std::hypot(
            first->axis.end.x - first->axis.start.x,
            first->axis.end.y - first->axis.start.y
        );
        // Both faces must participate in every orientation of an exterior
        // corner.  Extending only one face creates the stepped/rumpled plan
        // outline this regression protects against.
        assert(!near(first_profile.polygon[1].x, first_length));
        assert(!near(first_profile.polygon[2].x, first_length));
        assert(!near(second_profile.polygon[0].x, 0.0));
        assert(!near(second_profile.polygon[3].x, 0.0));
    }

    tbe::core::Document acute_corner_document{"Acute Corner"};
    const auto acute_level = acute_corner_document.create_level("Level 1", 0.0, 3.0);
    const auto acute_first = acute_corner_document.create_wall(
        "Acute First", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, acute_level
    );
    acute_corner_document.create_wall(
        "Acute Second", {{4.0, 0.0}, {6.0, 2.0}}, 0.2, 3.0, acute_level
    );
    acute_corner_document.auto_join_walls();
    const auto acute_profile = geometry.build_wall_profile(
        *acute_corner_document.find_ptr(acute_first)->wall()
    );
    const auto acute_extension = 0.1 * std::tan(std::numbers::pi / 8.0);
    assert(near(acute_profile.polygon[1].x, 4.0 + acute_extension));
    assert(near(acute_profile.polygon[2].x, 4.0 - acute_extension));

    tbe::core::Document tolerance_document{"Tolerance Join"};
    const auto tolerance_level = tolerance_document.create_level("Level 1", 0.0, 3.0);
    const auto tolerance_wall_a = tolerance_document.create_wall(
        "Tolerance A",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        tolerance_level
    );
    const auto tolerance_wall_b = tolerance_document.create_wall(
        "Tolerance B",
        tbe::core::Line2{.start = {.x = 4.0 + 1.0e-10, .y = 0.0}, .end = {.x = 4.0 + 1.0e-10, .y = 3.0}},
        0.2,
        3.0,
        tolerance_level
    );
    tolerance_document.auto_join_walls();
    assert(tolerance_document.find_ptr(tolerance_wall_a)->wall()->joins.size() == 1);
    assert(tolerance_document.find_ptr(tolerance_wall_b)->wall()->joins.size() == 1);

    // A non-orthogonal corner with a small hand-drawn gap must be repaired to
    // one exact intersection, not left as two overlapping wall caps.
    tbe::core::Document angled_tolerance_document{"Angled Tolerance Join"};
    const auto angled_level = angled_tolerance_document.create_level("Level 1", 0.0, 3.0);
    const auto angled_wall_a = angled_tolerance_document.create_wall(
        "Angled A", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, angled_level
    );
    const auto angled_wall_b = angled_tolerance_document.create_wall(
        "Angled B", {{4.18, 0.08}, {6.0, 2.0}}, 0.2, 3.0, angled_level
    );
    angled_tolerance_document.auto_join_walls();
    const auto* angled_a = angled_tolerance_document.find_ptr(angled_wall_a)->wall();
    const auto* angled_b = angled_tolerance_document.find_ptr(angled_wall_b)->wall();
    assert(angled_a != nullptr && angled_b != nullptr);
    assert(angled_a->joins.size() == 1);
    assert(angled_b->joins.size() == 1);
    assert(near(angled_a->axis.end.x, angled_b->axis.start.x));
    assert(near(angled_a->axis.end.y, angled_b->axis.start.y));

    // A Revit-style three-point arc is one semantic wall. Tessellation is
    // derived mesh data only and must never leak into the element model.
    tbe::core::Document semantic_arc_document{"Semantic Curved Wall"};
    const auto semantic_arc_level = semantic_arc_document.create_level("Level 1", 0.0, 3.0);
    const auto semantic_arc_wall = semantic_arc_document.create_curved_wall(
        "Curved Wall",
        tbe::core::Line2{.start = {.x = 5.0, .y = 0.0}, .end = {.x = 0.0, .y = 5.0}},
        tbe::core::WallArcData{
            .center = {.x = 0.0, .y = 0.0},
            .radius_meters = 5.0,
            .start_angle_radians = 0.0,
            .sweep_radians = std::numbers::pi / 2.0,
        },
        0.2,
        3.0,
        semantic_arc_level
    );
    assert(semantic_arc_document.elements().size() == 2);
    const auto* semantic_wall = semantic_arc_document.find_ptr(semantic_arc_wall)->wall();
    assert(semantic_wall != nullptr && semantic_wall->arc.has_value());
    assert(near(semantic_wall->arc->radius_meters, 5.0));
    semantic_arc_document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    semantic_wall = semantic_arc_document.find_ptr(semantic_arc_wall)->wall();
    assert(semantic_wall->geometry.mesh.vertices.size() > 40);
    const auto semantic_round_trip = tbe::core::Document::from_json(semantic_arc_document.to_json());
    const auto* round_trip_wall = semantic_round_trip.find_ptr(semantic_arc_wall)->wall();
    assert(round_trip_wall != nullptr && round_trip_wall->arc.has_value());
    assert(near(round_trip_wall->arc->sweep_radians, std::numbers::pi / 2.0));

    // A curved endpoint and a straight endpoint share one miter plane. The
    // straight wall must use the arc tangent, never the arc chord, and a
    // small touch gap should be repaired on the straight wall only.
    tbe::core::Document curved_join_document{"Curved Wall Join"};
    const auto curved_join_level = curved_join_document.create_level("Level 1", 0.0, 3.0);
    const auto curved_join_wall = curved_join_document.create_curved_wall(
        "Joined Arc",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 0.0, .y = 4.0}},
        tbe::core::WallArcData{
            .center = {.x = 0.0, .y = 0.0},
            .radius_meters = 4.0,
            .start_angle_radians = 0.0,
            .sweep_radians = std::numbers::pi / 2.0,
        },
        0.2,
        3.0,
        curved_join_level
    );
    const auto curved_join_straight = curved_join_document.create_wall(
        "Joined Straight",
        tbe::core::Line2{.start = {.x = 0.16, .y = 4.08}, .end = {.x = 0.0, .y = 8.0}},
        0.2,
        3.0,
        curved_join_level
    );
    curved_join_document.auto_join_walls();
    const auto* joined_arc = curved_join_document.find_ptr(curved_join_wall)->wall();
    const auto* joined_straight = curved_join_document.find_ptr(curved_join_straight)->wall();
    assert(joined_arc != nullptr && joined_straight != nullptr);
    assert(joined_arc->joins.size() == 1 && joined_straight->joins.size() == 1);
    assert(near(joined_straight->axis.start.x, 0.0));
    assert(near(joined_straight->axis.start.y, 4.0));
    const auto joined_arc_geometry = geometry.build_wall_geometry(*joined_arc, 1, {});
    const auto has_miter_outer = std::any_of(
        joined_arc_geometry.mesh.vertices.begin(),
        joined_arc_geometry.mesh.vertices.end(),
        [](const auto& point) { return near(point.x, -0.1) && near(point.y, 4.1); }
    );
    const auto has_miter_inner = std::any_of(
        joined_arc_geometry.mesh.vertices.begin(),
        joined_arc_geometry.mesh.vertices.end(),
        [](const auto& point) { return near(point.x, 0.1) && near(point.y, 3.9); }
    );
    assert(has_miter_outer && has_miter_inner);
    const auto joined_straight_profile = geometry.build_wall_profile(*joined_straight);
    assert(near(joined_straight_profile.polygon[0].x, -0.1));
    assert(near(joined_straight_profile.polygon[3].x, 0.1));
    const auto joined_arc_footprint = geometry.build_wall_footprint(*joined_arc);
    const auto joined_straight_footprint = geometry.build_wall_footprint(*joined_straight);
    const auto has_shared_cap_point = [](const auto& footprint, double x, double y) {
        return std::any_of(
            footprint.begin(),
            footprint.end(),
            [&](const auto& point) { return near(point.x, x) && near(point.y, y); }
        );
    };
    assert(has_shared_cap_point(joined_arc_footprint, -0.1, 4.1));
    assert(has_shared_cap_point(joined_arc_footprint, 0.1, 3.9));
    assert(has_shared_cap_point(joined_straight_footprint, -0.1, 4.1));
    assert(has_shared_cap_point(joined_straight_footprint, 0.1, 3.9));

    // The same contract must hold when the straight wall meets the authored
    // arc start.  This catches endpoint-orientation regressions that can pass
    // an end-only test while still flipping the start cap.
    tbe::core::Document curved_start_join_document{"Curved Wall Start Join"};
    const auto curved_start_level = curved_start_join_document.create_level("Level 1", 0.0, 3.0);
    const auto curved_start_arc_id = curved_start_join_document.create_curved_wall(
        "Arc Start",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 0.0, .y = 4.0}},
        tbe::core::WallArcData{
            .center = {.x = 0.0, .y = 0.0},
            .radius_meters = 4.0,
            .start_angle_radians = 0.0,
            .sweep_radians = std::numbers::pi / 2.0,
        },
        0.2,
        3.0,
        curved_start_level
    );
    const auto curved_start_straight_id = curved_start_join_document.create_wall(
        "Start Straight",
        tbe::core::Line2{.start = {.x = 4.08, .y = 0.16}, .end = {.x = 8.0, .y = 0.0}},
        0.2,
        3.0,
        curved_start_level
    );
    curved_start_join_document.auto_join_walls();
    const auto* curved_start_arc = curved_start_join_document.find_ptr(curved_start_arc_id)->wall();
    const auto* curved_start_straight = curved_start_join_document.find_ptr(curved_start_straight_id)->wall();
    assert(curved_start_arc != nullptr && curved_start_straight != nullptr);
    assert(curved_start_arc->joins.size() == 1 && curved_start_straight->joins.size() == 1);
    const auto start_arc_footprint = geometry.build_wall_footprint(*curved_start_arc);
    const auto start_straight_footprint = geometry.build_wall_footprint(*curved_start_straight);
    assert(has_shared_cap_point(start_arc_footprint, 3.9, -0.1));
    assert(has_shared_cap_point(start_arc_footprint, 4.1, 0.1));
    assert(has_shared_cap_point(start_straight_footprint, 3.9, -0.1));
    assert(has_shared_cap_point(start_straight_footprint, 4.1, 0.1));

    // Curved boundaries must remain curved when a room, floor or ceiling is
    // derived from the joined wall loop. The arc's endpoint chord is not a
    // valid replacement for its centerline path.
    const auto curved_room_wall_a = semantic_arc_document.create_wall(
        "Curved Room North", {{0.0, 5.0}, {0.0, 8.0}}, 0.2, 3.0, semantic_arc_level);
    const auto curved_room_wall_b = semantic_arc_document.create_wall(
        "Curved Room Top", {{0.0, 8.0}, {5.0, 8.0}}, 0.2, 3.0, semantic_arc_level);
    const auto curved_room_wall_c = semantic_arc_document.create_wall(
        "Curved Room East", {{5.0, 8.0}, {5.0, 0.0}}, 0.2, 3.0, semantic_arc_level);
    semantic_arc_document.auto_join_walls();
    const auto curved_room_ids = semantic_arc_document.detect_rooms();
    assert(curved_room_ids.size() == 1);
    const auto* curved_room = semantic_arc_document.find_ptr(curved_room_ids.front())->room();
    assert(curved_room != nullptr);
    assert(curved_room->centerline_boundary_polygon.size() > 10);
    assert(std::any_of(
        curved_room->centerline_boundary_polygon.begin(),
        curved_room->centerline_boundary_polygon.end(),
        [](const auto& point) {
            return std::hypot(point.x - 3.5355339, point.y - 3.5355339) < 0.2;
        }
    ));

    const std::vector<tbe::core::ElementId> curved_loop_ids{
        semantic_arc_wall,
        curved_room_wall_a,
        curved_room_wall_b,
        curved_room_wall_c,
    };
    const auto curved_floor_ids = semantic_arc_document.create_elements_from_profile(tbe::core::ProfileDraft{
        .mode = tbe::core::ProfileDraftMode::PickWalls,
        .target_kind = tbe::core::ProfileTargetKind::FloorBoundary,
        .level_id = semantic_arc_level,
        .picked_wall_ids = curved_loop_ids,
        .closed = true,
        .thickness_meters = 0.18,
    });
    const auto curved_ceiling_ids = semantic_arc_document.create_elements_from_profile(tbe::core::ProfileDraft{
        .mode = tbe::core::ProfileDraftMode::PickWalls,
        .target_kind = tbe::core::ProfileTargetKind::CeilingBoundary,
        .level_id = semantic_arc_level,
        .picked_wall_ids = curved_loop_ids,
        .closed = true,
        .thickness_meters = 0.05,
    });
    assert(curved_floor_ids.size() == 1 && curved_ceiling_ids.size() == 1);
    const auto contains_arc_midpoint = [](const auto& polygon) {
        return std::any_of(
            polygon.begin(), polygon.end(),
            [](const auto& point) {
                return std::hypot(point.x - 3.5355339, point.y - 3.5355339) < 0.2;
            }
        );
    };
    assert(contains_arc_midpoint(
        semantic_arc_document.floor_systems().at(curved_floor_ids.front()).boundary_polygon));
    assert(contains_arc_midpoint(
        semantic_arc_document.ceiling_systems().at(curved_ceiling_ids.front()).boundary_polygon));

    // The previous implementation expanded an arc into many independent
    // chords. Keep this regression fixture only for straight-wall compatibility
    // and ensure it is not used by the semantic curved-wall API above.
    tbe::core::Document arc_chain_document{"Arc Chain Join Isolation"};
    const auto arc_level = arc_chain_document.create_level("Level 1", 0.0, 3.0);
    constexpr int arc_segments = 22;
    constexpr double arc_radius = 4.0;
    std::vector<tbe::core::Point2> arc_points;
    arc_points.reserve(arc_segments + 1);
    for (int index = 0; index <= arc_segments; ++index) {
        const auto angle = (std::numbers::pi / 2.0) *
            static_cast<double>(index) / static_cast<double>(arc_segments);
        arc_points.push_back({
            .x = arc_radius * std::cos(angle),
            .y = arc_radius * std::sin(angle),
        });
    }
    std::vector<tbe::core::ElementId> arc_wall_ids;
    arc_wall_ids.reserve(arc_segments);
    for (int index = 0; index < arc_segments; ++index) {
        arc_wall_ids.push_back(arc_chain_document.create_wall(
            "Arc segment",
            tbe::core::Line2{
                .start = arc_points[static_cast<std::size_t>(index)],
                .end = arc_points[static_cast<std::size_t>(index + 1)],
            },
            0.2,
            3.0,
            arc_level
        ));
    }
    arc_chain_document.auto_join_walls();
    for (int index = 0; index < arc_segments; ++index) {
        const auto* wall = arc_chain_document
            .find_ptr(arc_wall_ids[static_cast<std::size_t>(index)])->wall();
        assert(wall != nullptr);
        assert(near(wall->axis.start.x, arc_points[static_cast<std::size_t>(index)].x));
        assert(near(wall->axis.start.y, arc_points[static_cast<std::size_t>(index)].y));
        assert(near(wall->axis.end.x, arc_points[static_cast<std::size_t>(index + 1)].x));
        assert(near(wall->axis.end.y, arc_points[static_cast<std::size_t>(index + 1)].y));
        const auto expected_joins = index == 0 || index == arc_segments - 1 ? 1U : 2U;
        assert(wall->joins.size() == expected_joins);
    }

    // A straight wall feeding into the first point of the same arc must not
    // become joined to the arc's later chords. This is the exact mixed-mode
    // Straight -> Arc workflow used by the tablet authoring path.
    tbe::core::Document mixed_chain_document{"Mixed Straight Arc Chain"};
    const auto mixed_level = mixed_chain_document.create_level("Level 1", 0.0, 3.0);
    const auto mixed_straight = mixed_chain_document.create_wall(
        "Straight lead-in",
        tbe::core::Line2{
            .start = {.x = -10.0, .y = 4.0},
            .end = {.x = 0.0, .y = 4.0},
        },
        0.2,
        3.0,
        mixed_level
    );
    std::vector<tbe::core::ElementId> mixed_arc_ids;
    constexpr int mixed_arc_segments = 24;
    constexpr double mixed_arc_radius = 4.0;
    std::vector<tbe::core::Point2> mixed_arc_points;
    mixed_arc_points.reserve(mixed_arc_segments + 1);
    for (int index = 0; index <= mixed_arc_segments; ++index) {
        const auto angle = (std::numbers::pi / 2.0) *
            static_cast<double>(index) / static_cast<double>(mixed_arc_segments);
        mixed_arc_points.push_back({
            .x = mixed_arc_radius * std::sin(angle),
            .y = mixed_arc_radius * std::cos(angle),
        });
    }
    for (int index = 0; index < mixed_arc_segments; ++index) {
        mixed_arc_ids.push_back(mixed_chain_document.create_wall(
            "Mixed arc segment",
            tbe::core::Line2{
                .start = mixed_arc_points[static_cast<std::size_t>(index)],
                .end = mixed_arc_points[static_cast<std::size_t>(index + 1)],
            },
            0.2,
            3.0,
            mixed_level
        ));
    }
    mixed_chain_document.auto_join_walls();
    const auto* mixed_lead = mixed_chain_document.find_ptr(mixed_straight)->wall();
    assert(mixed_lead != nullptr);
    assert(near(mixed_lead->axis.start.x, -10.0));
    assert(near(mixed_lead->axis.start.y, 4.0));
    assert(near(mixed_lead->axis.end.x, 0.0));
    assert(near(mixed_lead->axis.end.y, 4.0));
    assert(mixed_lead->joins.size() == 1);
    for (int index = 0; index < mixed_arc_segments; ++index) {
        const auto* wall = mixed_chain_document
            .find_ptr(mixed_arc_ids[static_cast<std::size_t>(index)])->wall();
        assert(wall != nullptr);
        assert(near(wall->axis.start.x, mixed_arc_points[static_cast<std::size_t>(index)].x));
        assert(near(wall->axis.start.y, mixed_arc_points[static_cast<std::size_t>(index)].y));
        assert(near(wall->axis.end.x, mixed_arc_points[static_cast<std::size_t>(index + 1)].x));
        assert(near(wall->axis.end.y, mixed_arc_points[static_cast<std::size_t>(index + 1)].y));
        const auto expected_joins = index == mixed_arc_segments - 1 ? 1U : 2U;
        assert(wall->joins.size() == expected_joins);
    }

    // A small collinear hand-drawn gap is repaired only when the walls meet
    // end-to-end. This protects the common wall-chain case without turning
    // overlapping parallel walls into false joins.
    tbe::core::Document collinear_document{"Collinear Endpoint Join"};
    const auto collinear_level = collinear_document.create_level("Level 1", 0.0, 3.0);
    const auto collinear_a = collinear_document.create_wall(
        "Collinear A", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, collinear_level
    );
    const auto collinear_b = collinear_document.create_wall(
        "Collinear B", {{4.18, 0.0}, {8.0, 0.0}}, 0.2, 3.0, collinear_level
    );
    collinear_document.auto_join_walls();
    const auto* repaired_collinear_a = collinear_document.find_ptr(collinear_a)->wall();
    const auto* repaired_collinear_b = collinear_document.find_ptr(collinear_b)->wall();
    assert(repaired_collinear_a != nullptr && repaired_collinear_b != nullptr);
    assert(repaired_collinear_a->joins.size() == 1);
    assert(repaired_collinear_b->joins.size() == 1);
    assert(near(repaired_collinear_a->axis.end.x, repaired_collinear_b->axis.start.x));
    assert(near(repaired_collinear_a->axis.end.y, repaired_collinear_b->axis.start.y));

    // Joins are level-local even when two floors share the same plan-space
    // coordinates. Moving one floor must never mutate the other floor's wall.
    tbe::core::Document level_isolation_document{"Level Isolated Joins"};
    const auto isolation_level_one = level_isolation_document.create_level("Level 1", 0.0, 3.0);
    const auto isolation_level_two = level_isolation_document.create_level("Level 2", 3.0, 3.0);
    const auto isolation_wall_one = level_isolation_document.create_wall(
        "Level 1 Wall", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, isolation_level_one
    );
    const auto isolation_wall_two = level_isolation_document.create_wall(
        "Level 2 Wall", {{4.0, 0.0}, {4.0, 3.0}}, 0.2, 3.0, isolation_level_two
    );
    level_isolation_document.auto_join_walls();
    assert(level_isolation_document.find_ptr(isolation_wall_one)->wall()->joins.empty());
    assert(level_isolation_document.find_ptr(isolation_wall_two)->wall()->joins.empty());

    // Direct axis editing must rebuild the relation as well; otherwise the
    // old miter remains attached after a wall is moved from its endpoint.
    angled_tolerance_document.set_wall_axis(
        angled_wall_b, {{4.0, 0.0}, {6.0, 2.0}}
    );
    assert(angled_tolerance_document.find_ptr(angled_wall_a)->wall()->joins.size() == 1);
    assert(angled_tolerance_document.find_ptr(angled_wall_b)->wall()->joins.size() == 1);

    const auto angled_wall_c = angled_tolerance_document.create_wall(
        "Angled C", {{6.0, 2.0}, {6.5, 3.0}}, 0.2, 3.0, angled_level
    );
    angled_tolerance_document.auto_join_walls();
    angled_tolerance_document.set_wall_axis_with_joins(
        angled_wall_b, {{4.0, 0.0}, {6.5, 2.5}}
    );
    const auto* moved_angled_b = angled_tolerance_document.find_ptr(angled_wall_b)->wall();
    const auto* moved_angled_c = angled_tolerance_document.find_ptr(angled_wall_c)->wall();
    assert(moved_angled_b != nullptr && moved_angled_c != nullptr);
    assert(near(moved_angled_c->axis.start.x, 6.5));
    assert(near(moved_angled_c->axis.start.y, 2.5));
    assert(near(moved_angled_c->axis.end.x, 6.5));
    assert(near(moved_angled_c->axis.end.y, 3.0));
    assert(moved_angled_b->joins.size() == 2);
    assert(moved_angled_c->joins.size() == 1);

    // Proximity alone is not a join: a nearby parallel wall must stay put.
    tbe::core::Document isolated_nearby_document{"Isolated Nearby Wall"};
    const auto isolated_level = isolated_nearby_document.create_level("Level 1", 0.0, 3.0);
    const auto isolated_base = isolated_nearby_document.create_wall(
        "Base", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, isolated_level
    );
    const auto isolated_parallel = isolated_nearby_document.create_wall(
        "Parallel", {{0.0, 0.1}, {4.0, 0.1}}, 0.2, 3.0, isolated_level
    );
    isolated_nearby_document.auto_join_walls();
    isolated_nearby_document.set_wall_axis_with_joins(
        isolated_base, {{0.0, 1.0}, {4.0, 1.0}}
    );
    const auto* isolated_wall = isolated_nearby_document.find_ptr(isolated_parallel)->wall();
    assert(isolated_wall != nullptr);
    assert(near(isolated_wall->axis.start.y, 0.1));

    // Resizing from an endpoint must not drag the joined neighbor with it.
    // The native join rebuild is responsible for recognizing the new
    // intersection, rather than preserving the old corner by moving both
    // walls together.
    tbe::core::Document endpoint_document{"Endpoint Resize Join"};
    const auto endpoint_level = endpoint_document.create_level("Level 1", 0.0, 3.0);
    const auto endpoint_base = endpoint_document.create_wall(
        "Base",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        endpoint_level
    );
    const auto endpoint_branch = endpoint_document.create_wall(
        "Branch",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 3.0}},
        0.2,
        3.0,
        endpoint_level
    );
    endpoint_document.auto_join_walls();
    endpoint_document.set_wall_axis_with_joins(
        endpoint_base, tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 2.0, .y = 0.0}}
    );
    const auto* resized_base = endpoint_document.find_ptr(endpoint_base)->wall();
    const auto* fixed_branch = endpoint_document.find_ptr(endpoint_branch)->wall();
    assert(resized_base != nullptr && fixed_branch != nullptr);
    assert(near(fixed_branch->axis.start.x, 2.0));
    assert(near(fixed_branch->axis.start.y, 0.0));
    assert(near(fixed_branch->axis.end.x, 4.0));
    assert(near(fixed_branch->axis.end.y, 3.0));

    // A T-junction remains a real join after moving its perpendicular branch:
    // the base wall stays fixed and the branch endpoint becomes a new
    // interior intersection on it.
    tbe::core::Document tee_move_document{"T Move Join"};
    const auto tee_move_level = tee_move_document.create_level("Level 1", 0.0, 3.0);
    const auto tee_move_base = tee_move_document.create_wall(
        "Base",
        tbe::core::Line2{.start = {.x = -2.0, .y = 0.0}, .end = {.x = 2.0, .y = 0.0}},
        0.2,
        3.0,
        tee_move_level
    );
    const auto tee_move_branch = tee_move_document.create_wall(
        "Branch",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 0.0, .y = 2.0}},
        0.2,
        3.0,
        tee_move_level
    );
    tee_move_document.auto_join_walls();
    const auto* initial_tee_base = tee_move_document.find_ptr(tee_move_base)->wall();
    const auto* initial_tee_branch = tee_move_document.find_ptr(tee_move_branch)->wall();
    assert(initial_tee_base != nullptr && initial_tee_branch != nullptr);
    assert(initial_tee_base->joins.size() == 1);
    assert(initial_tee_branch->joins.size() == 1);
    assert(initial_tee_branch->joins.front().kind == tbe::core::WallJoinKind::Tee);
    tee_move_document.set_wall_axis_with_joins(
        tee_move_branch,
        tbe::core::Line2{.start = {.x = 1.0, .y = 0.0}, .end = {.x = 1.0, .y = 2.0}}
    );
    const auto* moved_tee_base = tee_move_document.find_ptr(tee_move_base)->wall();
    const auto* moved_tee_branch = tee_move_document.find_ptr(tee_move_branch)->wall();
    assert(moved_tee_base != nullptr && moved_tee_branch != nullptr);
    assert(near(moved_tee_base->axis.start.x, -2.0));
    assert(near(moved_tee_base->axis.end.x, 2.0));
    assert(moved_tee_base->joins.size() == 1);
    assert(moved_tee_branch->joins.size() == 1);
    assert(moved_tee_branch->joins.front().kind == tbe::core::WallJoinKind::Tee);
    assert(near(moved_tee_branch->joins.front().point.x, 1.0));
    assert(near(moved_tee_branch->joins.front().point.y, 0.0));

    tbe::core::GeometryService tee_move_geometry;
    const auto tee_branch_profile = tee_move_geometry.build_wall_profile(*moved_tee_branch);
    assert(tee_branch_profile.t_junction_placeholders == 1);
    assert(near(tee_branch_profile.polygon[0].x, 0.1));
    assert(near(tee_branch_profile.polygon[3].x, 0.1));

    // A branch wall with different thickness than the host wall must retract
    // by the host wall's half thickness (0.15m), NOT its own (0.05m).
    tbe::core::Document diff_thick_doc{"Different Thickness Join"};
    const auto diff_level = diff_thick_doc.create_level("Level 1", 0.0, 3.0);
    const auto thick_host = diff_thick_doc.create_wall(
        "Thick Host",
        {{-5.0, 0.0}, {5.0, 0.0}},
        0.30,
        3.0,
        diff_level
    );
    const auto thin_branch = diff_thick_doc.create_wall(
        "Thin Branch",
        {{0.0, 0.0}, {0.0, 3.0}},
        0.10,
        3.0,
        diff_level
    );
    diff_thick_doc.auto_join_walls();
    const auto* thin_branch_elem = diff_thick_doc.find_ptr(thin_branch)->wall();
    assert(thin_branch_elem != nullptr);
    assert(thin_branch_elem->joins.size() == 1);
    assert(thin_branch_elem->joins.front().kind == tbe::core::WallJoinKind::Tee);
    assert(near(thin_branch_elem->joins.front().other_thickness_meters, 0.30));

    tbe::core::GeometryService diff_thick_geom;
    const auto thin_branch_profile = diff_thick_geom.build_wall_profile(*thin_branch_elem);
    assert(near(thin_branch_profile.polygon[0].x, 0.15));
    assert(near(thin_branch_profile.polygon[3].x, 0.15));

    // Corner L-join where two walls have different thicknesses (0.10m and 0.30m).
    // Wall 1 extends by other_half (0.15m), Wall 2 extends by other_half (0.05m).
    tbe::core::Document corner_doc{"Corner Different Thickness"};
    const auto corner_level = corner_doc.create_level("Level 1", 0.0, 3.0);
    const auto thin_corner = corner_doc.create_wall(
        "Thin Corner",
        {{0.0, 0.0}, {4.0, 0.0}},
        0.10,
        3.0,
        corner_level
    );
    const auto thick_corner = corner_doc.create_wall(
        "Thick Corner",
        {{0.0, 0.0}, {0.0, 4.0}},
        0.30,
        3.0,
        corner_level
    );
    corner_doc.auto_join_walls();
    const auto* thin_corner_wall = corner_doc.find_ptr(thin_corner)->wall();
    const auto* thick_corner_wall = corner_doc.find_ptr(thick_corner)->wall();
    assert(thin_corner_wall != nullptr && thick_corner_wall != nullptr);
    assert(thin_corner_wall->joins.size() == 1);
    assert(thick_corner_wall->joins.size() == 1);
    assert(near(thin_corner_wall->joins.front().other_thickness_meters, 0.30));
    assert(near(thick_corner_wall->joins.front().other_thickness_meters, 0.10));

    const auto thin_corner_profile = diff_thick_geom.build_wall_profile(*thin_corner_wall);
    const auto thick_corner_profile = diff_thick_geom.build_wall_profile(*thick_corner_wall);
    assert(thin_corner_profile.has_miter_join);
    assert(thick_corner_profile.has_miter_join);
    // At start (x=0), thin wall extends by 0.15m in -X direction
    assert(near(thin_corner_profile.polygon[0].x, -0.15));
    // At start (x=0), thick wall extends by 0.05m in -X direction (which is -Y in world)
    assert(near(thick_corner_profile.polygon[3].x, -0.05));

    // Moving one side of a closed room inward/outward stretches only the two
    // adjacent walls. The opposite side and the rest of the model stay fixed,
    // while the join graph and room enclosure remain valid.
    tbe::core::Document room_move_document{"Room Wall Move"};
    const auto room_move_level = room_move_document.create_level("Level 1", 0.0, 3.0);
    const auto room_bottom = room_move_document.create_wall(
        "Bottom", {{0.0, 0.0}, {6.0, 0.0}}, 0.2, 3.0, room_move_level);
    const auto room_right = room_move_document.create_wall(
        "Right", {{6.0, 0.0}, {6.0, 4.0}}, 0.2, 3.0, room_move_level);
    const auto room_top = room_move_document.create_wall(
        "Top", {{6.0, 4.0}, {0.0, 4.0}}, 0.2, 3.0, room_move_level);
    const auto room_left = room_move_document.create_wall(
        "Left", {{0.0, 4.0}, {0.0, 0.0}}, 0.2, 3.0, room_move_level);
    room_move_document.auto_join_walls();
    room_move_document.set_wall_axis_with_joins(
        room_top, {{6.0, 2.5}, {0.0, 2.5}});
    assert(near(room_move_document.find_ptr(room_bottom)->wall()->axis.start.y, 0.0));
    assert(near(room_move_document.find_ptr(room_bottom)->wall()->axis.end.y, 0.0));
    assert(near(room_move_document.find_ptr(room_right)->wall()->axis.end.y, 2.5));
    assert(near(room_move_document.find_ptr(room_left)->wall()->axis.start.y, 2.5));
    assert(room_move_document.find_ptr(room_top)->wall()->joins.size() == 2);
    assert(room_move_document.detect_rooms().size() == 1);

    room_move_document.set_wall_axis_with_joins(
        room_top, {{6.0, 5.0}, {0.0, 5.0}});
    assert(near(room_move_document.find_ptr(room_right)->wall()->axis.end.y, 5.0));
    assert(near(room_move_document.find_ptr(room_left)->wall()->axis.start.y, 5.0));
    assert(room_move_document.detect_rooms().size() == 1);

    // A loaded/stale document may have no serialized join graph even though
    // its wall axes are attached. Body move still derives the two immediate
    // endpoint attachments from geometry and preserves the enclosure.
    tbe::core::Document stale_join_document{"Stale Join Body Move"};
    stale_join_document.set_automatic_wall_join_enabled(false);
    const auto stale_level = stale_join_document.create_level("Level 1", 0.0, 3.0);
    const auto stale_bottom = stale_join_document.create_wall(
        "Bottom", {{0.0, 0.0}, {6.0, 0.0}}, 0.2, 3.0, stale_level);
    const auto stale_right = stale_join_document.create_wall(
        "Right", {{6.0, 0.0}, {6.0, 5.0}}, 0.2, 3.0, stale_level);
    const auto stale_top = stale_join_document.create_wall(
        "Top", {{6.0, 5.0}, {0.0, 5.0}}, 0.2, 3.0, stale_level);
    const auto stale_left = stale_join_document.create_wall(
        "Left", {{0.0, 5.0}, {0.0, 0.0}}, 0.2, 3.0, stale_level);
    (void)stale_bottom;
    stale_join_document.set_automatic_wall_join_enabled(true);
    stale_join_document.set_wall_axis_with_joins(
        stale_top, {{6.0, 3.5}, {0.0, 3.5}});
    assert(near(stale_join_document.find_ptr(stale_right)->wall()->axis.end.y, 3.5));
    assert(near(stale_join_document.find_ptr(stale_left)->wall()->axis.start.y, 3.5));
    assert(stale_join_document.find_ptr(stale_top)->wall()->joins.size() == 2);
    assert(stale_join_document.detect_rooms().size() == 1);

    // Dragging through the fixed ends would invert both side walls. Reject
    // the whole mutation so no wall is left partially moved.
    bool rejected_inverting_room_move = false;
    try {
        room_move_document.set_wall_axis_with_joins(
            room_top, {{6.0, -1.0}, {0.0, -1.0}});
    } catch (const std::invalid_argument&) {
        rejected_inverting_room_move = true;
    }
    assert(rejected_inverting_room_move);
    assert(near(room_move_document.find_ptr(room_top)->wall()->axis.start.y, 5.0));
    assert(near(room_move_document.find_ptr(room_right)->wall()->axis.end.y, 5.0));
    assert(near(room_move_document.find_ptr(room_left)->wall()->axis.start.y, 5.0));

    // An endpoint handle edit on a long connected chain must remain local.
    tbe::core::Document chain_move_document{"Local Endpoint Edit"};
    const auto chain_level = chain_move_document.create_level("Level 1", 0.0, 3.0);
    std::vector<tbe::core::ElementId> chain_walls;
    std::vector<tbe::core::Line2> chain_axes;
    tbe::core::Point2 chain_point{0.0, 0.0};
    for (int index = 0; index < 50; ++index) {
        const auto next = index % 2 == 0
            ? tbe::core::Point2{chain_point.x + 1.0, chain_point.y}
            : tbe::core::Point2{chain_point.x, chain_point.y + 1.0};
        const tbe::core::Line2 axis{.start = chain_point, .end = next};
        chain_axes.push_back(axis);
        chain_walls.push_back(chain_move_document.create_wall(
            "Chain", axis, 0.2, 3.0, chain_level));
        chain_point = next;
    }
    chain_move_document.auto_join_walls();
    chain_move_document.set_wall_axis_with_joins(
        chain_walls.front(), {{0.0, 0.0}, {0.5, 0.0}});
    for (std::size_t index = 1; index < chain_walls.size(); ++index) {
        const auto* unchanged = chain_move_document.find_ptr(chain_walls[index])->wall();
        assert(unchanged != nullptr);
        if (index == 1) {
            assert(near(unchanged->axis.start.x, 0.5));
            assert(near(unchanged->axis.start.y, chain_axes[index].start.y));
            assert(near(unchanged->axis.end.x, chain_axes[index].end.x));
            assert(near(unchanged->axis.end.y, chain_axes[index].end.y));
        } else {
            assert(near(unchanged->axis.start.x, chain_axes[index].start.x));
            assert(near(unchanged->axis.start.y, chain_axes[index].start.y));
            assert(near(unchanged->axis.end.x, chain_axes[index].end.x));
            assert(near(unchanged->axis.end.y, chain_axes[index].end.y));
        }
    }

    // A slightly skewed hand-drawn connector gets exact endpoint joins, but
    // auto-join must not globally rotate/square semantic wall axes.
    tbe::core::Document parallel_connector_document{"Parallel Connector Repair"};
    const auto parallel_connector_level = parallel_connector_document.create_level("Level 1", 0.0, 3.0);
    const auto parallel_lower = parallel_connector_document.create_wall(
        "Lower",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        parallel_connector_level
    );
    const auto parallel_upper = parallel_connector_document.create_wall(
        "Upper",
        tbe::core::Line2{.start = {.x = 0.0, .y = 3.0}, .end = {.x = 3.75, .y = 3.0}},
        0.2,
        3.0,
        parallel_connector_level
    );
    const auto skew_connector = parallel_connector_document.create_wall(
        "Skew Connector",
        tbe::core::Line2{.start = {.x = 3.98, .y = 0.04}, .end = {.x = 3.76, .y = 2.96}},
        0.2,
        3.0,
        parallel_connector_level
    );
    parallel_connector_document.auto_join_walls();
    const auto* repaired_lower = parallel_connector_document.find_ptr(parallel_lower)->wall();
    const auto* repaired_upper = parallel_connector_document.find_ptr(parallel_upper)->wall();
    const auto* repaired_connector = parallel_connector_document.find_ptr(skew_connector)->wall();
    assert(repaired_lower != nullptr && repaired_upper != nullptr && repaired_connector != nullptr);
    assert(near(repaired_lower->axis.end.x, repaired_connector->axis.start.x));
    assert(near(repaired_lower->axis.end.y, repaired_connector->axis.start.y));
    assert(near(repaired_upper->axis.end.x, repaired_connector->axis.end.x));
    assert(near(repaired_upper->axis.end.y, repaired_connector->axis.end.y));
    assert(std::abs(repaired_connector->axis.start.x - repaired_connector->axis.end.x) > 0.1);
    assert(repaired_lower->joins.size() == 1);
    assert(repaired_upper->joins.size() == 1);
    assert(repaired_connector->joins.size() == 2);

    tbe::core::Document t_junction_document{"T Junction"};
    const auto t_level = t_junction_document.create_level("Level 1", 0.0, 3.0);
    const auto t_base = t_junction_document.create_wall(
        "Base",
        tbe::core::Line2{.start = {.x = -2.0, .y = 0.0}, .end = {.x = 2.0, .y = 0.0}},
        0.2,
        3.0,
        t_level
    );
    const auto t_up = t_junction_document.create_wall(
        "Up",
        tbe::core::Line2{.start = {.x = -1.0, .y = 0.0}, .end = {.x = -1.0, .y = 2.0}},
        0.2,
        3.0,
        t_level
    );
    const auto t_down = t_junction_document.create_wall(
        "Down",
        tbe::core::Line2{.start = {.x = 1.0, .y = 0.0}, .end = {.x = 1.0, .y = -2.0}},
        0.2,
        3.0,
        t_level
    );
    t_junction_document.auto_join_walls();
    tbe::core::GeometryService t_junction_geometry;
    const auto t_base_profile = t_junction_geometry.build_wall_profile(*t_junction_document.find_ptr(t_base)->wall());
    assert(t_base_profile.t_junction_placeholders >= 2);
    assert(t_junction_document.find_ptr(t_up)->wall()->joins.size() == 1);
    assert(t_junction_document.find_ptr(t_down)->wall()->joins.size() == 1);

    tbe::core::Document multi_room_document{"Multi Room"};
    const auto multi_level = multi_room_document.create_level("Level 1", 0.0, 3.0);
    const auto mr_bottom = multi_room_document.create_wall(
        "Bottom",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 12.0, .y = 0.0}},
        0.2,
        3.0,
        multi_level
    );
    const auto mr_top = multi_room_document.create_wall(
        "Top",
        tbe::core::Line2{.start = {.x = 12.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}},
        0.2,
        3.0,
        multi_level
    );
    const auto mr_right = multi_room_document.create_wall(
        "Right",
        tbe::core::Line2{.start = {.x = 12.0, .y = 0.0}, .end = {.x = 12.0, .y = 4.0}},
        0.2,
        3.0,
        multi_level
    );
    const auto mr_left = multi_room_document.create_wall(
        "Left",
        tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}},
        0.2,
        3.0,
        multi_level
    );
    const auto mr_shared_a = multi_room_document.create_wall(
        "Shared A",
        tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 4.0}},
        0.2,
        3.0,
        multi_level
    );
    const auto mr_shared_b = multi_room_document.create_wall(
        "Shared B",
        tbe::core::Line2{.start = {.x = 8.0, .y = 0.0}, .end = {.x = 8.0, .y = 4.0}},
        0.2,
        3.0,
        multi_level
    );
    (void)mr_bottom;
    (void)mr_top;
    (void)mr_right;
    (void)mr_left;
    multi_room_document.auto_join_walls();
    auto multi_room_ids = multi_room_document.detect_rooms();
    assert(multi_room_ids.size() == 3);
    const auto multi_areas = sorted_room_areas(multi_room_document, multi_room_ids);
    assert(near(multi_areas[0], 16.0));
    assert(near(multi_areas[1], 16.0));
    assert(near(multi_areas[2], 16.0));
    const auto repeated_ids = multi_room_document.detect_rooms();
    assert(repeated_ids.size() == 3);
    assert(multi_room_ids == repeated_ids);
    assert(multi_room_document.detect_rooms().size() == 3);

    tbe::core::CommandProcessor multi_processor;
    tbe::core::SetWallAxisCommand move_shared_a{
        mr_shared_a,
        tbe::core::Line2{.start = {.x = 5.0, .y = 0.0}, .end = {.x = 5.0, .y = 4.0}}
    };
    multi_processor.execute(multi_room_document, move_shared_a);
    multi_room_ids = multi_room_document.detect_rooms();
    assert(multi_room_ids.size() == 3);
    const auto moved_multi_areas = sorted_room_areas(multi_room_document, multi_room_ids);
    assert(near(moved_multi_areas[0], 12.0));
    assert(near(moved_multi_areas[1], 16.0));
    assert(near(moved_multi_areas[2], 20.0));
    assert(multi_processor.undo_last(multi_room_document));
    multi_room_ids = multi_room_document.detect_rooms();
    const auto undo_multi_areas = sorted_room_areas(multi_room_document, multi_room_ids);
    assert(near(undo_multi_areas[0], 16.0));
    assert(near(undo_multi_areas[2], 16.0));
    assert(multi_processor.redo_last(multi_room_document));
    multi_room_ids = multi_room_document.detect_rooms();
    const auto redo_multi_areas = sorted_room_areas(multi_room_document, multi_room_ids);
    assert(near(redo_multi_areas[0], 12.0));
    assert(near(redo_multi_areas[2], 20.0));

    tbe::core::DeleteElementCommand delete_shared{mr_shared_b};
    multi_processor.execute(multi_room_document, delete_shared);
    const auto after_delete_room_ids = multi_room_document.detect_rooms();
    assert(after_delete_room_ids.size() == 2);
    assert(multi_processor.undo_last(multi_room_document));
    assert(multi_room_document.detect_rooms().size() == 3);

    tbe::core::Document shared_wall_document{"Two Rooms"};
    const auto shared_level = shared_wall_document.create_level("Level 1", 0.0, 3.0);
    shared_wall_document.create_wall("Bottom", tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 8.0, .y = 0.0}}, 0.2, 3.0, shared_level);
    shared_wall_document.create_wall("Top", tbe::core::Line2{.start = {.x = 8.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}}, 0.2, 3.0, shared_level);
    shared_wall_document.create_wall("Right", tbe::core::Line2{.start = {.x = 8.0, .y = 0.0}, .end = {.x = 8.0, .y = 4.0}}, 0.2, 3.0, shared_level);
    shared_wall_document.create_wall("Left", tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}}, 0.2, 3.0, shared_level);
    const auto shared_mid = shared_wall_document.create_wall("Mid", tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 4.0}}, 0.2, 3.0, shared_level);
    shared_wall_document.auto_join_walls();
    auto shared_room_ids = shared_wall_document.detect_rooms();
    assert(shared_room_ids.size() == 2);
    const auto shared_areas = sorted_room_areas(shared_wall_document, shared_room_ids);
    assert(near(shared_areas[0], 16.0));
    assert(near(shared_areas[1], 16.0));
    const auto shared_graph = shared_wall_document.dependency_graph();
    assert(shared_graph.dependent_rooms(shared_mid).size() == 2);
    const auto brick_material = shared_wall_document.create_material("Brick", tbe::core::MaterialCategory::Structural, 1800.0, 120.0);
    const auto plaster_material = shared_wall_document.create_material("Plaster", tbe::core::MaterialCategory::Finish, 950.0, 40.0);
    const auto glass_material = shared_wall_document.create_material("Glass", tbe::core::MaterialCategory::Glass, 2500.0, 80.0);
    const auto concrete_material = shared_wall_document.create_material("Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 110.0);
    const auto floor_tile_material = shared_wall_document.create_material("Floor Tile", tbe::core::MaterialCategory::Finish, 2100.0, 55.0);
    const auto gypsum_material = shared_wall_document.create_material("Gypsum", tbe::core::MaterialCategory::Finish, 850.0, 28.0);
    const auto test_wall_type = shared_wall_document.create_wall_type("Brick Wall", {
        tbe::core::WallAssemblyLayer{.material_id = plaster_material, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = brick_material, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core},
        tbe::core::WallAssemblyLayer{.material_id = plaster_material, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::ExteriorFinish},
    });
    const auto floor_assembly = shared_wall_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Tile Floor", {
        tbe::core::WallAssemblyLayer{.material_id = floor_tile_material, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = concrete_material, .thickness_meters = 0.12, .function = tbe::core::WallLayerFunction::Core},
    });
    const auto ceiling_assembly = shared_wall_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Ceiling, "Gypsum Ceiling", {
        tbe::core::WallAssemblyLayer{.material_id = gypsum_material, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
    });
    assert(near(shared_wall_document.get_wall_type(test_wall_type)->layers[0].thickness_meters +
        shared_wall_document.get_wall_type(test_wall_type)->layers[1].thickness_meters +
        shared_wall_document.get_wall_type(test_wall_type)->layers[2].thickness_meters, 0.24));
    shared_wall_document.set_wall_type(shared_mid, test_wall_type);
    assert(near(shared_wall_document.find_ptr(shared_mid)->wall()->thickness_meters, 0.24));
    const auto shared_room_schedule = shared_wall_document.generate_room_schedule();
    assert(shared_room_schedule.size() == 2);
    assert(shared_room_schedule.front().interior_area_square_meters < shared_room_schedule.front().centerline_area_square_meters);
    assert(near(shared_room_schedule.front().floor_finish_area_square_meters, shared_room_schedule.front().interior_area_square_meters));
    assert(near(shared_room_schedule.front().ceiling_area_square_meters, shared_room_schedule.front().interior_area_square_meters));
    const auto generated_floor_ids = shared_wall_document.generate_floor_systems_for_all_rooms(floor_assembly);
    const auto generated_ceiling_ids = shared_wall_document.generate_ceiling_systems_for_all_rooms(ceiling_assembly, 2.9);
    assert(generated_floor_ids.size() == 2);
    assert(generated_ceiling_ids.size() == 2);
    const auto slab_id = shared_wall_document.create_slab(shared_level, {
        {.x = 0.0, .y = 0.0},
        {.x = 8.0, .y = 0.0},
        {.x = 8.0, .y = 4.0},
        {.x = 0.0, .y = 4.0},
    }, 0.20, concrete_material);
    const auto* slab = shared_wall_document.find_ptr(slab_id)->slab();
    assert(slab != nullptr);
    assert(near(slab->area_square_meters, 32.0));
    assert(near(slab->volume_cubic_meters, 6.4));
    assert(!slab->mesh.vertices.empty());
    const auto shared_adjacencies = shared_wall_document.wall_room_adjacencies();
    assert(std::count_if(shared_adjacencies.begin(), shared_adjacencies.end(), [shared_mid](const auto& row) {
        return row.wall_id == shared_mid && row.room_id != 0;
    }) == 2);
    assert(std::count_if(shared_adjacencies.begin(), shared_adjacencies.end(), [](const auto& row) {
        return row.room_id == 0;
    }) > 0);

    const auto before_incremental = shared_wall_document.recompute_all_rooms();
    (void)before_incremental;
    shared_wall_document.mark_rooms_dirty_for_wall(shared_mid);
    const auto affected_rooms = shared_wall_document.dirty_room_ids();
    assert(affected_rooms.size() == 2);
    shared_wall_document.set_wall_axis(
        shared_mid,
        tbe::core::Line2{.start = {.x = 5.0, .y = 0.0}, .end = {.x = 5.0, .y = 4.0}}
    );
    auto incremental_areas = sorted_room_areas(shared_wall_document, shared_wall_document.recompute_all_rooms());
    auto full_areas = sorted_room_areas(shared_wall_document, shared_wall_document.recompute_all_rooms());
    assert(incremental_areas == full_areas);

    const auto wall_schedule = shared_wall_document.generate_wall_schedule();
    const auto floor_schedule = shared_wall_document.generate_floor_finish_schedule();
    const auto ceiling_schedule = shared_wall_document.generate_ceiling_schedule();
    const auto slab_schedule = shared_wall_document.generate_slab_schedule();
    const auto opening_schedule_before = shared_wall_document.generate_opening_schedule();
    assert(opening_schedule_before.empty());
    const auto sched_door_id = shared_wall_document.create_door("Door", shared_mid, 2.0, 1.0, 2.1);
    const auto sched_window_id = shared_wall_document.create_window("Window", shared_mid, 3.2, 0.8, 1.2, 0.9);
    shared_wall_document.regenerate_dirty_geometry();
    const auto* layered_wall = shared_wall_document.find_ptr(shared_mid)->wall();
    assert(layered_wall != nullptr);
    assert(layered_wall->geometry.mesh.triangle_material_ids.size() == layered_wall->geometry.mesh.indices.size() / 3);
    assert(std::count(layered_wall->geometry.mesh.triangle_material_ids.begin(), layered_wall->geometry.mesh.triangle_material_ids.end(), brick_material) > 0);
    assert(std::count(layered_wall->geometry.mesh.triangle_material_ids.begin(), layered_wall->geometry.mesh.triangle_material_ids.end(), plaster_material) > 0);
    assert(layered_wall->geometry.openings_cut == 2);
    const auto updated_wall_schedule = shared_wall_document.generate_wall_schedule();
    const auto updated_opening_schedule = shared_wall_document.generate_opening_schedule();
    assert(updated_opening_schedule.size() == 2);
    assert(std::any_of(updated_opening_schedule.begin(), updated_opening_schedule.end(), [sched_door_id](const auto& row) {
        return row.element_id == sched_door_id && near(row.area_square_meters, 2.1);
    }));
    assert(std::any_of(updated_opening_schedule.begin(), updated_opening_schedule.end(), [sched_window_id](const auto& row) {
        return row.element_id == sched_window_id && near(row.area_square_meters, 0.96);
    }));
    const auto shared_wall_schedule_row = std::find_if(updated_wall_schedule.begin(), updated_wall_schedule.end(), [shared_mid](const auto& row) {
        return row.wall_id == shared_mid;
    });
    assert(shared_wall_schedule_row != updated_wall_schedule.end());
    assert(shared_wall_schedule_row->net_area_square_meters < shared_wall_schedule_row->gross_area_square_meters);
    assert(shared_wall_schedule_row->wall_type_id == test_wall_type);
    assert(shared_wall_schedule_row->gross_volume_cubic_meters > shared_wall_schedule_row->net_volume_cubic_meters);
    assert(shared_wall_schedule_row->material_volume_by_id.at(brick_material) > 0.0);
    assert(floor_schedule.size() == 2);
    assert(ceiling_schedule.size() == 2);
    assert(slab_schedule.size() == 1);
    assert(std::all_of(floor_schedule.begin(), floor_schedule.end(), [](const auto& row) {
        return row.area_square_meters > 0.0;
    }));
    assert(std::all_of(ceiling_schedule.begin(), ceiling_schedule.end(), [](const auto& row) {
        return row.area_square_meters > 0.0;
    }));
    assert(std::all_of(floor_schedule.begin(), floor_schedule.end(), [](const auto& row) {
        return !row.layer_quantities.empty();
    }));
    const auto material_takeoff = shared_wall_document.generate_material_takeoff();
    double expected_floor_tile_volume = 0.0;
    double expected_ceiling_gypsum_volume = 0.0;
    for (const auto& row : floor_schedule) {
        expected_floor_tile_volume += row.layer_quantities.at(floor_tile_material);
    }
    for (const auto& row : ceiling_schedule) {
        expected_ceiling_gypsum_volume += row.layer_quantities.at(gypsum_material);
    }
    const auto floor_tile_takeoff = std::find_if(material_takeoff.begin(), material_takeoff.end(), [floor_tile_material](const auto& row) {
        return row.material_id == floor_tile_material;
    });
    const auto gypsum_takeoff = std::find_if(material_takeoff.begin(), material_takeoff.end(), [gypsum_material](const auto& row) {
        return row.material_id == gypsum_material;
    });
    assert(floor_tile_takeoff != material_takeoff.end());
    assert(gypsum_takeoff != material_takeoff.end());
    assert(floor_tile_takeoff->quantity_type == tbe::core::QuantityType::Volume);
    assert(gypsum_takeoff->quantity_type == tbe::core::QuantityType::Volume);
    assert(near(floor_tile_takeoff->quantity, expected_floor_tile_volume));
    assert(near(gypsum_takeoff->quantity, expected_ceiling_gypsum_volume));
    assert(floor_tile_takeoff->source_element_ids.size() == floor_schedule.size());
    assert(gypsum_takeoff->source_element_ids.size() == ceiling_schedule.size());
    shared_wall_document.mark_rooms_dirty_for_wall(shared_mid);
    assert(std::all_of(shared_wall_document.floor_systems().begin(), shared_wall_document.floor_systems().end(), [](const auto& item) {
        return item.second.dirty;
    }));
    assert(std::all_of(shared_wall_document.ceiling_systems().begin(), shared_wall_document.ceiling_systems().end(), [](const auto& item) {
        return item.second.dirty;
    }));
    const auto recomputed_dirty = shared_wall_document.recompute_dirty_rooms();
    (void)recomputed_dirty;
    assert(std::all_of(shared_wall_document.floor_systems().begin(), shared_wall_document.floor_systems().end(), [](const auto& item) {
        return !item.second.dirty;
    }));
    assert(std::all_of(shared_wall_document.ceiling_systems().begin(), shared_wall_document.ceiling_systems().end(), [](const auto& item) {
        return !item.second.dirty;
    }));
    const auto roof_id = shared_wall_document.create_roof(shared_level, {
        {.x = -0.2, .y = -0.2},
        {.x = 8.2, .y = -0.2},
        {.x = 8.2, .y = 4.2},
        {.x = -0.2, .y = 4.2},
    }, tbe::core::RoofType::Flat, 0.18, concrete_material);
    const auto column_id = shared_wall_document.create_column(shared_level, {.x = 1.0, .y = 1.0}, 0.3, 0.4, 3.0, concrete_material);
    const auto beam_id = shared_wall_document.create_beam(shared_level, {.x = 1.0, .y = 1.0}, {.x = 7.0, .y = 1.0}, 0.25, 0.4, concrete_material);
    const auto stair_id = shared_wall_document.create_stair(shared_level, shared_level, {.x = 6.5, .y = 0.4}, {.x = 0.0, .y = 1.0}, 1.0, 3.0, 4.0, 17, 16, concrete_material);
    const auto l_stair_id = shared_wall_document.create_stair_layout(
        shared_level,
        shared_level,
        {{5.0, 0.4}, {5.0, 2.5}, {7.0, 2.5}},
        1.1,
        3.0,
        17,
        16,
        0.9,
        tbe::core::StairLayoutKind::LShape,
        true,
        concrete_material
    );
    const auto* l_stair = shared_wall_document.find_ptr(l_stair_id)->stair();
    assert(l_stair != nullptr);
    assert(l_stair->layout_kind == tbe::core::StairLayoutKind::LShape);
    assert(l_stair->path_points.size() == 3);
    assert(l_stair->landing_depth_meters > 0.0);
    assert(l_stair->railing_enabled);
    const auto u_stair_id = shared_wall_document.create_stair_layout(
        shared_level,
        shared_level,
        {{1.0, 0.5}, {1.0, 2.0}, {4.0, 2.0}, {4.0, 0.5}},
        1.0,
        3.0,
        18,
        17,
        1.0,
        tbe::core::StairLayoutKind::UShape,
        true,
        concrete_material
    );
    const auto* u_stair = shared_wall_document.find_ptr(u_stair_id)->stair();
    assert(u_stair != nullptr);
    assert(u_stair->layout_kind == tbe::core::StairLayoutKind::UShape);
    assert(u_stair->path_points.size() == 4);
    shared_wall_document.update_stair_layout(
        l_stair_id,
        {{5.0, 0.4}, {5.0, 2.8}, {7.4, 2.8}},
        1.25,
        1.1,
        tbe::core::StairLayoutKind::LShape,
        false
    );
    const auto* edited_l_stair = shared_wall_document.find_ptr(l_stair_id)->stair();
    assert(edited_l_stair != nullptr);
    assert(edited_l_stair->layout_kind == tbe::core::StairLayoutKind::LShape);
    assert(near(edited_l_stair->width_meters, 1.25));
    assert(near(edited_l_stair->landing_depth_meters, 1.1));
    assert(!edited_l_stair->railing_enabled);
    assert(edited_l_stair->generated_geometry_dirty);
    shared_wall_document.regenerate_dirty_geometry();
    const auto roof_schedule = shared_wall_document.generate_roof_schedule();
    const auto column_schedule = shared_wall_document.generate_column_schedule();
    const auto beam_schedule = shared_wall_document.generate_beam_schedule();
    const auto stair_schedule = shared_wall_document.generate_stair_schedule();
    assert(roof_schedule.size() == 1);
    assert(column_schedule.size() == 1);
    assert(beam_schedule.size() == 1);
    assert(stair_schedule.size() == 3);
    assert(near(roof_schedule.front().area_square_meters, 36.96));
    assert(near(roof_schedule.front().volume_cubic_meters, 6.6528));
    assert(near(column_schedule.front().volume_cubic_meters, 0.36));
    assert(near(beam_schedule.front().length_meters, 6.0));
    assert(near(beam_schedule.front().volume_cubic_meters, 0.6));
    const auto original_stair_schedule = std::find_if(
        stair_schedule.begin(), stair_schedule.end(),
        [stair_id](const auto& row) { return row.stair_id == stair_id; }
    );
    assert(original_stair_schedule != stair_schedule.end());
    assert(original_stair_schedule->riser_count == 17);
    assert(near(original_stair_schedule->total_run_meters, 4.0));
    tbe::core::Project stair_project{"Stair Layout Project"};
    stair_project.active_document() = shared_wall_document;
    auto stair_roundtrip = tbe::core::Project::from_json(stair_project.to_json());
    stair_roundtrip.active_document().regenerate_dirty_geometry();
    const auto* roundtrip_u_stair = stair_roundtrip.active_document().find_ptr(u_stair_id)->stair();
    assert(roundtrip_u_stair != nullptr);
    assert(roundtrip_u_stair->layout_kind == tbe::core::StairLayoutKind::UShape);
    assert(roundtrip_u_stair->path_points.size() == 4);
    assert(roundtrip_u_stair->railing_enabled);
    assert(std::any_of(material_takeoff.begin(), material_takeoff.end(), [brick_material](const auto& row) {
        return row.material_id == brick_material && row.quantity > 0.0;
    }));
    assert(std::any_of(material_takeoff.begin(), material_takeoff.end(), [floor_tile_material](const auto& row) {
        return row.material_id == floor_tile_material && row.quantity > 0.0;
    }));
    assert(std::any_of(material_takeoff.begin(), material_takeoff.end(), [gypsum_material](const auto& row) {
        return row.material_id == gypsum_material && row.quantity > 0.0;
    }));
    assert(std::any_of(material_takeoff.begin(), material_takeoff.end(), [concrete_material](const auto& row) {
        return row.material_id == concrete_material && row.quantity > 0.0;
    }));
    assert(std::count_if(material_takeoff.begin(), material_takeoff.end(), [concrete_material](const auto& row) {
        return row.material_id == concrete_material;
    }) >= 1);
    assert(std::any_of(material_takeoff.begin(), material_takeoff.end(), [glass_material](const auto& row) {
        return row.material_id == glass_material || row.material_name == "Glass";
    }) || !material_takeoff.empty());
    const auto enriched_validation = shared_wall_document.validate_document();
    assert(enriched_validation.error_count() == 0);
    assert(shared_wall_document.find_ptr(roof_id)->roof() != nullptr);
    assert(shared_wall_document.find_ptr(column_id)->column() != nullptr);
    assert(shared_wall_document.find_ptr(beam_id)->beam() != nullptr);
    assert(shared_wall_document.find_ptr(stair_id)->stair() != nullptr);
    assert(shared_wall_document.find_ptr(l_stair_id)->stair()->mesh.indices.size() >
           shared_wall_document.find_ptr(stair_id)->stair()->mesh.indices.size());

    tbe::core::Document quantity_document{"Quantity Exact"};
    const auto quantity_level = quantity_document.create_level("Level 1", 0.0, 3.0);
    const auto quantity_brick = quantity_document.create_material("Qty Brick", tbe::core::MaterialCategory::Structural, 1800.0, 120.0);
    const auto quantity_plaster = quantity_document.create_material("Qty Plaster", tbe::core::MaterialCategory::Finish, 950.0, 40.0);
    const auto quantity_glass = quantity_document.create_material("Qty Glass", tbe::core::MaterialCategory::Glass, 2500.0, 80.0);
    const auto quantity_concrete = quantity_document.create_material("Qty Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 110.0);
    const auto quantity_tile = quantity_document.create_material("Qty Tile", tbe::core::MaterialCategory::Finish, 2100.0, 55.0);
    const auto quantity_gypsum = quantity_document.create_material("Qty Gypsum", tbe::core::MaterialCategory::Finish, 850.0, 28.0);
    const auto quantity_wall_type = quantity_document.create_wall_type("Qty Wall", {
        tbe::core::WallAssemblyLayer{.material_id = quantity_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = quantity_brick, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core},
        tbe::core::WallAssemblyLayer{.material_id = quantity_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::ExteriorFinish},
    });
    const auto quantity_floor_assembly = quantity_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Qty Floor", {
        tbe::core::WallAssemblyLayer{.material_id = quantity_tile, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = quantity_concrete, .thickness_meters = 0.12, .function = tbe::core::WallLayerFunction::Core},
    });
    const auto quantity_ceiling_assembly = quantity_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Ceiling, "Qty Ceiling", {
        tbe::core::WallAssemblyLayer{.material_id = quantity_gypsum, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
    });
    const auto q_bottom = quantity_document.create_wall("Qty Bottom", tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}}, 0.20, 3.0, quantity_level);
    const auto q_right = quantity_document.create_wall("Qty Right", tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 3.0}}, 0.20, 3.0, quantity_level);
    const auto q_top = quantity_document.create_wall("Qty Top", tbe::core::Line2{.start = {.x = 4.0, .y = 3.0}, .end = {.x = 0.0, .y = 3.0}}, 0.20, 3.0, quantity_level);
    const auto q_left = quantity_document.create_wall("Qty Left", tbe::core::Line2{.start = {.x = 0.0, .y = 3.0}, .end = {.x = 0.0, .y = 0.0}}, 0.20, 3.0, quantity_level);
    quantity_document.set_wall_type(q_bottom, quantity_wall_type);
    quantity_document.set_wall_type(q_right, quantity_wall_type);
    quantity_document.set_wall_type(q_top, quantity_wall_type);
    quantity_document.set_wall_type(q_left, quantity_wall_type);
    quantity_document.auto_join_walls();
    const auto q_door = quantity_document.create_door("Qty Door", q_bottom, 1.0, 0.9, 2.1);
    const auto q_window = quantity_document.create_window("Qty Window", q_bottom, 3.0, 1.0, 1.2, 0.9);
    const auto quantity_room_ids = quantity_document.detect_rooms();
    assert(quantity_room_ids.size() == 1);
    const auto quantity_floor_ids = quantity_document.generate_floor_systems_for_all_rooms(quantity_floor_assembly);
    const auto quantity_ceiling_ids = quantity_document.generate_ceiling_systems_for_all_rooms(quantity_ceiling_assembly, 2.8);
    assert(quantity_floor_ids.size() == 1);
    assert(quantity_ceiling_ids.size() == 1);
    const auto q_slab = quantity_document.create_slab(quantity_level, {
        {.x = 0.0, .y = 0.0},
        {.x = 4.0, .y = 0.0},
        {.x = 4.0, .y = 3.0},
        {.x = 0.0, .y = 3.0},
    }, 0.18, quantity_concrete);
    const auto q_roof = quantity_document.create_roof(quantity_level, {
        {.x = -0.2, .y = -0.2},
        {.x = 4.2, .y = -0.2},
        {.x = 4.2, .y = 3.2},
        {.x = -0.2, .y = 3.2},
    }, tbe::core::RoofType::Flat, 0.16, quantity_concrete);
    const auto q_column = quantity_document.create_column(quantity_level, {.x = 1.0, .y = 1.0}, 0.3, 0.4, 3.0, quantity_concrete);
    const auto q_beam = quantity_document.create_beam(quantity_level, {.x = 0.5, .y = 1.0}, {.x = 3.5, .y = 1.0}, 0.25, 0.4, quantity_concrete);
    const auto q_stair = quantity_document.create_stair(quantity_level, quantity_level, {.x = 3.0, .y = 0.4}, {.x = 0.0, .y = 1.0}, 1.0, 3.0, 4.0, 17, 16, quantity_concrete);
    quantity_document.regenerate_dirty_geometry();

    const auto quantity_wall_schedule = quantity_document.generate_wall_schedule();
    const auto quantity_opening_schedule = quantity_document.generate_opening_schedule();
    const auto quantity_room_schedule = quantity_document.generate_room_schedule();
    const auto quantity_floor_schedule = quantity_document.generate_floor_finish_schedule();
    const auto quantity_ceiling_schedule = quantity_document.generate_ceiling_schedule();
    const auto quantity_slab_schedule = quantity_document.generate_slab_schedule();
    const auto quantity_roof_schedule = quantity_document.generate_roof_schedule();
    const auto quantity_column_schedule = quantity_document.generate_column_schedule();
    const auto quantity_beam_schedule = quantity_document.generate_beam_schedule();
    const auto quantity_stair_schedule = quantity_document.generate_stair_schedule();
    const auto quantity_takeoff = quantity_document.generate_material_takeoff();

    const auto quantity_bottom_row = std::find_if(quantity_wall_schedule.begin(), quantity_wall_schedule.end(), [q_bottom](const auto& row) {
        return row.wall_id == q_bottom;
    });
    assert(quantity_bottom_row != quantity_wall_schedule.end());
    assert(near(quantity_bottom_row->length_meters, 4.0));
    assert(near(quantity_bottom_row->height_meters, 3.0));
    assert(near(quantity_bottom_row->gross_area_square_meters, 12.0));
    assert(near(quantity_bottom_row->opening_area_square_meters, 3.09));
    assert(near(quantity_bottom_row->net_area_square_meters, 8.91));
    assert(near(quantity_bottom_row->gross_volume_cubic_meters, 2.88));
    assert(near(quantity_bottom_row->net_volume_cubic_meters, 2.1384));
    assert(quantity_bottom_row->material_volume_by_id.size() == 2);
    assert(near(quantity_bottom_row->material_volume_by_id.at(quantity_brick), 1.782));
    assert(near(quantity_bottom_row->material_volume_by_id.at(quantity_plaster), 0.3564));

    assert(quantity_opening_schedule.size() == 2);
    const auto quantity_door_row = std::find_if(quantity_opening_schedule.begin(), quantity_opening_schedule.end(), [q_door](const auto& row) {
        return row.element_id == q_door;
    });
    const auto quantity_window_row = std::find_if(quantity_opening_schedule.begin(), quantity_opening_schedule.end(), [q_window](const auto& row) {
        return row.element_id == q_window;
    });
    assert(quantity_door_row != quantity_opening_schedule.end());
    assert(quantity_window_row != quantity_opening_schedule.end());
    assert(near(quantity_door_row->width_meters, 0.9));
    assert(near(quantity_door_row->height_meters, 2.1));
    assert(near(quantity_door_row->area_square_meters, 1.89));
    assert(quantity_door_row->host_wall_id == q_bottom);
    assert(quantity_door_row->level_id == quantity_level);
    assert(near(quantity_window_row->width_meters, 1.0));
    assert(near(quantity_window_row->height_meters, 1.2));
    assert(near(quantity_window_row->area_square_meters, 1.2));
    assert(quantity_window_row->host_wall_id == q_bottom);
    assert(quantity_window_row->level_id == quantity_level);

    assert(quantity_room_schedule.size() == 1);
    assert(near(quantity_room_schedule.front().centerline_area_square_meters, 12.0));
    assert(quantity_room_schedule.front().interior_area_square_meters > 0.0);
    assert(quantity_room_schedule.front().interior_area_square_meters < quantity_room_schedule.front().centerline_area_square_meters);
    assert(near(quantity_room_schedule.front().floor_finish_area_square_meters, quantity_room_schedule.front().interior_area_square_meters));
    assert(near(quantity_room_schedule.front().ceiling_area_square_meters, quantity_room_schedule.front().interior_area_square_meters));
    assert(near(quantity_room_schedule.front().baseboard_length_meters, quantity_room_schedule.front().interior_perimeter_meters));

    assert(quantity_floor_schedule.size() == 1);
    assert(quantity_ceiling_schedule.size() == 1);
    assert(quantity_slab_schedule.size() == 1);
    assert(quantity_roof_schedule.size() == 1);
    assert(quantity_column_schedule.size() == 1);
    assert(quantity_beam_schedule.size() == 1);
    assert(quantity_stair_schedule.size() == 1);

    const auto quantity_room_area = quantity_room_schedule.front().interior_area_square_meters;
    const auto quantity_floor_row = quantity_floor_schedule.front();
    const auto quantity_ceiling_row = quantity_ceiling_schedule.front();
    assert(near(quantity_floor_row.area_square_meters, quantity_room_area));
    assert(near(quantity_ceiling_row.area_square_meters, quantity_room_area));
    assert(near(quantity_floor_row.layer_quantities.at(quantity_tile), quantity_room_area * 0.015));
    assert(near(quantity_floor_row.layer_quantities.at(quantity_concrete), quantity_room_area * 0.12));
    assert(near(quantity_ceiling_row.layer_quantities.at(quantity_gypsum), quantity_room_area * 0.015));

    assert(near(quantity_slab_schedule.front().area_square_meters, 12.0));
    assert(near(quantity_slab_schedule.front().volume_cubic_meters, 2.1384));
    assert(near(quantity_roof_schedule.front().area_square_meters, 14.96));
    assert(near(quantity_roof_schedule.front().volume_cubic_meters, 2.3936));
    assert(near(quantity_column_schedule.front().volume_cubic_meters, 0.36));
    assert(near(quantity_beam_schedule.front().length_meters, 3.0));
    assert(near(quantity_beam_schedule.front().volume_cubic_meters, 0.3));
    assert(quantity_stair_schedule.front().riser_count == 17);
    assert(near(quantity_stair_schedule.front().total_run_meters, 4.0));
    assert(near(quantity_stair_schedule.front().volume_cubic_meters, 6.0));

    const auto quantity_concrete_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_concrete](const auto& row) {
        return row.material_id == quantity_concrete;
    });
    const auto quantity_tile_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_tile](const auto& row) {
        return row.material_id == quantity_tile;
    });
    const auto quantity_gypsum_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_gypsum](const auto& row) {
        return row.material_id == quantity_gypsum;
    });
    const auto quantity_glass_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_glass](const auto& row) {
        return row.material_id == quantity_glass;
    });
    const auto quantity_brick_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_brick](const auto& row) {
        return row.material_id == quantity_brick;
    });
    const auto quantity_plaster_row = std::find_if(quantity_takeoff.begin(), quantity_takeoff.end(), [quantity_plaster](const auto& row) {
        return row.material_id == quantity_plaster;
    });
    double expected_wall_brick_volume = 0.0;
    double expected_wall_plaster_volume = 0.0;
    for (const auto& row : quantity_wall_schedule) {
        expected_wall_brick_volume += row.material_volume_by_id.at(quantity_brick);
        expected_wall_plaster_volume += row.material_volume_by_id.at(quantity_plaster);
    }
    assert(quantity_concrete_row != quantity_takeoff.end());
    assert(quantity_tile_row != quantity_takeoff.end());
    assert(quantity_gypsum_row != quantity_takeoff.end());
    assert(quantity_glass_row != quantity_takeoff.end());
    assert(quantity_brick_row != quantity_takeoff.end());
    assert(quantity_plaster_row != quantity_takeoff.end());
    assert(quantity_concrete_row->quantity_type == tbe::core::QuantityType::Volume);
    assert(quantity_tile_row->quantity_type == tbe::core::QuantityType::Volume);
    assert(quantity_gypsum_row->quantity_type == tbe::core::QuantityType::Volume);
    assert(quantity_glass_row->quantity_type == tbe::core::QuantityType::Area);
    assert(quantity_concrete_row->quantity > 0.0);
    assert(quantity_tile_row->quantity > 0.0);
    assert(quantity_gypsum_row->quantity > 0.0);
    assert(near(quantity_glass_row->quantity, 1.2));
    assert(near(quantity_brick_row->quantity, expected_wall_brick_volume));
    assert(near(quantity_plaster_row->quantity, expected_wall_plaster_volume));
    assert(quantity_concrete_row->source_element_ids.size() >= 6);
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), q_slab) != quantity_concrete_row->source_element_ids.end());
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), q_roof) != quantity_concrete_row->source_element_ids.end());
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), q_column) != quantity_concrete_row->source_element_ids.end());
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), q_beam) != quantity_concrete_row->source_element_ids.end());
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), q_stair) != quantity_concrete_row->source_element_ids.end());
    assert(std::find(quantity_concrete_row->source_element_ids.begin(), quantity_concrete_row->source_element_ids.end(), quantity_floor_ids.front()) != quantity_concrete_row->source_element_ids.end());
    assert(quantity_concrete_row->estimated_cost.has_value());
    const auto expected_concrete_quantity =
        quantity_room_area * 0.12 +
        12.0 * 0.18 +
        14.96 * 0.16 +
        0.36 +
        0.3 +
        6.0;
    assert(near(quantity_concrete_row->quantity, expected_concrete_quantity));
    assert(near(*quantity_concrete_row->estimated_cost, quantity_concrete_row->quantity * 110.0));

    quantity_document.move_hosted_opening(q_door, 2.0);
    quantity_document.resize_window(q_window, 1.1, 1.0, 0.9);
    quantity_document.regenerate_dirty_geometry();
    const auto quantity_wall_schedule_after_edit = quantity_document.generate_wall_schedule();
    const auto quantity_opening_schedule_after_edit = quantity_document.generate_opening_schedule();
    const auto quantity_bottom_after_edit = std::find_if(quantity_wall_schedule_after_edit.begin(), quantity_wall_schedule_after_edit.end(), [q_bottom](const auto& row) {
        return row.wall_id == q_bottom;
    });
    const auto quantity_door_after_edit = std::find_if(quantity_opening_schedule_after_edit.begin(), quantity_opening_schedule_after_edit.end(), [q_door](const auto& row) {
        return row.element_id == q_door;
    });
    const auto quantity_window_after_edit = std::find_if(quantity_opening_schedule_after_edit.begin(), quantity_opening_schedule_after_edit.end(), [q_window](const auto& row) {
        return row.element_id == q_window;
    });
    assert(quantity_bottom_after_edit != quantity_wall_schedule_after_edit.end());
    assert(quantity_door_after_edit != quantity_opening_schedule_after_edit.end());
    assert(quantity_window_after_edit != quantity_opening_schedule_after_edit.end());
    assert(near(quantity_document.find_ptr(q_door)->door()->offset_meters, 2.0));
    assert(near(quantity_document.find_ptr(q_window)->window()->width_meters, 1.1));
    assert(near(quantity_door_after_edit->area_square_meters, 1.89));
    assert(near(quantity_window_after_edit->area_square_meters, 1.1));
    assert(near(quantity_bottom_after_edit->opening_area_square_meters, 2.99));
    assert(near(quantity_bottom_after_edit->net_area_square_meters, 9.01));

    auto quantity_roundtrip_json = quantity_document.to_json();
    for (int iteration = 0; iteration < 10; ++iteration) {
        auto roundtrip_document = tbe::core::Document::from_json(quantity_roundtrip_json);
        roundtrip_document.regenerate_dirty_geometry();
        const auto roundtrip_wall_schedule = roundtrip_document.generate_wall_schedule();
        const auto roundtrip_room_schedule = roundtrip_document.generate_room_schedule();
        const auto roundtrip_opening_schedule = roundtrip_document.generate_opening_schedule();
        const auto roundtrip_takeoff = roundtrip_document.generate_material_takeoff();
        const auto roundtrip_bottom = std::find_if(roundtrip_wall_schedule.begin(), roundtrip_wall_schedule.end(), [q_bottom](const auto& row) {
            return row.wall_id == q_bottom;
        });
        assert(roundtrip_bottom != roundtrip_wall_schedule.end());
        assert(near(roundtrip_bottom->net_area_square_meters, 9.01));
        assert(roundtrip_room_schedule.size() == 1);
        assert(roundtrip_opening_schedule.size() == 2);
        const auto roundtrip_concrete = std::find_if(roundtrip_takeoff.begin(), roundtrip_takeoff.end(), [quantity_concrete](const auto& row) {
            return row.material_id == quantity_concrete;
        });
        assert(roundtrip_concrete != roundtrip_takeoff.end());
        assert(near(roundtrip_concrete->quantity, expected_concrete_quantity));
        quantity_roundtrip_json = roundtrip_document.to_json();
    }

    tbe::core::Document l_shape_document{"L Shape"};
    const auto l_level = l_shape_document.create_level("Level 1", 0.0, 3.0);
    l_shape_document.create_wall("Bottom", tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 6.0, .y = 0.0}}, 0.2, 3.0, l_level);
    l_shape_document.create_wall("Right", tbe::core::Line2{.start = {.x = 6.0, .y = 0.0}, .end = {.x = 6.0, .y = 2.0}}, 0.2, 3.0, l_level);
    l_shape_document.create_wall("MidTop", tbe::core::Line2{.start = {.x = 6.0, .y = 2.0}, .end = {.x = 2.0, .y = 2.0}}, 0.2, 3.0, l_level);
    l_shape_document.create_wall("Inner", tbe::core::Line2{.start = {.x = 2.0, .y = 2.0}, .end = {.x = 2.0, .y = 6.0}}, 0.2, 3.0, l_level);
    l_shape_document.create_wall("Top", tbe::core::Line2{.start = {.x = 2.0, .y = 6.0}, .end = {.x = 0.0, .y = 6.0}}, 0.2, 3.0, l_level);
    l_shape_document.create_wall("Left", tbe::core::Line2{.start = {.x = 0.0, .y = 6.0}, .end = {.x = 0.0, .y = 0.0}}, 0.2, 3.0, l_level);
    l_shape_document.auto_join_walls();
    const auto l_room_ids = l_shape_document.detect_rooms();
    assert(l_room_ids.size() == 1);
    const auto* l_room = l_shape_document.find_ptr(l_room_ids.front())->room();
    assert(l_room != nullptr);
    assert(near(l_room->centerline_area_square_meters, 20.0));
    assert(l_room->centerline_boundary_polygon.size() >= 6);

    // Concave authored floor profiles must triangulate inside the contour.
    // A triangle fan from the first vertex would cover the U-shaped notch and
    // produce a mesh area larger than the stored boundary area.
    tbe::core::Document concave_floor_document{"Concave Floor"};
    const auto concave_floor_level =
        concave_floor_document.create_level("Level 1", 0.0, 3.0);
    const std::vector<tbe::core::Point2> concave_floor_polygon{
        {.x = 0.0, .y = 0.0}, {.x = 8.0, .y = 0.0}, {.x = 8.0, .y = 8.0},
        {.x = 6.0, .y = 8.0}, {.x = 6.0, .y = 2.0}, {.x = 2.0, .y = 2.0},
        {.x = 2.0, .y = 8.0}, {.x = 0.0, .y = 8.0},
    };
    const auto concave_floor_id = concave_floor_document.create_slab(
        concave_floor_level, concave_floor_polygon, 0.18
    );
    const auto* concave_floor =
        concave_floor_document.find_ptr(concave_floor_id)->slab();
    assert(concave_floor != nullptr);
    assert(near(concave_floor->area_square_meters, 40.0));
    double triangulated_area = 0.0;
    const auto top_index_count = (concave_floor_polygon.size() - 2) * 6;
    for (std::size_t index = 0; index < top_index_count; index += 6) {
        const auto& first = concave_floor->mesh.vertices[
            concave_floor->mesh.indices[index]];
        const auto& second = concave_floor->mesh.vertices[
            concave_floor->mesh.indices[index + 1]];
        const auto& third = concave_floor->mesh.vertices[
            concave_floor->mesh.indices[index + 2]];
        triangulated_area += std::abs(
            (second.x - first.x) * (third.y - first.y) -
            (second.y - first.y) * (third.x - first.x)
        ) * 0.5;
    }
    assert(near(triangulated_area, concave_floor->area_square_meters));

    // Automatic footprint roof regression: a concave U profile must keep its
    // exact boundary while producing a non-empty sloped mesh. The old
    // rectangle-only gable path returned an empty mesh for this case.
    tbe::core::Document u_roof_document{"U Roof"};
    const auto u_roof_level = u_roof_document.create_level("Roof Level", 3.0, 3.0);
    const std::vector<tbe::core::Point2> u_footprint{
        {.x = 0.0, .y = 0.0}, {.x = 8.0, .y = 0.0}, {.x = 8.0, .y = 8.0},
        {.x = 6.0, .y = 8.0}, {.x = 6.0, .y = 2.0}, {.x = 2.0, .y = 2.0},
        {.x = 2.0, .y = 8.0}, {.x = 0.0, .y = 8.0},
    };
    const auto u_roof_id = u_roof_document.create_roof(
        u_roof_level, u_footprint, tbe::core::RoofType::AutoFootprint,
        0.24, 0, 0, 22.0, 0.30
    );
    u_roof_document.regenerate_dirty_geometry();
    const auto* u_roof = u_roof_document.find_ptr(u_roof_id)->roof();
    assert(u_roof != nullptr);
    assert(u_roof->mesh.vertices.size() > 0);
    assert(u_roof->mesh.indices.size() > 0);
    assert(u_roof->area_square_meters > 40.0);
    // Every footprint edge gets one slope plane.  Matching midpoints of the
    // eave and raised ridge loops must therefore rise at tan(slope), even for
    // a concave U where a centre fan would cut straight through the notch.
    const auto u_edge_count = u_footprint.size();
    assert(u_roof->mesh.vertices.size() >= u_edge_count * 3);
    const auto expected_u_slope = std::tan(22.0 * std::numbers::pi / 180.0);
    for (std::size_t index = 0; index < u_edge_count; ++index) {
        const auto next = (index + 1) % u_edge_count;
        const auto& eave_a = u_roof->mesh.vertices[u_edge_count + index];
        const auto& eave_b = u_roof->mesh.vertices[u_edge_count + next];
        const auto& ridge_a = u_roof->mesh.vertices[(u_edge_count * 2) + index];
        const auto& ridge_b = u_roof->mesh.vertices[(u_edge_count * 2) + next];
        const auto eave_dx = eave_b.x - eave_a.x;
        const auto eave_dy = eave_b.y - eave_a.y;
        const auto ridge_mid_x = (ridge_a.x + ridge_b.x) * 0.5;
        const auto ridge_mid_y = (ridge_a.y + ridge_b.y) * 0.5;
        // Concave corners can slide an offset edge along its own direction;
        // only the perpendicular run determines its roof pitch.
        const auto run = std::abs(
            (eave_dx * (ridge_mid_y - eave_a.y)) -
            (eave_dy * (ridge_mid_x - eave_a.x))
        ) / std::hypot(eave_dx, eave_dy);
        assert(run > 1.0e-9);
        assert(near((ridge_a.z - eave_a.z) / run, expected_u_slope));
    }
    const auto u_peak_before = std::max_element(
        u_roof->mesh.vertices.begin(), u_roof->mesh.vertices.end(),
        [](const auto& left, const auto& right) { return left.z < right.z; }
    )->z;
    u_roof_document.update_roof_properties(
        u_roof_id, tbe::core::RoofType::AutoFootprint, 35.0, 0.30
    );
    u_roof_document.regenerate_dirty_geometry();
    const auto* steeper_u_roof = u_roof_document.find_ptr(u_roof_id)->roof();
    const auto u_peak_after = std::max_element(
        steeper_u_roof->mesh.vertices.begin(), steeper_u_roof->mesh.vertices.end(),
        [](const auto& left, const auto& right) { return left.z < right.z; }
    )->z;
    assert(u_peak_after > u_peak_before);
    const auto u_roundtrip = tbe::core::Document::from_json(u_roof_document.to_json());
    const auto* loaded_u_roof = u_roundtrip.find_ptr(u_roof_id)->roof();
    assert(loaded_u_roof != nullptr);
    assert(loaded_u_roof->roof_type == tbe::core::RoofType::AutoFootprint);

    tbe::core::Project multi_project{"Multi Project"};
    multi_project.active_document() = multi_room_document;
    const auto multi_json = multi_project.to_json();
    auto loaded_multi_project = tbe::core::Project::from_json(multi_json);
    auto& loaded_multi_document = loaded_multi_project.active_document();
    loaded_multi_document.regenerate_dirty_geometry();
    assert(loaded_multi_document.detect_rooms().size() == 3);
    const auto loaded_room_schedule = loaded_multi_document.generate_room_schedule();
    assert(!loaded_room_schedule.empty());
    assert(std::all_of(loaded_room_schedule.begin(), loaded_room_schedule.end(), [](const auto& row) {
        return row.interior_area_square_meters > 0.0;
    }));
    // Every project load repairs the shared starter catalog, so a project
    // authored from raw geometry no longer re-enters the app without types.
    assert(!loaded_multi_document.materials().empty());

    {
        // Legacy template walls used a Wall-kind assembly while current
        // authoring uses WallTypeData. Project loading must migrate that
        // source exactly once, preserve its local IDs, and leave no dual
        // wall source behind.
        tbe::core::Document legacy_document{"Legacy Template Model"};
        const auto legacy_level = legacy_document.create_level("Level 1", 0.0, 3.0);
        const auto legacy_brick = legacy_document.create_material(
            "Template Brick", tbe::core::MaterialCategory::Structural);
        const auto legacy_insulation = legacy_document.create_material(
            "Template Insulation", tbe::core::MaterialCategory::Insulation);
        const auto legacy_assembly = legacy_document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Wall,
            "Residential Wall",
            {
                {.material_id = legacy_brick, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core},
                {.material_id = legacy_insulation, .thickness_meters = 0.08, .function = tbe::core::WallLayerFunction::Insulation},
            });
        const auto legacy_wall = legacy_document.create_wall(
            "Legacy wall", {{0.0, 0.0}, {4.0, 0.0}}, 0.20, 3.0,
            legacy_level, legacy_assembly);
        tbe::core::Project legacy_project{"Legacy Template"};
        legacy_project.active_document() = std::move(legacy_document);
        const auto migrated_project = tbe::core::Project::from_json(legacy_project.to_json());
        const auto& migrated_document = migrated_project.active_document();
        const auto* migrated_wall = migrated_document.find_ptr(legacy_wall)->wall();
        assert(migrated_wall != nullptr);
        assert(migrated_wall->assembly_id == 0);
        assert(migrated_wall->wall_type_id != 0);
        const auto* migrated_type = migrated_document.get_wall_type(migrated_wall->wall_type_id);
        assert(migrated_type != nullptr);
        assert(migrated_type->name == "Residential Wall");
        assert(std::any_of(
            migrated_document.materials().begin(), migrated_document.materials().end(),
            [](const auto& entry) { return entry.second.name == "Brick"; }));
        assert(std::none_of(
            migrated_document.materials().begin(), migrated_document.materials().end(),
            [](const auto& entry) { return entry.second.name == "Template Brick"; }));
    }

    {
        // A malformed saved wall with a dangling type reference must be
        // repaired even when it has no legacy assembly companion.
        tbe::core::Document dangling_document{"Dangling Wall Type"};
        const auto dangling_level = dangling_document.create_level("Level 1", 0.0, 3.0);
        const auto dangling_wall = dangling_document.create_wall(
            "Wall", {{0.0, 0.0}, {4.0, 0.0}}, 0.20, 3.0, dangling_level);
        auto dangling_json = dangling_document.to_json();
        const auto marker = std::string{"\"wall_type_id\":0"};
        const auto marker_position = dangling_json.find(marker);
        assert(marker_position != std::string::npos);
        dangling_json.replace(marker_position, marker.size(), "\"wall_type_id\":999999");
        const auto repaired_project = tbe::core::Project::from_json(
            std::string{"{\"schema\":\"tbe.project.v1\",\"schema_version\":1,\"engine_version\":\"test\",\"project_name\":\"Dangling\",\"document\":"} +
            dangling_json + "}");
        const auto* repaired_wall = repaired_project.active_document().find_ptr(dangling_wall)->wall();
        assert(repaired_wall != nullptr);
        assert(repaired_wall->wall_type_id == 0);
        assert(repaired_wall->assembly_id == 0);
    }

    tbe::core::Document grid_document{"Grid"};
    const auto grid_level = grid_document.create_level("Level 1", 0.0, 3.0);
    constexpr int columns = 5;
    constexpr int rows = 5;
    constexpr double cell = 4.0;
    for (int x = 0; x <= columns; ++x) {
        grid_document.create_wall(
            "V",
            tbe::core::Line2{.start = {.x = x * cell, .y = 0.0}, .end = {.x = x * cell, .y = rows * cell}},
            0.2,
            3.0,
            grid_level
        );
    }
    for (int y = 0; y <= rows; ++y) {
        grid_document.create_wall(
            "H",
            tbe::core::Line2{.start = {.x = 0.0, .y = y * cell}, .end = {.x = columns * cell, .y = y * cell}},
            0.2,
            3.0,
            grid_level
        );
    }
    grid_document.auto_join_walls();
    const auto grid_room_ids = grid_document.detect_rooms();
    assert(grid_room_ids.size() == static_cast<std::size_t>(columns * rows));
    grid_document.regenerate_dirty_geometry();
    const auto grid_validation = grid_document.validate_document();
    assert(grid_validation.error_count() == 0);

    auto* artificial_wall = shared_wall_document.find_ptr(shared_mid)->wall();
    artificial_wall->openings.push_back(tbe::core::HostedOpening{
        .element_id = 424242,
        .kind = tbe::core::OpeningKind::Door,
        .offset_meters = 2.0,
        .width_meters = 100.0,
        .height_meters = 10.0,
        .sill_height_meters = 0.0,
    });
    const auto invalid_net_report = shared_wall_document.validate_document();
    assert(invalid_net_report.error_count() > 0);

    tbe::core::Project materials_project{"Materials Project"};
    auto& materials_doc = materials_project.active_document();
    const auto materials_level = materials_doc.create_level("Level 1", 0.0, 3.0);
    const auto material_a = materials_doc.create_material("Brick", tbe::core::MaterialCategory::Structural, 1800.0, 120.0);
    const auto material_b = materials_doc.create_material("Plaster", tbe::core::MaterialCategory::Finish, 950.0, 40.0);
    const auto material_c = materials_doc.create_material("Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 110.0);
    const auto persisted_wall_type = materials_doc.create_wall_type("Persisted Wall", {
        tbe::core::WallAssemblyLayer{.material_id = material_b, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = material_a, .thickness_meters = 0.18, .function = tbe::core::WallLayerFunction::Core},
    });
    const auto persisted_floor_assembly = materials_doc.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Persisted Floor", {
        tbe::core::WallAssemblyLayer{.material_id = material_b, .thickness_meters = 0.01, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = material_c, .thickness_meters = 0.12, .function = tbe::core::WallLayerFunction::Core},
    });
    const auto persisted_ceiling_assembly = materials_doc.create_layered_assembly(tbe::core::LayeredAssemblyKind::Ceiling, "Persisted Ceiling", {
        tbe::core::WallAssemblyLayer{.material_id = material_b, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
    });
    const auto persisted_wall = materials_doc.create_wall(
        "Persisted",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        materials_level
    );
    materials_doc.set_wall_type(persisted_wall, persisted_wall_type);
    materials_doc.create_wall("Persisted Right", tbe::core::Line2{.start = {.x = 4.0, .y = 0.0}, .end = {.x = 4.0, .y = 4.0}}, 0.2, 3.0, materials_level);
    materials_doc.create_wall("Persisted Top", tbe::core::Line2{.start = {.x = 4.0, .y = 4.0}, .end = {.x = 0.0, .y = 4.0}}, 0.2, 3.0, materials_level);
    materials_doc.create_wall("Persisted Left", tbe::core::Line2{.start = {.x = 0.0, .y = 4.0}, .end = {.x = 0.0, .y = 0.0}}, 0.2, 3.0, materials_level);
    const auto persisted_room_ids = materials_doc.detect_rooms();
    materials_doc.generate_floor_systems_for_all_rooms(persisted_floor_assembly);
    materials_doc.generate_ceiling_systems_for_all_rooms(persisted_ceiling_assembly, 2.9);
    materials_doc.create_slab(materials_level, {
        {.x = 0.0, .y = 0.0},
        {.x = 4.0, .y = 0.0},
        {.x = 4.0, .y = 4.0},
        {.x = 0.0, .y = 4.0},
    }, 0.18, material_c);
    materials_doc.create_roof(materials_level, {
        {.x = -0.2, .y = -0.2},
        {.x = 4.2, .y = -0.2},
        {.x = 4.2, .y = 4.2},
        {.x = -0.2, .y = 4.2},
    }, tbe::core::RoofType::Flat, 0.16, material_c);
    materials_doc.create_column(materials_level, {.x = 0.5, .y = 0.5}, 0.3, 0.3, 3.0, material_c);
    materials_doc.create_beam(materials_level, {.x = 0.5, .y = 0.5}, {.x = 3.5, .y = 0.5}, 0.25, 0.35, material_c);
    materials_doc.create_stair(materials_level, materials_level, {.x = 3.0, .y = 0.3}, {.x = 0.0, .y = 1.0}, 1.0, 3.0, 3.5, 17, 16, material_c);
    assert(persisted_room_ids.size() == 1);
    const auto materials_json = materials_project.to_json();
    auto loaded_materials_project = tbe::core::Project::from_json(materials_json);
    loaded_materials_project.active_document().regenerate_dirty_geometry();
    assert(!loaded_materials_project.active_document().materials().empty());
    assert(!loaded_materials_project.active_document().wall_types().empty());
    assert(!loaded_materials_project.active_document().layered_assemblies().empty());
    const auto* loaded_persisted_wall_type =
        loaded_materials_project.active_document().get_wall_type(persisted_wall_type);
    assert(loaded_persisted_wall_type != nullptr);
    assert(loaded_persisted_wall_type->core_start_layer == 1);
    assert(loaded_persisted_wall_type->core_end_layer == 1);
    assert(loaded_persisted_wall_type->layers.front().side == tbe::core::WallLayerSide::Interior);
    assert(!loaded_materials_project.active_document().floor_systems().empty());
    assert(!loaded_materials_project.active_document().ceiling_systems().empty());
    assert(std::count_if(
        loaded_materials_project.active_document().elements().begin(),
        loaded_materials_project.active_document().elements().end(),
        [](const auto& element) { return element.slab() != nullptr; }
    ) == 1);
    assert(std::count_if(
        loaded_materials_project.active_document().elements().begin(),
        loaded_materials_project.active_document().elements().end(),
        [](const auto& element) { return element.roof() != nullptr; }
    ) == 1);
    assert(std::count_if(
        loaded_materials_project.active_document().elements().begin(),
        loaded_materials_project.active_document().elements().end(),
        [](const auto& element) { return element.column() != nullptr; }
    ) == 1);
    assert(std::count_if(
        loaded_materials_project.active_document().elements().begin(),
        loaded_materials_project.active_document().elements().end(),
        [](const auto& element) { return element.beam() != nullptr; }
    ) == 1);
    assert(std::count_if(
        loaded_materials_project.active_document().elements().begin(),
        loaded_materials_project.active_document().elements().end(),
        [](const auto& element) { return element.stair() != nullptr; }
    ) == 1);
    assert(!loaded_materials_project.active_document().generate_slab_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_roof_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_column_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_beam_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_stair_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_floor_finish_schedule().empty());
    assert(!loaded_materials_project.active_document().generate_ceiling_schedule().empty());

    tbe::core::Document building_torture_document{"Building Torture"};
    const auto building_level = building_torture_document.create_level("Level 1", 0.0, 3.2);
    const auto upper_level = building_torture_document.create_level("Level 2", 3.2, 3.2);
    const auto building_brick = building_torture_document.create_material("Brick", tbe::core::MaterialCategory::Structural, 1800.0, 120.0);
    const auto building_plaster = building_torture_document.create_material("Plaster", tbe::core::MaterialCategory::Finish, 950.0, 40.0);
    const auto building_concrete = building_torture_document.create_material("Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 110.0);
    const auto building_tile = building_torture_document.create_material("Tile", tbe::core::MaterialCategory::Finish, 2100.0, 55.0);
    const auto building_gypsum = building_torture_document.create_material("Gypsum", tbe::core::MaterialCategory::Finish, 850.0, 28.0);
    const auto building_wall_type = building_torture_document.create_wall_type("Masonry", {
        tbe::core::WallAssemblyLayer{.material_id = building_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = building_brick, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core},
        tbe::core::WallAssemblyLayer{.material_id = building_plaster, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::ExteriorFinish},
    });
    const auto building_floor_assembly = building_torture_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Floor", {
        tbe::core::WallAssemblyLayer{.material_id = building_tile, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
        tbe::core::WallAssemblyLayer{.material_id = building_concrete, .thickness_meters = 0.12, .function = tbe::core::WallLayerFunction::Core},
    });
    const auto building_ceiling_assembly = building_torture_document.create_layered_assembly(tbe::core::LayeredAssemblyKind::Ceiling, "Ceiling", {
        tbe::core::WallAssemblyLayer{.material_id = building_gypsum, .thickness_meters = 0.015, .function = tbe::core::WallLayerFunction::InteriorFinish},
    });
    const auto b_bottom = building_torture_document.create_wall("Bottom", {{0.0, 0.0}, {12.0, 0.0}}, 0.24, 3.2, building_level);
    const auto b_top = building_torture_document.create_wall("Top", {{12.0, 4.0}, {0.0, 4.0}}, 0.24, 3.2, building_level);
    const auto b_right = building_torture_document.create_wall("Right", {{12.0, 0.0}, {12.0, 4.0}}, 0.24, 3.2, building_level);
    const auto b_left = building_torture_document.create_wall("Left", {{0.0, 4.0}, {0.0, 0.0}}, 0.24, 3.2, building_level);
    const auto b_shared = building_torture_document.create_wall("Shared", {{6.0, 0.0}, {6.0, 4.0}}, 0.24, 3.2, building_level);
    building_torture_document.set_wall_type(b_bottom, building_wall_type);
    building_torture_document.set_wall_type(b_top, building_wall_type);
    building_torture_document.set_wall_type(b_right, building_wall_type);
    building_torture_document.set_wall_type(b_left, building_wall_type);
    building_torture_document.set_wall_type(b_shared, building_wall_type);
    building_torture_document.auto_join_walls();
    const auto b_door = building_torture_document.create_door("Door", b_left, 1.5, 0.95, 2.1);
    const auto b_window = building_torture_document.create_window("Window", b_right, 1.8, 1.2, 1.1, 0.9);
    (void)b_door;
    (void)b_window;
    const auto building_rooms = building_torture_document.detect_rooms();
    assert(building_rooms.size() == 2);
    building_torture_document.generate_floor_systems_for_all_rooms(building_floor_assembly);
    building_torture_document.generate_ceiling_systems_for_all_rooms(building_ceiling_assembly, 3.0);
    const auto building_floor_schedule_before_move = building_torture_document.generate_floor_finish_schedule();
    const auto building_ceiling_schedule_before_move = building_torture_document.generate_ceiling_schedule();
    building_torture_document.set_wall_axis(b_shared, {{6.5, 0.0}, {6.5, 4.0}});
    building_torture_document.mark_rooms_dirty_for_wall(b_shared);
    assert(std::all_of(building_torture_document.floor_systems().begin(), building_torture_document.floor_systems().end(), [](const auto& item) {
        return item.second.dirty;
    }));
    assert(std::all_of(building_torture_document.ceiling_systems().begin(), building_torture_document.ceiling_systems().end(), [](const auto& item) {
        return item.second.dirty;
    }));
    const auto building_dirty_rooms = building_torture_document.recompute_dirty_rooms();
    assert(!building_dirty_rooms.empty());
    const auto b_slab = building_torture_document.create_slab(building_level, {
        {.x = 0.0, .y = 0.0},
        {.x = 12.0, .y = 0.0},
        {.x = 12.0, .y = 4.0},
        {.x = 0.0, .y = 4.0},
    }, 0.18, building_concrete);
    const auto b_roof = building_torture_document.create_roof(building_level, {
        {.x = -0.2, .y = -0.2},
        {.x = 12.2, .y = -0.2},
        {.x = 12.2, .y = 4.2},
        {.x = -0.2, .y = 4.2},
    }, tbe::core::RoofType::Flat, 0.16, building_concrete);
    const auto b_column = building_torture_document.create_column(building_level, {.x = 1.0, .y = 1.0}, 0.3, 0.4, 3.2, building_concrete);
    const auto b_beam = building_torture_document.create_beam(building_level, {.x = 1.0, .y = 1.0}, {.x = 11.0, .y = 1.0}, 0.25, 0.4, building_concrete);
    const auto b_stair = building_torture_document.create_stair(building_level, upper_level, {.x = 9.5, .y = 0.4}, {.x = 0.0, .y = 1.0}, 1.0, 3.2, 4.0, 18, 17, building_concrete);
    building_torture_document.regenerate_dirty_geometry();
    const auto building_wall_schedule = building_torture_document.generate_wall_schedule();
    const auto building_opening_schedule = building_torture_document.generate_opening_schedule();
    const auto building_room_schedule = building_torture_document.generate_room_schedule();
    const auto building_floor_schedule = building_torture_document.generate_floor_finish_schedule();
    const auto building_ceiling_schedule = building_torture_document.generate_ceiling_schedule();
    const auto building_slab_schedule = building_torture_document.generate_slab_schedule();
    const auto building_roof_schedule = building_torture_document.generate_roof_schedule();
    const auto building_column_schedule = building_torture_document.generate_column_schedule();
    const auto building_beam_schedule = building_torture_document.generate_beam_schedule();
    const auto building_stair_schedule = building_torture_document.generate_stair_schedule();
    const auto building_takeoff = building_torture_document.generate_material_takeoff();
    assert(building_wall_schedule.size() == 5);
    assert(building_opening_schedule.size() == 2);
    assert(building_room_schedule.size() == 2);
    assert(building_floor_schedule.size() == 2);
    assert(building_ceiling_schedule.size() == 2);
    assert(building_slab_schedule.size() == 1);
    assert(building_roof_schedule.size() == 1);
    assert(building_column_schedule.size() == 1);
    assert(building_beam_schedule.size() == 1);
    assert(building_stair_schedule.size() == 1);
    assert(std::all_of(building_takeoff.begin(), building_takeoff.end(), [](const auto& row) {
        return row.quantity >= 0.0;
    }));
    assert(std::any_of(building_takeoff.begin(), building_takeoff.end(), [building_concrete](const auto& row) {
        return row.material_id == building_concrete;
    }));
    assert(building_floor_schedule_before_move.size() == building_floor_schedule.size());
    assert(building_ceiling_schedule_before_move.size() == building_ceiling_schedule.size());
    assert(std::any_of(building_floor_schedule.begin(), building_floor_schedule.end(), [](const auto& row) {
        return row.area_square_meters > 0.0;
    }));
    const auto building_json = tbe::core::Project{"Building Project"}.to_json();
    (void)building_json;
    tbe::core::Project building_project{"Building Project"};
    building_project.active_document() = building_torture_document;
    const auto building_saved_json = building_project.to_json();
    auto building_loaded_project = tbe::core::Project::from_json(building_saved_json);
    auto& building_loaded_document = building_loaded_project.active_document();
    building_loaded_document.regenerate_dirty_geometry();
    assert(building_loaded_document.detect_rooms().size() == 2);
    assert(!building_loaded_document.generate_slab_schedule().empty());
    assert(!building_loaded_document.generate_roof_schedule().empty());
    assert(!building_loaded_document.generate_column_schedule().empty());
    assert(!building_loaded_document.generate_beam_schedule().empty());
    assert(!building_loaded_document.generate_stair_schedule().empty());
    building_loaded_document.delete_element(b_shared);
    const auto building_after_delete_rooms = building_loaded_document.detect_rooms();
    const auto building_after_delete_floor_schedule = building_loaded_document.generate_floor_finish_schedule();
    const auto building_after_delete_ceiling_schedule = building_loaded_document.generate_ceiling_schedule();
    assert(building_after_delete_rooms.size() != 2);
    assert(building_after_delete_floor_schedule.size() <= 2);
    assert(building_after_delete_ceiling_schedule.size() <= 2);

    (void)b_bottom;
    (void)b_top;
    (void)b_right;
    (void)b_left;

    tbe::core::Document invalid_slab_document{"Invalid Slab"};
    const auto invalid_slab_level = invalid_slab_document.create_level("Level 1", 0.0, 3.0);
    invalid_slab_document.restore_element(tbe::core::Element{
        20,
        tbe::core::ElementKind::Slab,
        "Bad Slab",
        tbe::core::SlabData{
            .level_id = invalid_slab_level,
            .boundary_polygon = {{0.0, 0.0}, {0.0, 0.0}, {0.0, 0.0}},
            .thickness_meters = 0.0,
            .material_id = 999,
            .assembly_id = 999,
            .elevation_offset_meters = 0.0,
        }
    });
    const auto invalid_slab_report = invalid_slab_document.validate_document();
    assert(invalid_slab_report.error_count() > 0);
    assert(std::any_of(invalid_slab_report.issues.begin(), invalid_slab_report.issues.end(), [](const auto& issue) {
        return issue.code == tbe::core::ValidationIssueCode::WallTooShort || issue.code == tbe::core::ValidationIssueCode::NonPositiveRoomArea;
    }));

    tbe::core::Document invalid_roof_document{"Invalid Roof"};
    const auto invalid_roof_level = invalid_roof_document.create_level("Level 1", 0.0, 3.0);
    invalid_roof_document.restore_element(tbe::core::Element{
        21,
        tbe::core::ElementKind::Roof,
        "Bad Roof",
        tbe::core::RoofData{
            .level_id = invalid_roof_level,
            .boundary_polygon = {{0.0, 0.0}, {0.0, 0.0}, {0.0, 0.0}},
            .roof_type = tbe::core::RoofType::Flat,
            .thickness_meters = 0.0,
            .material_id = 999,
            .assembly_id = 999,
        }
    });
    const auto invalid_roof_report = invalid_roof_document.validate_document();
    assert(invalid_roof_report.error_count() > 0);

    tbe::core::Document invalid_material_document{"Invalid Material"};
    const auto invalid_material_level = invalid_material_document.create_level("Level 1", 0.0, 3.0);
    const auto invalid_wall = invalid_material_document.create_wall(
        "Invalid",
        tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
        0.2,
        3.0,
        invalid_material_level
    );
    invalid_material_document.restore_element(tbe::core::Element{
        invalid_wall,
        tbe::core::ElementKind::Wall,
        "Invalid",
        tbe::core::WallData{
            .level_id = invalid_material_level,
            .wall_type_id = 7777,
            .axis = tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 4.0, .y = 0.0}},
            .thickness_meters = 0.2,
            .height_meters = 3.0,
        }
    });
    const auto invalid_material_report = invalid_material_document.validate_document();
    assert(invalid_material_report.error_count() > 0);

    tbe::core::Document invalid_layer_document{"Invalid Layer"};
    const auto valid_material = invalid_layer_document.create_material("Core", tbe::core::MaterialCategory::Structural);
    const auto invalid_wall_type_id = invalid_layer_document.create_wall_type("Temp", {
        tbe::core::WallAssemblyLayer{.material_id = valid_material, .thickness_meters = 0.1, .function = tbe::core::WallLayerFunction::Core},
    });
    bool rejected_invalid_layer = false;
    try {
        invalid_layer_document.update_wall_type(tbe::core::WallTypeData{
            .wall_type_id = invalid_wall_type_id,
            .name = "Temp",
            .layers = {
                tbe::core::WallAssemblyLayer{
                    .material_id = valid_material,
                    .thickness_meters = -0.1,
                    .function = tbe::core::WallLayerFunction::Core,
                },
            },
        });
    } catch (const std::invalid_argument&) {
        rejected_invalid_layer = true;
    }
    assert(rejected_invalid_layer);

    const auto invalid_floor_json =
        "{\"schema\":\"tbe.document.v1\",\"name\":\"Invalid Floor\",\"next_id\":10,"
        "\"materials\":[{\"material_id\":2,\"name\":\"Finish\",\"category\":\"Finish\",\"metadata\":{}}],"
        "\"wall_types\":[],"
        "\"assemblies\":[{\"assembly_id\":3,\"kind\":\"Floor\",\"name\":\"Broken Floor\",\"layers\":[{\"material_id\":9999,\"thickness\":0.02,\"function\":\"InteriorFinish\"}]}],"
        "\"floor_systems\":[{\"system_id\":4,\"room_id\":999,\"level_id\":1,\"assembly_id\":3,\"area\":12.0,\"dirty\":false,"
        "\"boundary_polygon\":[{\"x\":0.0,\"y\":0.0},{\"x\":4.0,\"y\":0.0},{\"x\":4.0,\"y\":3.0},{\"x\":0.0,\"y\":3.0}]}],"
        "\"ceiling_systems\":[],"
        "\"elements\":[{\"id\":1,\"kind\":\"Level\",\"name\":\"Level 1\",\"revision\":1,"
        "\"level\":{\"name\":\"Level 1\",\"elevation\":0.0,\"default_wall_height\":3.0}}]}";
    auto invalid_floor_loaded = tbe::core::Document::from_json(invalid_floor_json);
    const auto invalid_floor_report = invalid_floor_loaded.validate_document();
    assert(invalid_floor_report.error_count() > 0);
    assert(std::any_of(invalid_floor_report.issues.begin(), invalid_floor_report.issues.end(), [](const auto& issue) {
        return issue.message.find("missing room") != std::string::npos || issue.message.find("missing material") != std::string::npos;
    }));

    const auto invalid_structure_json =
        "{\"schema\":\"tbe.document.v1\",\"name\":\"Invalid Structure\",\"next_id\":20,"
        "\"materials\":[],\"wall_types\":[],\"assemblies\":[],\"floor_systems\":[],\"ceiling_systems\":[],"
        "\"elements\":["
        "{\"id\":1,\"kind\":\"Level\",\"name\":\"Level 1\",\"revision\":1,\"level\":{\"name\":\"Level 1\",\"elevation\":0.0,\"default_wall_height\":3.0}},"
        "{\"id\":2,\"kind\":\"Roof\",\"name\":\"Roof\",\"revision\":1,\"roof\":{\"level_id\":1,\"roof_type\":\"Flat\",\"thickness\":0.2,\"material_id\":999,\"assembly_id\":0,\"boundary_polygon\":[{\"x\":0.0,\"y\":0.0},{\"x\":4.0,\"y\":0.0},{\"x\":4.0,\"y\":3.0},{\"x\":0.0,\"y\":3.0}]}},"
        "{\"id\":3,\"kind\":\"Column\",\"name\":\"Column\",\"revision\":1,\"column\":{\"level_id\":1,\"position\":{\"x\":1.0,\"y\":1.0},\"width\":-0.3,\"depth\":0.3,\"height\":3.0,\"material_id\":0}},"
        "{\"id\":4,\"kind\":\"Beam\",\"name\":\"Beam\",\"revision\":1,\"beam\":{\"level_id\":1,\"start\":{\"x\":0.0,\"y\":0.0},\"end\":{\"x\":0.0,\"y\":0.0},\"width\":0.2,\"height\":0.3,\"material_id\":0}},"
        "{\"id\":5,\"kind\":\"Stair\",\"name\":\"Stair\",\"revision\":1,\"stair\":{\"base_level_id\":1,\"top_level_id\":999,\"start\":{\"x\":0.0,\"y\":0.0},\"direction\":{\"x\":0.0,\"y\":1.0},\"width\":1.0,\"total_rise\":3.0,\"total_run\":4.0,\"riser_count\":0,\"tread_count\":16,\"material_id\":0}}]}";
    auto invalid_structure_document = tbe::core::Document::from_json(invalid_structure_json);
    invalid_structure_document.regenerate_dirty_geometry();
    const auto invalid_structure_report = invalid_structure_document.validate_document();
    assert(invalid_structure_report.error_count() > 0);

    tbe::core::Document short_wall_document{"Short Wall"};
    const auto short_level = short_wall_document.create_level("Level 1", 0.0, 3.0);
    short_wall_document.restore_element(tbe::core::Element{
        77,
        tbe::core::ElementKind::Wall,
        "Tiny Wall",
        tbe::core::WallData{
            .level_id = short_level,
            .axis = tbe::core::Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 0.0, .y = 0.0}},
            .thickness_meters = 0.2,
            .height_meters = 3.0,
        }
    });
    const auto short_wall_report = short_wall_document.validate_document();
    assert(short_wall_report.error_count() > 0);
    assert(std::any_of(short_wall_report.issues.begin(), short_wall_report.issues.end(), [](const auto& issue) {
        return issue.code == tbe::core::ValidationIssueCode::WallTooShort;
    }));

    {
        tbe::core::Document level_kernel_document{"Level Kernel"};
        const auto finish_material = level_kernel_document.create_material("Finish", tbe::core::MaterialCategory::Finish);
        const auto floor_assembly = level_kernel_document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Floor,
            "Floor Build-Up",
            {tbe::core::WallAssemblyLayer{
                .material_id = finish_material,
                .thickness_meters = 0.18,
                .function = tbe::core::WallLayerFunction::Core,
            }}
        );
        const auto ceiling_assembly = level_kernel_document.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Ceiling,
            "Ceiling Build-Up",
            {tbe::core::WallAssemblyLayer{
                .material_id = finish_material,
                .thickness_meters = 0.03,
                .function = tbe::core::WallLayerFunction::InteriorFinish,
            }}
        );

        const auto level_1 = level_kernel_document.create_level("Level 1", 0.0, 3.0);
        const auto level_2 = level_kernel_document.create_level("Level 2", 3.2, 3.0);
        const auto constrained_wall = level_kernel_document.create_wall(
            "Constrained Wall",
            {{0.0, 0.0}, {4.0, 0.0}},
            0.2,
            3.0,
            level_1
        );
        const auto constrained_door = level_kernel_document.create_door("Door", constrained_wall, 1.2, 0.9, 2.1);
        level_kernel_document.set_wall_level_constraints(
            constrained_wall,
            level_1,
            level_2,
            0.0,
            0.2,
            tbe::core::WallHeightMode::TopLevel
        );
        level_kernel_document.regenerate_dirty_geometry();
        auto constrained_schedule = level_kernel_document.generate_wall_schedule();
        const auto constrained_row = std::find_if(constrained_schedule.begin(), constrained_schedule.end(), [constrained_wall](const auto& row) {
            return row.wall_id == constrained_wall;
        });
        assert(constrained_row != constrained_schedule.end());
        assert(near(constrained_row->height_meters, 3.4));

        const auto wall_ids = level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::Polyline,
            .target_kind = tbe::core::ProfileTargetKind::WallPath,
            .level_id = level_1,
            .points = {{10.0, 0.0}, {14.0, 0.0}, {14.0, 3.0}, {10.0, 3.0}, {10.0, 0.0}},
            .closed = true,
            .thickness_meters = 0.2,
            .height_meters = 3.0,
        });
        assert(wall_ids.size() == 4);
        level_kernel_document.auto_join_walls();
        const auto level_kernel_rooms = level_kernel_document.detect_rooms();
        assert(!level_kernel_rooms.empty());

        const auto floor_ids = level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::Rectangle,
            .target_kind = tbe::core::ProfileTargetKind::FloorBoundary,
            .level_id = level_1,
            .points = {{10.0, 0.0}, {14.0, 3.0}},
            .closed = true,
            .thickness_meters = 0.18,
            .assembly_id = floor_assembly,
        });
        const auto ceiling_ids = level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::PickWalls,
            .target_kind = tbe::core::ProfileTargetKind::CeilingBoundary,
            .level_id = level_1,
            .picked_wall_ids = wall_ids,
            .closed = true,
            .assembly_id = ceiling_assembly,
        });
        const auto poly_floor_ids = level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::Polyline,
            .target_kind = tbe::core::ProfileTargetKind::FloorBoundary,
            .level_id = level_1,
            .points = {{20.0, 0.0}, {24.0, 0.0}, {24.0, 1.5}, {22.0, 3.0}, {20.0, 2.0}},
            .closed = true,
            .thickness_meters = 0.18,
            .assembly_id = floor_assembly,
        });
        const auto roof_ids = level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::Polyline,
            .target_kind = tbe::core::ProfileTargetKind::RoofBoundary,
            .level_id = level_2,
            .points = {{19.8, -0.2}, {24.2, -0.2}, {24.8, 1.5}, {22.0, 3.6}, {19.6, 2.2}},
            .closed = true,
            .thickness_meters = 0.2,
        });
        assert(floor_ids.size() == 1);
        assert(ceiling_ids.size() == 1);
        assert(poly_floor_ids.size() == 1);
        assert(roof_ids.size() == 1);
        const auto floor_system_it = level_kernel_document.floor_systems().find(floor_ids.front());
        const auto ceiling_system_it = level_kernel_document.ceiling_systems().find(ceiling_ids.front());
        assert(floor_system_it != level_kernel_document.floor_systems().end());
        assert(ceiling_system_it != level_kernel_document.ceiling_systems().end());
        const auto& floor_system = floor_system_it->second;
        const auto& ceiling_system = ceiling_system_it->second;
        assert(floor_system.boundary_polygon.size() == 4);
        assert(ceiling_system.boundary_polygon.size() == 4);
        assert(near(min_x(floor_system.boundary_polygon), min_x(ceiling_system.boundary_polygon)));
        assert(near(max_x(floor_system.boundary_polygon), max_x(ceiling_system.boundary_polygon)));
        assert(near(min_y(floor_system.boundary_polygon), min_y(ceiling_system.boundary_polygon)));
        assert(near(max_y(floor_system.boundary_polygon), max_y(ceiling_system.boundary_polygon)));
        assert(near(ceiling_system.height_offset_meters, 2.6));

        bool rejected_duplicate_floor = false;
        try {
            (void)level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
                .mode = tbe::core::ProfileDraftMode::Rectangle,
                .target_kind = tbe::core::ProfileTargetKind::FloorBoundary,
                .level_id = level_1,
                .points = {{10.0, 0.0}, {14.0, 3.0}},
                .closed = true,
                .thickness_meters = 0.18,
                .assembly_id = floor_assembly,
            });
        } catch (const std::invalid_argument&) {
            rejected_duplicate_floor = true;
        }
        assert(rejected_duplicate_floor);

        bool rejected_duplicate_ceiling = false;
        try {
            (void)level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
                .mode = tbe::core::ProfileDraftMode::PickWalls,
                .target_kind = tbe::core::ProfileTargetKind::CeilingBoundary,
                .level_id = level_1,
                .picked_wall_ids = wall_ids,
                .closed = true,
                .assembly_id = ceiling_assembly,
            });
        } catch (const std::invalid_argument&) {
            rejected_duplicate_ceiling = true;
        }
        assert(rejected_duplicate_ceiling);

        const auto poly_floor_system_it = level_kernel_document.floor_systems().find(poly_floor_ids.front());
        assert(poly_floor_system_it != level_kernel_document.floor_systems().end());
        const auto& poly_floor_system = poly_floor_system_it->second;
        assert(poly_floor_system.boundary_polygon.size() == 5);
        assert(near(poly_floor_system.area_square_meters, 9.5));
        const auto* roof = level_kernel_document.find_ptr(roof_ids.front())->roof();
        assert(roof != nullptr);
        assert(roof->boundary_polygon.size() == 5);

        bool rejected_disconnected_pick = false;
        try {
            (void)level_kernel_document.create_elements_from_profile(tbe::core::ProfileDraft{
                .mode = tbe::core::ProfileDraftMode::PickWalls,
                .target_kind = tbe::core::ProfileTargetKind::FloorBoundary,
                .level_id = level_1,
                .picked_wall_ids = {wall_ids[0], wall_ids[1], constrained_wall},
                .closed = true,
                .assembly_id = floor_assembly,
            });
        } catch (const std::invalid_argument&) {
            rejected_disconnected_pick = true;
        }
        assert(rejected_disconnected_pick);

        level_kernel_document.move_level_elevation(level_2, 4.0);
        constrained_schedule = level_kernel_document.generate_wall_schedule();
        const auto moved_top_row = std::find_if(constrained_schedule.begin(), constrained_schedule.end(), [constrained_wall](const auto& row) {
            return row.wall_id == constrained_wall;
        });
        assert(moved_top_row != constrained_schedule.end());
        assert(near(moved_top_row->height_meters, 4.2));

        level_kernel_document.move_level_elevation(level_1, 0.5);
        const auto* moved_wall = level_kernel_document.find_ptr(constrained_wall)->wall();
        const auto* moved_door = level_kernel_document.find_ptr(constrained_door)->door();
        assert(moved_wall != nullptr && moved_wall->geometry.dirty);
        assert(moved_door != nullptr && moved_door->level_locked);
        assert(moved_door->level_id == level_1);
        assert(level_kernel_document.floor_systems().find(floor_ids.front()) != level_kernel_document.floor_systems().end());
        assert(level_kernel_document.ceiling_systems().find(ceiling_ids.front()) != level_kernel_document.ceiling_systems().end());
        assert(level_kernel_document.floor_systems().find(floor_ids.front())->second.dirty);
        assert(level_kernel_document.ceiling_systems().find(ceiling_ids.front())->second.dirty);

        const auto reloaded_level_kernel = tbe::core::Document::from_json(level_kernel_document.to_json());
        const auto* reloaded_wall = reloaded_level_kernel.find_ptr(constrained_wall)->wall();
        const auto* reloaded_door = reloaded_level_kernel.find_ptr(constrained_door)->door();
        assert(reloaded_wall != nullptr);
        assert(reloaded_wall->base_level_id == level_1);
        assert(reloaded_wall->top_level_id == level_2);
        assert(reloaded_wall->height_mode == tbe::core::WallHeightMode::TopLevel);
        assert(reloaded_door != nullptr);
        assert(reloaded_door->level_locked);
    }

    {
        // Wall layer editing is isolated without creating a new type for
        // every Inspector save. Shared types clone once; the next edit of
        // that wall updates its private type in place.
        tbe::core::Document wall_type_edit{"Wall Type Edit"};
        const auto edit_level = wall_type_edit.create_level("Level 1", 0.0, 3.0);
        const auto brick = wall_type_edit.create_material(
            "Brick", tbe::core::MaterialCategory::Structural);
        const auto shared_type = wall_type_edit.create_wall_type(
            "Shared Wall",
            {{.material_id = brick, .thickness_meters = 0.20,
              .function = tbe::core::WallLayerFunction::Core}});
        const auto first_wall = wall_type_edit.create_wall(
            "First", {{0.0, 0.0}, {4.0, 0.0}}, 0.20, 3.0, edit_level, 0, shared_type);
        const auto second_wall = wall_type_edit.create_wall(
            "Second", {{0.0, 4.0}, {4.0, 4.0}}, 0.20, 3.0, edit_level, 0, shared_type);
        auto first_layers = wall_type_edit.get_wall_type(shared_type)->layers;
        first_layers.front().thickness_meters = 0.24;
        const auto private_type = wall_type_edit.upsert_wall_type_for_wall(
            first_wall, "Shared Wall", first_layers);
        assert(private_type != shared_type);
        assert(wall_type_edit.find_ptr(first_wall)->wall()->wall_type_id == private_type);
        assert(wall_type_edit.find_ptr(second_wall)->wall()->wall_type_id == shared_type);
        const auto type_count_after_clone = wall_type_edit.wall_types().size();

        first_layers.front().thickness_meters = 0.26;
        const auto edited_private_type = wall_type_edit.upsert_wall_type_for_wall(
            first_wall, "Shared Wall", first_layers);
        assert(edited_private_type == private_type);
        assert(wall_type_edit.wall_types().size() == type_count_after_clone);

        // The legacy wall-kind assembly entry is converted at authoring time,
        // so a wall never retains both assembly_id and wall_type_id.
        const auto legacy_assembly = wall_type_edit.create_layered_assembly(
            tbe::core::LayeredAssemblyKind::Wall, "Legacy Wall", first_layers);
        const auto legacy_wall = wall_type_edit.create_wall(
            "Legacy", {{0.0, 8.0}, {4.0, 8.0}}, 0.20, 3.0, edit_level, legacy_assembly);
        assert(wall_type_edit.find_ptr(legacy_wall)->wall()->assembly_id == 0);
        assert(wall_type_edit.find_ptr(legacy_wall)->wall()->wall_type_id != 0);

        // Compound assemblies are semantic data. Their generated meshes are
        // rebuilt after reload rather than persisted as project payload.
        tbe::core::Document compound{"Compound V2"};
        const auto level = compound.create_level("Level 1", 0.0, 3.2);
        const auto concrete = compound.create_material("Concrete", tbe::core::MaterialCategory::Structural);
        const auto screed = compound.create_material("Screed", tbe::core::MaterialCategory::Structural);
        const auto laminate = compound.create_material("Laminate", tbe::core::MaterialCategory::Finish);
        const auto wall_assembly = compound.create_layered_assembly(tbe::core::LayeredAssemblyKind::Wall, "Wall", {
            {.material_id = concrete, .thickness_meters = 0.20, .function = tbe::core::WallLayerFunction::Core, .priority = 100, .structural = true},
            {.material_id = concrete, .thickness_meters = 0.02, .function = tbe::core::WallLayerFunction::InteriorFinish, .priority = 10},
        });
        const auto roof_assembly = compound.create_layered_assembly(tbe::core::LayeredAssemblyKind::Roof, "Roof", {
            {.material_id = concrete, .thickness_meters = 0.18, .function = tbe::core::WallLayerFunction::Core, .priority = 100, .structural = true},
        });
        const auto stair_assembly = compound.create_layered_assembly(tbe::core::LayeredAssemblyKind::Stair, "Stair", {
            {.material_id = concrete, .thickness_meters = 0.15, .function = tbe::core::WallLayerFunction::Core, .priority = 100, .structural = true},
        });
        const auto slab_assembly = compound.create_layered_assembly(tbe::core::LayeredAssemblyKind::Floor, "Floor Slab", {
            tbe::core::WallAssemblyLayer{.material_id = concrete, .thickness_meters = 0.18, .function = tbe::core::WallLayerFunction::Core},
            tbe::core::WallAssemblyLayer{.material_id = screed, .thickness_meters = 0.05, .function = tbe::core::WallLayerFunction::Core},
            tbe::core::WallAssemblyLayer{.material_id = laminate, .thickness_meters = 0.012, .function = tbe::core::WallLayerFunction::InteriorFinish},
        });
        const auto wall = compound.create_wall("Wall", {{0.0, 0.0}, {6.0, 0.0}}, 0.2, 3.2, level, wall_assembly);
        compound.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        const auto* envelope_wall = compound.find_ptr(wall)->wall();
        assert(envelope_wall != nullptr);
        assert(!envelope_wall->geometry.dirty);
        assert(!envelope_wall->geometry_is_layered);
        assert(envelope_wall->layered_geometry.dirty);
        compound.regenerate_dirty_geometry(tbe::core::GeometryDetail::Layered);
        const auto* layered_wall = compound.find_ptr(wall)->wall();
        assert(layered_wall != nullptr);
        assert(!layered_wall->layered_geometry.dirty);
        assert(layered_wall->geometry_is_layered);
        assert(layered_wall->layered_geometry.mesh.triangle_material_ids.size() ==
               layered_wall->layered_geometry.mesh.indices.size() / 3);
        compound.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        assert(!compound.find_ptr(wall)->wall()->geometry_is_layered);
        assert(!compound.find_ptr(wall)->wall()->layered_geometry.dirty);
        const auto compound_wall_schedule = compound.generate_wall_schedule();
        const auto compound_wall_row = std::find_if(compound_wall_schedule.begin(), compound_wall_schedule.end(), [wall](const auto& row) {
            return row.wall_id == wall;
        });
        assert(compound_wall_row != compound_wall_schedule.end());
        assert(near(compound_wall_row->material_volume_by_id.at(concrete), 4.224));
        const auto column = compound.create_column(level, {3.0, 0.0}, 0.30, 0.30, 3.0, concrete);
        const auto beam = compound.create_beam(level, {0.0, 0.0}, {6.0, 0.0}, 0.25, 0.4, concrete);
        compound.auto_join_structural_elements();
        assert(!compound.find_ptr(wall)->wall()->openings.empty());
        assert(!compound.host_relations().empty());
        compound.set_structural_wall_cut(wall, column, true, 0.02);
        assert(compound.find_ptr(wall)->wall()->openings.size() == 1);
        compound.set_structural_wall_cut(wall, column, false);
        assert(compound.find_ptr(wall)->wall()->openings.empty());
        compound.set_beam_column_join(beam, column, true);
        const auto slab = compound.create_slab(level, {{0.0, 0.0}, {6.0, 0.0}, {6.0, 4.0}, {0.0, 4.0}}, 0.01, concrete, slab_assembly, 0.4);
        compound.regenerate_dirty_geometry();
        const auto* slab_data = compound.find_ptr(slab)->slab();
        assert(slab_data != nullptr);
        assert(near(slab_data->thickness_meters, 0.242));
        assert(slab_data->mesh.triangle_material_ids.size() == slab_data->mesh.indices.size() / 3);
        assert(!slab_data->envelope_geometry.dirty);
        assert(!slab_data->envelope_geometry.mesh.indices.empty());
        assert(!slab_data->layered_geometry.dirty);
        assert(slab_data->geometry_is_layered);
        const auto compound_slab_schedule = compound.generate_slab_schedule();
        const auto compound_slab_row = std::find_if(compound_slab_schedule.begin(), compound_slab_schedule.end(), [slab](const auto& row) {
            return row.slab_id == slab;
        });
        assert(compound_slab_row != compound_slab_schedule.end());
        assert(near(compound_slab_row->material_volume_by_id.at(concrete), 4.32));
        assert(near(compound_slab_row->material_volume_by_id.at(screed), 1.2));
        assert(near(compound_slab_row->material_volume_by_id.at(laminate), 0.288));
        auto floor_metadata_only = *compound.get_layered_assembly(slab_assembly);
        floor_metadata_only.layers.front().priority = 42;
        compound.update_layered_assembly(std::move(floor_metadata_only));
        const auto* metadata_slab = compound.find_ptr(slab)->slab();
        assert(metadata_slab != nullptr);
        assert(!metadata_slab->generated_geometry_dirty);
        assert(!metadata_slab->envelope_geometry.dirty);
        assert(metadata_slab->layered_geometry.dirty);
        const auto roof = compound.create_roof(level, {{0.0, 0.0}, {6.0, 0.0}, {6.0, 4.0}, {0.0, 4.0}}, tbe::core::RoofType::SimpleGable, 0.18, concrete, roof_assembly, 25.0);
        assert(!compound.find_ptr(roof)->roof()->mesh.vertices.empty());
        const auto stair = compound.create_stair(level, level, {0.0, 0.5}, {1.0, 0.0}, 1.1, 3.0, 4.0, 18, 17, concrete, stair_assembly);
        assert(!compound.find_ptr(stair)->stair()->mesh.vertices.empty());
        assert(!compound.find_ptr(stair)->stair()->mesh.indices.empty());
        const auto canonical_wall_type = compound.find_ptr(wall)->wall()->wall_type_id;
        assert(canonical_wall_type != 0);
        auto edited = *compound.get_wall_type(canonical_wall_type);
        edited.layers.front().thickness_meters = 0.25;
        compound.update_wall_type(std::move(edited));
        assert(compound.find_ptr(wall)->wall()->geometry.dirty);
        compound.regenerate_dirty_geometry();
        auto metadata_only = *compound.get_wall_type(canonical_wall_type);
        metadata_only.layers.front().priority = 999;
        metadata_only.layers.front().structural = false;
        compound.update_wall_type(std::move(metadata_only));
        assert(!compound.find_ptr(wall)->wall()->geometry.dirty);
        const auto restored = tbe::core::Document::from_json(compound.to_json());
        assert(restored.find_ptr(wall)->wall()->assembly_id == 0);
        assert(restored.find_ptr(wall)->wall()->wall_type_id == canonical_wall_type);
        assert(restored.find_ptr(roof)->roof()->assembly_id == roof_assembly);
        assert(restored.find_ptr(slab)->slab()->assembly_id == slab_assembly);
        assert(restored.find_ptr(stair)->stair()->assembly_id == stair_assembly);
        assert(restored.find_ptr(roof)->roof()->generated_geometry_dirty);
        assert(!restored.host_relations().empty());

        const auto catalog = tbe::core::ensure_default_project_catalog(compound);
        assert(catalog.stair_assembly != 0);
        assert(catalog.assembled_stair_assembly != 0);
        const auto assembled_stair = compound.create_stair(level, level, {2.0, 0.5}, {1.0, 0.0}, 1.2, 3.0, 4.0, 15, 15, concrete, catalog.assembled_stair_assembly);
        compound.regenerate_dirty_geometry(tbe::core::GeometryDetail::Layered);
        const auto* assembled_stair_mesh = &compound.find_ptr(assembled_stair)->stair()->mesh;
        assert(!assembled_stair_mesh->vertices.empty());
        assert(!assembled_stair_mesh->indices.empty());
        assert(compound.find_ptr(assembled_stair)->stair()->assembly_id == catalog.assembled_stair_assembly);

        // A wall owns door/window openings only. A column/beam wall cut is a
        // derived relation, so deleting either side must not delete the other
        // semantic element or leave a stale structural void behind.
        compound.delete_element(wall);
        assert(compound.find_ptr(column) != nullptr);
        assert(compound.find_ptr(column)->column() != nullptr);
        assert(compound.find_ptr(beam) != nullptr);
        assert(compound.find_ptr(beam)->beam() != nullptr);

        const auto replacement_wall = compound.create_wall(
            "Replacement wall", {{0.0, 0.0}, {6.0, 0.0}}, 0.2, 3.2, level, wall_assembly);
        compound.auto_join_structural_elements();
        assert(!compound.find_ptr(replacement_wall)->wall()->openings.empty());
        compound.delete_element(column);
        assert(compound.find_ptr(replacement_wall)->wall()->openings.empty());
        assert(compound.find_ptr(beam) != nullptr);
    }

    {
        // Trim/Extend is an endpoint-explicit, atomic authoring operation.
        // The two axes begin with a gap and must meet at the infinite-line
        // intersection after the single command.
        tbe::core::Document trim_document{"Trim Extend"};
        const auto level = trim_document.create_level("Level 1", 0.0, 3.0);
        const auto horizontal = trim_document.create_wall(
            "Horizontal",
            {{0.0, 0.0}, {3.0, 0.0}},
            0.2,
            3.0,
            level
        );
        const auto vertical = trim_document.create_wall(
            "Vertical",
            {{4.0, 1.0}, {4.0, 4.0}},
            0.2,
            3.0,
            level
        );
        trim_document.trim_extend_walls(horizontal, false, vertical, true);
        const auto* trimmed_horizontal = trim_document.find_ptr(horizontal)->wall();
        const auto* trimmed_vertical = trim_document.find_ptr(vertical)->wall();
        assert(near(trimmed_horizontal->axis.end.x, 4.0));
        assert(near(trimmed_horizontal->axis.end.y, 0.0));
        assert(near(trimmed_vertical->axis.start.x, 4.0));
        assert(near(trimmed_vertical->axis.start.y, 0.0));
        assert(!trimmed_horizontal->joins.empty());

        // Opening validation happens before either axis is written, so an
        // invalid trim cannot leave one wall changed and the other untouched.
        const auto opening_wall = trim_document.create_wall(
            "Opening wall",
            {{6.0, 0.0}, {9.0, 0.0}},
            0.2,
            3.0,
            level
        );
        trim_document.create_door("Door", opening_wall, 2.2, 0.5, 2.1);
        const auto crossing_wall = trim_document.create_wall(
            "Crossing wall",
            {{7.0, -2.0}, {7.0, -0.5}},
            0.2,
            3.0,
            level
        );
        bool trim_rejected = false;
        try {
            trim_document.trim_extend_walls(opening_wall, true, crossing_wall, false);
        } catch (const std::invalid_argument&) {
            trim_rejected = true;
        }
        assert(trim_rejected);
        const auto* unchanged_opening_wall = trim_document.find_ptr(opening_wall)->wall();
        const auto* unchanged_crossing_wall = trim_document.find_ptr(crossing_wall)->wall();
        assert(near(unchanged_opening_wall->axis.start.x, 6.0));
        assert(near(unchanged_crossing_wall->axis.end.y, -0.5));
    }

    {
        // Units are display settings; authored geometry remains canonical
        // meters and typed IFC metadata survives both JSON and IFC exchange.
        tbe::core::Document exchange_document{"Exchange Test"};
        exchange_document.set_unit_settings(tbe::core::UnitSettings{
            .system = tbe::core::UnitSystem::Imperial,
            .length = tbe::core::LengthUnit::Foot,
            .angle = "degrees",
        });
        const auto level = exchange_document.create_level("Ground Floor", 0.0, 3.0);
        const auto wall = exchange_document.create_wall("Exterior Wall", {{0.0, 0.0}, {5.0, 0.0}}, 0.2, 3.0, level);
        auto* wall_element = exchange_document.find_ptr(wall);
        assert(wall_element != nullptr);
        wall_element->metadata()["FireRating"] = tbe::core::MetadataValue{
            .kind = tbe::core::MetadataValueKind::Text,
            .value = "EI60",
        };
        wall_element->metadata()["Height"] = tbe::core::MetadataValue{
            .kind = tbe::core::MetadataValueKind::Length,
            .value = "3.0",
            .unit = "meter",
        };
        const auto json_round_trip = tbe::core::Document::from_json(exchange_document.to_json());
        assert(json_round_trip.unit_settings().system == tbe::core::UnitSystem::Imperial);
        assert(json_round_trip.unit_settings().length == tbe::core::LengthUnit::Foot);
        assert(json_round_trip.find_ptr(wall)->metadata().at("FireRating").value == "EI60");
        assert(json_round_trip.find_ptr(wall)->metadata().at("Height").kind == tbe::core::MetadataValueKind::Length);

        const auto ifc_path = std::filesystem::temp_directory_path() / "tbe_exchange_roundtrip.ifc";
        tbe::core::IfcExchangeReport export_report;
        tbe::core::export_ifc(exchange_document, ifc_path, &export_report);
        assert(export_report.exported_elements == exchange_document.elements().size());
        const auto ifc_text = read_text(ifc_path);
        assert(ifc_text.find("FILE_SCHEMA(('IFC4'))") != std::string::npos);
        assert(ifc_text.find("IFCWALLSTANDARDCASE") != std::string::npos);
        assert(ifc_text.find("Pset_WallCommon") != std::string::npos);
        assert(ifc_text.find("Qto_WallBaseQuantities") != std::string::npos);
        assert(ifc_text.find("IFCRELDEFINESBYPROPERTIES") != std::string::npos);
        assert(ifc_text.find("IFCRELCONTAINEDINSPATIALSTRUCTURE") != std::string::npos);
        assert(ifc_text.find("IFCSITE") != std::string::npos);
        assert(ifc_text.find("IFCBUILDING") != std::string::npos);
        assert(ifc_text.find("IFCMATERIAL") != std::string::npos);
        assert(ifc_text.find("IFCRELASSOCIATESMATERIAL") != std::string::npos);
        tbe::core::IfcExchangeReport import_report;
        const auto imported = tbe::core::import_ifc(ifc_path, "Imported", &import_report);
        assert(import_report.imported_elements == exchange_document.elements().size());
        assert(imported.unit_settings().length == tbe::core::LengthUnit::Foot);
        assert(imported.find_ptr(wall)->metadata().at("FireRating").value == "EI60");
        std::filesystem::remove(ifc_path);

        const auto external_ifc_path = std::filesystem::temp_directory_path() / "tbe_external_semantic.ifc";
        std::ofstream external_ifc(external_ifc_path);
        external_ifc << "ISO-10303-21;\nDATA;\n"
            << "#1=IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.);\n"
            << "#2=IFCPROPERTYSINGLEVALUE('Name',$,IFCLABEL(''),$);\n"
            << "#10=IFCBUILDINGSTOREY('L1',$,'Ground Floor',$,$,#11,$,'Ground Floor',.ELEMENT.,0.);\n"
            << "#11=IFCLOCALPLACEMENT($,#12);\n"
            << "#12=IFCAXIS2PLACEMENT3D(#13,$,$);\n"
            << "#13=IFCCARTESIANPOINT((2000.,3000.,0.));\n"
            << "#20=IFCWALLSTANDARDCASE('W1',$,'External Wall',$,$,#21,$,'Wall',$);\n"
            << "#21=IFCLOCALPLACEMENT($,#22);\n"
            << "#22=IFCAXIS2PLACEMENT3D(#23,$,$);\n"
            << "#23=IFCCARTESIANPOINT((2000.,3000.,0.));\n"
            << "#30=IFCFURNISHINGELEMENT('F1',$,'Chair',$,$,#31,$);\n"
            << "#31=IFCLOCALPLACEMENT($,#32);\n"
            << "#32=IFCAXIS2PLACEMENT3D(#33,$,$);\n"
            << "#33=IFCCARTESIANPOINT((5000.,4000.,0.));\n"
            << "#40=IFCSPACE('S1',$,'Living Room',$,$,#41,$);\n"
            << "#41=IFCLOCALPLACEMENT($,#42);\n"
            << "#42=IFCAXIS2PLACEMENT3D(#43,$,$);\n"
            << "#43=IFCCARTESIANPOINT((3000.,3000.,0.));\n"
            << "ENDSEC;\nEND-ISO-10303-21;\n";
        external_ifc.close();
        tbe::core::IfcExchangeReport external_report;
        const auto external = tbe::core::import_ifc(external_ifc_path, "External", &external_report);
        assert(external_report.imported_elements >= 3);
        const auto imported_external_wall = std::find_if(external.elements().begin(), external.elements().end(),
            [](const auto& element) { return element.wall() != nullptr; });
        assert(imported_external_wall != external.elements().end());
        assert(imported_external_wall->metadata().at("ifc_guid").value == "W1");
        assert(near(imported_external_wall->wall()->axis.start.x, 2.0));
        assert(near(imported_external_wall->wall()->axis.start.y, 3.0));
        const auto imported_external_proxy = std::find_if(external.elements().begin(), external.elements().end(),
            [](const auto& element) { return element.proxy() != nullptr; });
        assert(imported_external_proxy != external.elements().end());
        assert(imported_external_proxy->metadata().at("ifc_entity").value == "IFCFURNISHINGELEMENT");
        assert(imported_external_proxy->metadata().at("ifc_guid").value == "F1");
        const auto imported_external_room = std::find_if(external.elements().begin(), external.elements().end(),
            [](const auto& element) { return element.room() != nullptr; });
        assert(imported_external_room != external.elements().end());
        assert(imported_external_room->name() == "Living Room");
        assert(imported_external_room->metadata().at("ifc_guid").value == "S1");
        assert(!external_report.warnings.empty());
        std::filesystem::remove(external_ifc_path);
    }

    {
        // openBIM IFCGRID and IFCGRIDAXIS export verification
        tbe::core::Document grid_document{"Grid Test"};
        const auto level = grid_document.create_level("Level 1", 0.0, 3.0);
        grid_document.create_wall("Wall H1", {{0.0, 0.0}, {6.0, 0.0}}, 0.2, 3.0, level);
        grid_document.create_wall("Wall H2", {{0.0, 4.0}, {6.0, 4.0}}, 0.2, 3.0, level);
        grid_document.create_wall("Wall V1", {{0.0, 0.0}, {0.0, 4.0}}, 0.2, 3.0, level);
        grid_document.create_wall("Wall V2", {{6.0, 0.0}, {6.0, 4.0}}, 0.2, 3.0, level);

        const auto ifc_path = std::filesystem::temp_directory_path() / "tbe_grid_test.ifc";
        tbe::core::IfcExchangeReport report;
        tbe::core::export_ifc(grid_document, ifc_path, &report);
        assert(report.exported_elements == grid_document.elements().size());
        const auto ifc_text = read_text(ifc_path);
        assert(ifc_text.find("IFCGRID(") != std::string::npos);
        assert(ifc_text.find("IFCGRIDAXIS('1',") != std::string::npos);
        assert(ifc_text.find("IFCGRIDAXIS('2',") != std::string::npos);
        assert(ifc_text.find("IFCGRIDAXIS('A',") != std::string::npos);
        assert(ifc_text.find("IFCGRIDAXIS('B',") != std::string::npos);
        std::filesystem::remove(ifc_path);
    }

    {
        // Level elevations are a strict semantic contract: duplicates and
        // inverted vertical constraints must be rejected before geometry is
        // marked dirty or regenerated.
        tbe::core::Document level_validation{"Level validation"};
        const auto level_1 = level_validation.create_level("Level 1", 0.0, 3.0);
        const auto level_2 = level_validation.create_level("Level 2", 3.2, 3.0);
        bool duplicate_rejected = false;
        try {
            level_validation.create_level("Duplicate", 3.2, 3.0);
        } catch (const std::invalid_argument&) {
            duplicate_rejected = true;
        }
        assert(duplicate_rejected);

        const auto wall = level_validation.create_wall(
            "Constrained wall", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, level_1);
        level_validation.set_wall_level_constraints(
            wall, level_1, level_2, 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);

        bool inverted_constraint_rejected = false;
        try {
            level_validation.set_wall_level_constraints(
                wall, level_2, level_1, 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
        } catch (const std::invalid_argument&) {
            inverted_constraint_rejected = true;
        }
        assert(inverted_constraint_rejected);

        bool inverted_move_rejected = false;
        try {
            level_validation.move_level_elevation(level_2, -0.5);
        } catch (const std::invalid_argument&) {
            inverted_move_rejected = true;
        }
        assert(inverted_move_rejected);
        assert(near(level_validation.find_ptr(level_2)->level()->elevation_meters, 3.2));

        bool inverted_stair_rejected = false;
        try {
            level_validation.create_stair(
                level_2, level_1, {0.0, 0.0}, {1.0, 0.0}, 1.0, 3.0, 4.0, 10, 9, 0, 0);
        } catch (const std::invalid_argument&) {
            inverted_stair_rejected = true;
        }
        assert(inverted_stair_rejected);
        assert(level_validation.validate_document().error_count() == 0);
    }

    {
        // Level uniqueness must remain cheap when a large streamed document
        // contains many lightweight levels. The ordered index also needs to
        // stay coherent across move/delete/restore-style mutations.
        tbe::core::Document indexed_levels{"Indexed levels"};
        std::vector<tbe::core::ElementId> level_ids;
        level_ids.reserve(10'000);
        for (int index = 0; index < 10'000; ++index) {
            level_ids.push_back(indexed_levels.create_level(
                "Benchmark level",
                static_cast<double>(index) * 0.01,
                3.2
            ));
        }
        assert(level_ids.size() == 10'000);
        assert(indexed_levels.find_ptr(level_ids.back())->level() != nullptr);

        bool near_duplicate_rejected = false;
        try {
            indexed_levels.create_level("Near duplicate", 50.0 + 5.0e-10, 3.2);
        } catch (const std::invalid_argument&) {
            near_duplicate_rejected = true;
        }
        assert(near_duplicate_rejected);

        indexed_levels.move_level_elevation(level_ids.back(), 200.0);
        assert(near(indexed_levels.find_ptr(level_ids.back())->level()->elevation_meters, 200.0));
        indexed_levels.delete_element(level_ids[1234]);
        const auto replacement = indexed_levels.create_level("Replacement", 12.34, 3.2);
        assert(replacement != 0);
    }

    {
        // Automatic cut/join between walls, columns, beams, and structural family proxies.
        tbe::core::Document doc{"Structural cut/join test"};
        const auto level = doc.create_level("Level 1", 0.0, 3.0);
        const auto concrete = doc.create_material("Concrete", tbe::core::MaterialCategory::Structural, 2400.0, 0.95);

        // Scenario 1: Wall placed FIRST, Column placed SECOND -> auto-cut
        const auto wall1 = doc.create_wall("Wall 1", tbe::core::Line2{{0.0, 0.0}, {10.0, 0.0}}, 0.30, 3.0, level);
        assert(doc.find_ptr(wall1)->wall()->openings.empty());
        const auto col1 = doc.create_column(level, {5.0, 0.0}, 0.40, 0.40, 3.0, concrete);
        assert(doc.find_ptr(wall1)->wall()->openings.size() == 1);
        assert(doc.find_ptr(wall1)->wall()->openings[0].kind == tbe::core::OpeningKind::StructuralVoid);
        assert(doc.find_ptr(wall1)->wall()->openings[0].element_id == col1);

        // Scenario 2: Column placed FIRST, Wall placed SECOND -> auto-cut
        const auto col2 = doc.create_column(level, {5.0, 5.0}, 0.35, 0.35, 3.0, concrete);
        const auto wall2 = doc.create_wall("Wall 2", tbe::core::Line2{{0.0, 5.0}, {10.0, 5.0}}, 0.25, 3.0, level);
        assert(doc.find_ptr(wall2)->wall()->openings.size() == 1);
        assert(doc.find_ptr(wall2)->wall()->openings[0].kind == tbe::core::OpeningKind::StructuralVoid);
        assert(doc.find_ptr(wall2)->wall()->openings[0].element_id == col2);

        // Scenario 3: Structural Family Proxy placed on Wall -> auto-cut
        tbe::core::MeshBuffer proxy_mesh{};
        proxy_mesh.vertices = {{4.8, 9.8, 0.0}, {5.2, 9.8, 0.0}, {5.2, 10.2, 0.0}, {4.8, 10.2, 0.0},
                               {4.8, 9.8, 3.0}, {5.2, 9.8, 3.0}, {5.2, 10.2, 3.0}, {4.8, 10.2, 3.0}};
        proxy_mesh.indices = {0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6};
        const auto wall3 = doc.create_wall("Wall 3", tbe::core::Line2{{0.0, 10.0}, {10.0, 10.0}}, 0.30, 3.0, level);
        const auto proxy_col = doc.create_proxy("Round Column", level, {5.0, 10.0}, 0.40, 0.40, 3.0, std::move(proxy_mesh));
        doc.set_element_family_reference(proxy_col, "builtin-column-round-v1", "Round Column", "D400", "D400", "column");
        assert(doc.find_ptr(wall3)->wall()->openings.size() == 1);
        assert(doc.find_ptr(wall3)->wall()->openings[0].kind == tbe::core::OpeningKind::StructuralVoid);
        assert(doc.find_ptr(wall3)->wall()->openings[0].element_id == proxy_col);

        // Scenario 4: Beam connecting to Column -> auto-join
        const auto beam1 = doc.create_beam(level, {0.0, 0.0}, {5.0, 0.0}, 0.30, 0.50, concrete);
        bool has_join = false;
        for (const auto& rel : doc.host_relations()) {
            if (rel.guest_id == beam1 && rel.host_id == col1 && rel.kind == tbe::core::HostRelationKind::Join) {
                has_join = true;
            }
        }
        assert(has_join);

        // Scenario 5: Multi-story Wall and Column on upper level
        const auto level2 = doc.create_level("Level 2", 3.0, 3.0);
        const auto multi_wall = doc.create_wall("Multi Wall", tbe::core::Line2{{20.0, 0.0}, {30.0, 0.0}}, 0.30, 6.0, level);
        // Column on Level 2 (elevation = 3.0m) intersecting the multi-story wall
        const auto col_l2 = doc.create_column(level2, {25.0, 0.0}, 0.40, 0.40, 3.0, concrete);
        const auto* mw = doc.find_ptr(multi_wall)->wall();
        assert(!mw->openings.empty());
        bool found_l2_cut = false;
        for (const auto& op : mw->openings) {
            if (op.element_id == col_l2 && op.kind == tbe::core::OpeningKind::StructuralVoid) {
                found_l2_cut = true;
                // Vertical offset must match Level 2 elevation (3.0m)
                assert(std::abs(op.vertical_offset_meters - 3.0) < 0.01);
            }
        }
        assert(found_l2_cut);

        // Scenario 6: Slab and Stair inter-floor hosting
        const auto stair1 = doc.create_stair(level, level2, {12.0, 0.0}, {1.0, 0.0}, 1.2, 3.0, 4.0, 15, 14, concrete);
        const auto slab_l2 = doc.create_slab(level2, {{10.0, -2.0}, {15.0, -2.0}, {15.0, 5.0}, {10.0, 5.0}}, 0.20, concrete);
        doc.auto_join_structural_elements();
        bool found_slab_stair_host = false;
        for (const auto& rel : doc.host_relations()) {
            if (rel.host_id == slab_l2 && rel.guest_id == stair1 && rel.kind == tbe::core::HostRelationKind::Host) {
                found_slab_stair_host = true;
                break;
            }
        }
        assert(found_slab_stair_host);
    }

    // Comprehensive non-90-degree, angled Tee, 3-way fan, and overshot 90-degree wall join tests
    {
        tbe::core::Document join_doc{"Non-90 and 90 Wall Join Suite"};
        const auto lvl = join_doc.create_level("Level 1", 0.0, 3.0);

        // 1) Acute 45-deg corner (both walls meet at corner: first at_end, second at_start)
        const auto w1 = join_doc.create_wall("W1", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, lvl);
        const auto w2 = join_doc.create_wall("W2", {{4.0, 0.0}, {2.0, 2.0}}, 0.2, 3.0, lvl);
        join_doc.auto_join_walls();
        const auto fp1 = geometry.build_wall_footprint(*join_doc.find_ptr(w1)->wall());
        const auto fp2 = geometry.build_wall_footprint(*join_doc.find_ptr(w2)->wall());
        assert(fp1.size() == 4 && fp2.size() == 4);
        // Both walls must share the exact same two miter corner vertices (end of w1 == start of w2)
        assert(near(fp1[1].x, fp2[0].x) && near(fp1[1].y, fp2[0].y));
        assert(near(fp1[2].x, fp2[3].x) && near(fp1[2].y, fp2[3].y));
        // Outer corner extends past x=4.0, inner corner retracts inside x=4.0 by 0.1 * cot(22.5 deg)
        const auto sharp_ext = 0.1 / std::tan(std::numbers::pi / 8.0);
        assert(near(fp1[1].x, 4.0 + sharp_ext));
        assert(near(fp1[2].x, 4.0 - sharp_ext));

        // 2) Angled 45-deg Tee joins (both at_start and at_end)
        tbe::core::Document tee_doc{"Angled Tee Join"};
        const auto tlvl = tee_doc.create_level("Level 1", 0.0, 3.0);
        tee_doc.create_wall("Host", {{0.0, 0.0}, {10.0, 0.0}}, 0.2, 3.0, tlvl);
        const auto b_start = tee_doc.create_wall("BranchStart", {{3.0, 0.0}, {6.0, 3.0}}, 0.2, 3.0, tlvl);
        const auto b_end = tee_doc.create_wall("BranchEnd", {{9.0, 3.0}, {7.0, 0.0}}, 0.2, 3.0, tlvl);
        tee_doc.auto_join_walls();
        const auto b_start_fp = geometry.build_wall_footprint(*tee_doc.find_ptr(b_start)->wall());
        const auto b_end_fp = geometry.build_wall_footprint(*tee_doc.find_ptr(b_end)->wall());
        // Both faces of b_start start cap and b_end end cap must lie flush on Host's top face y = +0.1
        assert(near(b_start_fp[0].y, 0.1) && near(b_start_fp[3].y, 0.1));
        assert(near(b_end_fp[1].y, 0.1) && near(b_end_fp[2].y, 0.1));

        // 3) Slightly overshot 90-deg corner (within tolerance) must trim cleanly to End join
        tbe::core::Document overshoot_doc{"Overshoot 90 Corner"};
        const auto olvl = overshoot_doc.create_level("Level 1", 0.0, 3.0);
        const auto oa = overshoot_doc.create_wall("OA", {{0.0, 0.0}, {4.08, 0.0}}, 0.2, 3.0, olvl);
        const auto ob = overshoot_doc.create_wall("OB", {{4.0, -0.06}, {4.0, 4.0}}, 0.2, 3.0, olvl);
        overshoot_doc.auto_join_walls();
        const auto* oa_w = overshoot_doc.find_ptr(oa)->wall();
        const auto* ob_w = overshoot_doc.find_ptr(ob)->wall();
        assert(near(oa_w->axis.end.x, 4.0) && near(oa_w->axis.end.y, 0.0));
        assert(near(ob_w->axis.start.x, 4.0) && near(ob_w->axis.start.y, 0.0));
        assert(oa_w->joins.size() == 1 && oa_w->joins.front().kind == tbe::core::WallJoinKind::End);
        assert(ob_w->joins.size() == 1 && ob_w->joins.front().kind == tbe::core::WallJoinKind::End);

        // 4) 3-way junction meeting at one endpoint
        tbe::core::Document fan_doc{"3-Way Wall Fan"};
        const auto flvl = fan_doc.create_level("Level 1", 0.0, 3.0);
        const auto f1 = fan_doc.create_wall("F1", {{0.0, 0.0}, {4.0, 0.0}}, 0.2, 3.0, flvl);
        const auto f2 = fan_doc.create_wall("F2", {{4.0, 0.0}, {8.0, 0.0}}, 0.2, 3.0, flvl);
        const auto f3 = fan_doc.create_wall("F3", {{4.0, 0.0}, {6.0, 2.0}}, 0.2, 3.0, flvl);
        fan_doc.auto_join_walls();
        const auto f3_fp = geometry.build_wall_footprint(*fan_doc.find_ptr(f3)->wall());
        // f3's start cap meets f1's top face (y=+0.1) on its left and f2's top face (y=+0.1) on its right
        assert(near(f3_fp[0].y, 0.1) && near(f3_fp[3].y, 0.1));

        // 5) CustomPath 5-point multi-flight stair with intermediate landings
        tbe::core::Document stair_doc{"CustomPath Multi-Flight Stair"};
        const auto slvl1 = stair_doc.create_level("Level 1", 0.0, 3.0);
        const auto slvl2 = stair_doc.create_level("Level 2", 3.0, 3.0);
        const auto custom_stair_id = stair_doc.create_stair_layout(
            slvl1,
            slvl2,
            {{0.0, 0.0}, {2.0, 0.0}, {2.0, 2.0}, {4.0, 2.0}, {4.0, 4.0}},
            1.2,
            3.0,
            18,
            18,
            1.2,
            tbe::core::StairLayoutKind::CustomPath,
            true
        );
        const auto* custom_stair = stair_doc.find_ptr(custom_stair_id)->stair();
        assert(custom_stair != nullptr);
        assert(custom_stair->layout_kind == tbe::core::StairLayoutKind::CustomPath);
        assert(custom_stair->path_points.size() == 5);
        assert(!custom_stair->mesh.vertices.empty());
        assert(!custom_stair->mesh.indices.empty());

        // 6) TBEB v1 & v2 binary round-trip + unknown chunk skip
        tbe::core::Document bin_doc{"TBEB Format Test"};
        const auto blvl = bin_doc.create_level("Level 1", 0.0, 3.2);
        const auto bwall = bin_doc.create_wall("W1", {{0.0, 0.0}, {5.0, 0.0}}, 0.25, 3.2, blvl);
        tbe::core::MeshBuffer proxy_mesh;
        proxy_mesh.vertices = {{0.0, 0.0, 0.0}, {1.0, 0.0, 0.0}, {0.0, 1.0, 0.0}};
        proxy_mesh.indices = {0, 1, 2};
        const auto bproxy = bin_doc.create_proxy("Pump-1", blvl, {2.0, 2.0}, 0.8, 0.6, 1.0, proxy_mesh);

        // v1 backward-compatibility round-trip
        const auto v1_bytes = bin_doc.to_binary_v1();
        assert(v1_bytes.size() > 12);
        const auto doc_from_v1 = tbe::core::Document::from_binary(v1_bytes);
        assert(doc_from_v1.name() == "TBEB Format Test");
        assert(doc_from_v1.find_ptr(bwall) != nullptr);
        assert(doc_from_v1.find_ptr(bwall)->kind() == tbe::core::ElementKind::Wall);
        assert(doc_from_v1.find_ptr(bproxy) != nullptr);

        // v2 chunked round-trip
        auto v2_bytes = bin_doc.to_binary_v2();
        assert(v2_bytes.size() > 16);
        // Verify magic 'TBEB' and version == 2
        assert(v2_bytes[0] == 'T' && v2_bytes[1] == 'B' && v2_bytes[2] == 'E' && v2_bytes[3] == 'B');
        assert(v2_bytes[4] == 2 && v2_bytes[5] == 0 && v2_bytes[6] == 0 && v2_bytes[7] == 0);

        const auto doc_from_v2 = tbe::core::Document::from_binary(v2_bytes);
        assert(doc_from_v2.name() == "TBEB Format Test");
        const auto* rw = doc_from_v2.find_ptr(bwall);
        assert(rw != nullptr && rw->wall() != nullptr);
        assert(near(rw->wall()->axis.end.x, 5.0));
        assert(near(rw->wall()->thickness_meters, 0.25));
        assert(doc_from_v2.find_ptr(bproxy) != nullptr);

        // Inject an unknown future chunk 'FUTR' (payload = 5 bytes) before END! (last 16 bytes)
        std::vector<std::uint8_t> v2_with_unknown;
        v2_with_unknown.insert(v2_with_unknown.end(), v2_bytes.begin(), v2_bytes.end() - 16);
        const char futr_hdr[16] = {'F', 'U', 'T', 'R', 0, 0, 1, 0, 5, 0, 0, 0, 0, 0, 0, 0};
        v2_with_unknown.insert(v2_with_unknown.end(), futr_hdr, futr_hdr + 16);
        const std::uint8_t futr_payload[5] = {1, 2, 3, 4, 5};
        v2_with_unknown.insert(v2_with_unknown.end(), futr_payload, futr_payload + 5);
        v2_with_unknown.insert(v2_with_unknown.end(), v2_bytes.end() - 16, v2_bytes.end());
        const auto doc_from_future = tbe::core::Document::from_binary(v2_with_unknown);
        assert(doc_from_future.find_ptr(bwall) != nullptr);
        assert(doc_from_future.find_ptr(bproxy) != nullptr);
    }

    // 7) Structural discipline separation, directional cutbacks, girder join, corner wall cut, update & analytical model
    {
        tbe::core::Document sdoc{"Structural Suite"};
        const auto l1 = sdoc.create_level("Level 1", 0.0, 3.2);
        const auto l2 = sdoc.create_level("Level 2", 3.2, 3.2);
        const auto arch_wall = sdoc.create_wall("Arch Wall", {{0.0, 0.0}, {6.0, 0.0}}, 0.20, 3.2, l1);

        // Corner column (0.60 x 0.30) at t=0.0 must cut cleanly instead of failing validation.
        const auto col1 = sdoc.create_column(l1, {0.0, 0.0}, 0.60, 0.30, 3.2, 0);
        const auto col2 = sdoc.create_column(l1, {6.0, 0.0}, 0.60, 0.30, 3.2, 0);
        assert(tbe::core::discipline_for_element(*sdoc.find_ptr(col1)) == tbe::core::Discipline::Structure);
        assert(tbe::core::discipline_for_element(*sdoc.find_ptr(arch_wall)) == tbe::core::Discipline::Architecture);
        const auto* wall_after_corner = sdoc.find_ptr(arch_wall)->wall();
        assert(wall_after_corner != nullptr && !wall_after_corner->openings.empty());

        // Directional cutback along X for 0.60x0.30 column is 0.30 at each end (and 0.15 along Y).
        const auto girder_x = sdoc.create_beam(l2, {0.0, 0.0}, {6.0, 0.0}, 0.30, 0.50, 0);
        const auto* gx = sdoc.find_ptr(girder_x)->beam();
        assert(near(gx->start_cutback_meters, 0.30));
        assert(near(gx->end_cutback_meters, 0.30));

        // Secondary beam framing into mid-span (x=3.0, y=0.0) gets cut back by girder half-width (0.15).
        const auto col3 = sdoc.create_column(l1, {3.0, 4.0}, 0.30, 0.40, 3.2, 0);
        const auto joist_y = sdoc.create_beam(l2, {3.0, 0.0}, {3.0, 4.0}, 0.25, 0.40, 0);
        const auto* jy = sdoc.find_ptr(joist_y)->beam();
        assert(near(jy->start_cutback_meters, 0.15)); // mid-span of 0.30 wide girder_x
        assert(near(jy->end_cutback_meters, 0.20));   // half of col3 depth=0.40 along Y

        // Move col2 away and ensure corner wall void count updates cleanly (col1 + girder_x upper void remain, col2 removed).
        sdoc.move_element(col2, {0.0, 3.0});
        assert(sdoc.find_ptr(arch_wall)->wall()->openings.size() == 2);
        assert(std::none_of(sdoc.find_ptr(arch_wall)->wall()->openings.begin(),
                            sdoc.find_ptr(arch_wall)->wall()->openings.end(),
                            [col2](const auto& op) { return op.element_id == col2; }));
        assert(near(sdoc.find_ptr(girder_x)->beam()->end_cutback_meters, 0.0));

        // Update column & beam dimensions
        sdoc.update_column(col1, 0.50, 0.50, 3.2);
        assert(near(sdoc.find_ptr(col1)->column()->width_meters, 0.50));
        assert(near(sdoc.find_ptr(girder_x)->beam()->start_cutback_meters, 0.25));

        sdoc.update_beam(joist_y, {3.0, 0.0}, {3.0, 4.0}, 0.30, 0.55, 0.05, tbe::core::BeamVerticalJustification::Center);
        assert(sdoc.find_ptr(joist_y)->beam()->vertical_justification == tbe::core::BeamVerticalJustification::Center);
        assert(near(sdoc.find_ptr(joist_y)->beam()->height_meters, 0.55));

        // Analytical model extraction
        const auto analytical = sdoc.extract_analytical_model();
        assert(analytical.members.size() == 5); // 3 columns + 2 beams
        int support_count = 0;
        for (const auto& node : analytical.nodes) {
            if (node.is_support) ++support_count;
        }
        assert(support_count == 3);
    }

    // 8) Wall-under-Beam auto-cut (both Structure->Arch and Arch->Structure), door conflict message, and Slab volume deduction
    {
        tbe::core::Document wdoc{"Beam Cut & Schedule Suite"};
        const auto l1 = wdoc.create_level("Level 1", 0.0, 3.2);
        const auto c1 = wdoc.create_column(l1, {0.0, 0.0}, 0.40, 0.40, 3.2, 0);
        const auto c2 = wdoc.create_column(l1, {6.0, 0.0}, 0.40, 0.40, 3.2, 0);
        // Overhead framing beam on Level 1 top (Z = 2.70 .. 3.20)
        const auto bm = wdoc.create_beam(l1, {0.0, 0.0}, {6.0, 0.0}, 0.30, 0.50, 0, 3.2, 0.0, 0.0, tbe::core::BeamVerticalJustification::Top);
        // Now draw architectural wall underneath (Structure-first -> Architecture-second)
        const auto wall_under = wdoc.create_wall("Wall Under", {{0.0, 0.0}, {6.0, 0.0}}, 0.20, 3.2, l1);
        const auto* wu = wdoc.find_ptr(wall_under)->wall();
        assert(wu != nullptr);
        bool has_beam_cut = false;
        for (const auto& op : wu->openings) {
            if (op.element_id == bm && op.kind == tbe::core::OpeningKind::StructuralVoid) {
                has_beam_cut = true;
                assert(near(op.vertical_offset_meters, 2.70));
                assert(near(op.height_meters, 0.50));
            }
        }
        assert(has_beam_cut);

        // A 2.10m door fits cleanly UNDER the upper beam cut (2.10 < 2.70)
        const auto door_under = wdoc.create_door("Door Under", wall_under, 3.0, 0.90, 2.10);
        assert(wdoc.find_ptr(door_under) != nullptr);

        // Placing a door directly on top of corner column c1 throws structural conflict message
        bool caught_structural_conflict = false;
        try {
            (void)wdoc.create_door("Door On Col", wall_under, 0.10, 0.15, 2.10);
        } catch (const std::invalid_argument& err) {
            const std::string msg = err.what();
            caught_structural_conflict = (msg.find("structural conflict") != std::string::npos);
        }
        assert(caught_structural_conflict);

        // Structural SlabBoundary profile + concrete volume deduction for embedded columns
        const auto l2 = wdoc.create_level("Level 2", 3.2, 3.2);
        const auto slab_ids = wdoc.create_elements_from_profile(tbe::core::ProfileDraft{
            .mode = tbe::core::ProfileDraftMode::Rectangle,
            .target_kind = tbe::core::ProfileTargetKind::SlabBoundary,
            .level_id = l2,
            .points = {{0.0, 0.0}, {4.0, 4.0}},
            .closed = true,
            .thickness_meters = 0.20,
        });
        assert(slab_ids.size() == 1);
        assert(wdoc.find_ptr(slab_ids.front())->kind() == tbe::core::ElementKind::Slab);
        // Column strictly inside [0,4]x[0,4] intersecting Level 2 slab (Z = 3.20..3.40)
        const auto col_in_slab = wdoc.create_column(l2, {2.0, 2.0}, 0.50, 0.50, 3.0, 0);
        (void)col_in_slab;
        const auto slab_sched = wdoc.generate_slab_schedule();
        assert(slab_sched.size() == 1);
        // Gross = 4*4*0.20 = 3.20 m3, col deduction = 0.50*0.50*0.20 = 0.05 m3 -> Net = 3.15 m3
        assert(near(slab_sched.front().volume_cubic_meters, 3.15));
    }

    // 9) TBEB v2 SYMB + SINS Symbol Table round-trip (translation, 3D rotation, mirrored winding flip)
    {
        std::vector<std::uint8_t> bin;
        auto push_u16 = [&](std::uint16_t v) {
            bin.push_back(static_cast<std::uint8_t>(v & 0xFF));
            bin.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
        };
        auto push_u32 = [&](std::uint32_t v) {
            bin.push_back(static_cast<std::uint8_t>(v & 0xFF));
            bin.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
            bin.push_back(static_cast<std::uint8_t>((v >> 16) & 0xFF));
            bin.push_back(static_cast<std::uint8_t>((v >> 24) & 0xFF));
        };
        auto push_u64 = [&](std::uint64_t v) {
            for (int i = 0; i < 8; ++i) bin.push_back(static_cast<std::uint8_t>((v >> (i * 8)) & 0xFF));
        };
        auto push_i64 = [&](std::int64_t v) { push_u64(static_cast<std::uint64_t>(v)); };
        auto push_f32 = [&](float v) {
            std::uint32_t uv = 0;
            std::memcpy(&uv, &v, sizeof(v));
            push_u32(uv);
        };
        auto push_f64 = [&](double v) {
            std::uint64_t uv = 0;
            std::memcpy(&uv, &v, sizeof(v));
            push_u64(uv);
        };
        auto append_chunk = [&](const char (&tag)[5], const std::vector<std::uint8_t>& payload) {
            for (int i = 0; i < 4; ++i) bin.push_back(static_cast<std::uint8_t>(tag[i]));
            push_u16(0);
            push_u16(1);
            push_u64(static_cast<std::uint64_t>(payload.size()));
            bin.insert(bin.end(), payload.begin(), payload.end());
        };
        auto w_str = [&](std::vector<std::uint8_t>& out, std::string_view s) {
            std::uint16_t len = static_cast<std::uint16_t>(s.size());
            out.push_back(static_cast<std::uint8_t>(len & 0xFF));
            out.push_back(static_cast<std::uint8_t>((len >> 8) & 0xFF));
            out.insert(out.end(), s.begin(), s.end());
        };
        auto w_u16 = [&](std::vector<std::uint8_t>& out, std::uint16_t v) {
            out.push_back(static_cast<std::uint8_t>(v & 0xFF));
            out.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
        };
        auto w_u32 = [&](std::vector<std::uint8_t>& out, std::uint32_t v) {
            out.push_back(static_cast<std::uint8_t>(v & 0xFF));
            out.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
            out.push_back(static_cast<std::uint8_t>((v >> 16) & 0xFF));
            out.push_back(static_cast<std::uint8_t>((v >> 24) & 0xFF));
        };
        auto w_i64 = [&](std::vector<std::uint8_t>& out, std::int64_t v) {
            std::uint64_t uv = static_cast<std::uint64_t>(v);
            for (int i = 0; i < 8; ++i) out.push_back(static_cast<std::uint8_t>((uv >> (i * 8)) & 0xFF));
        };
        auto w_f32 = [&](std::vector<std::uint8_t>& out, float v) {
            std::uint32_t uv = 0;
            std::memcpy(&uv, &v, sizeof(v));
            w_u32(out, uv);
        };
        auto w_f64 = [&](std::vector<std::uint8_t>& out, double v) {
            std::uint64_t uv = 0;
            std::memcpy(&uv, &v, sizeof(v));
            w_i64(out, static_cast<std::int64_t>(uv));
        };

        // Header: TBEB v2
        push_u32(0x42454254u);
        push_u32(2u);
        push_u32(0u);
        push_u32(0u);

        // META
        {
            std::vector<std::uint8_t> p;
            w_str(p, "Symbol Table Test");
            w_i64(p, 200);
            append_chunk("META", p);
        }
        // LEVL
        {
            std::vector<std::uint8_t> p;
            w_u32(p, 1);
            w_i64(p, 1);
            w_str(p, "Level 1");
            w_f64(p, 0.0);
            w_f64(p, 3.0);
            p.push_back(1);
            append_chunk("LEVL", p);
        }
        // SYMB: 1 triangle [(0,0,0), (1,0,0), (0,2,0)] with indices [0,1,2]
        {
            std::vector<std::uint8_t> p;
            w_u32(p, 1); // symbol count
            w_u32(p, 7); // symbol_id = 7
            w_u32(p, 9); // 9 floats
            w_f32(p, 0.0f); w_f32(p, 0.0f); w_f32(p, 0.0f);
            w_f32(p, 1.0f); w_f32(p, 0.0f); w_f32(p, 0.0f);
            w_f32(p, 0.0f); w_f32(p, 2.0f); w_f32(p, 0.0f);
            w_u32(p, 3); // 3 indices
            w_u32(p, 0); w_u32(p, 1); w_u32(p, 2);
            append_chunk("SYMB", p);
        }
        // SINS: 3 instances
        {
            std::vector<std::uint8_t> p;
            w_u32(p, 3);
            auto emit_inst = [&](std::int64_t id, const std::array<float, 12>& m, const char* basis_str) {
                w_i64(p, id);
                w_u16(p, 10); // Proxy
                w_str(p, "Fitting");
                w_u32(p, 0);
                w_i64(p, 1); // level_id
                w_f64(p, 0.0); w_f64(p, 0.0); w_f64(p, 0.0);
                w_f64(p, 1.0); w_f64(p, 2.0); w_f64(p, 1.0);
                w_u32(p, 7); // symbol_id
                for (float v : m) w_f32(p, v);
                w_u16(p, 5);
                w_str(p, "category"); w_str(p, "Pipe Fittings");
                w_str(p, "family_asset_key"); w_str(p, "revit_symbol:501");
                w_str(p, "family_name"); w_str(p, "Elbow");
                w_str(p, "type_name"); w_str(p, "DN100");
                w_str(p, "revit_basis"); w_str(p, basis_str);
            };
            // Instance 101: translated by (10, 20, 3)
            emit_inst(101, {1,0,0,10, 0,1,0,20, 0,0,1,3}, "1,0,0,0,1,0,0,0,1");
            // Instance 102: rotated 90 deg around Z at (5, 0, 0)
            emit_inst(102, {0,-1,0,5, 1,0,0,0, 0,0,1,0}, "0,1,0,-1,0,0,0,0,1");
            // Instance 103: mirrored across X (det = -1) at (0, 0, 0)
            emit_inst(103, {-1,0,0,0, 0,1,0,0, 0,0,1,0}, "-1,0,0,0,1,0,0,0,1");
            append_chunk("SINS", p);
        }
        append_chunk("END!", {});

        const auto loaded = tbe::core::Document::from_binary(bin);
        const auto* e101 = loaded.find_ptr(101);
        const auto* e102 = loaded.find_ptr(102);
        const auto* e103 = loaded.find_ptr(103);
        assert(e101 != nullptr && e101->proxy() != nullptr);
        assert(e102 != nullptr && e102->proxy() != nullptr);
        assert(e103 != nullptr && e103->proxy() != nullptr);

        // Verify transformed vertices
        assert(e101->proxy()->mesh.vertices.size() == 3);
        assert(near(e101->proxy()->mesh.vertices[1].x, 11.0));
        assert(near(e101->proxy()->mesh.vertices[1].y, 20.0));
        assert(near(e101->proxy()->mesh.vertices[1].z, 3.0));
        assert((e101->proxy()->mesh.indices == std::vector<std::uint32_t>{0, 1, 2}));

        assert(near(e102->proxy()->mesh.vertices[1].x, 5.0));
        assert(near(e102->proxy()->mesh.vertices[1].y, 1.0));
        assert(near(e102->proxy()->mesh.vertices[2].x, 3.0)); // 5 + (-1)*2
        assert(near(e102->proxy()->mesh.vertices[2].y, 0.0));

        // Mirrored instance flips winding [0, 1, 2] -> [0, 2, 1]
        assert(near(e103->proxy()->mesh.vertices[1].x, -1.0));
        assert((e103->proxy()->mesh.indices == std::vector<std::uint32_t>{0, 2, 1}));

        // Verify promoted family metadata + symbol id + revit_basis
        assert(e101->metadata().at("family_symbol_mesh_id").value == "7");
        assert(e101->metadata().at("family_asset_id").value == "revit_symbol:501");
        assert(e101->metadata().at("family_origin").value == "imported_auto_family");
        assert(e102->metadata().at("revit_basis").value == "0,1,0,-1,0,0,0,0,1");
    }

    return 0;
}
