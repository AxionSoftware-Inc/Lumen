#pragma once

#include "tbe/core/Document.hpp"

#include <algorithm>
#include <cmath>
#include <cctype>
#include <cerrno>
#include <map>
#include <sstream>
#include <cstdlib>
#include <iomanip>
#include <stdexcept>
#include <vector>
#include <string>
#include <string_view>

namespace tbe::core {

struct JsonValue {
    using Object = std::map<std::string, JsonValue>;
    using Array = std::vector<JsonValue>;

    enum class Type {
        Null,
        Bool,
        Number,
        String,
        Object,
        Array
    };

    Type type{Type::Null};
    bool bool_value{};
    double number_value{};
    std::string string_value{};
    Object object_value{};
    Array array_value{};
};

class JsonParser {
public:
    explicit JsonParser(std::string_view input)
        : input_(input) {}

    JsonValue parse() {
        auto value = parse_value();
        skip_ws();
        if (pos_ != input_.size()) {
            fail("unexpected trailing JSON data");
        }
        return value;
    }

private:
    std::string context(std::size_t position) const {
        const auto begin = position > 24 ? position - 24 : 0;
        const auto end = std::min(input_.size(), position + 24);
        std::string snippet{input_.substr(begin, end - begin)};
        for (char& ch : snippet) {
            if (ch == '\n' || ch == '\r' || ch == '\t') {
                ch = ' ';
            }
        }
        return snippet;
    }

    [[noreturn]] void fail(std::string_view message) const {
        throw std::invalid_argument(std::string(message) + " at position " + std::to_string(pos_) + " near: " + context(pos_));
    }

    void skip_ws() {
        while (pos_ < input_.size() && std::isspace(static_cast<unsigned char>(input_[pos_]))) {
            ++pos_;
        }
    }

    char peek() {
        skip_ws();
        if (pos_ >= input_.size()) {
            fail("unexpected end of JSON");
        }
        return input_[pos_];
    }

    char consume() {
        if (pos_ >= input_.size()) {
            fail("unexpected end of JSON");
        }
        return input_[pos_++];
    }

    void expect(char expected) {
        skip_ws();
        if (consume() != expected) {
            fail("unexpected JSON token");
        }
    }

    JsonValue parse_value() {
        const auto token = peek();
        if (token == '{') {
            return parse_object();
        }
        if (token == '[') {
            return parse_array();
        }
        if (token == '"') {
            JsonValue value;
            value.type = JsonValue::Type::String;
            value.string_value = parse_string();
            return value;
        }
        if (token == '-' || std::isdigit(static_cast<unsigned char>(token))) {
            return parse_number();
        }
        if (input_.substr(pos_, 4) == "true") {
            pos_ += 4;
            JsonValue value;
            value.type = JsonValue::Type::Bool;
            value.bool_value = true;
            return value;
        }
        if (input_.substr(pos_, 5) == "false") {
            pos_ += 5;
            JsonValue value;
            value.type = JsonValue::Type::Bool;
            value.bool_value = false;
            return value;
        }
        if (input_.substr(pos_, 4) == "null") {
            pos_ += 4;
            return JsonValue{};
        }
        fail("invalid JSON value");
    }

    JsonValue parse_object() {
        JsonValue value;
        value.type = JsonValue::Type::Object;
        expect('{');
        skip_ws();
        if (peek() == '}') {
            consume();
            return value;
        }

        while (true) {
            const auto key = parse_string();
            expect(':');
            value.object_value.emplace(key, parse_value());
            skip_ws();
            const auto token = consume();
            if (token == '}') {
                break;
            }
            if (token != ',') {
                fail("expected JSON object separator");
            }
        }

        return value;
    }

    JsonValue parse_array() {
        JsonValue value;
        value.type = JsonValue::Type::Array;
        expect('[');
        skip_ws();
        if (peek() == ']') {
            consume();
            return value;
        }

        while (true) {
            value.array_value.push_back(parse_value());
            skip_ws();
            const auto token = consume();
            if (token == ']') {
                break;
            }
            if (token != ',') {
                fail("expected JSON array separator");
            }
        }

        return value;
    }

    std::string parse_string() {
        expect('"');
        std::string output;
        while (true) {
            const auto token = consume();
            if (token == '"') {
                break;
            }
            if (token == '\\') {
                const auto escaped = consume();
                if (escaped == '"' || escaped == '\\' || escaped == '/') {
                    output.push_back(escaped);
                } else if (escaped == 'n') {
                    output.push_back('\n');
                } else if (escaped == 't') {
                    output.push_back('\t');
                } else {
                    fail("unsupported JSON escape");
                }
            } else {
                output.push_back(token);
            }
        }
        return output;
    }

