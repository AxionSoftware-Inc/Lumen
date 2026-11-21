#pragma once

#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace tbe::api {

enum class ApiStatus {
    Ok,
    InvalidArgument,
    NotFound,
    ValidationError,
    InternalError
};

enum class ApiElementKind {
    Unknown,
    Level,
    Wall,
    Door,
    Window,
    Room,
    Slab,
    FloorSystem,
    CeilingSystem,
    Roof,
    Column,
    Beam,
    Stair,
    Proxy
};

enum class ApiValidationSeverity {
    Warning,
    Error
};

enum class ApiMaterialCategory {
    Structural,
    Finish,
    Insulation,
    Glass,
    Generic
};

enum class ApiWallLayerFunction {
    Core,
    InteriorFinish,
    ExteriorFinish,
    Insulation,
    AirGap,
    Generic
};

enum class ApiWallLayerSide {
    Unspecified,
    Exterior,
    Interior,
};

enum class ApiWallTypeCategory {
    Interior,
    Exterior,
    Generic,
};

enum class ApiLayeredAssemblyKind {
    Wall,
    Floor,
    Ceiling,
    Roof,
    Stair
};

enum class ApiQuantityType {
    Area,
    Volume,
    Length,
    Count
};

enum class ApiRoofType {
    Flat,
    SimpleGable,
    AutoFootprint
};

enum class ApiWallHeightMode {
    Unconnected,
    TopLevel
};

enum class ApiProfileDraftMode {
    Polyline,
    Rectangle,
    PickWalls,
    AutoRoom
};

enum class ApiProfileTargetKind {
    WallPath,
    FloorBoundary,
    CeilingBoundary,
    RoofBoundary
};

enum class FreshnessState {
    Clean,
    Dirty,
    Stale,
    Computing,
    Failed
};

enum class ComputeMode {
    InteractivePreview,
    Normal,
    FinalExact
};

enum class PerformanceProfile {
    BatterySaver,
    Balanced,
    Performance
};

enum class LoadMode {
    Strict,
    Tolerant,
    Repair
};

enum class HitKind {
    None,
    WallAxis,
    WallBody,
    Opening,
    RoomInterior,
    Slab,
    FloorSystem,
    CeilingSystem,
    Roof,
    Column,
    Beam,
    Stair
};

enum class SnapType {
    None,
    Endpoint,
    Midpoint,
    WallAxis,
    WallIntersection,
    Grid,
    OrthogonalProjection,
    RoomCorner
};

struct Vec2 {
    double x{};
    double y{};
};

struct Vec3 {
    double x{};
    double y{};
    double z{};
};


struct AABB3D {
    Vec3 min{};
    Vec3 max{};
};

struct AABB2D {
    double min_x{};
    double min_y{};
    double max_x{};
    double max_y{};
};

struct ElementIdDTO {
    std::uint64_t value{};
};

struct ProfileDraftDTO {
    ApiProfileDraftMode mode{ApiProfileDraftMode::Polyline};
    ApiProfileTargetKind target_kind{ApiProfileTargetKind::WallPath};
    ElementIdDTO level_id{};
    std::vector<Vec2> points{};
    std::vector<ElementIdDTO> picked_wall_ids{};
    bool closed{};
    double thickness_meters{};
    double height_meters{};
    double vertical_offset_meters{};
    ElementIdDTO material_id{};
    ElementIdDTO assembly_id{};
    ApiRoofType roof_type{ApiRoofType::Flat};
};

struct HitTestPoint {
    ElementIdDTO level_id{};
    Vec2 point{};
    double tolerance_meters{};
};

struct ElementSummaryDTO {
    ElementIdDTO id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    std::string name{};
};

struct WallDTO {
    ElementIdDTO id{};
    std::string name{};
    ElementIdDTO level_id{};
    Vec2 start{};
    Vec2 end{};
    double thickness_meters{};
    double height_meters{};
};

