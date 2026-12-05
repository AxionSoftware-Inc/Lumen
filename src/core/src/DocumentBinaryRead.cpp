#include "tbe/core/Document.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <span>
#include <stdexcept>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace tbe::core {

namespace {

constexpr std::uint32_t TBEB_MAGIC = 0x42454254; // 'T','B','E','B'
constexpr std::uint32_t TBEB_VERSION_1 = 1;
constexpr std::uint32_t TBEB_VERSION_2 = 2;
constexpr std::uint16_t TBEB_CHUNK_VERSION_1 = 1;

namespace ArvelaKind {
    [[maybe_unused]] constexpr std::uint16_t Level = 0;
    constexpr std::uint16_t Wall = 1;
    constexpr std::uint16_t Door = 2;
    constexpr std::uint16_t Window = 3;
    constexpr std::uint16_t Floor = 4;
    constexpr std::uint16_t Roof = 5;
    constexpr std::uint16_t Column = 6;
    constexpr std::uint16_t Beam = 7;
    constexpr std::uint16_t Stair = 8;
    constexpr std::uint16_t Room = 9;
    constexpr std::uint16_t Proxy = 10;
    constexpr std::uint16_t Ceiling = 11;
}

std::uint16_t string_to_arvela_kind(std::string_view cat) {
    if (cat == "Walls" || cat == "Wall") return ArvelaKind::Wall;
    if (cat == "Doors" || cat == "Door") return ArvelaKind::Door;
    if (cat == "Windows" || cat == "Window") return ArvelaKind::Window;
    if (cat == "Floors" || cat == "Floor" || cat == "Slab") return ArvelaKind::Floor;
    if (cat == "Roofs" || cat == "Roof") return ArvelaKind::Roof;
    if (cat == "Columns" || cat == "Structural Columns" || cat == "Column") return ArvelaKind::Column;
    if (cat == "Structural Framing" || cat == "Beam") return ArvelaKind::Beam;
    if (cat == "Stairs" || cat == "Stair") return ArvelaKind::Stair;
    if (cat == "Rooms" || cat == "Room") return ArvelaKind::Room;
    if (cat == "Ceilings" || cat == "Ceiling") return ArvelaKind::Ceiling;
    return ArvelaKind::Proxy;
}

class BinaryWriter {
public:
    void write_u8(std::uint8_t v) {
        buffer_.push_back(v);
    }
    void write_u16(std::uint16_t v) {
        buffer_.push_back(static_cast<std::uint8_t>(v & 0xFF));
        buffer_.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
    }
    void write_u32(std::uint32_t v) {
        buffer_.push_back(static_cast<std::uint8_t>(v & 0xFF));
        buffer_.push_back(static_cast<std::uint8_t>((v >> 8) & 0xFF));
        buffer_.push_back(static_cast<std::uint8_t>((v >> 16) & 0xFF));
        buffer_.push_back(static_cast<std::uint8_t>((v >> 24) & 0xFF));
    }
    void write_u64(std::uint64_t v) {
        for (int i = 0; i < 8; ++i) {
            buffer_.push_back(static_cast<std::uint8_t>((v >> (i * 8)) & 0xFF));
        }
    }
    void write_i64(std::int64_t v) {
        write_u64(static_cast<std::uint64_t>(v));
    }
    void write_f32(float v) {
        std::uint32_t uv;
        std::memcpy(&uv, &v, sizeof(v));
        write_u32(uv);
    }
    void write_f64(double v) {
        std::uint64_t uv;
        std::memcpy(&uv, &v, sizeof(v));
        write_i64(static_cast<std::int64_t>(uv));
    }
    void write_string(std::string_view s) {
        std::uint16_t len = static_cast<std::uint16_t>(std::min<std::size_t>(s.size(), 65535));
        write_u16(len);
        if (len > 0) {
            buffer_.insert(buffer_.end(), reinterpret_cast<const std::uint8_t*>(s.data()), reinterpret_cast<const std::uint8_t*>(s.data() + len));
        }
    }
    void write_chunk(const char (&tag)[5], std::uint16_t chunk_version, std::span<const std::uint8_t> payload) {
        for (int i = 0; i < 4; ++i) {
            buffer_.push_back(static_cast<std::uint8_t>(tag[i]));
        }
        write_u16(0); // chunk_flags
        write_u16(chunk_version);
        write_u64(static_cast<std::uint64_t>(payload.size()));
        if (!payload.empty()) {
            buffer_.insert(buffer_.end(), payload.begin(), payload.end());
        }
    }
    [[nodiscard]] const std::vector<std::uint8_t>& buffer() const noexcept { return buffer_; }
    [[nodiscard]] std::vector<std::uint8_t> take_buffer() { return std::move(buffer_); }

private:
    std::vector<std::uint8_t> buffer_;
};

class BinaryReader {
public:
    explicit BinaryReader(std::span<const std::uint8_t> bytes)
        : data_(bytes.data()), size_(bytes.size()), offset_(0) {}

