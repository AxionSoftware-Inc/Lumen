#pragma once

#include "tbe/api/EngineApiTypes.hpp"

#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace tbe::api {
class EngineSession {
public:
    EngineSession();
    explicit EngineSession(std::string project_name);
    ~EngineSession();

    EngineSession(const EngineSession&) = delete;
    EngineSession& operator=(const EngineSession&) = delete;
    EngineSession(EngineSession&&) noexcept;
    EngineSession& operator=(EngineSession&&) noexcept;

    ApiVoidResult new_project(std::string project_name);
    ApiResult<std::string> current_project() const;
    ApiVoidResult clear_project();
    ApiVoidResult load_project_json(std::string_view json);
    ApiVoidResult load_project_json_with_mode(std::string_view json, LoadMode mode);
    ApiVoidResult load_project_binary(std::span<const std::uint8_t> bytes);
    ApiResult<std::vector<std::uint8_t>> save_project_binary() const;
    // Returns the first level in document order without serializing the
    // project.  Viewer startup uses this to avoid building a second Dart JSON
    // object graph just to select the initial scene.
    ApiResult<ElementIdDTO> primary_level_id() const;
    ApiResult<std::string> save_project_json() const;
    ApiResult<std::string> save_project_json_cached(bool allow_stale) const;
    ApiResult<std::string> get_engine_version() const;
    ApiResult<std::string> get_core_version() const;
    ApiResult<std::string> get_api_version() const;
    ApiResult<int> get_schema_version() const;
    ApiResult<int> detect_schema_version_from_json(std::string_view json) const;
    ApiResult<std::string> migrate_project_json(std::string_view json, int from_version, int to_version) const;
    ApiResult<MigrationReportDTO> get_last_migration_report() const;
    ApiResult<RepairReportDTO> get_last_repair_report() const;
    ApiResult<RepairReportDTO> repair_current_project(RepairOptionsDTO options = {});
    ApiVoidResult export_project_package(const std::string& path, PackageExportOptionsDTO options = {}) const;
    ApiVoidResult import_project_package(const std::string& path, LoadMode mode = LoadMode::Strict);
    ApiVoidResult export_ifc(const std::string& path) const;
    ApiVoidResult import_ifc(const std::string& path, LoadMode mode = LoadMode::Strict);
    // Compile an IFC-derived interactive scene into an engine-owned binary
    // runtime cache. The cache contains batched chunks and selection mapping;
    // it is invalidated when the source IFC size or modification stamp changes.
    ApiResult<BimCacheStatsDTO> compile_bim_cache(
        const std::string& source_ifc_path,
        const std::string& cache_path
    ) const;
    ApiResult<BimCacheStatsDTO> inspect_bim_cache(
        const std::string& source_ifc_path,
        const std::string& cache_path
    ) const;
    ApiResult<UnitSettingsDTO> get_unit_settings() const;
    ApiVoidResult set_unit_settings(UnitSettingsDTO settings);
    ApiResult<RenderSceneDTO> get_render_scene() const;
    ApiResult<std::string> get_render_scene_json() const;
    ApiResult<std::string> get_render_scene_json_full_primary() const;
    ApiResult<std::string> get_render_scene_json_primary(std::uint64_t active_level_id) const;
    ApiResult<std::string> get_render_scene_json_openings(std::uint64_t active_level_id) const;
    ApiResult<std::string> get_render_scene_json_near_level(std::uint64_t active_level_id, int adjacent_level_count = 1) const;
    ApiResult<std::vector<std::uint8_t>> get_render_scene_binary() const;
    ApiResult<std::vector<std::uint8_t>> get_render_scene_binary_full_primary() const;
    ApiResult<std::vector<std::uint8_t>> get_render_scene_binary_primary(std::uint64_t active_level_id) const;
    ApiResult<std::vector<std::uint8_t>> get_render_scene_binary_openings(std::uint64_t active_level_id) const;
    ApiResult<std::vector<std::uint8_t>> get_render_scene_binary_near_level(std::uint64_t active_level_id, int adjacent_level_count = 1) const;
    // Builds a vertical section along a plan line. The returned scene uses
    // section distance as X and world elevation as Z, with layer-aware cut
    // objects for walls and slabs.
    ApiResult<std::string> get_section_scene_json(Vec2 start, Vec2 end) const;
    ApiVoidResult export_render_scene_json(const std::string& path) const;
    ApiVoidResult set_performance_profile(PerformanceProfile profile);
    ApiResult<PerformanceProfile> get_performance_profile() const;
    ApiVoidResult set_compute_mode(ComputeMode mode);
    ApiResult<ComputeMode> get_compute_mode() const;
    // Creates a complete, engine-owned residential authoring fixture.  This
    // is intentionally one transaction: UI templates never assemble a large
    // semantic model through local RenderScene mutations.
    ApiResult<ElementIdDTO> create_residential_template(int building_count, int story_count);
    // Modern glass/site showcase presets are kept separate from the original
    // residential fixture so old projects remain reproducible.
    ApiResult<ElementIdDTO> create_showcase_template(int template_kind);
    ApiResult<DirtySummaryDTO> get_dirty_summary() const;
    ApiResult<HistorySummaryDTO> get_history_summary() const;
    ApiResult<FreshnessSummaryDTO> get_freshness_summary() const;
    ApiVoidResult recompute_dirty();
    ApiVoidResult recompute_all_final();
    ApiVoidResult rebuild_spatial_index();
    ApiResult<std::uint64_t> spatial_index_version() const;
    ApiResult<SpatialIndexStatsDTO> spatial_index_stats() const;
    ApiResult<std::vector<ElementSummaryDTO>> query_rect(ElementIdDTO level_id, AABB2D bounds) const;