struct DoorDTO {
    ElementIdDTO id{};
    std::string name{};
    ElementIdDTO level_id{};
    ElementIdDTO host_wall_id{};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
};

struct WindowDTO {
    ElementIdDTO id{};
    std::string name{};
    ElementIdDTO level_id{};
    ElementIdDTO host_wall_id{};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
    double sill_height_meters{};
};

struct RenderSceneMeshDTO {
    std::vector<Vec3> positions{};
    std::vector<std::uint32_t> indices{};
    std::vector<std::uint64_t> triangle_material_ids{};
    std::optional<std::vector<Vec3>> normals{};
};

// Visual linework is authored by the engine, not inferred by a viewport from
// tessellation.  This keeps a real opening cut and its readable outline on
// the same contract even when the render mesh is re-triangulated or cached.
enum class RenderSceneFeatureEdgeRole : std::uint8_t {
    Silhouette,
    OpeningContour,
};

struct RenderSceneFeatureEdgeDTO {
    Vec3 start{};
    Vec3 end{};
    RenderSceneFeatureEdgeRole role{RenderSceneFeatureEdgeRole::Silhouette};
};

struct RenderSceneMaterialDTO {
    ElementIdDTO id{};
    std::string name{};
    ApiMaterialCategory category{ApiMaterialCategory::Generic};
    std::string display_color{"#B0B7C3"};
};

struct RenderSceneWallLayerDTO {
    ElementIdDTO material_id{};
    double thickness_meters{};
    ApiWallLayerFunction function{ApiWallLayerFunction::Generic};
    int priority{};
    bool structural{};
    ApiWallLayerSide side{ApiWallLayerSide::Unspecified};
    bool wraps_openings{true};
    bool wraps_ends{true};
};

struct RenderSceneWallTypeDTO {
    ElementIdDTO id{};
    std::string name{};
    ApiWallTypeCategory category{ApiWallTypeCategory::Generic};
    double total_thickness_meters{};
    std::vector<RenderSceneWallLayerDTO> layers{};
    int core_start_layer{-1};
    int core_end_layer{-1};
};

struct RenderSceneFloorTypeDTO {
    ElementIdDTO id{};
    std::string name{};
    std::string surface_key{"generic"};
    double total_thickness_meters{};
    std::vector<RenderSceneWallLayerDTO> layers{};
    int core_start_layer{-1};
    int core_end_layer{-1};
};

struct RenderSceneSectionDTO {
    std::string name{};
    Vec2 start{};
    Vec2 end{};
};

struct RenderSceneObjectDTO {
    ElementIdDTO element_id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    ElementIdDTO level_id{};
    bool selectable{true};
    bool visible_by_default{true};
    std::uint64_t revision{};
    AABB3D bounds{};
    RenderSceneMeshDTO mesh{};
    std::vector<RenderSceneFeatureEdgeDTO> feature_edges{};
    std::string material_category{};
    std::map<std::string, std::string> metadata{};
};

struct RenderSceneLevelDTO {
    ElementIdDTO level_id{};
    std::string name{};
    double elevation_meters{};
    double default_wall_height_meters{};
};

struct RenderSceneDTO {
    int scene_version{2};
    std::string units{"meters"};
    std::string coordinate_system{"X/Y plan, Z up"};
    std::vector<RenderSceneLevelDTO> levels{};
    std::vector<RenderSceneMaterialDTO> materials{};
    std::vector<RenderSceneWallTypeDTO> wall_types{};
    std::vector<RenderSceneFloorTypeDTO> floor_types{};
    std::vector<RenderSceneFloorTypeDTO> roof_types{};
    std::vector<RenderSceneFloorTypeDTO> stair_types{};
    std::vector<RenderSceneSectionDTO> sections{};
    std::vector<RenderSceneObjectDTO> objects{};
    std::size_t object_count{};
    std::size_t vertex_count{};
    std::size_t index_count{};
};

