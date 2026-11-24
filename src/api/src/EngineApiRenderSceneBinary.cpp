#include "EngineApiRenderScene.hpp"
#include "EngineApiInternal.hpp"

#include <cstring>
#include <type_traits>

namespace tbe::api::detail {

namespace {

class BinaryWriter {
public:
    explicit BinaryWriter(std::size_t reserve_bytes = 65536) {
        buffer_.reserve(reserve_bytes);
    }

    void write_bytes(const void* data, std::size_t size) {
        const auto* ptr = static_cast<const std::uint8_t*>(data);
        buffer_.insert(buffer_.end(), ptr, ptr + size);
    }

    template <typename T>
    void write_pod(T value) {
        static_assert(std::is_trivially_copyable_v<T>);
        write_bytes(&value, sizeof(T));
    }

    void write_u8(std::uint8_t value) { write_pod(value); }
    void write_u32(std::uint32_t value) { write_pod(value); }
    void write_i32(std::int32_t value) { write_pod(value); }
    void write_u64(std::uint64_t value) { write_pod(value); }
    void write_f64(double value) { write_pod(safe_value(value)); }

    void write_string(const std::string& value) {
        const auto length = static_cast<std::uint32_t>(value.size());
        write_u32(length);
        if (length > 0) {
            write_bytes(value.data(), length);
        }
    }