    [[nodiscard]] bool has_bytes(std::size_t count) const noexcept {
        return offset_ + count <= size_;
    }

    [[nodiscard]] std::size_t offset() const noexcept { return offset_; }

    void skip(std::size_t count) {
        if (count > size_ - offset_) {
            throw std::runtime_error("Unexpected end of binary stream (skip)");
        }
        offset_ += count;
    }

    std::uint8_t read_u8() {
        if (offset_ + 1 > size_) throw std::runtime_error("Unexpected end of binary stream (u8)");
        return data_[offset_++];
    }

    std::string read_tag() {
        if (offset_ + 4 > size_) throw std::runtime_error("Unexpected end of binary stream (tag)");
        std::string tag(reinterpret_cast<const char*>(data_ + offset_), 4);
        offset_ += 4;
        return tag;
    }

    std::uint64_t read_u64() {
        if (offset_ + 8 > size_) throw std::runtime_error("Unexpected end of binary stream (u64)");
        std::uint64_t uv = 0;
        for (int i = 0; i < 8; ++i) {
            uv |= (static_cast<std::uint64_t>(data_[offset_ + i]) << (i * 8));
        }
        offset_ += 8;
        return uv;
    }

    std::span<const std::uint8_t> read_subspan(std::size_t count) {
        if (count > size_ - offset_) {
            throw std::runtime_error("Unexpected end of binary stream (subspan)");
        }
        auto span = std::span<const std::uint8_t>(data_ + offset_, count);
        offset_ += count;
        return span;
    }

    std::uint16_t read_u16() {
        if (offset_ + 2 > size_) throw std::runtime_error("Unexpected end of binary stream (u16)");
        std::uint16_t v = static_cast<std::uint16_t>(data_[offset_]) |
                          (static_cast<std::uint16_t>(data_[offset_ + 1]) << 8);
        offset_ += 2;
        return v;
    }

    std::uint32_t read_u32() {
        if (offset_ + 4 > size_) throw std::runtime_error("Unexpected end of binary stream (u32)");
        std::uint32_t v = static_cast<std::uint32_t>(data_[offset_]) |
                          (static_cast<std::uint32_t>(data_[offset_ + 1]) << 8) |
                          (static_cast<std::uint32_t>(data_[offset_ + 2]) << 16) |
                          (static_cast<std::uint32_t>(data_[offset_ + 3]) << 24);
        offset_ += 4;
        return v;
    }

    std::int64_t read_i64() {
        if (offset_ + 8 > size_) throw std::runtime_error("Unexpected end of binary stream (i64)");
        std::uint64_t uv = 0;
        for (int i = 0; i < 8; ++i) {
            uv |= (static_cast<std::uint64_t>(data_[offset_ + i]) << (i * 8));
        }
        offset_ += 8;
        return static_cast<std::int64_t>(uv);
    }

    float read_f32() {
        std::uint32_t uv = read_u32();
        float v;
        std::memcpy(&v, &uv, sizeof(v));
        return v;
    }

    double read_f64() {
        std::int64_t uv = read_i64();
        double v;
        std::memcpy(&v, &uv, sizeof(v));
        return v;
    }

    std::string read_string() {
        std::uint16_t len = read_u16();
        if (len == 0) return {};
        if (offset_ + len > size_) throw std::runtime_error("Unexpected end of binary stream (string)");
        std::string s(reinterpret_cast<const char*>(data_ + offset_), len);
        offset_ += len;
        return s;
    }

    std::span<const float> read_f32_array(std::size_t count) {
        std::size_t byte_count = count * sizeof(float);
        if (offset_ + byte_count > size_) throw std::runtime_error("Unexpected end of binary stream (f32 array)");
        const float* ptr = reinterpret_cast<const float*>(data_ + offset_);
        offset_ += byte_count;
        return std::span<const float>(ptr, count);
    }

