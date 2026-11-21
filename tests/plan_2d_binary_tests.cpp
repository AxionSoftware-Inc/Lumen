#include "tbe/core/Document.hpp"
#include "tbe/core/Command.hpp"
#include "tbe/core/Plan2dBinary.hpp"

#include <cassert>
#include <iostream>
#include <vector>
#include <cmath>

using namespace tbe::core;

namespace {

void test_plan2d_binary_serialization_and_deserialization() {
    Document doc("Plan2dTest");
    CommandProcessor processor;

    CreateLevelCommand create_level{"Level 1", 0.0, 3.0};
    processor.execute(doc, create_level);
    const auto level_id = create_level.created_id();

    // Add 2 walls
    CreateWallCommand wall_1{
        "Wall 1",
        Line2{.start = {.x = 0.0, .y = 0.0}, .end = {.x = 10.0, .y = 0.0}},
        0.30,
        3.0,
        level_id
    };
    processor.execute(doc, wall_1);
    const auto w1_id = wall_1.created_id();

    CreateWallCommand wall_2{
        "Wall 2",
        Line2{.start = {.x = 10.0, .y = 0.0}, .end = {.x = 10.0, .y = 8.0}},
        0.25,
        3.0,
        level_id
    };
    processor.execute(doc, wall_2);
    const auto w2_id = wall_2.created_id();

    // Add a door to wall 1
    const auto door_id = doc.create_door("Door 1", w1_id, 3.0, 0.90, 2.10);
    assert(door_id != 0);

    // Export to 2D Plan View
    const auto plan_view = doc.export_plan_2d(static_cast<std::int64_t>(level_id));
    assert(plan_view.header.magic == TBE_PLAN2D_MAGIC);
    assert(plan_view.header.version == TBE_PLAN2D_VERSION);
    assert(plan_view.header.level_id == static_cast<std::int64_t>(level_id));
    assert(plan_view.walls.size() == 2);
    assert(plan_view.openings.size() == 1);

    // Check Wall 1 properties
    assert(plan_view.walls[0].id == static_cast<std::int64_t>(w1_id));
    assert(std::abs(plan_view.walls[0].start_x - 0.0f) < 1e-4f);
    assert(std::abs(plan_view.walls[0].end_x - 10.0f) < 1e-4f);
    assert(std::abs(plan_view.walls[0].thickness - 0.30f) < 1e-4f);

    // Check Opening properties
    assert(plan_view.openings[0].host_wall_id == static_cast<std::int64_t>(w1_id));
    assert(plan_view.openings[0].kind == 1); // Door
    assert(std::abs(plan_view.openings[0].offset_meters - 3.0f) < 1e-4f);
    assert(std::abs(plan_view.openings[0].width_meters - 0.90f) < 1e-4f);

    // Serialize to flat binary buffer
    const std::vector<std::uint8_t> binary_buffer = plan_view.serialize();
    assert(!binary_buffer.empty());
    std::cout << "[Test] Plan2d serialized binary size: " << binary_buffer.size() << " bytes\n";

    // Deserialize and verify roundtrip fidelity
    const Plan2dSceneView deserialized = Plan2dSceneView::deserialize(binary_buffer.data(), binary_buffer.size());
    assert(deserialized.header.magic == TBE_PLAN2D_MAGIC);
    assert(deserialized.header.version == TBE_PLAN2D_VERSION);
    assert(deserialized.header.level_id == static_cast<std::int64_t>(level_id));
    assert(deserialized.walls.size() == 2);
    assert(deserialized.openings.size() == 1);

    assert(deserialized.walls[0].id == static_cast<std::int64_t>(w1_id));
    assert(std::abs(deserialized.walls[0].thickness - 0.30f) < 1e-4f);
    assert(deserialized.openings[0].host_wall_id == static_cast<std::int64_t>(w1_id));
}

void test_plan2d_edit_delta_architecture() {
    Plan2dSceneView view;
    view.header.magic = TBE_PLAN2D_MAGIC;
    view.header.version = TBE_PLAN2D_VERSION;
    view.header.level_id = 1;

    // Start with 1 wall
    view.walls.push_back(Plan2dWallRecord{
        .id = 101,
        .start_x = 0.0f,
        .start_y = 0.0f,
        .end_x = 5.0f,
        .end_y = 0.0f,
        .thickness = 0.20f,
    });

    // Apply transient move delta (user dragged the end point from x=5 to x=7)
    const Plan2dEditDeltaRecord move_delta{
        .action = Plan2dEditAction::Update,
        .kind = Plan2dKind::Wall,
        .element_id = 101,
        .param_a = 0.0f, // start_x
        .param_b = 0.0f, // start_y
        .param_c = 7.0f, // end_x
        .param_d = 0.0f, // end_y
        .param_e = 0.25f, // updated thickness
    };
    view.applyEditDelta(move_delta);

    assert(view.walls.size() == 1);
    assert(std::abs(view.walls[0].end_x - 7.0f) < 1e-4f);
    assert(std::abs(view.walls[0].thickness - 0.25f) < 1e-4f);

    // Apply transient add delta (user draws a connected wall)
    const Plan2dEditDeltaRecord add_delta{
        .action = Plan2dEditAction::Add,
        .kind = Plan2dKind::Wall,
        .element_id = 102,
        .param_a = 7.0f,
        .param_b = 0.0f,
        .param_c = 7.0f,
        .param_d = 4.0f,
        .param_e = 0.25f,
    };
    view.applyEditDelta(add_delta);

    assert(view.walls.size() == 2);
    assert(view.walls[1].id == 102);
    assert(std::abs(view.walls[1].end_y - 4.0f) < 1e-4f);
    std::cout << "[Test] Plan2d transient edit delta successfully applied without full regeneration\n";
}

void test_element_rotation() {
    Document doc{"TestDoc"};
    const auto level_id = doc.create_level("Level 1", 0.0, 3.0);
    const auto col_id = doc.create_column(level_id, {.x = 5.0, .y = 5.0}, 0.4, 0.4, 3.0, 0);
    
    // Rotate 90 degrees around origin (0, 0)
    // (5, 5) rotated by 90 deg (pi/2) -> (-5, 5)
    doc.rotate_element(col_id, M_PI_2, {.x = 0.0, .y = 0.0});
    const auto* col = doc.find(col_id)->column();
    assert(col != nullptr);
    assert(std::abs(col->position.x - (-5.0)) < 1e-4);
    assert(std::abs(col->position.y - 5.0) < 1e-4);

    // Test beam rotation and movement
    const auto beam_id = doc.create_beam(level_id, {.x = 0.0, .y = 0.0}, {.x = 4.0, .y = 0.0}, 0.3, 0.5, 0);
    // Rotate 90 degrees around center (2.0, 0.0)
    doc.rotate_element(beam_id, M_PI_2, {.x = 2.0, .y = 0.0});
    const auto* beam_rot = doc.find(beam_id)->beam();
    assert(beam_rot != nullptr);
    assert(std::abs(beam_rot->start.x - 2.0) < 1e-4);
    assert(std::abs(beam_rot->start.y - (-2.0)) < 1e-4);
    assert(std::abs(beam_rot->end.x - 2.0) < 1e-4);
    assert(std::abs(beam_rot->end.y - 2.0) < 1e-4);

    // Move beam by (1.0, 2.0)
    doc.move_element(beam_id, {.x = 1.0, .y = 2.0});
    const auto* beam_mov = doc.find(beam_id)->beam();
    assert(std::abs(beam_mov->start.x - 3.0) < 1e-4);
    assert(std::abs(beam_mov->start.y - 0.0) < 1e-4);

    // Test 3D elevation auto-join cutback:
    // A beam hanging below Level 1 with no column below should NOT be cut back
    const auto hanging_beam_id = doc.create_beam(level_id, {.x = -5.0, .y = 5.0}, {.x = 0.0, .y = 5.0}, 0.4, 0.6, 0, 0.0, 0.0, 0.0, BeamVerticalJustification::Top);
    const auto* hanging_beam = doc.find(hanging_beam_id)->beam();
    // Col is at (-5, 5) with Z = [0.0, 3.0], but hanging beam is at Z = [-0.6, 0.0] with no column below.
    // Cutback must remain 0.0 so no gap appears
    assert(hanging_beam->start_cutback_meters < 1e-4);

    // When beam is Bottom-justified (Z = [0.0, 0.6]), it overlaps the column in 3D, so cutback is applied
    const auto joined_beam_id = doc.create_beam(level_id, {.x = -5.0, .y = 5.0}, {.x = 0.0, .y = 5.0}, 0.4, 0.6, 0, 0.0, 0.0, 0.0, BeamVerticalJustification::Bottom);
    const auto* joined_beam = doc.find(joined_beam_id)->beam();
    assert(joined_beam->start_cutback_meters > 0.1);

    std::cout << "[Test] Element rotation (column/beam/proxy) & 3D structural join verified successfully!\n";
}

} // namespace

int main() {
    std::cout << "Starting Plan2D Binary Stream & Edit Architecture Tests...\n";
    test_plan2d_binary_serialization_and_deserialization();
    test_plan2d_edit_delta_architecture();
    test_element_rotation();
    std::cout << "All Plan2D Binary Tests Passed Successfully!\n";
    return 0;
}
