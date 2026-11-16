#pragma once

#include <cstdint>
#include <vector>
#include <cstring>
#include <stdexcept>
#include <cmath>

namespace tbe::core {

#pragma pack(push, 1)

constexpr std::uint32_t TBE_PLAN2D_MAGIC = 0x54424532; // "TBE2"
constexpr std::uint32_t TBE_PLAN2D_VERSION = 1;

enum class Plan2dKind : std::uint16_t {
    Wall = 1,
    Door = 2,
    Window = 3,
    Column = 4,
    Stair = 5,
    Room = 6,
    Slab = 7
};

enum class Plan2dEditAction : std::uint8_t {
    Add = 1,
    Update = 2,
    Delete = 3,
    Transform = 4
};

struct Plan2dHeader {
    std::uint32_t magic{TBE_PLAN2D_MAGIC};
    std::uint32_t version{TBE_PLAN2D_VERSION};
    std::int64_t level_id{0};
    float min_x{0.0f};
    float min_y{0.0f};
    float max_x{0.0f};
    float max_y{0.0f};
    std::uint32_t wall_count{0};
    std::uint32_t opening_count{0};
    std::uint32_t column_count{0};
    std::uint32_t stair_count{0};
    std::uint32_t room_count{0};
};

struct Plan2dWallRecord {
    std::int64_t id{0};
    float start_x{0.0f};
    float start_y{0.0f};
    float end_x{0.0f};
    float end_y{0.0f};
    float thickness{0.20f};
    std::uint32_t flags{0}; // Bit 0: curved arc, Bit 1: structural
    float arc_bulge{0.0f};
};

struct Plan2dOpeningRecord {
    std::int64_t id{0};
    std::int64_t host_wall_id{0};
    std::uint16_t kind{1}; // 1 = Door, 2 = Window
    std::int16_t swing_direction{1}; // 1 = left, -1 = right
    float offset_meters{0.0f};
    float width_meters{0.90f};
    float sill_height_meters{0.0f};
};

struct Plan2dColumnRecord {
    std::int64_t id{0};
    float center_x{0.0f};
    float center_y{0.0f};
    float width{0.40f};
    float depth{0.40f};
    float rotation_radians{0.0f};
};

struct Plan2dStairRecord {
    std::int64_t id{0};
    float start_x{0.0f};
    float start_y{0.0f};
    float end_x{0.0f};
    float end_y{0.0f};
    float width{1.0f};
    std::uint32_t step_count{16};
    std::uint32_t cut_step_index{8};
};

struct Plan2dPoint {
    float x{0.0f};
    float y{0.0f};
};

struct Plan2dEditDeltaRecord {
    Plan2dEditAction action{Plan2dEditAction::Update};
    Plan2dKind kind{Plan2dKind::Wall};
    std::int64_t element_id{0};
    float param_a{0.0f}; // e.g. delta_x or start_x
    float param_b{0.0f}; // e.g. delta_y or start_y
    float param_c{0.0f}; // e.g. end_x
    float param_d{0.0f}; // e.g. end_y
    float param_e{0.0f}; // e.g. thickness
};

#pragma pack(pop)

struct Plan2dRoomData {
    std::int64_t id{0};
    float area_square_meters{0.0f};
    std::vector<Plan2dPoint> polygon;
};

struct Plan2dSceneView {
    Plan2dHeader header;
    std::vector<Plan2dWallRecord> walls;
    std::vector<Plan2dOpeningRecord> openings;
    std::vector<Plan2dColumnRecord> columns;
    std::vector<Plan2dStairRecord> stairs;
    std::vector<Plan2dRoomData> rooms;

    [[nodiscard]] std::vector<std::uint8_t> serialize() const {
        std::vector<std::uint8_t> buffer;
        Plan2dHeader h = header;
        h.magic = TBE_PLAN2D_MAGIC;
        h.version = TBE_PLAN2D_VERSION;
        h.wall_count = static_cast<std::uint32_t>(walls.size());
        h.opening_count = static_cast<std::uint32_t>(openings.size());
        h.column_count = static_cast<std::uint32_t>(columns.size());
        h.stair_count = static_cast<std::uint32_t>(stairs.size());
        h.room_count = static_cast<std::uint32_t>(rooms.size());

        const auto header_size = sizeof(Plan2dHeader);
        const auto walls_size = walls.size() * sizeof(Plan2dWallRecord);
        const auto openings_size = openings.size() * sizeof(Plan2dOpeningRecord);
        const auto columns_size = columns.size() * sizeof(Plan2dColumnRecord);
        const auto stairs_size = stairs.size() * sizeof(Plan2dStairRecord);

        std::size_t rooms_total_size = 0;
        for (const auto& room : rooms) {
            rooms_total_size += sizeof(std::int64_t) + sizeof(float) + sizeof(std::uint32_t) +
                                room.polygon.size() * sizeof(Plan2dPoint);
        }

        buffer.resize(header_size + walls_size + openings_size + columns_size + stairs_size + rooms_total_size);
        std::uint8_t* ptr = buffer.data();

        std::memcpy(ptr, &h, header_size);
        ptr += header_size;

        if (!walls.empty()) {
            std::memcpy(ptr, walls.data(), walls_size);
            ptr += walls_size;
        }
        if (!openings.empty()) {
            std::memcpy(ptr, openings.data(), openings_size);
            ptr += openings_size;
        }
        if (!columns.empty()) {
            std::memcpy(ptr, columns.data(), columns_size);
            ptr += columns_size;
        }
        if (!stairs.empty()) {
            std::memcpy(ptr, stairs.data(), stairs_size);
            ptr += stairs_size;
        }
        for (const auto& room : rooms) {
            std::memcpy(ptr, &room.id, sizeof(std::int64_t));
            ptr += sizeof(std::int64_t);
            std::memcpy(ptr, &room.area_square_meters, sizeof(float));
            ptr += sizeof(float);
            const auto point_count = static_cast<std::uint32_t>(room.polygon.size());
            std::memcpy(ptr, &point_count, sizeof(std::uint32_t));
            ptr += sizeof(std::uint32_t);
            if (point_count > 0) {
                const auto points_bytes = point_count * sizeof(Plan2dPoint);
                std::memcpy(ptr, room.polygon.data(), points_bytes);
                ptr += points_bytes;
            }
        }

        return buffer;
    }

