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
#include <vector>

namespace tbe::core {

namespace {

constexpr std::uint32_t TBEB_MAGIC = 0x42454254; // 'T','B','E','B'
constexpr std::uint32_t TBEB_VERSION = 1;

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
    void write_i64(std::int64_t v) {
        std::uint64_t uv = static_cast<std::uint64_t>(v);
        for (int i = 0; i < 8; ++i) {
            buffer_.push_back(static_cast<std::uint8_t>((uv >> (i * 8)) & 0xFF));
        }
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

} // namespace

std::vector<std::uint8_t> Document::to_binary() const {
    BinaryWriter writer;

    // 1. Header
    writer.write_u32(TBEB_MAGIC);
    writer.write_u32(TBEB_VERSION);
    writer.write_u32(0); // flags

    // 2. Project / Document Name
    writer.write_string(name_);

    // 3. Levels
    std::vector<const Element*> levels;
    for (const auto& elem : elements_) {
        if (elem.level() != nullptr) {
            levels.push_back(&elem);
        }
    }

    writer.write_u32(static_cast<std::uint32_t>(levels.size()));
    for (const auto* lvl : levels) {
        writer.write_i64(static_cast<std::int64_t>(lvl->id()));
        writer.write_string(lvl->name());
        writer.write_f64(lvl->level()->elevation_meters);
    }

    // 4. Elements (non-level)
    std::vector<const Element*> non_level_elements;
    for (const auto& elem : elements_) {
        if (elem.level() == nullptr) {
            non_level_elements.push_back(&elem);
        }
    }

    writer.write_u32(static_cast<std::uint32_t>(non_level_elements.size()));
    for (const auto* elem : non_level_elements) {
        writer.write_i64(static_cast<std::int64_t>(elem->id()));

        // Determine kind
        std::uint16_t kind = ArvelaKind::Proxy;
        const auto cat_it = elem->metadata().find("category");
        if (cat_it != elem->metadata().end()) {
            kind = string_to_arvela_kind(cat_it->second.value);
        } else {
            switch (elem->kind()) {
                case ElementKind::Wall: kind = ArvelaKind::Wall; break;
                case ElementKind::Door: kind = ArvelaKind::Door; break;
                case ElementKind::Window: kind = ArvelaKind::Window; break;
                case ElementKind::Slab: kind = ArvelaKind::Floor; break;
                case ElementKind::Roof: kind = ArvelaKind::Roof; break;
                case ElementKind::Column: kind = ArvelaKind::Column; break;
                case ElementKind::Beam: kind = ArvelaKind::Beam; break;
                case ElementKind::Stair: kind = ArvelaKind::Stair; break;
                case ElementKind::Room: kind = ArvelaKind::Room; break;
                default: kind = ArvelaKind::Proxy; break;
            }
        }
        writer.write_u16(kind);
        writer.write_string(elem->name());
        writer.write_u32(static_cast<std::uint32_t>(elem->revision()));

        // Level ID & Spatial bounds
        std::int64_t level_id = 0;
        double pos_x = 0.0, pos_y = 0.0, pos_z = 0.0;
        double width = 1.0, depth = 1.0, height = 1.0;
        const MeshBuffer* mesh = nullptr;

        if (const auto* p = elem->proxy(); p != nullptr) {
            level_id = static_cast<std::int64_t>(p->level_id);
            pos_x = p->position.x;
            pos_y = p->position.y;
            width = p->width_meters;
            depth = p->depth_meters;
            height = p->height_meters;
            mesh = &p->mesh;
        } else if (const auto* w = elem->wall(); w != nullptr) {
            level_id = static_cast<std::int64_t>(w->level_id);
            pos_x = (w->axis.start.x + w->axis.end.x) * 0.5;
            pos_y = (w->axis.start.y + w->axis.end.y) * 0.5;
            height = w->height_meters;
            width = w->thickness_meters;
            mesh = &w->geometry.mesh;
        } else if (const auto* c = elem->column(); c != nullptr) {
            level_id = static_cast<std::int64_t>(c->level_id);
            pos_x = c->position.x;
            pos_y = c->position.y;
            width = c->width_meters;
            depth = c->depth_meters;
            height = c->height_meters;
            mesh = &c->mesh;
        } else if (const auto* b = elem->beam(); b != nullptr) {
            level_id = static_cast<std::int64_t>(b->level_id);
            pos_x = (b->start.x + b->end.x) * 0.5;
            pos_y = (b->start.y + b->end.y) * 0.5;
            mesh = &b->mesh;
        } else if (const auto* s = elem->slab(); s != nullptr) {
            level_id = static_cast<std::int64_t>(s->level_id);
            height = s->thickness_meters;
            mesh = &s->mesh;
        } else if (const auto* r = elem->roof(); r != nullptr) {
            level_id = static_cast<std::int64_t>(r->level_id);
            height = r->thickness_meters;
            mesh = &r->mesh;
        } else if (const auto* st = elem->stair(); st != nullptr) {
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

        // Mesh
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

        // Metadata
        auto meta = elem->metadata();
        if (const auto* w = elem->wall(); w != nullptr) {
            meta["axis_start_x"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.start.x)};
            meta["axis_start_y"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.start.y)};
            meta["axis_end_x"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.end.x)};
            meta["axis_end_y"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->axis.end.y)};
            meta["thickness"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->thickness_meters)};
            meta["height"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(w->height_meters)};
        }
        writer.write_u16(static_cast<std::uint16_t>(std::min<std::size_t>(meta.size(), 65535)));
        for (const auto& [k, v] : meta) {
            writer.write_string(k);
            writer.write_string(v.value);
        }
    }

    return writer.take_buffer();
}