    JsonValue parse_number() {
        const auto start = pos_;
        if (input_[pos_] == '-') {
            ++pos_;
        }
        while (pos_ < input_.size() && std::isdigit(static_cast<unsigned char>(input_[pos_]))) {
            ++pos_;
        }
        if (pos_ < input_.size() && input_[pos_] == '.') {
            ++pos_;
            while (pos_ < input_.size() && std::isdigit(static_cast<unsigned char>(input_[pos_]))) {
                ++pos_;
            }
        }
        if (pos_ < input_.size() && (input_[pos_] == 'e' || input_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < input_.size() && (input_[pos_] == '+' || input_[pos_] == '-')) {
                ++pos_;
            }
            const auto exponent_start = pos_;
            while (pos_ < input_.size() && std::isdigit(static_cast<unsigned char>(input_[pos_]))) {
                ++pos_;
            }
            if (exponent_start == pos_) {
                fail("invalid JSON number");
            }
        }

        const auto token = input_.substr(start, pos_ - start);
        std::string buffer{token};
        char* parse_end = nullptr;
        errno = 0;
        const auto value = std::strtod(buffer.c_str(), &parse_end);
        if (parse_end != (buffer.c_str() + buffer.size()) || errno == ERANGE) {
            fail("invalid JSON number");
        }

        JsonValue json;
        json.type = JsonValue::Type::Number;
        json.number_value = value;
        return json;
    }

