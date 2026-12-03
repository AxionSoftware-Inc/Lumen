#pragma once

#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <variant>
#include <vector>

#include "tbe/core/Units.hpp"

namespace tbe::core {

using ElementId = std::uint64_t;
using Revision = std::uint64_t;

enum class MetadataValueKind {
    Text,
    Number,
    Boolean,
    Length,
    Area,
    Volume,
    Angle,
    ElementReference,
};

struct MetadataValue {
    MetadataValueKind kind{MetadataValueKind::Text};
    std::string value{};
    std::string unit{};
};

using MetadataMap = std::map<std::string, MetadataValue>;

enum class ElementKind {
    Level,
    Wall,
    Door,
    Window,
    Room,
    Roof,
    Column,
    Beam,
    Stair,
    Slab,
    // Lightweight representation for IFC physical products whose exact
    // profile/mesh is not understood by the analytical fallback importer.
    // The source IFC type and GUID remain available through metadata.
    Proxy
};

struct Point2 {
    double x{};
    double y{};
};

struct Point3 {
    double x{};
    double y{};
    double z{};
};

struct Line2 {
    Point2 start{};
    Point2 end{};
};

// A curved wall keeps its two authored endpoints in WallData::axis and stores
// the circular centerline separately.  The axis is therefore an endpoint
// chord for curved walls, never a tessellated approximation of the curve.
struct WallArcData {
    Point2 center{};
    double radius_meters{};
    double start_angle_radians{};
    double sweep_radians{};
};

enum class WallJoinKind {
    End,
    Tee,
    Cross
};

enum class OpeningKind {
    Door,
    Window,
    StructuralVoid
};

enum class HostRelationKind {
    Join,
    Embed,
    Cut,
    Host
};

struct HostRelation {
    ElementId host_id{};
    ElementId guest_id{};
    HostRelationKind kind{HostRelationKind::Embed};
    int priority{};
    double clearance_meters{};
};

enum class RoomBoundaryMode {
    Centerline,
    InteriorFinishFace
};

enum class WallRoomSide {
    Left,
    Right,
    Exterior
};

enum class MaterialCategory {
    Structural,
    Finish,
    Insulation,
    Glass,
    Generic
};

enum class WallLayerFunction {
    Core,
    InteriorFinish,
    ExteriorFinish,
    Insulation,
    AirGap,
    Generic
};

// The layer list is ordered from one wall face to the other.  Side is kept
// explicit when an authoring/import pipeline knows it; Unspecified preserves
// compatibility with older projects and lets the assembly infer the side
// from the layer position and core range.
enum class WallLayerSide {
    Unspecified,
    Exterior,
    Interior,
};

enum class WallTypeCategory {
    Interior,
    Exterior,
    Generic,
};

enum class QuantityType {
    Area,
    Volume,
    Length,
    Count
};

enum class LayeredAssemblyKind {
    Wall,
    Floor,
    Ceiling,
    Roof,
    Stair
};

enum class RoofType {
    Flat,
    SimpleGable,
    // Revit-like roof by footprint: ridge, hip and valley geometry is
    // generated from an arbitrary simple closed wall/profile loop.
    AutoFootprint
};

enum class WallHeightMode {
    Unconnected,
    TopLevel
};

enum class ProfileDraftMode {
    Polyline,
    Rectangle,
    PickWalls,
    AutoRoom
};

enum class ProfileTargetKind {
    WallPath,
    FloorBoundary,
    CeilingBoundary,
    RoofBoundary,
    SlabBoundary
};

struct WallJoin {
    ElementId other_wall_id{};
    Point2 point{};
    Line2 other_axis{};
    WallJoinKind kind{WallJoinKind::End};
    double other_thickness_meters{0.0};
};

struct HostedOpening {
    // This is the wall's derived cut projection, not a second opening type
    // record. DoorData/WindowData own the element values; opening mutations
    // must update both through Document::update_hosted_opening.
    ElementId element_id{};
    OpeningKind kind{OpeningKind::Door};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
    double sill_height_meters{};
    double vertical_offset_meters{};
};

struct OpeningRectangle {
    ElementId element_id{};
    OpeningKind kind{OpeningKind::Door};
    double x_min{};
    double x_max{};
    double y_min{};
    double y_max{};
    double z_min{};
    double z_max{};
};

struct WallProfile2D {
    std::vector<Point2> polygon{};
    std::vector<OpeningRectangle> openings{};
    bool has_miter_join{};
    int t_junction_placeholders{};
};

struct MeshBuffer {
    std::vector<Point3> vertices{};
    std::vector<std::uint32_t> indices{};
    // One material id per triangle. An empty vector means legacy/default
    // material assignment and is valid for older generated meshes.
    std::vector<ElementId> triangle_material_ids{};
};

struct GeneratedGeometry {
    bool dirty{true};
    Revision source_revision{};
    Revision assembly_revision{};
    int vertices{};
    int triangles{};
    int openings_cut{};
    double solid_volume_cubic_meters{};
    WallProfile2D profile{};
    MeshBuffer mesh{};
};

struct WallData {
    ElementId level_id{};
    ElementId base_level_id{};
    ElementId top_level_id{};
    ElementId wall_type_id{};
    // WallTypeData is the canonical semantic source for authored walls.
    // LayeredAssemblyData remains available for floors, roofs and stairs, and
    // only appears on walls while loading an older compatibility record.
    ElementId assembly_id{};
    Line2 axis{};
    double thickness_meters{};
    double height_meters{};
    double base_offset_meters{};
    double top_offset_meters{};
    WallHeightMode height_mode{WallHeightMode::Unconnected};
    std::vector<WallJoin> joins{};
    std::vector<HostedOpening> openings{};
    GeneratedGeometry geometry{};
    // Detailed compound geometry is a derived artifact.  It is generated on
    // demand for sections/documentation and is deliberately not persisted in
    // the project JSON or used by the interactive envelope viewport.
    GeneratedGeometry layered_geometry{};
    bool geometry_is_layered{false};
    // Optional semantic curve definition.  A curved wall is still one Wall
    // element; mesh tessellation is a derived render artifact only.
    std::optional<WallArcData> arc{};
    bool disallow_join_start{false};
    bool disallow_join_end{false};
};

struct DoorData {
    ElementId level_id{};
    ElementId host_wall_id{};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
    // Authoritative offset from level_id. vertical_offset_meters is the
    // derived host-wall-relative value used by the wall opening geometry.
    double level_offset_meters{};
    double vertical_offset_meters{};
    bool level_locked{true};
    // Exact third-party IFC product geometry when the importer can tessellate
    // the source representation. Empty for authored/legacy doors.
    MeshBuffer mesh{};
};

// Meshes are derived artifacts, never part of the authored model contract.
// Keeping the two requested detail levels separate lets the interactive
// viewport retain a cheap envelope while a section/documentation request
// materializes the layered mesh only for the elements that need it.
struct GeneratedMeshCache {
    bool dirty{true};
    Revision source_revision{};
    // Shared semantic assemblies are versioned independently from elements.
    // The element's generated_geometry_dirty flag remains the authoritative
    // geometry invalidation bit; this revision is the assembly-side key.
    Revision assembly_revision{};
    MeshBuffer mesh{};
};

struct WindowData {
    ElementId level_id{};
    ElementId host_wall_id{};
    double offset_meters{};
    double width_meters{};
    double height_meters{};
    double sill_height_meters{};
    // Authoritative offset from level_id. vertical_offset_meters is derived
    // against the current host wall base elevation.
    double level_offset_meters{};
    double vertical_offset_meters{};
    bool level_locked{true};
    // Exact third-party IFC product geometry when the importer can tessellate
    // the source representation. Empty for authored/legacy windows.
    MeshBuffer mesh{};
};

struct LevelData {
    std::string name{};
    double elevation_meters{};
    double default_wall_height_meters{};
    bool is_story{true};
};

struct RoomData {
    std::vector<ElementId> boundary_wall_ids{};
    ElementId level_id{};
    RoomBoundaryMode preferred_boundary_mode{RoomBoundaryMode::Centerline};
    std::vector<Point2> centerline_boundary_polygon{};
    std::vector<Point2> interior_boundary_polygon{};
    double centerline_area_square_meters{};
    double interior_area_square_meters{};
    double centerline_perimeter_meters{};
    double interior_perimeter_meters{};
    double floor_finish_area_square_meters{};
    double ceiling_area_square_meters{};
    double baseboard_length_meters{};
    double interior_wall_finish_area_square_meters{};
};

struct SlabData {
    ElementId level_id{};
    std::vector<Point2> boundary_polygon{};
    double thickness_meters{};
    ElementId material_id{};
    ElementId assembly_id{};
    double elevation_offset_meters{};
    bool generated_geometry_dirty{true};
    MeshBuffer mesh{};
    double area_square_meters{};
    double volume_cubic_meters{};
    GeneratedMeshCache envelope_geometry{};
    GeneratedMeshCache layered_geometry{};
    bool geometry_is_layered{false};
};

struct RoofData {
    ElementId level_id{};
    std::vector<Point2> boundary_polygon{};
    // Present only for roofs created from a PickWalls profile.  The engine owns
    // this relationship so a changed wall loop can regenerate the roof rather
    // than leaving a stale, Flutter-side footprint behind.
    std::vector<ElementId> source_wall_ids{};
    RoofType roof_type{RoofType::Flat};
    double thickness_meters{};
    std::optional<double> slope_degrees{};
    std::optional<double> overhang_meters{};
    ElementId material_id{};
    ElementId assembly_id{};
    bool generated_geometry_dirty{true};
    MeshBuffer mesh{};
    double area_square_meters{};
    double volume_cubic_meters{};
    GeneratedMeshCache envelope_geometry{};
    GeneratedMeshCache layered_geometry{};
    bool geometry_is_layered{false};
};

struct ColumnData {
    ElementId level_id{};
    Point2 position{};
    double width_meters{};
    double depth_meters{};
    double height_meters{};
    ElementId material_id{};
    bool generated_geometry_dirty{true};
    MeshBuffer mesh{};
    double volume_cubic_meters{};
};

enum class BeamVerticalJustification {
    Top,    // Standard in BIM/Revit: beam hangs below level (Z = offset - height .. offset)
    Bottom, // Beam rests above level (Z = offset .. offset + height)
    Center  // Beam centered on level (Z = offset - height/2 .. offset + height/2)
};

struct BeamData {
    ElementId level_id{};
    Point2 start{};
    Point2 end{};
    double width_meters{};
    double height_meters{};
    ElementId material_id{};
    bool generated_geometry_dirty{true};
    MeshBuffer mesh{};
    double length_meters{};
    double volume_cubic_meters{};
    double elevation_offset_meters{0.0};
    double start_cutback_meters{0.0};
    double end_cutback_meters{0.0};
    BeamVerticalJustification vertical_justification{BeamVerticalJustification::Top};
};

enum class StairLayoutKind {
    Straight = 0,
    LShape = 1,
    UShape = 2,
    CustomPath = 3,
};

struct StairData {
    ElementId base_level_id{};
    ElementId top_level_id{};
    Point2 start{};
    Point2 direction{};
    double width_meters{};
    double total_rise_meters{};
    double total_run_meters{};
    int riser_count{};
    int tread_count{};
    ElementId material_id{};
    ElementId assembly_id{};
    bool generated_geometry_dirty{true};
    MeshBuffer mesh{};
    double footprint_area_square_meters{};
    double volume_cubic_meters{};
    GeneratedMeshCache envelope_geometry{};
    GeneratedMeshCache layered_geometry{};
    bool geometry_is_layered{false};
    // A straight stair keeps this empty for backwards-compatible compact
    // serialization. L/U layouts store one semantic centerline per flight;
    // mesh tessellation remains derived data.
    StairLayoutKind layout_kind{StairLayoutKind::Straight};
    std::vector<Point2> path_points{};
    double landing_depth_meters{0.0};
    bool railing_enabled{false};
};

struct ProxyData {
    ElementId level_id{};
    Point2 position{};
    double width_meters{};
    double depth_meters{};
    double height_meters{};
    // Exact tessellated IFC geometry. The dimensions above remain a compact
    // fallback envelope and are also used by plan hit testing.
    MeshBuffer mesh{};
};

struct FloorSystemData {
    ElementId system_id{};
    ElementId room_id{};
    ElementId level_id{};
    ElementId assembly_id{};
    std::vector<Point2> boundary_polygon{};
    // Semantic holes hosted by stairs. The renderer can choose a cutaway
    // representation without duplicating the stair itself.
    std::vector<ElementId> stair_opening_ids{};
    double area_square_meters{};
    bool manual_profile{};
    bool dirty{true};
};

struct CeilingSystemData {
    ElementId system_id{};
    ElementId room_id{};
    ElementId level_id{};
    ElementId assembly_id{};
    std::vector<Point2> boundary_polygon{};
    std::vector<ElementId> stair_opening_ids{};
    double area_square_meters{};
    double height_offset_meters{};
    bool manual_profile{};
    bool dirty{true};
};

struct ProfileDraft {
    ProfileDraftMode mode{ProfileDraftMode::Polyline};
    ProfileTargetKind target_kind{ProfileTargetKind::WallPath};
    ElementId level_id{};
    std::vector<Point2> points{};
    std::vector<ElementId> picked_wall_ids{};
    bool closed{};
    double thickness_meters{};
    double height_meters{};
    double vertical_offset_meters{};
    ElementId material_id{};
    ElementId assembly_id{};
    RoofType roof_type{RoofType::Flat};
};

struct MaterialDefinition {
    ElementId material_id{};
    std::string name{};
    MaterialCategory category{MaterialCategory::Generic};
    std::optional<double> density_kg_per_m3{};
    std::optional<double> unit_cost{};
    std::string display_color{"#B0B7C3"};
    std::map<std::string, std::string> metadata{};
};

struct WallAssemblyLayer {
    ElementId material_id{};
    double thickness_meters{};
    WallLayerFunction function{WallLayerFunction::Generic};
    int priority{};
    bool structural{};
    WallLayerSide side{WallLayerSide::Unspecified};
    bool wraps_openings{true};
    bool wraps_ends{true};
};

struct LayeredAssemblyData {
    ElementId assembly_id{};
    LayeredAssemblyKind kind{LayeredAssemblyKind::Floor};
    std::string name{};
    std::vector<WallAssemblyLayer> layers{};
    // Inclusive layer indices.  -1 means infer the contiguous Core range
    // from layer functions.  This mirrors Revit's explicit core boundary
    // concept while remaining backward compatible with old JSON projects.
    int core_start_layer{-1};
    int core_end_layer{-1};
    // Runtime revision for shared assembly invalidation. It is deliberately
    // not authored geometry and is not serialized as project data.
    Revision revision{};
};

struct WallTypeData {
    ElementId wall_type_id{};
    std::string name{};
    WallTypeCategory category{WallTypeCategory::Generic};
    std::vector<WallAssemblyLayer> layers{};
    // Keep the legacy wall-type path semantically equivalent to a layered
    // wall assembly.  -1 means infer the contiguous Core range from the
    // layer functions for backward-compatible projects.
    int core_start_layer{-1};
    int core_end_layer{-1};
};

struct WallRoomAdjacency {
    ElementId wall_id{};
    ElementId room_id{};
    WallRoomSide side{WallRoomSide::Exterior};
};

struct DependencyGraph {
    std::map<ElementId, std::vector<ElementId>> rooms_by_wall{};
    std::map<ElementId, std::vector<ElementId>> openings_by_wall{};
    std::map<ElementId, std::vector<ElementId>> connected_walls_by_wall{};
    std::map<ElementId, std::vector<ElementId>> geometry_by_element{};