// A BIM cache is an engine-owned runtime artefact. It never changes the IFC
// source: the compiler turns the interactive scene into spatial/material
// chunks which a native renderer can consume without sending meshes through
// Flutter or JSON. Element records remain separate for selection and editing.
struct BimCacheSourceDTO {
    std::string source_path{};
    std::uint64_t source_size_bytes{};
    std::int64_t source_modified_ticks{};
    // Fast streamed fingerprint of the source bytes. Size and mtime provide a
    // cheap first-line check; this closes the same-size/same-timestamp hole
    // without changing the authoritative IFC itself.
    std::uint64_t source_fingerprint{};
};

struct BimCachePrimitiveDTO {
    ElementIdDTO element_id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    std::uint64_t revision{};
    std::uint32_t first_index{};
    std::uint32_t index_count{};
    AABB3D bounds{};
    // Engine-authored feature edges survive cache compilation. The renderer
    // consumes them directly and must not reverse-engineer opening contours
    // from arbitrary triangle topology.
    std::vector<RenderSceneFeatureEdgeDTO> feature_edges{};
    // Small authoring fields needed for non-visual wall operations. Viewport
    // rendering must not derive visual contours from this metadata.
    std::map<std::string, std::string> metadata{};
};

struct BimCacheChunkDTO {
    ElementIdDTO level_id{};
    std::string material_category{};
    std::int32_t tile_x{};
    std::int32_t tile_y{};
    AABB3D bounds{};
    // Packed X/Y/Z float values. The source Document keeps its exact authoring
    // geometry; the cache is a GPU-oriented runtime representation.
    std::vector<float> positions{};
    std::vector<std::uint32_t> indices{};
    std::vector<BimCachePrimitiveDTO> primitives{};
};

struct BimCacheBvhNodeDTO {
    AABB3D bounds{};
    std::int32_t left_child{-1};
    std::int32_t right_child{-1};
    std::uint32_t first_chunk{};
    std::uint32_t chunk_count{};
};

struct BimCacheSceneDTO {
    std::uint32_t format_version{1};
    std::uint32_t scene_compiler_version{};
    std::uint32_t object_mapping_version{};
    std::uint32_t format_flags{};
    double chunk_seed_tile_size_meters{};
    std::string engine_version{};
    BimCacheSourceDTO source{};
    std::vector<RenderSceneLevelDTO> levels{};
    std::vector<BimCacheChunkDTO> chunks{};
    std::vector<BimCacheBvhNodeDTO> bvh_nodes{};
    std::vector<std::uint32_t> bvh_chunk_indices{};
    std::size_t source_object_count{};
    std::size_t source_triangle_count{};
};

struct BimCacheStatsDTO {
    std::uint32_t format_version{1};
    bool source_valid{};
    std::size_t source_object_count{};
    std::size_t source_triangle_count{};
    std::size_t chunk_count{};
    std::size_t primitive_count{};
    std::size_t bvh_node_count{};
    std::size_t byte_size{};
};

struct RoomDTO {
    ElementIdDTO id{};
    ElementIdDTO level_id{};
    std::vector<Vec2> centerline_boundary_polygon{};
    std::vector<Vec2> interior_boundary_polygon{};
    double centerline_area_square_meters{};
    double interior_area_square_meters{};
    double centerline_perimeter_meters{};
    double interior_perimeter_meters{};
    double baseboard_length_meters{};
};

struct MaterialDTO {
    ElementIdDTO id{};
    std::string name{};
    ApiMaterialCategory category{ApiMaterialCategory::Generic};
    std::optional<double> density_kg_per_m3{};
    std::optional<double> unit_cost{};
    std::string display_color{"#B0B7C3"};
};

struct AssemblyLayerDTO {
    ElementIdDTO material_id{};
    double thickness_meters{};
    ApiWallLayerFunction function{ApiWallLayerFunction::Generic};
    int priority{};
    bool structural{};
    ApiWallLayerSide side{ApiWallLayerSide::Unspecified};
    bool wraps_openings{true};
    bool wraps_ends{true};
};

