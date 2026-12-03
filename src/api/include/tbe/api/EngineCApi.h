#pragma once

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TbeEngineHandle TbeEngineHandle;

typedef enum TbeApiStatusCode {
    TBE_API_OK = 0,
    TBE_API_INVALID_ARGUMENT = 1,
    TBE_API_NOT_FOUND = 2,
    TBE_API_VALIDATION_ERROR = 3,
    TBE_API_INTERNAL_ERROR = 4
} TbeApiStatusCode;

typedef struct TbeVec2 {
    double x;
    double y;
} TbeVec2;

typedef struct TbeVec3 {
    double x;
    double y;
    double z;
} TbeVec3;

typedef struct TbeScheduleSummary {
    size_t wall_rows;
    size_t opening_rows;
    size_t room_rows;
    size_t slab_rows;
    size_t roof_rows;
    size_t column_rows;
    size_t beam_rows;
    size_t stair_rows;
    size_t floor_rows;
    size_t ceiling_rows;
    size_t material_takeoff_rows;
} TbeScheduleSummary;

typedef struct TbeValidationSummary {
    int issue_count;
    int warning_count;
    int error_count;
} TbeValidationSummary;

typedef struct TbeMigrationSummary {
    int from_version;
    int to_version;
    int migrated_count;
    int warning_count;
    int error_count;
} TbeMigrationSummary;

typedef struct TbeRepairSummary {
    int repaired_count;
    int warning_count;
    int error_count;
} TbeRepairSummary;

typedef struct TbeHitTestResult {
    uint64_t element_id;
    int element_kind;
    int hit_kind;
    double distance_meters;
    int priority;
    uint64_t candidate_count;
} TbeHitTestResult;

typedef struct TbeHitTestCandidate {
    uint64_t element_id;
    int element_kind;
    int hit_kind;
    double distance_meters;
    int priority;
} TbeHitTestCandidate;

typedef struct TbeHitTestCandidatesResult {
    uint64_t candidate_count;
    TbeHitTestCandidate* candidates;
} TbeHitTestCandidatesResult;

typedef struct TbeSnapResult {
    double x;
    double y;
    int snap_type;
    uint64_t source_element_id;
    double distance_meters;
    int priority;
} TbeSnapResult;

typedef struct TbeSpatialIndexStats {
    uint64_t version;
    uint64_t element_count;
    uint64_t bucket_count;
    double average_bucket_occupancy;
    uint64_t max_bucket_occupancy;
    int dirty;
} TbeSpatialIndexStats;

typedef struct TbeBimCacheStats {
    uint32_t format_version;
    int source_valid;
    uint64_t source_object_count;
    uint64_t source_triangle_count;
    uint64_t chunk_count;
    uint64_t primitive_count;
    uint64_t bvh_node_count;
    uint64_t byte_size;
} TbeBimCacheStats;

typedef struct TbeRect2 {
    double min_x;
    double min_y;
    double max_x;
    double max_y;
} TbeRect2;

typedef struct TbeElementIdListResult {
    uint64_t count;
    uint64_t* element_ids;
} TbeElementIdListResult;

typedef struct TbeWallInterval {
    double start_offset_meters;
    double end_offset_meters;
    double length_meters;
} TbeWallInterval;

typedef struct TbeWallFreeIntervalsResult {
    uint64_t wall_id;
    uint64_t interval_count;
    TbeWallInterval* intervals;
} TbeWallFreeIntervalsResult;

typedef struct TbeWallHostPlacement {
    uint64_t wall_id;
    double requested_offset_meters;
    double wall_local_offset_meters;
    double adjusted_valid_offset_meters;
    int valid;
    uint64_t interval_count;
    TbeWallInterval* intervals;
    int warning_count;
} TbeWallHostPlacement;

TbeEngineHandle* tbe_engine_create(void);
void tbe_engine_destroy(TbeEngineHandle* handle);