    ApiResult<ElementIdDTO> create_level(std::string name, double elevation_meters, double default_wall_height_meters);
    ApiVoidResult update_level(
        std::uint64_t level_id,
        std::optional<std::string> name = std::nullopt,
        std::optional<double> elevation_meters = std::nullopt,
        std::optional<double> default_wall_height_meters = std::nullopt
    );
    ApiVoidResult move_level_elevation(std::uint64_t level_id, double elevation_meters);
    ApiResult<std::vector<ElementIdDTO>> copy_elements_to_levels(
        const std::vector<ElementIdDTO>& element_ids,
        const std::vector<ElementIdDTO>& target_level_ids
    );
    ApiResult<std::vector<ElementIdDTO>> copy_level_elements(
        ElementIdDTO source_level_id,
        const std::vector<ElementIdDTO>& target_level_ids
    );
    ApiResult<ElementIdDTO> create_wall(
        std::string name,
        Vec2 start,
        Vec2 end,
        double thickness_meters,
        double height_meters,
        std::uint64_t level_id = 0,
        std::uint64_t wall_type_id = 0
    );
    ApiResult<ElementIdDTO> create_curved_wall(
        std::string name,
        Vec2 start,
        Vec2 end,
        Vec2 center,
        double radius_meters,
        double start_angle_radians,
        double sweep_radians,
        double thickness_meters,
        double height_meters,
        std::uint64_t level_id = 0,
        std::uint64_t wall_type_id = 0
    );
    ApiVoidResult set_wall_type(std::uint64_t wall_id, std::uint64_t wall_type_id);
    ApiResult<ElementIdDTO> create_wall_type(
        ApiWallTypeCategory category,
        std::string name,
        std::vector<AssemblyLayerDTO> layers,
        int core_start_layer = -1,
        int core_end_layer = -1
    );
    ApiResult<ElementIdDTO> upsert_wall_type_for_wall(
        std::uint64_t wall_id,
        ApiWallTypeCategory category,
        std::string name,
        std::vector<AssemblyLayerDTO> layers,
        int core_start_layer = -1,
        int core_end_layer = -1
    );
    ApiVoidResult update_wall_type(WallTypeDTO wall_type);
    ApiResult<std::vector<WallTypeDTO>> list_wall_types() const;
    ApiVoidResult set_wall_level_constraints(
        std::uint64_t wall_id,
        std::uint64_t base_level_id,
        std::uint64_t top_level_id,
        double base_offset_meters,
        double top_offset_meters,
        ApiWallHeightMode height_mode
    );
    ApiResult<ElementIdDTO> create_door(std::string name, std::uint64_t host_wall_id, double offset_meters, double width_meters, double height_meters);
    ApiResult<ElementIdDTO> create_window(
        std::string name,
        std::uint64_t host_wall_id,
        double offset_meters,
        double width_meters,
        double height_meters,
        double sill_height_meters
    );
    ApiVoidResult set_opening_level_lock(std::uint64_t opening_id, bool locked);
    ApiVoidResult set_opening_level(std::uint64_t opening_id, std::uint64_t level_id);
    ApiVoidResult set_opening_level_constraint(std::uint64_t opening_id, std::uint64_t level_id, double level_offset_meters);
    ApiResult<std::vector<ElementIdDTO>> create_elements_from_profile(ProfileDraftDTO draft);
    ApiResult<std::vector<RoomDTO>> detect_rooms();
    ApiVoidResult auto_join_walls();
    ApiVoidResult set_wall_axis(std::uint64_t wall_id, Vec2 start, Vec2 end);
    ApiVoidResult set_wall_join_allowed(std::uint64_t wall_id, bool start_allowed, bool end_allowed);
    ApiVoidResult flip_wall(std::uint64_t wall_id);
    ApiVoidResult set_curved_wall_geometry(
        std::uint64_t wall_id,
        Vec2 start,
        Vec2 end,
        Vec2 center,
        double radius_meters,
        double start_angle_radians,
        double sweep_radians
    );
    ApiVoidResult trim_extend_walls(
        std::uint64_t first_wall_id,
        bool first_uses_start,
        std::uint64_t second_wall_id,
        bool second_uses_start
    );
    ApiVoidResult update_wall_properties(std::uint64_t wall_id, double thickness_meters, double height_meters, std::uint64_t wall_type_id = 0);
    ApiVoidResult set_element_assembly(std::uint64_t element_id, std::uint64_t assembly_id);
    ApiVoidResult apply_material_to_element(std::uint64_t element_id, std::uint64_t material_id);
    ApiVoidResult set_element_family_reference(
        std::uint64_t element_id,
        std::string family_asset_id,
        std::string family_name,
        std::string family_type_id,
        std::string family_type_name,
        std::string family_category,
        std::string family_asset_path = {},
        std::string family_parameter_definitions_json = {},
        std::string family_parameter_values_json = {},
        std::string family_plan_svg = {}
    );
    ApiVoidResult move_element(std::uint64_t element_id, double delta_x, double delta_y);
    ApiVoidResult rotate_element(std::uint64_t element_id, double angle_radians, double center_x, double center_y);
    ApiVoidResult update_family_instance(
        std::uint64_t element_id,
        Vec2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        std::vector<Vec3> vertices,
        std::vector<std::uint32_t> indices
    );
    ApiResult<ElementIdDTO> create_material(
        std::string name,
        ApiMaterialCategory category,
        std::optional<double> density_kg_per_m3 = std::nullopt,
        std::optional<double> unit_cost = std::nullopt,
        std::string display_color = "#B0B7C3"
    );
    ApiVoidResult update_material(MaterialDTO material);
    ApiResult<std::vector<MaterialDTO>> list_materials() const;
    ApiResult<ElementIdDTO> create_layered_assembly(
        ApiLayeredAssemblyKind kind,
        std::string name,
        std::vector<AssemblyLayerDTO> layers,
        int core_start_layer = -1,
        int core_end_layer = -1
    );
    ApiVoidResult update_layered_assembly(LayeredAssemblyDTO assembly);
    ApiResult<std::vector<LayeredAssemblyDTO>> list_layered_assemblies() const;
    ApiVoidResult update_roof_properties(
        std::uint64_t roof_id,
        ApiRoofType roof_type,
        std::optional<double> slope_degrees = std::nullopt,
        std::optional<double> overhang_meters = std::nullopt
    );
    ApiVoidResult set_roof_level(std::uint64_t roof_id, std::uint64_t level_id);
    ApiVoidResult set_structural_wall_cut(std::uint64_t wall_id, std::uint64_t cutter_id, bool enabled, double clearance_meters = 0.0);
    ApiVoidResult set_beam_column_join(std::uint64_t beam_id, std::uint64_t column_id, bool enabled);
    ApiVoidResult update_column(
        std::uint64_t column_id,
        double width_meters,
        double depth_meters,
        double height_meters,
        std::uint64_t material_id = 0
    );
    ApiVoidResult update_beam(
        std::uint64_t beam_id,
        Vec2 start,
        Vec2 end,
        double width_meters,
        double height_meters,
        double elevation_offset_meters = 0.0,
        int vertical_justification = 0,
        std::uint64_t material_id = 0
    );
    ApiVoidResult set_beam_elevation_offset(std::uint64_t beam_id, double offset_meters);
    ApiVoidResult set_beam_cutbacks(std::uint64_t beam_id, double start_cutback_meters, double end_cutback_meters);
    /// vertical_justification: 0 = Top, 1 = Bottom, 2 = Center.
    ApiVoidResult set_beam_vertical_justification(std::uint64_t beam_id, int vertical_justification);
    ApiResult<ElementIdDTO> split_wall(std::uint64_t wall_id, double offset_meters);
    ApiVoidResult delete_element(std::uint64_t element_id);
    ApiVoidResult move_hosted_opening(std::uint64_t opening_id, double offset_meters);
    ApiVoidResult resize_door(std::uint64_t door_id, double width_meters, double height_meters);
    ApiVoidResult resize_window(std::uint64_t window_id, double width_meters, double height_meters, double sill_height_meters);
    ApiVoidResult update_hosted_opening(
        std::uint64_t opening_id,
        double offset_meters,
        double width_meters,
        double height_meters,
        double sill_height_meters
    );
    ApiResult<ElementIdDTO> create_floor_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id);
    ApiResult<ElementIdDTO> create_ceiling_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id, double height_offset_meters = 0.0);
    ApiResult<ElementIdDTO> create_roof(
        std::uint64_t level_id,
        std::vector<Vec2> boundary_polygon,
        ApiRoofType roof_type,
        double thickness_meters,
        std::uint64_t material_id = 0,
        std::uint64_t assembly_id = 0,
        std::optional<double> slope_degrees = std::nullopt,
        std::optional<double> overhang_meters = std::nullopt
    );
    ApiResult<ElementIdDTO> create_column(
        std::uint64_t level_id,
        Vec2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        std::uint64_t material_id
    );
    ApiResult<ElementIdDTO> create_proxy(
        std::string name,
        std::uint64_t level_id,
        Vec2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        std::vector<Vec3> vertices,
        std::vector<std::uint32_t> indices
    );
    ApiResult<ElementIdDTO> create_beam(
        std::uint64_t level_id,
        Vec2 start,
        Vec2 end,
        double width_meters,
        double height_meters,
        std::uint64_t material_id,
        double elevation_offset_meters = 0.0,
        int vertical_justification = 0
    );
    ApiResult<ElementIdDTO> create_stair(
        std::uint64_t base_level_id,
        std::uint64_t top_level_id,
        Vec2 start,
        Vec2 direction,
        double width_meters,
        double total_rise_meters,
        double total_run_meters,
        int riser_count,
        int tread_count,
        std::uint64_t material_id
    );
    ApiResult<ElementIdDTO> create_stair_layout(
        std::uint64_t base_level_id,
        std::uint64_t top_level_id,
        const std::vector<Vec2>& path_points,
        double width_meters,
        double total_rise_meters,
        int riser_count,
        int tread_count,
        double landing_depth_meters,
        int layout_kind,
        bool railing_enabled,
        std::uint64_t material_id
    );
    ApiVoidResult update_stair_layout(
        std::uint64_t stair_id,
        const std::vector<Vec2>& path_points,
        double width_meters,
        double landing_depth_meters,
        int layout_kind,
        bool railing_enabled
    );
    ApiVoidResult undo();
    ApiVoidResult redo();

    ApiResult<std::vector<ElementSummaryDTO>> list_elements() const;
    ApiResult<ElementSummaryDTO> get_element_summary(std::uint64_t element_id) const;
    ApiResult<WallDTO> get_wall(std::uint64_t wall_id) const;
    ApiResult<std::vector<RoomDTO>> get_rooms() const;
    ApiResult<std::vector<RoomDTO>> get_cached_rooms() const;
    ApiResult<std::vector<WallScheduleDTO>> get_wall_schedule() const;
    ApiResult<std::vector<SlabScheduleDTO>> get_slab_schedule() const;
    ApiResult<std::vector<WallScheduleDTO>> get_cached_wall_schedule() const;
    ApiResult<std::vector<OpeningScheduleDTO>> get_opening_schedule() const;
    ApiResult<std::vector<RoomScheduleDTO>> get_room_schedule() const;
    ApiResult<std::vector<RoomScheduleDTO>> get_cached_room_schedule() const;
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> get_material_takeoff_summary() const;
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> get_cached_material_takeoff_summary() const;
    ApiResult<ValidationReportDTO> get_validation_report() const;
    ApiResult<ValidationReportDTO> get_cached_validation_report() const;
    ApiResult<DependencyGraphSummaryDTO> get_dependency_graph_summary() const;
    ApiResult<ScheduleSummaryDTO> generate_schedules() const;
    ApiResult<std::vector<HitTestCandidateDTO>> hit_test_point(HitTestPoint query) const;
    ApiResult<std::vector<SnapCandidateDTO>> get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap = true) const;
    ApiResult<std::vector<SnapCandidateDTO>> get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const;
    ApiResult<SnapCandidateDTO> best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap = true) const;
    ApiResult<SnapCandidateDTO> best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const;
    ApiResult<std::vector<WallFreeIntervalDTO>> compute_wall_free_intervals(std::uint64_t wall_id, double requested_width_meters, double clearance_meters) const;
    ApiResult<WallHostPlacementDTO> find_wall_host_at_point(
        ElementIdDTO level_id,
        Vec2 point,
        double tolerance_meters,
        double requested_width_meters = 0.0,
        double clearance_meters = 0.0
    ) const;

    ApiResult<std::vector<WallScheduleDTO>> generate_wall_schedule();
    ApiResult<std::vector<RoomScheduleDTO>> generate_room_schedule();
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> generate_material_takeoff_summary();
    ApiResult<ValidationReportDTO> generate_validation_report();

    ApiVoidResult export_svg(const std::string& path) const;
    ApiVoidResult export_svg_cached(const std::string& path, bool allow_stale) const;
    ApiVoidResult export_obj(const std::string& path) const;
    ApiVoidResult export_obj_cached(const std::string& path, bool allow_stale) const;

public:
    struct Impl;

private:
    std::unique_ptr<Impl> impl_;
};

ApiResult<std::unique_ptr<EngineSession>> create_session(std::string project_name = "API Project");

} // namespace tbe::api