Document Document::from_binary(std::span<const std::uint8_t> bytes) {
    BinaryReader reader(bytes);

    std::uint32_t magic = reader.read_u32();
    if (magic != TBEB_MAGIC) {
        throw std::invalid_argument("Invalid Arvela binary format magic header");
    }

    std::uint32_t version = reader.read_u32();
    if (version > TBEB_VERSION) {
        throw std::invalid_argument("Unsupported Arvela binary format version: " + std::to_string(version));
    }

    [[maybe_unused]] std::uint32_t flags = reader.read_u32();

    std::string project_name = reader.read_string();
    if (project_name.empty()) {
        project_name = "Arvela Project";
    }

    Document document(project_name);
    std::vector<Element> elements;
    ElementId max_id = 1;

    // 1. Levels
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

    // 2. Elements
    std::uint32_t elem_count = reader.read_u32();
    elements.reserve(elements.size() + elem_count);

    for (std::uint32_t i = 0; i < elem_count; ++i) {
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

        // Mesh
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

        // Metadata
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

        if (static_cast<ElementId>(id) > max_id) {
            max_id = static_cast<ElementId>(id);
        }

        // Reconstruct parametric Wall elements when axis metadata is present so
        // Revit-imported walls support interactive authoring (doors/windows/joins).
        bool created_parametric = false;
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
                    created_parametric = true;
                }
            }
        }

        if (!created_parametric) {
            // Create Proxy element retaining complete mesh and metadata
            ProxyData proxy{
                .level_id = static_cast<ElementId>(level_id),
                .position = Point2{pos_x, pos_y},
                .width_meters = width,
                .depth_meters = depth,
                .height_meters = height,
                .mesh = std::move(mesh),
            };

            elements.emplace_back(
                static_cast<ElementId>(id),
                ElementKind::Proxy,
                std::move(name),
                std::move(proxy),
                revision
            );
            elements.back().metadata() = std::move(meta);
        }
    }

    document.replace_state(std::move(project_name), std::move(elements), max_id + 1);
    ensure_default_project_catalog(document);

    return document;
}

} // namespace tbe::core