    std::span<const std::int32_t> read_i32_array(std::size_t count) {
        std::size_t byte_count = count * sizeof(std::int32_t);
        if (offset_ + byte_count > size_) throw std::runtime_error("Unexpected end of binary stream (i32 array)");
        const std::int32_t* ptr = reinterpret_cast<const std::int32_t*>(data_ + offset_);
        offset_ += byte_count;
        return std::span<const std::int32_t>(ptr, count);
    }

private:
    const std::uint8_t* data_;
    std::size_t size_;
    std::size_t offset_;
};

void write_mesh(BinaryWriter& writer, const MeshBuffer* mesh) {
    if (mesh != nullptr && !mesh->vertices.empty() && !mesh->indices.empty()) {
        std::uint32_t vert_count = static_cast<std::uint32_t>(mesh->vertices.size() * 3);
        writer.write_u32(vert_count);
        for (const auto& v : mesh->vertices) {
            writer.write_f32(static_cast<float>(v.x));
            writer.write_f32(static_cast<float>(v.y));
            writer.write_f32(static_cast<float>(v.z));
        }
        std::uint32_t ind_count = static_cast<std::uint32_t>(mesh->indices.size());
        writer.write_u32(ind_count);
        for (const auto idx : mesh->indices) {
            writer.write_u32(idx);
        }
    } else {
        writer.write_u32(0);
        writer.write_u32(0);
    }
}

MeshBuffer read_mesh(BinaryReader& reader) {
    MeshBuffer mesh;
    std::uint32_t vert_count = reader.read_u32();
    if (vert_count > 0) {
        auto floats = reader.read_f32_array(vert_count);
        mesh.vertices.reserve(vert_count / 3);
        for (std::size_t v = 0; v + 2 < floats.size(); v += 3) {
            mesh.vertices.push_back(Point3{
                static_cast<double>(floats[v]),
                static_cast<double>(floats[v + 1]),
                static_cast<double>(floats[v + 2])
            });
        }
    }
    std::uint32_t ind_count = reader.read_u32();
    if (ind_count > 0) {
        auto indices = reader.read_i32_array(ind_count);
        mesh.indices.reserve(ind_count);
        for (auto idx : indices) {
            mesh.indices.push_back(static_cast<std::uint32_t>(idx));
        }
    }
    return mesh;
}

void write_metadata(BinaryWriter& writer, const std::map<std::string, MetadataValue>& meta) {
    writer.write_u16(static_cast<std::uint16_t>(std::min<std::size_t>(meta.size(), 65535)));
    for (const auto& [k, v] : meta) {
        writer.write_string(k);
        writer.write_string(v.value);
    }
}

std::map<std::string, MetadataValue> read_metadata(BinaryReader& reader, std::uint16_t kind) {
    std::map<std::string, MetadataValue> meta;
    std::uint16_t meta_count = reader.read_u16();
    for (std::uint16_t m = 0; m < meta_count; ++m) {
        std::string k = reader.read_string();
        std::string v = reader.read_string();
        meta[k] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(v)
        };
    }
    if (meta.find("category") == meta.end()) {
        std::string cat_name = "Generic Model";
        switch (kind) {
            case ArvelaKind::Wall: cat_name = "Walls"; break;
            case ArvelaKind::Door: cat_name = "Doors"; break;
            case ArvelaKind::Window: cat_name = "Windows"; break;
            case ArvelaKind::Floor: cat_name = "Floors"; break;
            case ArvelaKind::Roof: cat_name = "Roofs"; break;
            case ArvelaKind::Column: cat_name = "Columns"; break;
            case ArvelaKind::Beam: cat_name = "Structural Framing"; break;
            case ArvelaKind::Stair: cat_name = "Stairs"; break;
            case ArvelaKind::Ceiling: cat_name = "Ceilings"; break;
            default: break;
        }
        meta["category"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::move(cat_name)};
    }
    return meta;
}

std::uint16_t resolve_arvela_kind(const Element& elem) {
    const auto cat_it = elem.metadata().find("category");
    if (cat_it != elem.metadata().end()) {
        return string_to_arvela_kind(cat_it->second.value);
    }
    switch (elem.kind()) {
        case ElementKind::Wall: return ArvelaKind::Wall;
        case ElementKind::Door: return ArvelaKind::Door;
        case ElementKind::Window: return ArvelaKind::Window;
        case ElementKind::Slab: return ArvelaKind::Floor;
        case ElementKind::Roof: return ArvelaKind::Roof;
        case ElementKind::Column: return ArvelaKind::Column;
        case ElementKind::Beam: return ArvelaKind::Beam;
        case ElementKind::Stair: return ArvelaKind::Stair;
        case ElementKind::Room: return ArvelaKind::Room;
        default: return ArvelaKind::Proxy;
    }
}