TbeApiStatusCode tbe_project_new(TbeEngineHandle* handle, const char* project_name);
TbeApiStatusCode tbe_project_load_json(TbeEngineHandle* handle, const char* json);
TbeApiStatusCode tbe_project_load_json_with_mode(TbeEngineHandle* handle, const char* json, int load_mode);
TbeApiStatusCode tbe_project_load_binary(TbeEngineHandle* handle, const uint8_t* data, size_t size);
TbeApiStatusCode tbe_project_save_binary(TbeEngineHandle* handle, uint8_t** out_data, size_t* out_size);
void tbe_free_binary_buffer(uint8_t* buffer);
TbeApiStatusCode tbe_get_primary_level_id(TbeEngineHandle* handle, uint64_t* out_level_id);
TbeApiStatusCode tbe_project_save_json(TbeEngineHandle* handle, char** out_json);
TbeApiStatusCode tbe_get_engine_version(TbeEngineHandle* handle, char** out_version);
TbeApiStatusCode tbe_get_core_version(TbeEngineHandle* handle, char** out_version);
TbeApiStatusCode tbe_get_api_version(TbeEngineHandle* handle, char** out_version);
TbeApiStatusCode tbe_get_schema_version(TbeEngineHandle* handle, int* out_version);
TbeApiStatusCode tbe_detect_schema_version_from_json(TbeEngineHandle* handle, const char* json, int* out_version);
TbeApiStatusCode tbe_migrate_project_json(TbeEngineHandle* handle, const char* json, int from_version, int to_version, char** out_json);
TbeApiStatusCode tbe_get_last_migration_report(TbeEngineHandle* handle, TbeMigrationSummary* out_summary);
TbeApiStatusCode tbe_get_last_repair_report(TbeEngineHandle* handle, TbeRepairSummary* out_summary);
TbeApiStatusCode tbe_repair_current_project(TbeEngineHandle* handle, TbeRepairSummary* out_summary);
TbeApiStatusCode tbe_export_project_package(TbeEngineHandle* handle, const char* path);
TbeApiStatusCode tbe_import_project_package(TbeEngineHandle* handle, const char* path, int load_mode);
TbeApiStatusCode tbe_export_ifc(TbeEngineHandle* handle, const char* path);
TbeApiStatusCode tbe_import_ifc(TbeEngineHandle* handle, const char* path, int load_mode);
TbeApiStatusCode tbe_compile_bim_cache(
    TbeEngineHandle* handle,
    const char* source_ifc_path,
    const char* cache_path,
    TbeBimCacheStats* out_stats
);
TbeApiStatusCode tbe_inspect_bim_cache(
    TbeEngineHandle* handle,
    const char* source_ifc_path,
    const char* cache_path,
    TbeBimCacheStats* out_stats
);
TbeApiStatusCode tbe_get_unit_settings(TbeEngineHandle* handle, char** out_json);
TbeApiStatusCode tbe_set_unit_settings(TbeEngineHandle* handle, const char* system, const char* length, const char* angle);
TbeApiStatusCode tbe_export_render_scene_json(TbeEngineHandle* handle, const char* path);
TbeApiStatusCode tbe_get_render_scene_json(TbeEngineHandle* handle, char** out_json);
TbeApiStatusCode tbe_get_render_scene_json_full_primary(TbeEngineHandle* handle, char** out_json);
TbeApiStatusCode tbe_get_render_scene_json_primary(TbeEngineHandle* handle, uint64_t active_level_id, char** out_json);
TbeApiStatusCode tbe_get_render_scene_json_openings(TbeEngineHandle* handle, uint64_t active_level_id, char** out_json);
TbeApiStatusCode tbe_get_render_scene_json_near_level(TbeEngineHandle* handle, uint64_t active_level_id, int adjacent_level_count, char** out_json);
TbeApiStatusCode tbe_get_render_scene_binary(TbeEngineHandle* handle, uint8_t** out_bytes, uint64_t* out_size);
TbeApiStatusCode tbe_get_render_scene_binary_full_primary(TbeEngineHandle* handle, uint8_t** out_bytes, uint64_t* out_size);
TbeApiStatusCode tbe_get_render_scene_binary_primary(TbeEngineHandle* handle, uint64_t active_level_id, uint8_t** out_bytes, uint64_t* out_size);
TbeApiStatusCode tbe_get_render_scene_binary_openings(TbeEngineHandle* handle, uint64_t active_level_id, uint8_t** out_bytes, uint64_t* out_size);
TbeApiStatusCode tbe_get_render_scene_binary_near_level(TbeEngineHandle* handle, uint64_t active_level_id, int adjacent_level_count, uint8_t** out_bytes, uint64_t* out_size);
TbeApiStatusCode tbe_get_section_scene_json(TbeEngineHandle* handle, TbeVec2 start, TbeVec2 end, char** out_json);
TbeApiStatusCode tbe_set_performance_profile(TbeEngineHandle* handle, int profile);
TbeApiStatusCode tbe_set_compute_mode(TbeEngineHandle* handle, int mode);
TbeApiStatusCode tbe_get_history_counts(TbeEngineHandle* handle, uint64_t* out_undo_count, uint64_t* out_redo_count);
TbeApiStatusCode tbe_create_residential_template(TbeEngineHandle* handle, int building_count, int story_count, uint64_t* out_primary_level_id);
TbeApiStatusCode tbe_create_showcase_template(TbeEngineHandle* handle, int template_kind, uint64_t* out_primary_level_id);
TbeApiStatusCode tbe_create_level(
    TbeEngineHandle* handle,
    const char* name,
    double elevation_meters,
    double default_wall_height_meters,
    uint64_t* out_level_id
);
TbeApiStatusCode tbe_update_level(
    TbeEngineHandle* handle,
    uint64_t level_id,
    const char* name,
    double elevation_meters,
    double default_wall_height_meters,
    int update_elevation,
    int update_default_wall_height
);
TbeApiStatusCode tbe_move_level_elevation(TbeEngineHandle* handle, uint64_t level_id, double elevation_meters);
TbeApiStatusCode tbe_copy_elements_to_levels(
    TbeEngineHandle* handle,
    const uint64_t* element_ids,
    size_t element_count,
    const uint64_t* target_level_ids,
    size_t target_level_count,
    TbeElementIdListResult* out_result
);
TbeApiStatusCode tbe_copy_level_elements(
    TbeEngineHandle* handle,
    uint64_t source_level_id,
    const uint64_t* target_level_ids,
    size_t target_level_count,
    TbeElementIdListResult* out_result
);