struct LayeredAssemblyDTO {
    ElementIdDTO id{};
    ApiLayeredAssemblyKind kind{ApiLayeredAssemblyKind::Floor};
    std::string name{};
    std::vector<AssemblyLayerDTO> layers{};
    int core_start_layer{-1};
    int core_end_layer{-1};
};

struct WallTypeDTO {
    ElementIdDTO id{};
    std::string name{};
    ApiWallTypeCategory category{ApiWallTypeCategory::Generic};
    double total_thickness_meters{};
    std::vector<AssemblyLayerDTO> layers{};
    int core_start_layer{-1};
    int core_end_layer{-1};
};

struct WallScheduleDTO {
    ElementIdDTO wall_id{};
    ElementIdDTO level_id{};
    std::string wall_type_name{};
    double length_meters{};
    double thickness_meters{};
    double height_meters{};
    double gross_area_square_meters{};
    double opening_area_square_meters{};
    double net_area_square_meters{};
    double gross_volume_cubic_meters{};
    double net_volume_cubic_meters{};
    std::map<std::uint64_t, double> material_volume_by_id{};
    std::map<std::uint64_t, double> material_cost_by_id{};
};

struct SlabScheduleDTO {
    ElementIdDTO slab_id{};
    ElementIdDTO level_id{};
    double area_square_meters{};
    double thickness_meters{};
    double volume_cubic_meters{};
    std::string material_or_assembly_name{};
    std::map<std::uint64_t, double> material_volume_by_id{};
    std::map<std::uint64_t, double> material_cost_by_id{};
};

struct OpeningScheduleDTO {
    ElementIdDTO element_id{};
    std::string type{};
    ElementIdDTO host_wall_id{};
    double width_meters{};
    double height_meters{};
    double area_square_meters{};
    ElementIdDTO level_id{};
};

struct RoomScheduleDTO {
    ElementIdDTO room_id{};
    ElementIdDTO level_id{};
    double centerline_area_square_meters{};
    double interior_area_square_meters{};
    double interior_perimeter_meters{};
    double baseboard_length_meters{};
    double floor_finish_area_square_meters{};
    double ceiling_area_square_meters{};
    double interior_wall_finish_area_square_meters{};
};

struct MaterialTakeoffSummaryDTO {
    ElementIdDTO material_id{};
    std::string material_name{};
    ApiQuantityType quantity_type{ApiQuantityType::Volume};
    double quantity{};
    std::string unit{};
    // Cost is intentionally part of the report DTO, not the viewport scene.
    // A missing unit price remains missing instead of being reported as zero.
    std::optional<double> unit_cost{};
    std::optional<double> estimated_cost{};
};

struct ValidationIssueDTO {
    ApiValidationSeverity severity{ApiValidationSeverity::Error};
    ElementIdDTO element_id{};
    std::string message{};
};

struct ValidationReportDTO {
    int issue_count{};
    int warning_count{};
    int error_count{};
    std::vector<ValidationIssueDTO> issues{};
};

struct MigrationReportDTO {
    int from_version{};
    int to_version{};
    int migrated_count{};
    int warning_count{};
    int error_count{};
    std::vector<std::string> messages{};
};

struct RepairOptionsDTO {
    bool remove_orphan_openings{true};
    bool remove_invalid_rooms{true};
    bool regenerate_room_metrics{true};
    bool regenerate_geometry{true};
    bool fix_opening_levels_from_host{true};
    bool remove_duplicate_joins{true};
};

struct RepairReportDTO {
    int repaired_count{};
    int warning_count{};
    int error_count{};
    std::vector<std::string> messages{};
};

struct PackageExportOptionsDTO {
    bool include_floorplan_svg{true};
    bool include_walls_obj{true};
    bool include_debug_report_json{true};
};