void write_element_record(BinaryWriter& writer, const Element& elem) {
    writer.write_i64(static_cast<std::int64_t>(elem.id()));
    writer.write_u16(resolve_arvela_kind(elem));
    writer.write_string(elem.name());
    writer.write_u32(static_cast<std::uint32_t>(elem.revision()));

    std::int64_t level_id = 0;
    double pos_x = 0.0, pos_y = 0.0, pos_z = 0.0;
    double width = 1.0, depth = 1.0, height = 1.0;
    const MeshBuffer* mesh = nullptr;

    if (const auto* p = elem.proxy(); p != nullptr) {
        level_id = static_cast<std::int64_t>(p->level_id);
        pos_x = p->position.x;
        pos_y = p->position.y;
        width = p->width_meters;
        depth = p->depth_meters;
        height = p->height_meters;
        mesh = &p->mesh;
    } else if (const auto* w = elem.wall(); w != nullptr) {
        level_id = static_cast<std::int64_t>(w->level_id);
        pos_x = (w->axis.start.x + w->axis.end.x) * 0.5;
        pos_y = (w->axis.start.y + w->axis.end.y) * 0.5;
        height = w->height_meters;
        width = w->thickness_meters;
        mesh = &w->geometry.mesh;
    } else if (const auto* c = elem.column(); c != nullptr) {
        level_id = static_cast<std::int64_t>(c->level_id);
        pos_x = c->position.x;
        pos_y = c->position.y;
        width = c->width_meters;
        depth = c->depth_meters;
        height = c->height_meters;
        mesh = &c->mesh;
    } else if (const auto* b = elem.beam(); b != nullptr) {
        level_id = static_cast<std::int64_t>(b->level_id);
        pos_x = (b->start.x + b->end.x) * 0.5;
        pos_y = (b->start.y + b->end.y) * 0.5;
        mesh = &b->mesh;
    } else if (const auto* s = elem.slab(); s != nullptr) {
        level_id = static_cast<std::int64_t>(s->level_id);
        height = s->thickness_meters;
        mesh = &s->mesh;
    } else if (const auto* r = elem.roof(); r != nullptr) {
        level_id = static_cast<std::int64_t>(r->level_id);
        height = r->thickness_meters;
        mesh = &r->mesh;
    } else if (const auto* st = elem.stair(); st != nullptr) {
        level_id = static_cast<std::int64_t>(st->base_level_id);
        width = st->width_meters;
        mesh = &st->mesh;
    }

    writer.write_i64(level_id);
    writer.write_f64(pos_x);
    writer.write_f64(pos_y);
    writer.write_f64(pos_z);
    writer.write_f64(width);
    writer.write_f64(depth);
    writer.write_f64(height);

    write_mesh(writer, mesh);

    auto meta = elem.metadata();
    if (const auto* w = elem.wall(); w != nullptr) {
        meta["axis_start_x"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.start.x)};
        meta["axis_start_y"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.start.y)};
        meta["axis_end_x"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.end.x)};
        meta["axis_end_y"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.end.y)};
        meta["thickness"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->thickness_meters)};
        meta["height"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->height_meters)};
    }
    write_metadata(writer, meta);
}