    [[nodiscard]] std::vector<ElementId> dependent_rooms(ElementId wall_id) const;
    [[nodiscard]] std::vector<ElementId> dependent_openings(ElementId wall_id) const;
    [[nodiscard]] std::vector<ElementId> connected_walls(ElementId wall_id) const;
    [[nodiscard]] std::vector<ElementId> dependent_geometry(ElementId element_id) const;
};

enum class ValidationSeverity {
    Warning,
    Error
};

enum class ValidationIssueCode {
    OrphanOpening,
    LevelMismatch,
    OpeningOutsideWall,
    OverlappingOpenings,
    MissingRoomBoundaryWall,
    NonPositiveRoomArea,
    WallTooShort,
    InvalidJoin,
    DuplicateJoin
};

struct ValidationIssue {
    ValidationSeverity severity{ValidationSeverity::Error};
    ValidationIssueCode code{ValidationIssueCode::InvalidJoin};
    ElementId element_id{};
    std::string message{};
};

struct ValidationReport {
    std::vector<ValidationIssue> issues{};

    [[nodiscard]] int issue_count() const noexcept;
    [[nodiscard]] int warning_count() const noexcept;
    [[nodiscard]] int error_count() const noexcept;
};

struct WallScheduleRow {
    ElementId wall_id{};
    ElementId level_id{};
    ElementId wall_type_id{};
    std::string wall_type_name{};
    double length_meters{};
    double thickness_meters{};
    double height_meters{};
    double gross_area_square_meters{};
    double opening_area_square_meters{};
    double net_area_square_meters{};
    double gross_volume_cubic_meters{};
    double net_volume_cubic_meters{};
    double interior_finish_area_square_meters{};
    double exterior_finish_area_square_meters{};
    std::map<ElementId, double> material_volume_by_id{};
    std::map<ElementId, double> material_cost_by_id{};
};

struct SlabScheduleRow {
    ElementId slab_id{};
    ElementId level_id{};
    double area_square_meters{};
    double thickness_meters{};
    double volume_cubic_meters{};
    std::string material_or_assembly_name{};
    std::map<ElementId, double> material_volume_by_id{};
    std::map<ElementId, double> material_cost_by_id{};
};

struct FloorFinishScheduleRow {
    ElementId floor_system_id{};
    ElementId room_id{};
    double area_square_meters{};
    std::string assembly_name{};
    std::map<ElementId, double> layer_quantities{};
};

struct CeilingScheduleRow {
    ElementId ceiling_system_id{};
    ElementId room_id{};
    double area_square_meters{};
    std::string assembly_name{};
    std::map<ElementId, double> layer_quantities{};
};

struct RoofScheduleRow {
    ElementId roof_id{};
    ElementId level_id{};
    RoofType roof_type{RoofType::Flat};
    double area_square_meters{};
    double thickness_meters{};
    double volume_cubic_meters{};
    std::string material_or_assembly_name{};
};

struct ColumnScheduleRow {
    ElementId column_id{};
    ElementId level_id{};
    double width_meters{};
    double depth_meters{};
    double height_meters{};
    double volume_cubic_meters{};
    std::string material_name{};
};

struct BeamScheduleRow {
    ElementId beam_id{};
    ElementId level_id{};
    double length_meters{};
    double width_meters{};
    double height_meters{};
    double volume_cubic_meters{};
    std::string material_name{};
};

struct StairScheduleRow {
    ElementId stair_id{};
    ElementId base_level_id{};
    ElementId top_level_id{};
    double width_meters{};
    double total_rise_meters{};
    double total_run_meters{};
    int riser_count{};
    int tread_count{};
    double footprint_area_square_meters{};
    double volume_cubic_meters{};
    std::string material_name{};
};

struct OpeningScheduleRow {
    ElementId element_id{};
    OpeningKind type{OpeningKind::Door};
    ElementId host_wall_id{};
    double width_meters{};
    double height_meters{};
    double area_square_meters{};
    ElementId level_id{};
};

struct RoomScheduleRow {
    ElementId room_id{};
    ElementId level_id{};
    double centerline_area_square_meters{};
    double interior_area_square_meters{};
    double interior_perimeter_meters{};
    double baseboard_length_meters{};
    double floor_finish_area_square_meters{};
    double ceiling_area_square_meters{};
    double interior_wall_finish_area_square_meters{};
};

struct MaterialTakeoffRow {
    ElementId material_id{};
    std::string material_name{};
    QuantityType quantity_type{QuantityType::Volume};
    double quantity{};
    std::string unit{};
    std::vector<ElementId> source_element_ids{};
    std::optional<double> estimated_cost{};
};

class Element {
public:
    using Payload = std::variant<LevelData, WallData, DoorData, WindowData, RoomData, SlabData, RoofData, ColumnData, BeamData, StairData, ProxyData>;