struct DependencyGraphSummaryDTO {
    std::uint64_t version{};
    std::size_t rooms_by_wall_entries{};
    std::size_t openings_by_wall_entries{};
    std::size_t connected_walls_entries{};
    std::size_t geometry_dependency_entries{};
};

struct ScheduleSummaryDTO {
    std::size_t wall_rows{};
    std::size_t opening_rows{};
    std::size_t room_rows{};
    std::size_t slab_rows{};
    std::size_t roof_rows{};
    std::size_t column_rows{};
    std::size_t beam_rows{};
    std::size_t stair_rows{};
    std::size_t floor_rows{};
    std::size_t ceiling_rows{};
    std::size_t material_takeoff_rows{};
};

struct FreshnessSummaryDTO {
    FreshnessState room_metrics{FreshnessState::Dirty};
    FreshnessState geometry{FreshnessState::Dirty};
    FreshnessState schedules{FreshnessState::Dirty};
    FreshnessState material_takeoff{FreshnessState::Dirty};
    FreshnessState validation_report{FreshnessState::Dirty};
    FreshnessState exports{FreshnessState::Dirty};
};

struct DirtySummaryDTO {
    int dirty_categories{};
    int stale_categories{};
    bool has_room_metrics_work{};
    bool has_geometry_work{};
    bool has_schedule_work{};
    bool has_material_takeoff_work{};
    bool has_validation_work{};
    bool has_export_work{};
};

struct UnitSettingsDTO {
    std::string system{"metric"};
    std::string length{"meter"};
    std::string angle{"degrees"};
};

struct HistorySummaryDTO {
    std::size_t undo_count{};
    std::size_t redo_count{};
};

struct HitTestCandidateDTO {
    ElementIdDTO element_id{};
    ApiElementKind element_kind{ApiElementKind::Unknown};
    HitKind hit_kind{HitKind::None};
    double distance_meters{};
    int priority{};
};

struct SnapOptionsDTO {
    bool enable_grid{true};
    bool enable_endpoints{true};
    bool enable_midpoints{true};
    bool enable_intersections{true};
    bool enable_wall_axis{true};
    bool enable_orthogonal_projection{true};
    bool enable_room_corners{true};
    double grid_size_meters{1.0};
};

struct SnapCandidateDTO {
    Vec2 point{};
    SnapType type{SnapType::None};
    std::optional<ElementIdDTO> source_element_id{};
    double distance_meters{};
    int priority{};
};

struct SpatialIndexStatsDTO {
    std::uint64_t version{};
    std::size_t element_bounds_count{};
    std::size_t bucket_count{};
    double average_bucket_occupancy{};
    std::size_t max_bucket_occupancy{};
    bool dirty{};
};

struct WallFreeIntervalDTO {
    double start_offset_meters{};
    double end_offset_meters{};
    double length_meters{};
};

struct WallHostPlacementDTO {
    ElementIdDTO wall_id{};
    double requested_offset_meters{};
    double wall_local_offset_meters{};
    double adjusted_valid_offset_meters{};
    std::string side{};
    bool valid{};
    std::vector<WallFreeIntervalDTO> free_intervals{};
    std::vector<std::string> warnings{};
};

struct ApiVoidResult {
    ApiStatus status{ApiStatus::Ok};
    std::string message{};
    std::vector<ValidationIssueDTO> validation_issues{};
    FreshnessState freshness{FreshnessState::Clean};

    [[nodiscard]] bool ok() const noexcept {
        return status == ApiStatus::Ok;
    }
};

template <typename T>
struct ApiResult {
    ApiStatus status{ApiStatus::Ok};
    std::string message{};
    std::optional<T> value{};
    std::vector<ValidationIssueDTO> validation_issues{};
    FreshnessState freshness{FreshnessState::Clean};

    [[nodiscard]] bool ok() const noexcept {
        return status == ApiStatus::Ok;
    }
};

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
        std::uint64_t material_id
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