    std::vector<std::uint8_t> take() { return std::move(buffer_); }

private:
    std::vector<std::uint8_t> buffer_;
};

void write_layers(BinaryWriter& out, const std::vector<RenderSceneWallLayerDTO>& layers) {
    out.write_u32(static_cast<std::uint32_t>(layers.size()));
    for (const auto& layer : layers) {
        out.write_u64(layer.material_id.value);
        out.write_f64(layer.thickness_meters);
        out.write_i32(static_cast<std::int32_t>(layer.function));
        out.write_i32(static_cast<std::int32_t>(layer.priority));
        out.write_u8(layer.structural ? 1 : 0);
        out.write_i32(static_cast<std::int32_t>(layer.side));
        out.write_u8(layer.wraps_openings ? 1 : 0);
        out.write_u8(layer.wraps_ends ? 1 : 0);
    }
}

template <typename SurfaceType>
void write_surface_types(BinaryWriter& out, const std::vector<SurfaceType>& types) {
    out.write_u32(static_cast<std::uint32_t>(types.size()));
    for (const auto& item : types) {
        out.write_u64(item.id.value);
        out.write_string(item.name);
        out.write_string(item.surface_key);
        out.write_f64(item.total_thickness_meters);
        out.write_i32(static_cast<std::int32_t>(item.core_start_layer));
        out.write_i32(static_cast<std::int32_t>(item.core_end_layer));
        write_layers(out, item.layers);
    }
}

} // namespace

std::vector<std::uint8_t> render_scene_to_binary(const RenderSceneDTO& scene) {
    const std::size_t approx_bytes =
        256 + scene.objects.size() * 128 + scene.vertex_count * 24 + scene.index_count * 4;
    BinaryWriter out(approx_bytes);

    // Magic "TBEB" + format version 1
    out.write_bytes("TBEB", 4);
    out.write_u32(1);

    out.write_u32(static_cast<std::uint32_t>(scene.scene_version));
    out.write_string(scene.units);
    out.write_string(scene.coordinate_system);
    out.write_u64(static_cast<std::uint64_t>(scene.object_count));
    out.write_u64(static_cast<std::uint64_t>(scene.vertex_count));
    out.write_u64(static_cast<std::uint64_t>(scene.index_count));

    // Levels
    out.write_u32(static_cast<std::uint32_t>(scene.levels.size()));
    for (const auto& level : scene.levels) {
        out.write_u64(level.level_id.value);
        out.write_string(level.name);
        out.write_f64(level.elevation_meters);
        out.write_f64(level.default_wall_height_meters);
    }

    // Materials
    out.write_u32(static_cast<std::uint32_t>(scene.materials.size()));
    for (const auto& material : scene.materials) {
        out.write_u64(material.id.value);
        out.write_string(material.name);
        out.write_i32(static_cast<std::int32_t>(material.category));
        out.write_string(material.display_color);
    }

    // Wall types
    out.write_u32(static_cast<std::uint32_t>(scene.wall_types.size()));
    for (const auto& wall_type : scene.wall_types) {
        out.write_u64(wall_type.id.value);
        out.write_string(wall_type.name);
        const std::string category = wall_type.category == ApiWallTypeCategory::Interior
            ? "interior"
            : wall_type.category == ApiWallTypeCategory::Exterior
                ? "exterior"
                : "generic";
        out.write_string(category);
        out.write_f64(wall_type.total_thickness_meters);
        out.write_i32(static_cast<std::int32_t>(wall_type.core_start_layer));
        out.write_i32(static_cast<std::int32_t>(wall_type.core_end_layer));
        write_layers(out, wall_type.layers);
    }

    // Floor, roof, stair types
    write_surface_types(out, scene.floor_types);
    write_surface_types(out, scene.roof_types);
    write_surface_types(out, scene.stair_types);

    // Sections
    out.write_u32(static_cast<std::uint32_t>(scene.sections.size()));
    for (const auto& section : scene.sections) {
        out.write_string(section.name);
        out.write_f64(section.start.x);
        out.write_f64(section.start.y);
        out.write_f64(section.end.x);
        out.write_f64(section.end.y);
    }

    // Objects
    out.write_u32(static_cast<std::uint32_t>(scene.objects.size()));
    for (const auto& object : scene.objects) {
        out.write_u64(object.element_id.value);
        out.write_string(api_kind_name(object.kind));
        out.write_u64(object.level_id.value);
        out.write_u8(object.selectable ? 1 : 0);
        out.write_u8(object.visible_by_default ? 1 : 0);
        out.write_u64(static_cast<std::uint64_t>(object.revision));
        out.write_string(object.material_category);

        // Bounds
        out.write_f64(object.bounds.min.x);
        out.write_f64(object.bounds.min.y);
        out.write_f64(object.bounds.min.z);
        out.write_f64(object.bounds.max.x);
        out.write_f64(object.bounds.max.y);
        out.write_f64(object.bounds.max.z);

        // Feature edges
        out.write_u32(static_cast<std::uint32_t>(object.feature_edges.size()));
        for (const auto& edge : object.feature_edges) {
            out.write_u8(edge.role == RenderSceneFeatureEdgeRole::OpeningContour ? 1 : 0);
            out.write_f64(edge.start.x);
            out.write_f64(edge.start.y);
            out.write_f64(edge.start.z);
            out.write_f64(edge.end.x);
            out.write_f64(edge.end.y);
            out.write_f64(edge.end.z);
        }

        // Metadata
        out.write_u32(static_cast<std::uint32_t>(object.metadata.size()));
        for (const auto& [key, value] : object.metadata) {
            out.write_string(key);
            out.write_string(value);
        }

        // Mesh
        out.write_u32(static_cast<std::uint32_t>(object.mesh.positions.size()));
        for (const auto& point : object.mesh.positions) {
            out.write_f64(point.x);
            out.write_f64(point.y);
            out.write_f64(point.z);
        }
        out.write_u32(static_cast<std::uint32_t>(object.mesh.indices.size()));
        for (const auto index : object.mesh.indices) {
            out.write_u32(static_cast<std::uint32_t>(index));
        }
        out.write_u32(static_cast<std::uint32_t>(object.mesh.triangle_material_ids.size()));
        for (const auto mat_id : object.mesh.triangle_material_ids) {
            out.write_u32(static_cast<std::uint32_t>(mat_id));
        }
        if (object.mesh.normals.has_value()) {
            out.write_u8(1);
            const auto& normals = *object.mesh.normals;
            out.write_u32(static_cast<std::uint32_t>(normals.size()));
            for (const auto& normal : normals) {
                out.write_f64(normal.x);
                out.write_f64(normal.y);
                out.write_f64(normal.z);
            }
        } else {
            out.write_u8(0);
        }
    }

    return out.take();
}

} // namespace tbe::api::detail