Element build_element_from_record(
    std::int64_t id,
    std::uint16_t kind,
    std::string name,
    std::uint32_t revision,
    std::int64_t level_id,
    double pos_x,
    double pos_y,
    double width,
    double depth,
    double height,
    MeshBuffer mesh,
    std::map<std::string, MetadataValue> meta,
    ElementId& max_id
) {
    if (static_cast<ElementId>(id) > max_id) {
        max_id = static_cast<ElementId>(id);
    }

    if (kind == ArvelaKind::Wall) {
        auto try_read_double = [&](const char* k1, const char* k2, double& out) -> bool {
            auto it = meta.find(k1);
            if (it == meta.end() && k2 != nullptr) it = meta.find(k2);
            if (it == meta.end()) return false;
            try {
                out = std::stod(it->second.value);
                return std::isfinite(out);
            } catch (...) {
                return false;
            }
        };
        double sx = 0.0, sy = 0.0, ex = 0.0, ey = 0.0;
        if (try_read_double("axis_start_x", "start_x", sx) &&
            try_read_double("axis_start_y", "start_y", sy) &&
            try_read_double("axis_end_x", "end_x", ex) &&
            try_read_double("axis_end_y", "end_y", ey)) {
            double dx = ex - sx;
            double dy = ey - sy;
            if (dx * dx + dy * dy > 1e-8) {
                double thick = width > 1e-4 ? width : 0.25;
                double h = height > 1e-4 ? height : 3.0;
                try_read_double("thickness", "thickness_meters", thick);
                try_read_double("height", "height_meters", h);

                WallData wall_data{};
                wall_data.level_id = static_cast<ElementId>(level_id);
                wall_data.base_level_id = static_cast<ElementId>(level_id);
                wall_data.axis = Line2{Point2{sx, sy}, Point2{ex, ey}};
                wall_data.thickness_meters = std::max(0.02, thick);
                wall_data.height_meters = std::max(0.1, h);
                wall_data.geometry.dirty = false;
                wall_data.layered_geometry.dirty = false;
                wall_data.geometry.triangles = static_cast<int>(mesh.indices.size() / 3);
                wall_data.geometry.mesh = std::move(mesh);

                Element elem(
                    static_cast<ElementId>(id),
                    ElementKind::Wall,
                    std::move(name),
                    std::move(wall_data),
                    revision
                );
                elem.metadata() = std::move(meta);
                return elem;
            }
        }
    }

    ProxyData proxy{
        .level_id = static_cast<ElementId>(level_id),
        .position = Point2{pos_x, pos_y},
        .width_meters = width,
        .depth_meters = depth,
        .height_meters = height,
        .mesh = std::move(mesh),
    };
    Element elem(
        static_cast<ElementId>(id),
        ElementKind::Proxy,
        std::move(name),
        std::move(proxy),
        revision
    );

    // Promote imported external family instances (e.g., Revit FamilyInstance with
    // family_asset_key or family_name+type_name) into native family metadata so the
    // app's family optimizer, inspector, and GPU instancer work automatically.
    auto meta_text = [&](const char* key) -> std::string {
        const auto it = meta.find(key);
        return it == meta.end() ? std::string{} : it->second.value;
    };
    const auto to_lower_ascii = [](std::string s) {
        for (char& ch : s) {
            if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
        }
        return s;
    };
    const std::string cat_lower = to_lower_ascii(meta_text("category"));
    const bool is_system_category =
        cat_lower == "walls" || cat_lower == "floors" || cat_lower == "slabs" ||
        cat_lower == "roofs" || cat_lower == "ceilings" || cat_lower == "stairs" ||
        cat_lower == "ramps" || cat_lower == "toposolid" || cat_lower == "topography" ||
        cat_lower == "site" || cat_lower == "pipes" || cat_lower == "ducts" ||
        cat_lower == "conduits" || cat_lower == "cable trays" || cat_lower == "flex pipes" ||
        cat_lower == "flex ducts" || cat_lower == "wires";
    if (!is_system_category) {
        const std::string asset_key = meta_text("family_asset_key");
        const std::string fam_name = meta_text("family_name");
        const std::string typ_name = meta_text("type_name");
        std::string resolved_asset_id = asset_key;
        if (resolved_asset_id.empty() && !fam_name.empty() && !typ_name.empty()) {
            resolved_asset_id = "imported_family:" + fam_name + ":" + typ_name;
        }
        if (!resolved_asset_id.empty()) {
            if (meta_text("family_asset_id").empty()) {
                meta["family_asset_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = resolved_asset_id};
            }
            if (meta_text("family_type_id").empty()) {
                meta["family_type_id"] = MetadataValue{.kind = MetadataValueKind::Text, .value = resolved_asset_id};
            }
            if (meta_text("family_type_name").empty() && !typ_name.empty()) {
                meta["family_type_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = typ_name};
            }
            if (meta_text("family_category").empty() && !cat_lower.empty()) {
                meta["family_category"] = MetadataValue{.kind = MetadataValueKind::Text, .value = cat_lower};
            }
            if (meta_text("family_origin").empty()) {
                meta["family_origin"] = MetadataValue{.kind = MetadataValueKind::Text, .value = "imported_auto_family"};
            }
        }
    }

    elem.metadata() = std::move(meta);
    return elem;
}

Element read_element_record(BinaryReader& reader, ElementId& max_id) {
    std::int64_t id = reader.read_i64();
    std::uint16_t kind = reader.read_u16();
    std::string name = reader.read_string();
    std::uint32_t revision = reader.read_u32();
    std::int64_t level_id = reader.read_i64();

    double pos_x = reader.read_f64();
    double pos_y = reader.read_f64();
    [[maybe_unused]] double pos_z = reader.read_f64();
    double width = reader.read_f64();
    double depth = reader.read_f64();
    double height = reader.read_f64();

    MeshBuffer mesh = read_mesh(reader);
    auto meta = read_metadata(reader, kind);

    return build_element_from_record(
        id, kind, std::move(name), revision, level_id,
        pos_x, pos_y, width, depth, height,
        std::move(mesh), std::move(meta), max_id);
}

Element read_symbol_instance_record(
    BinaryReader& reader,
    const std::unordered_map<std::uint32_t, MeshBuffer>& symbol_meshes,
    ElementId& max_id
) {
    std::int64_t id = reader.read_i64();
    std::uint16_t kind = reader.read_u16();
    std::string name = reader.read_string();
    std::uint32_t revision = reader.read_u32();
    std::int64_t level_id = reader.read_i64();

    double pos_x = reader.read_f64();
    double pos_y = reader.read_f64();
    [[maybe_unused]] double pos_z = reader.read_f64();
    double width = reader.read_f64();
    double depth = reader.read_f64();
    double height = reader.read_f64();

    std::uint32_t symbol_id = reader.read_u32();
    auto t = reader.read_f32_array(12);
    auto meta = read_metadata(reader, kind);

    MeshBuffer mesh;
    if (const auto sym_it = symbol_meshes.find(symbol_id); sym_it != symbol_meshes.end()) {
        const auto& sym = sym_it->second;
        mesh.vertices.reserve(sym.vertices.size());
        const double t0 = t[0], t1 = t[1], t2 = t[2], t3 = t[3];
        const double t4 = t[4], t5 = t[5], t6 = t[6], t7 = t[7];
        const double t8 = t[8], t9 = t[9], t10 = t[10], t11 = t[11];
        for (const auto& v : sym.vertices) {
            mesh.vertices.push_back(Point3{
                t0 * v.x + t1 * v.y + t2 * v.z + t3,
                t4 * v.x + t5 * v.y + t6 * v.z + t7,
                t8 * v.x + t9 * v.y + t10 * v.z + t11
            });
        }
        const double det =
            t0 * (t5 * t10 - t6 * t9) -
            t1 * (t4 * t10 - t6 * t8) +
            t2 * (t4 * t9 - t5 * t8);
        mesh.indices = sym.indices;
        if (det < 0.0) {
            for (std::size_t idx = 0; idx + 2 < mesh.indices.size(); idx += 3) {
                std::swap(mesh.indices[idx + 1], mesh.indices[idx + 2]);
            }
        }
    }

    if (meta.find("family_symbol_mesh_id") == meta.end()) {
        meta["family_symbol_mesh_id"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::to_string(symbol_id)
        };
    }

    return build_element_from_record(
        id, kind, std::move(name), revision, level_id,
        pos_x, pos_y, width, depth, height,
        std::move(mesh), std::move(meta), max_id);
}

} // namespace

std::vector<std::uint8_t> Document::to_binary() const {
    return to_binary_v2();
}

std::vector<std::uint8_t> Document::to_binary_v1() const {
    BinaryWriter writer;

    writer.write_u32(TBEB_MAGIC);
    writer.write_u32(TBEB_VERSION_1);
    writer.write_u32(0); // flags

    writer.write_string(name_);

    std::vector<const Element*> levels;
    std::vector<const Element*> non_level_elements;
    for (const auto& elem : elements_) {
        if (elem.level() != nullptr) {
            levels.push_back(&elem);
        } else {
            non_level_elements.push_back(&elem);
        }
    }

    writer.write_u32(static_cast<std::uint32_t>(levels.size()));
    for (const auto* lvl : levels) {
        writer.write_i64(static_cast<std::int64_t>(lvl->id()));
        writer.write_string(lvl->name());
        writer.write_f64(lvl->level()->elevation_meters);
    }

    writer.write_u32(static_cast<std::uint32_t>(non_level_elements.size()));
    for (const auto* elem : non_level_elements) {
        write_element_record(writer, *elem);
    }

    return writer.take_buffer();
}

std::vector<std::uint8_t> Document::to_binary_v2() const {
    BinaryWriter writer;

    // 16-byte TBEB v2 header
    writer.write_u32(TBEB_MAGIC);
    writer.write_u32(TBEB_VERSION_2);
    writer.write_u32(0); // flags
    writer.write_u32(0); // reserved

    // META chunk
    {
        BinaryWriter meta_w;
        meta_w.write_string(name_);
        meta_w.write_i64(static_cast<std::int64_t>(next_id_));
        writer.write_chunk("META", TBEB_CHUNK_VERSION_1, meta_w.buffer());
    }

    std::vector<const Element*> levels;
    std::vector<const Element*> walls;
    std::vector<const Element*> instances;
    for (const auto& elem : elements_) {
        if (elem.level() != nullptr) {
            levels.push_back(&elem);
        } else if (elem.wall() != nullptr) {
            walls.push_back(&elem);
        } else {
            instances.push_back(&elem);
        }
    }

    // LEVL chunk
    if (!levels.empty()) {
        BinaryWriter lvl_w;
        lvl_w.write_u32(static_cast<std::uint32_t>(levels.size()));
        for (const auto* lvl : levels) {
            lvl_w.write_i64(static_cast<std::int64_t>(lvl->id()));
            lvl_w.write_string(lvl->name());
            lvl_w.write_f64(lvl->level()->elevation_meters);
            lvl_w.write_f64(lvl->level()->default_wall_height_meters);
            lvl_w.write_u8(lvl->level()->is_story ? 1 : 0);
        }
        writer.write_chunk("LEVL", TBEB_CHUNK_VERSION_1, lvl_w.buffer());
    }

    // WALL chunk (native parametric WallData)
    if (!walls.empty()) {
        BinaryWriter wall_w;
        wall_w.write_u32(static_cast<std::uint32_t>(walls.size()));
        for (const auto* elem : walls) {
            const auto* w = elem->wall();
            wall_w.write_i64(static_cast<std::int64_t>(elem->id()));
            wall_w.write_string(elem->name());
            wall_w.write_u32(static_cast<std::uint32_t>(elem->revision()));
            wall_w.write_i64(static_cast<std::int64_t>(w->level_id));
            wall_w.write_i64(static_cast<std::int64_t>(w->base_level_id));
            wall_w.write_i64(static_cast<std::int64_t>(w->top_level_id));
            wall_w.write_f64(w->base_offset_meters);
            wall_w.write_f64(w->top_offset_meters);
            wall_w.write_u8(static_cast<std::uint8_t>(w->height_mode));
            wall_w.write_f64(w->axis.start.x);
            wall_w.write_f64(w->axis.start.y);
            wall_w.write_f64(w->axis.end.x);
            wall_w.write_f64(w->axis.end.y);
            wall_w.write_f64(w->thickness_meters);
            wall_w.write_f64(w->height_meters);
            wall_w.write_i64(static_cast<std::int64_t>(w->wall_type_id));
            write_mesh(wall_w, &w->geometry.mesh);
            write_metadata(wall_w, elem->metadata());
        }
        writer.write_chunk("WALL", TBEB_CHUNK_VERSION_1, wall_w.buffer());
    }

    // INST chunk (remaining non-level, non-wall elements)
    if (!instances.empty()) {
        BinaryWriter inst_w;
        inst_w.write_u32(static_cast<std::uint32_t>(instances.size()));
        for (const auto* elem : instances) {
            write_element_record(inst_w, *elem);
        }
        writer.write_chunk("INST", TBEB_CHUNK_VERSION_1, inst_w.buffer());
    }

    // END! chunk
    writer.write_chunk("END!", TBEB_CHUNK_VERSION_1, {});

    return writer.take_buffer();
}

Document Document::from_binary(std::span<const std::uint8_t> bytes) {
    BinaryReader reader(bytes);

    std::uint32_t magic = reader.read_u32();
    if (magic != TBEB_MAGIC) {
        throw std::invalid_argument("Invalid Arvela binary format magic header");
    }

    std::uint32_t version = reader.read_u32();
    if (version == 0 || version > TBEB_VERSION_2) {
        throw std::invalid_argument("Unsupported Arvela binary format version: " + std::to_string(version));
    }

    [[maybe_unused]] std::uint32_t flags = reader.read_u32();

    if (version == TBEB_VERSION_1) {
        std::string project_name = reader.read_string();
        if (project_name.empty()) {
            project_name = "Arvela Project";
        }

        Document document(project_name);
        std::vector<Element> elements;
        ElementId max_id = 1;

        std::uint32_t level_count = reader.read_u32();
        for (std::uint32_t i = 0; i < level_count; ++i) {
            std::int64_t id = reader.read_i64();
            std::string name = reader.read_string();
            double elevation = reader.read_f64();

            if (static_cast<ElementId>(id) > max_id) {
                max_id = static_cast<ElementId>(id);
            }

            elements.emplace_back(
                static_cast<ElementId>(id),
                ElementKind::Level,
                name,
                LevelData{
                    .name = name,
                    .elevation_meters = elevation,
                    .default_wall_height_meters = 3.0,
                    .is_story = true,
                },
                0
            );
        }

        std::uint32_t elem_count = reader.read_u32();
        elements.reserve(elements.size() + elem_count);
        for (std::uint32_t i = 0; i < elem_count; ++i) {
            elements.push_back(read_element_record(reader, max_id));
        }

        document.replace_state(std::move(project_name), std::move(elements), max_id + 1);
        document.set_automatic_wall_join_enabled(false);
        ensure_default_project_catalog(document);
        return document;
    }

    // TBEB v2 chunked format
    [[maybe_unused]] std::uint32_t reserved = reader.read_u32();
    std::string project_name = "Tecton Project";
    std::vector<Element> elements;
    std::unordered_map<std::uint32_t, MeshBuffer> symbol_meshes;
    ElementId max_id = 1;
    ElementId explicit_next_id = 0;

    while (reader.has_bytes(16)) {
        std::string tag = reader.read_tag();
        [[maybe_unused]] std::uint16_t chunk_flags = reader.read_u16();
        [[maybe_unused]] std::uint16_t chunk_version = reader.read_u16();
        std::uint64_t payload_size = reader.read_u64();

        if (tag == "END!") {
            if (payload_size > 0) {
                reader.skip(static_cast<std::size_t>(payload_size));
            }
            break;
        }

        auto payload = reader.read_subspan(static_cast<std::size_t>(payload_size));
        BinaryReader chunk_reader(payload);

        if (tag == "META") {
            std::string name = chunk_reader.read_string();
            if (!name.empty()) {
                project_name = std::move(name);
            }
            if (chunk_reader.has_bytes(8)) {
                explicit_next_id = static_cast<ElementId>(chunk_reader.read_i64());
            }
        } else if (tag == "LEVL") {
            std::uint32_t count = chunk_reader.read_u32();
            for (std::uint32_t i = 0; i < count; ++i) {
                std::int64_t id = chunk_reader.read_i64();
                std::string name = chunk_reader.read_string();
                double elevation = chunk_reader.read_f64();
                double default_h = chunk_reader.read_f64();
                bool is_story = chunk_reader.read_u8() != 0;
                if (static_cast<ElementId>(id) > max_id) {
                    max_id = static_cast<ElementId>(id);
                }
                elements.emplace_back(
                    static_cast<ElementId>(id),
                    ElementKind::Level,
                    name,
                    LevelData{
                        .name = name,
                        .elevation_meters = elevation,
                        .default_wall_height_meters = default_h > 0.1 ? default_h : 3.0,
                        .is_story = is_story,
                    },
                    0
                );
            }
        } else if (tag == "WALL") {
            std::uint32_t count = chunk_reader.read_u32();
            elements.reserve(elements.size() + count);
            for (std::uint32_t i = 0; i < count; ++i) {
                std::int64_t id = chunk_reader.read_i64();
                std::string name = chunk_reader.read_string();
                std::uint32_t revision = chunk_reader.read_u32();
                ElementId level_id = static_cast<ElementId>(chunk_reader.read_i64());
                ElementId base_level_id = static_cast<ElementId>(chunk_reader.read_i64());
                ElementId top_level_id = static_cast<ElementId>(chunk_reader.read_i64());
                double base_offset = chunk_reader.read_f64();
                double top_offset = chunk_reader.read_f64();
                WallHeightMode height_mode = static_cast<WallHeightMode>(chunk_reader.read_u8());
                double sx = chunk_reader.read_f64();
                double sy = chunk_reader.read_f64();
                double ex = chunk_reader.read_f64();
                double ey = chunk_reader.read_f64();
                double thickness = chunk_reader.read_f64();
                double height = chunk_reader.read_f64();
                ElementId wall_type_id = static_cast<ElementId>(chunk_reader.read_i64());
                MeshBuffer mesh = read_mesh(chunk_reader);
                auto meta = read_metadata(chunk_reader, ArvelaKind::Wall);

                if (static_cast<ElementId>(id) > max_id) {
                    max_id = static_cast<ElementId>(id);
                }

                WallData wall_data{};
                wall_data.level_id = level_id;
                wall_data.base_level_id = base_level_id;
                wall_data.top_level_id = top_level_id;
                wall_data.base_offset_meters = base_offset;
                wall_data.top_offset_meters = top_offset;
                wall_data.height_mode = height_mode;
                wall_data.axis = Line2{Point2{sx, sy}, Point2{ex, ey}};
                wall_data.thickness_meters = std::max(0.02, thickness);
                wall_data.height_meters = std::max(0.1, height);
                wall_data.wall_type_id = wall_type_id;
                wall_data.geometry.dirty = false;
                wall_data.layered_geometry.dirty = false;
                wall_data.geometry.triangles = static_cast<int>(mesh.indices.size() / 3);
                wall_data.geometry.mesh = std::move(mesh);

                elements.emplace_back(
                    static_cast<ElementId>(id),
                    ElementKind::Wall,
                    std::move(name),
                    std::move(wall_data),
                    revision
                );
                elements.back().metadata() = std::move(meta);
            }
        } else if (tag == "SYMB") {
            std::uint32_t count = chunk_reader.read_u32();
            symbol_meshes.reserve(count);
            for (std::uint32_t i = 0; i < count; ++i) {
                std::uint32_t symbol_id = chunk_reader.read_u32();
                symbol_meshes[symbol_id] = read_mesh(chunk_reader);
            }
        } else if (tag == "INST") {
            std::uint32_t count = chunk_reader.read_u32();
            elements.reserve(elements.size() + count);
            for (std::uint32_t i = 0; i < count; ++i) {
                elements.push_back(read_element_record(chunk_reader, max_id));
            }
        } else if (tag == "SINS") {
            std::uint32_t count = chunk_reader.read_u32();
            elements.reserve(elements.size() + count);
            for (std::uint32_t i = 0; i < count; ++i) {
                elements.push_back(read_symbol_instance_record(chunk_reader, symbol_meshes, max_id));
            }
        }
        // Unknown chunks are skipped automatically because read_subspan already consumed payload_size bytes.
    }

    ElementId next_id = std::max(max_id + 1, explicit_next_id);
    Document document(project_name);
    document.replace_state(std::move(project_name), std::move(elements), next_id);
    document.set_automatic_wall_join_enabled(false);
    ensure_default_project_catalog(document);
    return document;
}

} // namespace tbe::core