    Element(
        ElementId id,
        ElementKind kind,
        std::string name,
        Payload payload,
        Revision revision = 1,
        MetadataMap metadata = {}
    );

    [[nodiscard]] ElementId id() const noexcept;
    [[nodiscard]] ElementKind kind() const noexcept;
    [[nodiscard]] std::string_view name() const noexcept;
    void set_name(std::string name) noexcept;
    [[nodiscard]] Revision revision() const noexcept;
    [[nodiscard]] const MetadataMap& metadata() const noexcept;
    [[nodiscard]] MetadataMap& metadata() noexcept;

    [[nodiscard]] const WallData* wall() const noexcept;
    [[nodiscard]] WallData* wall() noexcept;
    [[nodiscard]] const DoorData* door() const noexcept;
    [[nodiscard]] DoorData* door() noexcept;
    [[nodiscard]] const WindowData* window() const noexcept;
    [[nodiscard]] WindowData* window() noexcept;
    [[nodiscard]] const LevelData* level() const noexcept;
    [[nodiscard]] const RoomData* room() const noexcept;
    [[nodiscard]] RoomData* room() noexcept;
    [[nodiscard]] const SlabData* slab() const noexcept;
    [[nodiscard]] SlabData* slab() noexcept;
    [[nodiscard]] const RoofData* roof() const noexcept;
    [[nodiscard]] RoofData* roof() noexcept;
    [[nodiscard]] const ColumnData* column() const noexcept;
    [[nodiscard]] ColumnData* column() noexcept;
    [[nodiscard]] const BeamData* beam() const noexcept;
    [[nodiscard]] BeamData* beam() noexcept;
    [[nodiscard]] const StairData* stair() const noexcept;
    [[nodiscard]] StairData* stair() noexcept;
    [[nodiscard]] const ProxyData* proxy() const noexcept;
    [[nodiscard]] ProxyData* proxy() noexcept;

    void touch() noexcept;

private:
    ElementId id_{};
    ElementKind kind_{ElementKind::Wall};
    std::string name_;
    Revision revision_{};
    Payload payload_;
    MetadataMap metadata_{};
};

struct ElementSnapshot {
    Element element;
};

struct DocumentDelta {
    std::vector<ElementSnapshot> before{};
    std::vector<ElementSnapshot> after{};
};

} // namespace tbe::core