    static Plan2dSceneView deserialize(const std::uint8_t* data, std::size_t size) {
        if (size < sizeof(Plan2dHeader)) {
            throw std::runtime_error("Plan2d payload is smaller than header");
        }
        Plan2dHeader h;
        std::memcpy(&h, data, sizeof(Plan2dHeader));
        if (h.magic != TBE_PLAN2D_MAGIC) {
            throw std::runtime_error("Invalid Plan2d magic bytes");
        }

        Plan2dSceneView view;
        view.header = h;
        const std::uint8_t* ptr = data + sizeof(Plan2dHeader);
        const std::uint8_t* end = data + size;

        view.walls.resize(h.wall_count);
        if (h.wall_count > 0) {
            const auto byte_count = h.wall_count * sizeof(Plan2dWallRecord);
            if (ptr + byte_count > end) throw std::runtime_error("Buffer overrun on walls");
            std::memcpy(view.walls.data(), ptr, byte_count);
            ptr += byte_count;
        }

        view.openings.resize(h.opening_count);
        if (h.opening_count > 0) {
            const auto byte_count = h.opening_count * sizeof(Plan2dOpeningRecord);
            if (ptr + byte_count > end) throw std::runtime_error("Buffer overrun on openings");
            std::memcpy(view.openings.data(), ptr, byte_count);
            ptr += byte_count;
        }

        view.columns.resize(h.column_count);
        if (h.column_count > 0) {
            const auto byte_count = h.column_count * sizeof(Plan2dColumnRecord);
            if (ptr + byte_count > end) throw std::runtime_error("Buffer overrun on columns");
            std::memcpy(view.columns.data(), ptr, byte_count);
            ptr += byte_count;
        }

        view.stairs.resize(h.stair_count);
        if (h.stair_count > 0) {
            const auto byte_count = h.stair_count * sizeof(Plan2dStairRecord);
            if (ptr + byte_count > end) throw std::runtime_error("Buffer overrun on stairs");
            std::memcpy(view.stairs.data(), ptr, byte_count);
            ptr += byte_count;
        }

        view.rooms.reserve(h.room_count);
        for (std::uint32_t i = 0; i < h.room_count; ++i) {
            if (ptr + sizeof(std::int64_t) + sizeof(float) + sizeof(std::uint32_t) > end) {
                throw std::runtime_error("Buffer overrun on room header");
            }
            Plan2dRoomData room;
            std::memcpy(&room.id, ptr, sizeof(std::int64_t));
            ptr += sizeof(std::int64_t);
            std::memcpy(&room.area_square_meters, ptr, sizeof(float));
            ptr += sizeof(float);
            std::uint32_t count = 0;
            std::memcpy(&count, ptr, sizeof(std::uint32_t));
            ptr += sizeof(std::uint32_t);

            if (count > 0) {
                const auto points_bytes = count * sizeof(Plan2dPoint);
                if (ptr + points_bytes > end) throw std::runtime_error("Buffer overrun on room points");
                room.polygon.resize(count);
                std::memcpy(room.polygon.data(), ptr, points_bytes);
                ptr += points_bytes;
            }
            view.rooms.push_back(std::move(room));
        }

        return view;
    }

    /// Fast in-place application of an editing delta without regenerating the full binary
    void applyEditDelta(const Plan2dEditDeltaRecord& delta) {
        if (delta.kind == Plan2dKind::Wall) {
            for (auto& wall : walls) {
                if (wall.id == delta.element_id) {
                    if (delta.action == Plan2dEditAction::Update || delta.action == Plan2dEditAction::Transform) {
                        wall.start_x = delta.param_a;
                        wall.start_y = delta.param_b;
                        wall.end_x = delta.param_c;
                        wall.end_y = delta.param_d;
                        if (delta.param_e > 0.0f) {
                            wall.thickness = delta.param_e;
                        }
                    }
                    return;
                }
            }
            if (delta.action == Plan2dEditAction::Add) {
                walls.push_back(Plan2dWallRecord{
                    .id = delta.element_id,
                    .start_x = delta.param_a,
                    .start_y = delta.param_b,
                    .end_x = delta.param_c,
                    .end_y = delta.param_d,
                    .thickness = delta.param_e > 0.0f ? delta.param_e : 0.20f,
                });
            }
        }
    }
};

} // namespace tbe::core