    std::string_view input_;
    std::size_t pos_{};
};


inline std::string escape_json(std::string_view value) {
    std::string escaped;
    for (const auto ch : value) {
        if (ch == '"' || ch == '\\') {
            escaped.push_back('\\');
            escaped.push_back(ch);
        } else if (ch == '\n') {
            escaped += "\\n";
        } else if (ch == '\t') {
            escaped += "\\t";
        } else {
            escaped.push_back(ch);
        }
    }
    return escaped;
}

inline std::string metadata_kind_to_string(MetadataValueKind kind) {
    switch (kind) {
    case MetadataValueKind::Text: return "text";
    case MetadataValueKind::Number: return "number";
    case MetadataValueKind::Boolean: return "boolean";
    case MetadataValueKind::Length: return "length";
    case MetadataValueKind::Area: return "area";
    case MetadataValueKind::Volume: return "volume";
    case MetadataValueKind::Angle: return "angle";
    case MetadataValueKind::ElementReference: return "element_reference";
    }
    return "text";
}

inline MetadataValueKind string_to_metadata_kind(std::string_view value) {
    if (value == "number") return MetadataValueKind::Number;
    if (value == "boolean") return MetadataValueKind::Boolean;
    if (value == "length") return MetadataValueKind::Length;
    if (value == "area") return MetadataValueKind::Area;
    if (value == "volume") return MetadataValueKind::Volume;
    if (value == "angle") return MetadataValueKind::Angle;
    if (value == "element_reference") return MetadataValueKind::ElementReference;
    return MetadataValueKind::Text;
}

inline void ensure_finite(double value, std::string_view field_name) {
    if (!std::isfinite(value)) {
        throw std::invalid_argument(std::string("non-finite JSON numeric value in ") + std::string(field_name));
    }
}

inline void ensure_finite_point(const Point2& point, std::string_view field_name) {
    ensure_finite(point.x, std::string(field_name) + ".x");
    ensure_finite(point.y, std::string(field_name) + ".y");
}

inline void ensure_finite_line(const Line2& line, std::string_view field_name) {
    ensure_finite_point(line.start, std::string(field_name) + ".start");
    ensure_finite_point(line.end, std::string(field_name) + ".end");
}

inline std::string kind_to_string(ElementKind kind) {
    switch (kind) {
    case ElementKind::Level:
        return "Level";
    case ElementKind::Wall:
        return "Wall";
    case ElementKind::Door:
        return "Door";
    case ElementKind::Window:
        return "Window";
    case ElementKind::Room:
        return "Room";
    case ElementKind::Roof:
        return "Roof";
    case ElementKind::Column:
        return "Column";
    case ElementKind::Beam:
        return "Beam";
    case ElementKind::Stair:
        return "Stair";
    case ElementKind::Slab:
        return "Slab";
    case ElementKind::Proxy:
        return "Proxy";
    }
    return "Unknown";
}

inline std::string material_category_to_string(MaterialCategory category) {
    switch (category) {
    case MaterialCategory::Structural: return "Structural";
    case MaterialCategory::Finish: return "Finish";
    case MaterialCategory::Insulation: return "Insulation";
    case MaterialCategory::Glass: return "Glass";
    case MaterialCategory::Generic: return "Generic";
    }
    return "Generic";
}

inline MaterialCategory string_to_material_category(const std::string& value) {
    if (value == "Structural") return MaterialCategory::Structural;
    if (value == "Finish") return MaterialCategory::Finish;
    if (value == "Insulation") return MaterialCategory::Insulation;
    if (value == "Glass") return MaterialCategory::Glass;
    return MaterialCategory::Generic;
}

inline std::string wall_layer_function_to_string(WallLayerFunction function) {
    switch (function) {
    case WallLayerFunction::Core: return "Core";
    case WallLayerFunction::InteriorFinish: return "InteriorFinish";
    case WallLayerFunction::ExteriorFinish: return "ExteriorFinish";
    case WallLayerFunction::Insulation: return "Insulation";
    case WallLayerFunction::AirGap: return "AirGap";
    case WallLayerFunction::Generic: return "Generic";
    }
    return "Generic";
}

inline std::string wall_type_category_to_string(WallTypeCategory category) {
    switch (category) {
    case WallTypeCategory::Interior: return "Interior";
    case WallTypeCategory::Exterior: return "Exterior";
    case WallTypeCategory::Generic: return "Generic";
    }
    return "Generic";
}

inline WallTypeCategory string_to_wall_type_category(const std::string& value) {
    if (value == "Interior") return WallTypeCategory::Interior;
    if (value == "Exterior") return WallTypeCategory::Exterior;
    return WallTypeCategory::Generic;
}

inline WallLayerFunction string_to_wall_layer_function(const std::string& value) {
    if (value == "Core") return WallLayerFunction::Core;
    if (value == "InteriorFinish") return WallLayerFunction::InteriorFinish;
    if (value == "ExteriorFinish") return WallLayerFunction::ExteriorFinish;
    if (value == "Insulation") return WallLayerFunction::Insulation;
    if (value == "AirGap") return WallLayerFunction::AirGap;
    return WallLayerFunction::Generic;
}

inline std::string wall_layer_side_to_string(WallLayerSide side) {
    switch (side) {
    case WallLayerSide::Unspecified: return "Unspecified";
    case WallLayerSide::Exterior: return "Exterior";
    case WallLayerSide::Interior: return "Interior";
    }
    return "Unspecified";
}

inline WallLayerSide string_to_wall_layer_side(const std::string& value) {
    if (value == "Exterior") return WallLayerSide::Exterior;
    if (value == "Interior") return WallLayerSide::Interior;
    return WallLayerSide::Unspecified;
}

inline std::string layered_assembly_kind_to_string(LayeredAssemblyKind kind) {
    switch (kind) {
    case LayeredAssemblyKind::Wall: return "Wall";
    case LayeredAssemblyKind::Floor: return "Floor";
    case LayeredAssemblyKind::Ceiling: return "Ceiling";
    case LayeredAssemblyKind::Roof: return "Roof";
    case LayeredAssemblyKind::Stair: return "Stair";
    }
    return "Floor";
}

inline LayeredAssemblyKind string_to_layered_assembly_kind(const std::string& value) {
    if (value == "Wall") return LayeredAssemblyKind::Wall;
    if (value == "Ceiling") {
        return LayeredAssemblyKind::Ceiling;
    }
    if (value == "Roof") return LayeredAssemblyKind::Roof;
    if (value == "Stair") return LayeredAssemblyKind::Stair;
    return LayeredAssemblyKind::Floor;
}

inline std::string roof_type_to_string(RoofType roof_type) {
    switch (roof_type) {
    case RoofType::Flat: return "Flat";
    case RoofType::SimpleGable: return "SimpleGable";
    case RoofType::AutoFootprint: return "AutoFootprint";
    }
    return "Flat";
}

inline RoofType string_to_roof_type(const std::string& value) {
    if (value == "SimpleGable") {
        return RoofType::SimpleGable;
    }
    if (value == "AutoFootprint") {
        return RoofType::AutoFootprint;
    }
    return RoofType::Flat;
}

inline ElementKind string_to_kind(const std::string& kind) {
    if (kind == "Level") {
        return ElementKind::Level;
    }
    if (kind == "Wall") {
        return ElementKind::Wall;
    }
    if (kind == "Door") {
        return ElementKind::Door;
    }
    if (kind == "Window") {
        return ElementKind::Window;
    }
    if (kind == "Room") {
        return ElementKind::Room;
    }
    if (kind == "Roof") {
        return ElementKind::Roof;
    }
    if (kind == "Column") {
        return ElementKind::Column;
    }
    if (kind == "Beam") {
        return ElementKind::Beam;
    }
    if (kind == "Stair") {
        return ElementKind::Stair;
    }
    if (kind == "Slab") {
        return ElementKind::Slab;
    }
    if (kind == "Proxy") {
        return ElementKind::Proxy;
    }
    throw std::invalid_argument("unsupported element kind in JSON");
}

inline const JsonValue& field(const JsonValue::Object& object, const std::string& key) {
    const auto found = object.find(key);
    if (found == object.end()) {
        throw std::invalid_argument("missing JSON field: " + key);
    }
    return found->second;
}

inline const JsonValue::Object& as_object(const JsonValue& value) {
    if (value.type != JsonValue::Type::Object) {
        throw std::invalid_argument("expected JSON object");
    }
    return value.object_value;
}

inline const JsonValue::Array& as_array(const JsonValue& value) {
    if (value.type != JsonValue::Type::Array) {
        throw std::invalid_argument("expected JSON array");
    }
    return value.array_value;
}

inline std::string as_string(const JsonValue& value) {
    if (value.type != JsonValue::Type::String) {
        throw std::invalid_argument("expected JSON string");
    }
    return value.string_value;
}

inline double as_number(const JsonValue& value) {
    if (value.type != JsonValue::Type::Number) {
        throw std::invalid_argument("expected JSON number");
    }
    return value.number_value;
}

inline bool as_bool(const JsonValue& value) {
    if (value.type != JsonValue::Type::Bool) {
        throw std::invalid_argument("expected JSON bool");
    }
    return value.bool_value;
}

inline ElementId as_id(const JsonValue& value) {
    const auto number = as_number(value);
    if (number < 0.0) {
        throw std::invalid_argument("expected non-negative id");
    }
    return static_cast<ElementId>(number);
}

inline Point2 parse_point(const JsonValue& value) {
    const auto& object = as_object(value);
    return Point2{
        .x = as_number(field(object, "x")),
        .y = as_number(field(object, "y")),
    };
}

inline MeshBuffer parse_mesh(const JsonValue& value) {
    const auto& object = as_object(value);
    MeshBuffer mesh;
    for (const auto& vertex_value : as_array(field(object, "vertices"))) {
        const auto& vertex = as_object(vertex_value);
        mesh.vertices.push_back(Point3{
            .x = as_number(field(vertex, "x")),
            .y = as_number(field(vertex, "y")),
            .z = as_number(field(vertex, "z")),
        });
    }
    for (const auto& index_value : as_array(field(object, "indices"))) {
        mesh.indices.push_back(static_cast<std::uint32_t>(as_number(index_value)));
    }
    if (const auto materials = object.find("triangle_material_ids"); materials != object.end()) {
        for (const auto& material_value : as_array(materials->second)) {
            mesh.triangle_material_ids.push_back(as_id(material_value));
        }
    }
    return mesh;
}

inline Line2 parse_line(const JsonValue& value) {
    const auto& object = as_object(value);
    return Line2{
        .start = parse_point(field(object, "start")),
        .end = parse_point(field(object, "end")),
    };
}

inline WallJoinKind parse_join_kind(const std::string& value) {
    if (value == "End") {
        return WallJoinKind::End;
    }
    if (value == "Tee") {
        return WallJoinKind::Tee;
    }
    if (value == "Cross") {
        return WallJoinKind::Cross;
    }
    throw std::invalid_argument("invalid wall join kind");
}

inline OpeningKind parse_opening_kind(const std::string& value) {
    if (value == "Door") {
        return OpeningKind::Door;
    }
    if (value == "Window") {
        return OpeningKind::Window;
    }
    if (value == "StructuralVoid") return OpeningKind::StructuralVoid;
    throw std::invalid_argument("invalid opening kind");
}

inline std::string join_kind_to_string(WallJoinKind kind) {
    switch (kind) {
    case WallJoinKind::End:
        return "End";
    case WallJoinKind::Tee:
        return "Tee";
    case WallJoinKind::Cross:
        return "Cross";
    }
    return "End";
}

inline std::string opening_kind_to_string(OpeningKind kind) {
    switch (kind) {
    case OpeningKind::Door:
        return "Door";
    case OpeningKind::Window:
        return "Window";
    case OpeningKind::StructuralVoid:
        return "StructuralVoid";
    }
    return "Door";
}


} // namespace tbe::core
