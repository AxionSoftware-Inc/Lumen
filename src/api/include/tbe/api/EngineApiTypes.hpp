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
    RoofBoundary,
    SlabBoundary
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


} // namespace tbe::api
