#pragma once

#include "tbe/core/AnalyticalModel.hpp"
#include "tbe/core/Discipline.hpp"
#include "tbe/core/Element.hpp"
#include "tbe/core/Plan2dBinary.hpp"

#include <cstdint>
#include <filesystem>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace tbe::core {

enum class GeometryDetail {
    // Fast analytical envelope used by interactive viewport rendering.
    Envelope,
    // Per-layer mesh used by core-level authoring/tests and explicit detail
    // exports. Quantities never require this mesh: assemblies are semantic.
    Layered,
};

class Document {
public:
    explicit Document(std::string name);

    [[nodiscard]] std::string_view name() const noexcept;
    void rename(std::string name);
    [[nodiscard]] const UnitSettings& unit_settings() const noexcept;
    void set_unit_settings(UnitSettings settings);

    ElementId create_material(
        std::string name,
        MaterialCategory category,
        std::optional<double> density_kg_per_m3 = std::nullopt,
        std::optional<double> unit_cost = std::nullopt,
        std::map<std::string, std::string> metadata = {},
        std::string display_color = "#B0B7C3"
    );
    [[nodiscard]] const MaterialDefinition* get_material(ElementId material_id) const noexcept;
    void update_material(MaterialDefinition material);
    ElementId create_wall_type(std::string name, std::vector<WallAssemblyLayer> layers, WallTypeCategory category = WallTypeCategory::Generic);
    [[nodiscard]] const WallTypeData* get_wall_type(ElementId wall_type_id) const noexcept;
    void update_wall_type(WallTypeData wall_type);
    ElementId create_layered_assembly(LayeredAssemblyKind kind, std::string name, std::vector<WallAssemblyLayer> layers);
    [[nodiscard]] const LayeredAssemblyData* get_layered_assembly(ElementId assembly_id) const noexcept;
    void update_layered_assembly(LayeredAssemblyData assembly);
    ElementId create_level(std::string name, double elevation_meters, double default_wall_height_meters);
    ElementId create_wall(
        std::string name,
        Line2 axis,
        double thickness_meters,
        double height_meters,
        ElementId level_id = 0,
        ElementId assembly_id = 0,
        ElementId wall_type_id = 0
    );
    ElementId create_curved_wall(
        std::string name,
        Line2 chord,
        WallArcData arc,
        double thickness_meters,
        double height_meters,
        ElementId level_id = 0,
        ElementId assembly_id = 0,
        ElementId wall_type_id = 0
    );
    ElementId create_door(std::string name, ElementId host_wall_id, double offset_meters, double width_meters, double height_meters);
    ElementId create_window(
        std::string name,
        ElementId host_wall_id,
        double offset_meters,
        double width_meters,
        double height_meters,
        double sill_height_meters
    );
    ElementId create_slab(
        ElementId level_id,
        std::vector<Point2> boundary_polygon,
        double thickness_meters,
        ElementId material_id = 0,
        ElementId assembly_id = 0,
        double elevation_offset_meters = 0.0
    );
    ElementId create_roof(
        ElementId level_id,
        std::vector<Point2> boundary_polygon,
        RoofType roof_type,
        double thickness_meters,
        ElementId material_id = 0,
        ElementId assembly_id = 0,
        std::optional<double> slope_degrees = std::nullopt,
        std::optional<double> overhang_meters = std::nullopt,
        std::vector<ElementId> source_wall_ids = {}
    );
    ElementId create_column(
        ElementId level_id,
        Point2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        ElementId material_id
    );
    ElementId create_beam(
        ElementId level_id,
        Point2 start,
        Point2 end,
        double width_meters,
        double height_meters,
        ElementId material_id,
        double elevation_offset_meters = 0.0,
        double start_cutback_meters = 0.0,
        double end_cutback_meters = 0.0,
        BeamVerticalJustification vertical_justification = BeamVerticalJustification::Top
    );
    ElementId create_stair(
        ElementId base_level_id,
        ElementId top_level_id,
        Point2 start,
        Point2 direction,
        double width_meters,
        double total_rise_meters,
        double total_run_meters,
        int riser_count,
        int tread_count,
        ElementId material_id,
        ElementId assembly_id = 0
    );
    ElementId create_stair_layout(
        ElementId base_level_id,
        ElementId top_level_id,
        std::vector<Point2> path_points,
        double width_meters,
        double total_rise_meters,
        int riser_count,
        int tread_count,
        double landing_depth_meters,
        StairLayoutKind layout_kind,
        bool railing_enabled,
        ElementId material_id = 0,
        ElementId assembly_id = 0
    );
    void update_stair_layout(
        ElementId stair_id,
        std::vector<Point2> path_points,
        double width_meters,
        double landing_depth_meters,
        StairLayoutKind layout_kind,
        bool railing_enabled
    );
    /// Adds a lightweight box for a physical IFC product whose exact profile
    /// is not supported by the analytical importer.
    ElementId create_proxy(
        std::string name,
        ElementId level_id,
        Point2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        MeshBuffer mesh = {}
    );
    ElementId create_room(
        std::string name,
        ElementId level_id,
        std::vector<Point2> polygon,
        std::vector<ElementId> boundary_wall_ids = {}
    );
    void update_room(
        ElementId room_id,
        std::optional<std::string> name,
        std::optional<std::string> number = std::nullopt
    );
    ElementId create_floor_system_for_room(ElementId room_id, ElementId assembly_id);
    ElementId create_ceiling_system_for_room(ElementId room_id, ElementId assembly_id, double height_offset_meters = 0.0);
    std::vector<ElementId> generate_floor_systems_for_all_rooms(ElementId default_assembly_id);
    std::vector<ElementId> generate_ceiling_systems_for_all_rooms(ElementId default_assembly_id, double height_offset_meters = 0.0);
    ElementId create_floor_system_from_profile(
        ElementId level_id,
        std::vector<Point2> boundary_polygon,
        ElementId assembly_id,
        double thickness_meters = 0.18
    );
    ElementId create_ceiling_system_from_profile(
        ElementId level_id,
        std::vector<Point2> boundary_polygon,
        ElementId assembly_id,
        double height_offset_meters = 0.0
    );
    void update_floor_system_from_room(ElementId room_id);
    void update_ceiling_system_from_room(ElementId room_id);
    void update_level(ElementId level_id, std::optional<std::string> name, std::optional<double> elevation_meters, std::optional<double> default_wall_height_meters);
    void move_level_elevation(ElementId level_id, double elevation_meters);
    void set_wall_level_constraints(
        ElementId wall_id,
        ElementId base_level_id,
        ElementId top_level_id,
        double base_offset_meters,
        double top_offset_meters,
        WallHeightMode height_mode
    );
    void set_opening_level_lock(ElementId opening_id, bool locked);
    void set_opening_level(ElementId opening_id, ElementId level_id);
    void set_opening_level_constraint(ElementId opening_id, ElementId level_id, double level_offset_meters);
    std::vector<ElementId> create_elements_from_profile(const ProfileDraft& draft);
    void set_wall_type(ElementId wall_id, ElementId wall_type_id);
    /// Applies a wall type edit with copy-on-write semantics. A type is
    /// updated in place only when this wall is its sole user; shared types
    /// are cloned once and the wall is rebound to the clone. This keeps
    /// per-wall layer editing isolated without accumulating duplicate types.
    ElementId upsert_wall_type_for_wall(
        ElementId wall_id,
        std::string name,
        std::vector<WallAssemblyLayer> layers,
        WallTypeCategory category = WallTypeCategory::Generic,
        int core_start_layer = -1,
        int core_end_layer = -1
    );
    /// Applies a layered assembly to a supported non-wall element. A Wall-kind
    /// assembly is accepted only for low-level legacy compatibility; wall
    /// authoring uses set_wall_type instead.
    void set_element_assembly(ElementId element_id, ElementId assembly_id);
    /// Applies a material directly to any element (wall, slab, roof, stair, column, beam, etc.).
    void set_element_material(ElementId element_id, ElementId material_id);
    /// Stores the reusable family definition reference on an instance. The
    /// instance keeps only this small reference and its native parameters;
    /// family geometry remains owned by the family asset/type layer.
    void set_element_family_reference(
        ElementId element_id,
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
    /// Translates a movable, non-hosted instance in the project plane. Hosted
    /// openings use move_hosted_opening because their position is wall-local.
    void move_element(ElementId element_id, Point2 delta);
    /// Rotates a movable, non-hosted instance in the project plane around center.
    void rotate_element(ElementId element_id, double angle_radians, Point2 center);
    /// Replaces the native geometry envelope of a reusable family instance
    /// without changing its stable element id or family reference.
    void update_family_instance(
        ElementId element_id,
        Point2 position,
        double width_meters,
        double depth_meters,
        double height_meters,
        MeshBuffer mesh = {}
    );
    /// Copies elements to one or more target levels. Hosted openings (doors/windows)
    /// whose host walls are among the copied elements are automatically rebound to the
    /// newly created target walls.
    std::vector<ElementId> copy_elements_to_levels(
        const std::vector<ElementId>& element_ids,
        const std::vector<ElementId>& target_level_ids
    );
    /// Copies all model elements hosted on source_level_id to target_level_ids.
    std::vector<ElementId> copy_level_elements(
        ElementId source_level_id,
        const std::vector<ElementId>& target_level_ids
    );
    /// Converts legacy Wall-kind assemblies and dual-source wall records into
    /// the single canonical WallTypeData source. This is idempotent and is
    /// called after project load as well as by wall authoring adapters.
    void normalize_wall_type_sources();
    void update_roof_properties(ElementId roof_id, RoofType roof_type, std::optional<double> slope_degrees, std::optional<double> overhang_meters);
    void set_roof_level(ElementId roof_id, ElementId level_id);
    /// Updates physical column dimensions and regenerates dependent structural joins/cuts.
    void update_column(
        ElementId column_id,
        double width_meters,
        double depth_meters,
        double height_meters,
        ElementId material_id = 0
    );
    /// Updates beam geometry, vertical alignment, and regenerates dependent joins.
    void update_beam(
        ElementId beam_id,
        Point2 start,
        Point2 end,
        double width_meters,
        double height_meters,
        double elevation_offset_meters,
        BeamVerticalJustification vertical_justification,
        ElementId material_id = 0
    );
    /// Extracts a connected 3D analytical frame snapshot (nodes & members) for FEA.
    [[nodiscard]] AnalyticalModelSnapshot extract_analytical_model() const;
    /// Creates/removes an explicit structural void in a wall. No destructive
    /// boolean is performed; the host wall owns the cut profile semantically.
    void set_structural_wall_cut(ElementId wall_id, ElementId cutter_id, bool enabled, double clearance_meters = 0.0);
    /// Stores an explicit analytical beam-to-column join. Geometry remains
    /// separate and cheap to regenerate.
    void set_beam_column_join(ElementId beam_id, ElementId column_id, bool enabled);
    void set_beam_elevation_offset(ElementId beam_id, double offset_meters);
    void set_beam_cutbacks(ElementId beam_id, double start_cutback_meters, double end_cutback_meters);
    void set_beam_vertical_justification(ElementId beam_id, BeamVerticalJustification justification);
    void set_wall_properties(ElementId wall_id, double thickness_meters, double height_meters, ElementId wall_type_id = 0);
    void set_wall_axis(ElementId wall_id, Line2 axis);
    /// Updates the analytic circular definition of an existing curved wall.
    /// The wall remains one semantic element; its openings and joins are
    /// validated/rebuilt as part of the same authoring transaction.
    void set_curved_wall_geometry(ElementId wall_id, Line2 chord, WallArcData arc);
    /// Applies an axis edit transactionally. A rigid body move carries only
    /// immediate joined endpoints; an endpoint-handle edit stays local.
    void set_wall_axis_with_joins(ElementId wall_id, Line2 axis);
    /// Allows or disallows automatic joining at wall endpoints (Revit-like Allow/Disallow Join).
    void set_wall_join_allowed(ElementId wall_id, bool start_allowed, bool end_allowed);
    /// Flips wall direction: swaps start and end, preserves openings by adjusting their offsets.
    void flip_wall(ElementId wall_id);
    /// Atomically trims or extends the explicitly chosen endpoint of two
    /// same-storey wall axes to their infinite-line intersection.
    void trim_extend_walls(
        ElementId first_wall_id,
        bool first_uses_start,
        ElementId second_wall_id,
        bool second_uses_start
    );
    ElementId split_wall(ElementId wall_id, double offset_meters);
    void delete_element(ElementId element_id);
    void move_hosted_opening(ElementId opening_id, double offset_meters);
    // Compatibility wrappers; all horizontal opening edits delegate to the
    // single hosted-opening transaction below.
    void resize_door(ElementId door_id, double width_meters, double height_meters);
    void resize_window(ElementId window_id, double width_meters, double height_meters, double sill_height_meters);
    /// Validates and applies all horizontal/vertical opening edits as one
    /// document mutation. The host wall is updated only after the complete
    /// candidate opening has passed validation.
    void update_hosted_opening(
        ElementId opening_id,
        double offset_meters,
        double width_meters,
        double height_meters,
        double sill_height_meters
    );

    void auto_join_walls();
    /// Rebuilds deterministic host relations: beam-to-column joins, safe
    /// column-to-wall cuts and stair openings in matching floor/ceiling systems.
    void auto_join_structural_elements();
    [[nodiscard]] const std::vector<HostRelation>& host_relations() const noexcept;
    /// Bulk import/template construction can defer expensive join discovery
    /// until a deliberate authoring operation asks for it.
    void set_automatic_wall_join_enabled(bool enabled) noexcept;
    std::vector<ElementId> detect_rooms();
    [[nodiscard]] std::vector<ElementId> detect_rooms_for_levels(const std::vector<ElementId>& level_ids);
    void regenerate_dirty_geometry(GeometryDetail detail = GeometryDetail::Layered);
    [[nodiscard]] DependencyGraph build_dependency_graph() const;
    [[nodiscard]] const DependencyGraph& dependency_graph() const;
    [[nodiscard]] Revision dependency_graph_version() const noexcept;
    void mark_rooms_dirty_for_wall(ElementId wall_id);
    std::vector<ElementId> recompute_dirty_rooms();
    std::vector<ElementId> recompute_all_rooms();
    [[nodiscard]] const std::vector<ElementId>& dirty_room_ids() const noexcept;
    /// Drops only deferred room-discovery requests. Existing rooms remain
    /// intact; final compute can still explicitly recompute all rooms.
    void clear_dirty_room_requests() noexcept;
    [[nodiscard]] ValidationReport validate_document() const;
    [[nodiscard]] std::vector<WallRoomAdjacency> wall_room_adjacencies() const;
    [[nodiscard]] std::vector<WallScheduleRow> generate_wall_schedule() const;
    [[nodiscard]] std::vector<OpeningScheduleRow> generate_opening_schedule() const;
    [[nodiscard]] std::vector<RoomScheduleRow> generate_room_schedule() const;
    [[nodiscard]] std::vector<SlabScheduleRow> generate_slab_schedule() const;
    [[nodiscard]] std::vector<RoofScheduleRow> generate_roof_schedule() const;
    [[nodiscard]] std::vector<ColumnScheduleRow> generate_column_schedule() const;
    [[nodiscard]] std::vector<BeamScheduleRow> generate_beam_schedule() const;
    [[nodiscard]] std::vector<StairScheduleRow> generate_stair_schedule() const;
    [[nodiscard]] bool wall_uses_glass(const WallData& wall) const;
    [[nodiscard]] std::vector<FloorFinishScheduleRow> generate_floor_finish_schedule() const;
    [[nodiscard]] std::vector<CeilingScheduleRow> generate_ceiling_schedule() const;
    [[nodiscard]] std::vector<MaterialTakeoffRow> generate_material_takeoff() const;
    [[nodiscard]] Plan2dSceneView export_plan_2d(std::int64_t level_id = 0) const;
    void export_floorplan_svg(const std::filesystem::path& path) const;
    void export_mesh_obj(const std::filesystem::path& path) const;
    void export_debug_report_json(const std::filesystem::path& path) const;

    [[nodiscard]] std::string to_json() const;
    [[nodiscard]] static Document from_json(std::string_view json);
    [[nodiscard]] std::vector<std::uint8_t> to_binary() const;
    [[nodiscard]] std::vector<std::uint8_t> to_binary_v1() const;
    [[nodiscard]] std::vector<std::uint8_t> to_binary_v2() const;
    [[nodiscard]] static Document from_binary(std::span<const std::uint8_t> bytes);

    [[nodiscard]] const std::vector<Element>& elements() const noexcept;
    [[nodiscard]] const std::map<ElementId, MaterialDefinition>& materials() const noexcept;
    [[nodiscard]] const std::map<ElementId, WallTypeData>& wall_types() const noexcept;
    [[nodiscard]] const std::map<ElementId, LayeredAssemblyData>& layered_assemblies() const noexcept;
    [[nodiscard]] const std::map<ElementId, FloorSystemData>& floor_systems() const noexcept;
    [[nodiscard]] const std::map<ElementId, CeilingSystemData>& ceiling_systems() const noexcept;
    [[nodiscard]] std::optional<Element> find(ElementId id) const;
    [[nodiscard]] const Element* find_ptr(ElementId id) const noexcept;
    [[nodiscard]] Element* find_ptr(ElementId id) noexcept;
    void restore_element(Element element);
    void remove_element(ElementId id);

private:
    [[nodiscard]] ElementId allocate_id() noexcept;
    [[nodiscard]] Element& require_level(ElementId id);
    [[nodiscard]] Element& require_wall(ElementId id);
    [[nodiscard]] const Element& require_wall(ElementId id) const;
    [[nodiscard]] Element& require_door(ElementId id);
    [[nodiscard]] Element& require_window(ElementId id);
    [[nodiscard]] const Element* find_host_wall_for_opening(ElementId opening_id) const noexcept;
    [[nodiscard]] const Element& require_room(ElementId id) const;
    [[nodiscard]] Element& require_room(ElementId id);
    [[nodiscard]] double wall_thickness(const WallData& wall) const;
    [[nodiscard]] std::string wall_type_name(ElementId wall_type_id) const;
    [[nodiscard]] double total_wall_type_thickness(const WallTypeData& wall_type) const;
    [[nodiscard]] bool wall_type_uses_glass(const WallTypeData& wall_type) const;
    [[nodiscard]] bool layered_assembly_uses_glass(const LayeredAssemblyData& assembly) const;
    [[nodiscard]] ElementId wall_type_for_assembly(const LayeredAssemblyData& assembly);
    [[nodiscard]] std::string layered_assembly_name(ElementId assembly_id) const;
    [[nodiscard]] double level_elevation(ElementId level_id) const;
    [[nodiscard]] double resolved_wall_base_elevation(const WallData& wall) const;
    [[nodiscard]] double resolved_wall_height(const WallData& wall) const;
    [[nodiscard]] double resolved_roof_surface_area(const RoofData& roof) const;
    [[nodiscard]] std::vector<Point2> normalized_profile_polygon(const ProfileDraft& draft) const;
    void add_opening_to_wall(ElementId host_wall_id, HostedOpening opening);
    void validate_opening(const WallData& wall, double offset_meters, double width_meters, double height_meters) const;
    void validate_wall_axis(Line2 axis, double thickness_meters, double height_meters) const;
    void validate_wall_openings(const WallData& wall, std::optional<ElementId> ignored_opening_id = std::nullopt) const;
    void update_wall_opening(ElementId host_wall_id, const HostedOpening& opening);
    void sync_opening_level_constraint(ElementId opening_id);
    void remove_hosted_opening(ElementId host_wall_id, ElementId opening_id);
    void touch_related_rooms(ElementId wall_id) noexcept;
    void refresh_dependencies_for_wall(ElementId wall_id);
    void ensure_level_elevation_available(double elevation_meters, ElementId ignored_level_id = 0) const;
    void index_level(ElementId level_id, double elevation_meters);
    void unindex_level(ElementId level_id, double elevation_meters) noexcept;
    void add_issue(ValidationReport& report, ValidationSeverity severity, ValidationIssueCode code, ElementId element_id, std::string message) const;
    void invalidate_dependency_graph_cache() noexcept;
    void mark_wall_dirty(Element& wall) noexcept;
    void replace_state(std::string name, std::vector<Element> elements, ElementId next_id);

    std::string name_;
    UnitSettings unit_settings_{};
    std::vector<Element> elements_;
    std::unordered_map<ElementId, std::size_t> element_index_map_{};
    void rebuild_element_index() noexcept;
    void index_element(ElementId id) noexcept;
    // Level elevations are unique within epsilon. Keep that invariant in an
    // ordered index so level authoring and large-model loading stay O(log n)
    // instead of scanning every element for each new level.
    std::map<double, ElementId> level_ids_by_elevation_{};
    ElementId next_id_{1};
    std::map<ElementId, MaterialDefinition> materials_{};
    std::map<ElementId, WallTypeData> wall_types_{};
    std::map<ElementId, LayeredAssemblyData> layered_assemblies_{};
    std::map<ElementId, FloorSystemData> floor_systems_{};
    std::map<ElementId, CeilingSystemData> ceiling_systems_{};
    std::vector<std::pair<ElementId, ElementId>> beam_column_joins_{};
    std::vector<HostRelation> host_relations_{};
    // An explicit "remove wall cut" is a user decision, not an invitation
    // for the automatic resolver to recreate the same void on the next edit.
    std::set<std::pair<ElementId, ElementId>> disabled_auto_structural_cuts_{};
    std::vector<ElementId> dirty_room_ids_{};
    // Levels whose room topology changed. This lets interactive snapshots
    // recompute only the edited storey instead of scanning the whole model.
    std::vector<ElementId> dirty_room_level_ids_{};
    bool automatic_wall_join_enabled_{true};
    // Structural resolution can create semantic wall cuts. Those cuts mark a
    // wall dirty, but must never recursively start a second resolver pass.
    bool resolving_structural_relations_{false};
    mutable DependencyGraph dependency_graph_cache_{};
    mutable bool dependency_graph_dirty_{true};
    mutable Revision dependency_graph_version_{};
};

} // namespace tbe::core