TbeApiStatusCode tbe_create_wall(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    double thickness_meters,
    double height_meters,
    uint64_t* out_wall_id
);
TbeApiStatusCode tbe_create_curved_wall(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    TbeVec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians,
    double thickness_meters,
    double height_meters,
    uint64_t* out_wall_id
);
TbeApiStatusCode tbe_set_wall_type(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    uint64_t wall_type_id
);
TbeApiStatusCode tbe_create_wall_type(
    TbeEngineHandle* handle,
    int category,
    const char* name,
    const uint64_t* material_ids,
    const double* thickness_meters,
    const int* functions,
    const int* priorities,
    const int* structural,
    const int* sides,
    const int* wraps_openings,
    const int* wraps_ends,
    size_t layer_count,
    int core_start_layer,
    int core_end_layer,
    uint64_t* out_wall_type_id
);
TbeApiStatusCode tbe_upsert_wall_type_for_wall(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    int category,
    const char* name,
    const uint64_t* material_ids,
    const double* thickness_meters,
    const int* functions,
    const int* priorities,
    const int* structural,
    const int* sides,
    const int* wraps_openings,
    const int* wraps_ends,
    size_t layer_count,
    int core_start_layer,
    int core_end_layer,
    uint64_t* out_wall_type_id
);
TbeApiStatusCode tbe_set_wall_level_constraints(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    uint64_t base_level_id,
    uint64_t top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    int height_mode
);
TbeApiStatusCode tbe_set_wall_axis(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    TbeVec2 start,
    TbeVec2 end
);
TbeApiStatusCode tbe_set_wall_join_allowed(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    int start_allowed,
    int end_allowed
);
TbeApiStatusCode tbe_flip_wall(
    TbeEngineHandle* handle,
    uint64_t wall_id
);
TbeApiStatusCode tbe_set_curved_wall_geometry(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    TbeVec2 start,
    TbeVec2 end,
    TbeVec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians
);
TbeApiStatusCode tbe_auto_join_walls(TbeEngineHandle* handle);
TbeApiStatusCode tbe_trim_extend_walls(
    TbeEngineHandle* handle,
    uint64_t first_wall_id,
    int first_uses_start,
    uint64_t second_wall_id,
    int second_uses_start
);
TbeApiStatusCode tbe_set_element_assembly(TbeEngineHandle* handle, uint64_t element_id, uint64_t assembly_id);
TbeApiStatusCode tbe_apply_material_to_element(TbeEngineHandle* handle, uint64_t element_id, uint64_t material_id);
TbeApiStatusCode tbe_create_material(
    TbeEngineHandle* handle,
    const char* name,
    int category,
    double density_kg_per_m3,
    double unit_cost,
    const char* display_color,
    uint64_t* out_material_id
);
TbeApiStatusCode tbe_update_material(
    TbeEngineHandle* handle,
    uint64_t material_id,
    const char* name,
    int category,
    double density_kg_per_m3,
    double unit_cost,
    const char* display_color
);
TbeApiStatusCode tbe_set_element_family_reference(
    TbeEngineHandle* handle,
    uint64_t element_id,
    const char* family_asset_id,
    const char* family_name,
    const char* family_type_id,
    const char* family_type_name,
    const char* family_category,
    const char* family_asset_path,
    const char* family_parameter_definitions_json,
    const char* family_parameter_values_json,
    const char* family_plan_svg
);
TbeApiStatusCode tbe_move_element(
    TbeEngineHandle* handle,
    uint64_t element_id,
    double delta_x_meters,
    double delta_y_meters
);
TbeApiStatusCode tbe_rotate_element(
    TbeEngineHandle* handle,
    uint64_t element_id,
    double angle_radians,
    double center_x,
    double center_y
);
TbeApiStatusCode tbe_update_family_instance(
    TbeEngineHandle* handle,
    uint64_t element_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    const TbeVec3* vertices,
    size_t vertex_count,
    const uint32_t* indices,
    size_t index_count
);
TbeApiStatusCode tbe_update_roof_properties(
    TbeEngineHandle* handle, uint64_t roof_id, int roof_type,
    int has_slope, double slope_degrees, int has_overhang, double overhang_meters
);
TbeApiStatusCode tbe_set_roof_level(TbeEngineHandle* handle, uint64_t roof_id, uint64_t level_id);
TbeApiStatusCode tbe_set_structural_wall_cut(
    TbeEngineHandle* handle, uint64_t wall_id, uint64_t cutter_id, int enabled, double clearance_meters
);
TbeApiStatusCode tbe_set_beam_column_join(
    TbeEngineHandle* handle, uint64_t beam_id, uint64_t column_id, int enabled
);
TbeApiStatusCode tbe_update_column(
    TbeEngineHandle* handle,
    uint64_t column_id,
    double width_meters,
    double depth_meters,
    double height_meters,
    uint64_t material_id
);
TbeApiStatusCode tbe_update_beam(
    TbeEngineHandle* handle,
    uint64_t beam_id,
    TbeVec2 start,
    TbeVec2 end,
    double width_meters,
    double height_meters,
    double elevation_offset_meters,
    int vertical_justification,
    uint64_t material_id
);
TbeApiStatusCode tbe_set_beam_elevation_offset(
    TbeEngineHandle* handle, uint64_t beam_id, double offset_meters
);
TbeApiStatusCode tbe_set_beam_cutbacks(
    TbeEngineHandle* handle,
    uint64_t beam_id,
    double start_cutback_meters,
    double end_cutback_meters
);
TbeApiStatusCode tbe_set_beam_vertical_justification(
    TbeEngineHandle* handle, uint64_t beam_id, int vertical_justification
);
TbeApiStatusCode tbe_move_wall(TbeEngineHandle* handle, uint64_t wall_id, double dx_meters, double dy_meters);
TbeApiStatusCode tbe_create_door(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    uint64_t* out_door_id
);
TbeApiStatusCode tbe_create_window(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters,
    uint64_t* out_window_id
);
TbeApiStatusCode tbe_create_column(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    uint64_t material_id,
    uint64_t* out_column_id
);
TbeApiStatusCode tbe_create_beam(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    double width_meters,
    double height_meters,
    uint64_t material_id,
    double elevation_offset_meters,
    int vertical_justification,
    uint64_t* out_beam_id
);
TbeApiStatusCode tbe_create_proxy(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    const TbeVec3* vertices,
    size_t vertex_count,
    const uint32_t* indices,
    size_t index_count,
    uint64_t* out_proxy_id
);
TbeApiStatusCode tbe_create_stair(
    TbeEngineHandle* handle,
    uint64_t base_level_id,
    uint64_t top_level_id,
    TbeVec2 start,
    TbeVec2 direction,
    double width_meters,
    double total_rise_meters,
    double total_run_meters,
    int riser_count,
    int tread_count,
    uint64_t* out_stair_id
);
TbeApiStatusCode tbe_create_stair_layout(
    TbeEngineHandle* handle,
    uint64_t base_level_id,
    uint64_t top_level_id,
    const TbeVec2* path_points,
    size_t path_count,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    int layout_kind,
    int railing_enabled,
    uint64_t* out_stair_id
);
TbeApiStatusCode tbe_update_stair_layout(
    TbeEngineHandle* handle,
    uint64_t stair_id,
    const TbeVec2* path_points,
    size_t path_count,
    double width_meters,
    double landing_depth_meters,
    int layout_kind,
    int railing_enabled
);
TbeApiStatusCode tbe_set_opening_level_lock(TbeEngineHandle* handle, uint64_t opening_id, int locked);
TbeApiStatusCode tbe_set_opening_level(TbeEngineHandle* handle, uint64_t opening_id, uint64_t level_id);
TbeApiStatusCode tbe_set_opening_level_constraint(TbeEngineHandle* handle, uint64_t opening_id, uint64_t level_id, double level_offset_meters);
TbeApiStatusCode tbe_move_hosted_opening(TbeEngineHandle* handle, uint64_t opening_id, double offset_meters);
TbeApiStatusCode tbe_resize_door(TbeEngineHandle* handle, uint64_t door_id, double width_meters, double height_meters);
TbeApiStatusCode tbe_resize_window(TbeEngineHandle* handle, uint64_t window_id, double width_meters, double height_meters, double sill_height_meters);
TbeApiStatusCode tbe_update_hosted_opening(
    TbeEngineHandle* handle,
    uint64_t opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
);
TbeApiStatusCode tbe_create_profile(
    TbeEngineHandle* handle,
    int target_kind,
    int draft_mode,
    uint64_t level_id,
    const TbeVec2* points,
    size_t point_count,
    const uint64_t* wall_ids,
    size_t wall_id_count,
    int closed,
    double thickness_meters,
    double height_meters,
    double vertical_offset_meters,
    uint64_t material_id,
    uint64_t assembly_id,
    int roof_type,
    uint64_t* out_first_id,
    uint64_t* out_created_count
);
TbeApiStatusCode tbe_create_floor_system_for_room(
    TbeEngineHandle* handle,
    uint64_t room_id,
    uint64_t assembly_id,
    uint64_t* out_floor_id
);
TbeApiStatusCode tbe_create_ceiling_system_for_room(
    TbeEngineHandle* handle,
    uint64_t room_id,
    uint64_t assembly_id,
    double height_offset_meters,
    uint64_t* out_ceiling_id
);
TbeApiStatusCode tbe_delete_element(TbeEngineHandle* handle, uint64_t element_id);
TbeApiStatusCode tbe_detect_rooms(TbeEngineHandle* handle, uint64_t* out_room_count);
TbeApiStatusCode tbe_generate_schedules(TbeEngineHandle* handle, TbeScheduleSummary* out_summary);
TbeApiStatusCode tbe_validate(TbeEngineHandle* handle, TbeValidationSummary* out_summary);
TbeApiStatusCode tbe_rebuild_spatial_index(TbeEngineHandle* handle);
TbeApiStatusCode tbe_spatial_index_stats(TbeEngineHandle* handle, TbeSpatialIndexStats* out_stats);
TbeApiStatusCode tbe_query_rect(TbeEngineHandle* handle, uint64_t level_id, TbeRect2 bounds, TbeElementIdListResult* out_result);
TbeApiStatusCode tbe_hit_test_point(TbeEngineHandle* handle, uint64_t level_id, TbeVec2 point, double tolerance_meters, TbeHitTestResult* out_result);
TbeApiStatusCode tbe_hit_test_candidates(TbeEngineHandle* handle, uint64_t level_id, TbeVec2 point, double tolerance_meters, TbeHitTestCandidatesResult* out_result);
TbeApiStatusCode tbe_best_snap(TbeEngineHandle* handle, uint64_t level_id, TbeVec2 point, double tolerance_meters, TbeSnapResult* out_result);
TbeApiStatusCode tbe_compute_wall_free_intervals(TbeEngineHandle* handle, uint64_t wall_id, double requested_width_meters, double clearance_meters, TbeWallFreeIntervalsResult* out_result);
TbeApiStatusCode tbe_find_wall_host_at_point(TbeEngineHandle* handle, uint64_t level_id, TbeVec2 point, double tolerance_meters, double requested_width_meters, double clearance_meters, TbeWallHostPlacement* out_result);
TbeApiStatusCode tbe_undo(TbeEngineHandle* handle);
TbeApiStatusCode tbe_redo(TbeEngineHandle* handle);
TbeApiStatusCode tbe_export_svg(TbeEngineHandle* handle, const char* path);
TbeApiStatusCode tbe_export_obj(TbeEngineHandle* handle, const char* path);

const char* tbe_get_last_error(const TbeEngineHandle* handle);
void tbe_free_string(char* value);
void tbe_free_memory(void* value);

#ifdef __cplusplus
}
#endif
