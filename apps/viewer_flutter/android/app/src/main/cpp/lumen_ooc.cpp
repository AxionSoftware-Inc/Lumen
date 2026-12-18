#include "lumen_native_ops.h"
#include <jni.h>
#include <android/log.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#define LOGI_OOC(...) __android_log_print(ANDROID_LOG_INFO, "LumenSample", __VA_ARGS__)
#define LOGW_OOC(...) __android_log_print(ANDROID_LOG_WARN, "LumenSample", __VA_ARGS__)

namespace {

constexpr uint32_t kGlbMagic = 0x46546C67u;
constexpr uint32_t kChunkJson = 0x4E4F534Au;
constexpr uint32_t kChunkBin = 0x004E4942u;

struct MmapGuard {
    int fd = -1;
    const uint8_t* ptr = nullptr;
    size_t size = 0;

    bool openFile(const char* path) {
        fd = ::open(path, O_RDONLY);
        if (fd < 0) return false;
        struct stat st{};
        if (::fstat(fd, &st) != 0 || st.st_size < 28) {
            closeFile();
            return false;
        }
        size = static_cast<size_t>(st.st_size);
        void* p = ::mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (p == MAP_FAILED) {
            closeFile();
            return false;
        }
        ptr = static_cast<const uint8_t*>(p);
        ::madvise(p, size, MADV_SEQUENTIAL);
        return true;
    }

    void dropCacheAdvice() const {
        if (ptr && size > 0) {
            ::madvise(const_cast<uint8_t*>(ptr), size, MADV_DONTNEED);
        }
    }

    void closeFile() {
        if (ptr && ptr != MAP_FAILED && size > 0) {
            ::munmap(const_cast<uint8_t*>(ptr), size);
        }
        ptr = nullptr;
        size = 0;
        if (fd >= 0) {
            ::close(fd);
            fd = -1;
        }
    }

    ~MmapGuard() { closeFile(); }
};

inline uint32_t readU32(const uint8_t* p) {
    uint32_t v;
    std::memcpy(&v, p, 4);
    return v;
}

inline int32_t readI32(const uint8_t* p) {
    int32_t v;
    std::memcpy(&v, p, 4);
    return v;
}

inline uint16_t readU16(const uint8_t* p) {
    uint16_t v;
    std::memcpy(&v, p, 2);
    return v;
}

inline float readF32(const uint8_t* p) {
    float v;
    std::memcpy(&v, p, 4);
    return v;
}

// ------------------------ Minimal glTF JSON DOM ------------------------
struct JVal {
    enum Type { kNull, kBool, kNum, kStr, kArr, kObj };
    Type type = kNull;
    bool b = false;
    double num = 0.0;
    std::string str;
    std::vector<JVal> arr;
    std::map<std::string, JVal> obj;

    const JVal* get(const char* key) const {
        if (type != kObj) return nullptr;
        auto it = obj.find(key);
        return it != obj.end() ? &it->second : nullptr;
    }
    int asInt(int def = 0) const { return type == kNum ? static_cast<int>(num) : def; }
    double asDouble(double def = 0.0) const { return type == kNum ? num : def; }
    bool asBool(bool def = false) const { return type == kBool ? b : def; }
    const std::string& asStr(const std::string& def = "") const { return type == kStr ? str : def; }
    size_t len() const { return type == kArr ? arr.size() : 0; }
    const JVal* at(size_t i) const { return (type == kArr && i < arr.size()) ? &arr[i] : nullptr; }
};

class JsonParser {
public:
    JsonParser(const char* s, size_t n) : p_(s), end_(s + n) {}

    bool parse(JVal& out) {
        skipWs();
        return parseVal(out);
    }

private:
    const char* p_;
    const char* end_;

    void skipWs() {
        while (p_ < end_ && (*p_ == ' ' || *p_ == '\t' || *p_ == '\n' || *p_ == '\r')) ++p_;
    }

    bool parseStrRaw(std::string& out) {
        if (p_ >= end_ || *p_ != '"') return false;
        ++p_;
        out.clear();
        while (p_ < end_) {
            char c = *p_++;
            if (c == '"') return true;
            if (c == '\\') {
                if (p_ >= end_) return false;
                char e = *p_++;
                switch (e) {
                    case '"': out.push_back('"'); break;
                    case '\\': out.push_back('\\'); break;
                    case '/': out.push_back('/'); break;
                    case 'b': out.push_back('\b'); break;
                    case 'f': out.push_back('\f'); break;
                    case 'n': out.push_back('\n'); break;
                    case 'r': out.push_back('\r'); break;
                    case 't': out.push_back('\t'); break;
                    case 'u': {
                        if (p_ + 4 > end_) return false;
                        unsigned cp = 0;
                        for (int i = 0; i < 4; ++i) {
                            char h = p_[i];
                            cp <<= 4;
                            if (h >= '0' && h <= '9') cp |= (h - '0');
                            else if (h >= 'a' && h <= 'f') cp |= (h - 'a' + 10);
                            else if (h >= 'A' && h <= 'F') cp |= (h - 'A' + 10);
                            else return false;
                        }
                        p_ += 4;
                        if (cp < 0x80) out.push_back(static_cast<char>(cp));
                        else if (cp < 0x800) {
                            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
                            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
                        } else {
                            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
                            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
                            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
                        }
                        break;
                    }
                    default: out.push_back(e); break;
                }
            } else {
                out.push_back(c);
            }
        }
        return false;
    }

    bool parseVal(JVal& out) {
        skipWs();
        if (p_ >= end_) return false;
        char c = *p_;
        if (c == '"') {
            out = JVal{};
            out.type = JVal::kStr;
            return parseStrRaw(out.str);
        }
        if (c == '{') {
            out = JVal{};
            out.type = JVal::kObj;
            ++p_;
            skipWs();
            if (p_ < end_ && *p_ == '}') { ++p_; return true; }
            while (p_ < end_) {
                skipWs();
                std::string k;
                if (!parseStrRaw(k)) return false;
                skipWs();
                if (p_ >= end_ || *p_ != ':') return false;
                ++p_;
                JVal v;
                if (!parseVal(v)) return false;
                out.obj.emplace(std::move(k), std::move(v));
                skipWs();
                if (p_ < end_ && *p_ == ',') { ++p_; continue; }
                if (p_ < end_ && *p_ == '}') { ++p_; return true; }
                return false;
            }
            return false;
        }
        if (c == '[') {
            out = JVal{};
            out.type = JVal::kArr;
            ++p_;
            skipWs();
            if (p_ < end_ && *p_ == ']') { ++p_; return true; }
            while (p_ < end_) {
                JVal v;
                if (!parseVal(v)) return false;
                out.arr.push_back(std::move(v));
                skipWs();
                if (p_ < end_ && *p_ == ',') { ++p_; continue; }
                if (p_ < end_ && *p_ == ']') { ++p_; return true; }
                return false;
            }
            return false;
        }
        if (c == 't' && p_ + 4 <= end_ && std::memcmp(p_, "true", 4) == 0) {
            p_ += 4; out = JVal{}; out.type = JVal::kBool; out.b = true; return true;
        }
        if (c == 'f' && p_ + 5 <= end_ && std::memcmp(p_, "false", 5) == 0) {
            p_ += 5; out = JVal{}; out.type = JVal::kBool; out.b = false; return true;
        }
        if (c == 'n' && p_ + 4 <= end_ && std::memcmp(p_, "null", 4) == 0) {
            p_ += 4; out = JVal{}; out.type = JVal::kNull; return true;
        }
        if (c == '-' || (c >= '0' && c <= '9')) {
            const char* start = p_;
            while (p_ < end_ && (*p_ == '-' || *p_ == '+' || *p_ == '.' || *p_ == 'e' || *p_ == 'E' || (*p_ >= '0' && *p_ <= '9'))) {
                ++p_;
            }
            std::string numStr(start, static_cast<size_t>(p_ - start));
            char* endNum = nullptr;
            double v = std::strtod(numStr.c_str(), &endNum);
            if (endNum == numStr.c_str()) return false;
            out = JVal{};
            out.type = JVal::kNum;
            out.num = v;
            return true;
        }
        return false;
    }
};

void appendEscapedJsonStr(std::string& out, const std::string& s) {
    out.push_back('"');
    for (unsigned char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    out.push_back('"');
}

void dumpJson(std::string& out, const JVal& v) {
    switch (v.type) {
        case JVal::kNull: out += "null"; break;
        case JVal::kBool: out += (v.b ? "true" : "false"); break;
        case JVal::kNum: {
            char buf[48];
            if (std::floor(v.num) == v.num && std::abs(v.num) < 1e15) {
                std::snprintf(buf, sizeof(buf), "%.0f", v.num);
            } else {
                std::snprintf(buf, sizeof(buf), "%.7g", v.num);
            }
            out += buf;
            break;
        }
        case JVal::kStr: appendEscapedJsonStr(out, v.str); break;
        case JVal::kArr: {
            out.push_back('[');
            for (size_t i = 0; i < v.arr.size(); ++i) {
                if (i > 0) out.push_back(',');
                dumpJson(out, v.arr[i]);
            }
            out.push_back(']');
            break;
        }
        case JVal::kObj: {
            out.push_back('{');
            bool first = true;
            for (const auto& kv : v.obj) {
                if (!first) out.push_back(',');
                first = false;
                appendEscapedJsonStr(out, kv.first);
                out.push_back(':');
                dumpJson(out, kv.second);
            }
            out.push_back('}');
            break;
        }
    }
}

// ------------------------ Matrix & Math Helpers ------------------------
struct Mat4 { double m[16]; };

Mat4 identMat4() {
    return {{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}};
}

Mat4 mulMat4(const Mat4& a, const Mat4& b) {
    Mat4 o{};
    for (int col = 0; col < 4; ++col) {
        int c4 = col * 4;
        for (int row = 0; row < 4; ++row) {
            o.m[c4 + row] = a.m[row] * b.m[c4] + a.m[4 + row] * b.m[c4 + 1] +
                            a.m[8 + row] * b.m[c4 + 2] + a.m[12 + row] * b.m[c4 + 3];
        }
    }
    return o;
}

double mat3Det(const Mat4& m) {
    const double* a = m.m;
    return a[0] * (a[5] * a[10] - a[9] * a[6]) +
           a[4] * (a[9] * a[2] - a[1] * a[10]) +
           a[8] * (a[1] * a[6] - a[5] * a[2]);
}

Mat4 nodeLocalMat4(const JVal& n) {
    if (const JVal* ma = n.get("matrix"); ma && ma->len() == 16) {
        Mat4 o{};
        for (size_t i = 0; i < 16; ++i) o.m[i] = ma->at(i)->asDouble();
        return o;
    }
    const JVal* t = n.get("translation");
    const JVal* r = n.get("rotation");
    const JVal* s = n.get("scale");
    double tx = (t && t->len() >= 3) ? t->at(0)->asDouble() : 0.0;
    double ty = (t && t->len() >= 3) ? t->at(1)->asDouble() : 0.0;
    double tz = (t && t->len() >= 3) ? t->at(2)->asDouble() : 0.0;
    double qx = (r && r->len() >= 4) ? r->at(0)->asDouble() : 0.0;
    double qy = (r && r->len() >= 4) ? r->at(1)->asDouble() : 0.0;
    double qz = (r && r->len() >= 4) ? r->at(2)->asDouble() : 0.0;
    double qw = (r && r->len() >= 4) ? r->at(3)->asDouble(1.0) : 1.0;
    double sx = (s && s->len() >= 3) ? s->at(0)->asDouble(1.0) : 1.0;
    double sy = (s && s->len() >= 3) ? s->at(1)->asDouble(1.0) : 1.0;
    double sz = (s && s->len() >= 3) ? s->at(2)->asDouble(1.0) : 1.0;
    double xx = qx * qx, yy = qy * qy, zz = qz * qz;
    double xy = qx * qy, xz = qx * qz, yz = qy * qz;
    double wx = qw * qx, wy = qw * qy, wz = qw * qz;
    return {{
        (1.0 - 2.0 * (yy + zz)) * sx, (2.0 * (xy + wz)) * sx, (2.0 * (xz - wy)) * sx, 0.0,
        (2.0 * (xy - wz)) * sy, (1.0 - 2.0 * (xx + zz)) * sy, (2.0 * (yz + wx)) * sy, 0.0,
        (2.0 * (xz + wy)) * sz, (2.0 * (yz - wx)) * sz, (1.0 - 2.0 * (xx + yy)) * sz, 0.0,
        tx, ty, tz, 1.0
    }};
}

// ------------------------ Scene & Accessor Readers ------------------------
struct AccView {
    const uint8_t* ptr = nullptr;
    size_t stride = 0;
    int32_t count = 0;
    int32_t compType = 0;
    std::string type;
};

bool getAccView(const JVal& root, const uint8_t* binPtr, size_t binLen, int accIdx, AccView& out) {
    const JVal* accs = root.get("accessors");
    const JVal* bvs = root.get("bufferViews");
    if (!accs || !bvs || accIdx < 0 || static_cast<size_t>(accIdx) >= accs->len()) return false;
    const JVal* acc = accs->at(accIdx);
    if (!acc || acc->get("sparse")) return false;
    int bvIdx = acc->get("bufferView") ? acc->get("bufferView")->asInt(-1) : -1;
    if (bvIdx < 0 || static_cast<size_t>(bvIdx) >= bvs->len()) return false;
    const JVal* bv = bvs->at(bvIdx);
    if (!bv || (bv->get("buffer") ? bv->get("buffer")->asInt(0) : 0) != 0) return false;
    out.compType = acc->get("componentType") ? acc->get("componentType")->asInt(0) : 0;
    out.type = acc->get("type") ? acc->get("type")->asStr() : "";
    int elemCount = (out.type == "SCALAR") ? 1 : (out.type == "VEC2" ? 2 : (out.type == "VEC3" ? 3 : (out.type == "VEC4" ? 4 : 0)));
    int compSize = (out.compType == 5120 || out.compType == 5121) ? 1 :
                   ((out.compType == 5122 || out.compType == 5123) ? 2 :
                   ((out.compType == 5125 || out.compType == 5126) ? 4 : 0));
    if (elemCount == 0 || compSize == 0) return false;
    size_t packed = static_cast<size_t>(elemCount * compSize);
    size_t stride = bv->get("byteStride") ? static_cast<size_t>(bv->get("byteStride")->asInt(static_cast<int>(packed))) : packed;
    size_t off = static_cast<size_t>(bv->get("byteOffset") ? bv->get("byteOffset")->asInt(0) : 0) +
                 static_cast<size_t>(acc->get("byteOffset") ? acc->get("byteOffset")->asInt(0) : 0);
    out.count = acc->get("count") ? acc->get("count")->asInt(0) : 0;
    if (out.count <= 0 || stride < packed) return false;
    size_t endNeeded = off + (static_cast<size_t>(out.count - 1) * stride) + packed;
    if (endNeeded > binLen) return false;
    out.ptr = binPtr + off;
    out.stride = stride;
    return true;
}

struct NodeGeom {
    int32_t meshIdx = -1;
    std::string name;
    Mat4 world = identMat4();
    float minX = 0, minY = 0, minZ = 0;
    float maxX = 0, maxY = 0, maxZ = 0;
    int32_t tris = 0;
    float cx() const { return (minX + maxX) * 0.5f; }
    float cy() const { return (minY + maxY) * 0.5f; }
    float cz() const { return (minZ + maxZ) * 0.5f; }
    float spanX() const { return maxX - minX; }
    float spanY() const { return maxY - minY; }
    float spanZ() const { return maxZ - minZ; }
};

std::string toLowerAscii(std::string s) {
    for (char& c : s) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return s;
}

bool containsAny(const std::string& hay, const char* const* kws, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        if (hay.find(kws[i]) != std::string::npos) return true;
    }
    return false;
}

bool containsTokenBoundary(const std::string& hay, const char* kw) {
    size_t kwLen = std::strlen(kw);
    size_t pos = hay.find(kw);
    auto isAlpha = [](unsigned char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); };
    while (pos != std::string::npos) {
        bool beforeOk = (pos == 0) || !isAlpha(static_cast<unsigned char>(hay[pos - 1]));
        size_t end = pos + kwLen;
        bool afterOk = (end >= hay.size()) || !isAlpha(static_cast<unsigned char>(hay[end]));
        if (beforeOk && afterOk) return true;
        pos = hay.find(kw, pos + 1);
    }
    return false;
}

bool isInteriorProp(const NodeGeom& n) {
    static constexpr const char* kProtected[] = {
        "wall", "devor", "facade", "fasad", "roof", "tom", "slab", "plita",
        "storey", "ifcwall", "ifcslab", "ifcroof", "ifcwindow", "ifccurtainwall",
        "ifcdoor", "ifccolumn", "ifcbeam", "ifcstair", "curtain", "mullion",
        "window", "oyna", "glaz", "glass", "shisha", "stair", "ramp", "door",
        "eshik", "balcony", "column", "beam", "railing", "ground", "terrain",
        "site", "road", "paving", "grass", "water", "batched_large"
    };
    static constexpr const char* kInterior[] = {
        "chair", "sofa", "couch", "table", "desk", "bed", "cabinet", "wardrobe",
        "shelf", "chandelier", "sconce", "pendant", "downlight", "spotlight",
        "ceiling_light", "wall_light", "light_fixture", "luminaire", "lampa",
        "lyustra", "svetilnik", "fixture", "toilet", "basin", "bath", "shower",
        "kitchen", "fridge", "oven", "stove", "washer", "monitor", "carpet",
        "pillow", "cushion", "drape", "blinds", "parda", "plant", "vase",
        "decor", "furnit", "ifcfurnishing", "ifcsanitary", "ifcflowterminal",
        "equipment", "mebel", "stul", "divan", "stol", "shkaf", "krovat",
        "kreslo", "tumba", "plumbing", "lighting", "appliances", "casework"
    };
    static constexpr const char* kShortTokens[] = {
        "tv", "wc", "bed", "rug", "prop", "book", "sink", "lamp"
    };
    std::string low = toLowerAscii(n.name);
    if (low.find("_int_") != std::string::npos ||
        low.find("interior_") != std::string::npos ||
        low.find("_interior") != std::string::npos) {
        return true;
    }
    if (containsAny(low, kProtected, sizeof(kProtected) / sizeof(kProtected[0]))) return false;
    float maxSpan = std::max({n.spanX(), n.spanY(), n.spanZ()});
    if (maxSpan >= 6.0f) return false;
    if (containsAny(low, kInterior, sizeof(kInterior) / sizeof(kInterior[0]))) return true;
    for (const char* tok : kShortTokens) {
        if (containsTokenBoundary(low, tok)) return true;
    }
    return false;
}

// ------------------------ Disk Streaming GLB Writer ------------------------
class DiskGlbWriter {
public:
    std::vector<uint8_t> binBuf;
    std::vector<JVal> bufferViews;
    std::vector<JVal> accessors;
    std::vector<JVal> images;
    std::vector<JVal> textures;
    std::vector<JVal> samplers;
    std::vector<JVal> materials;
    std::vector<JVal> meshes;
    std::vector<JVal> nodes;
    std::vector<int> sceneNodes;
    std::unordered_map<int, int> origMatRemap;
    std::unordered_map<int, int> origTexRemap;
    std::unordered_map<int, int> origImgRemap;
    std::unordered_map<int, int> origSamplerRemap;
    std::unordered_map<int, int> tierMatRemap;

    int appendBin(const uint8_t* bytes, size_t len, int target = 0) {
        size_t pad = (4 - (binBuf.size() & 3)) & 3;
        if (pad > 0) binBuf.insert(binBuf.end(), pad, 0);
        size_t off = binBuf.size();
        if (bytes && len > 0) binBuf.insert(binBuf.end(), bytes, bytes + len);

        JVal bv; bv.type = JVal::kObj;
        JVal jBuf; jBuf.type = JVal::kNum; jBuf.num = 0; bv.obj["buffer"] = jBuf;
        JVal jOff; jOff.type = JVal::kNum; jOff.num = static_cast<double>(off); bv.obj["byteOffset"] = jOff;
        JVal jLen; jLen.type = JVal::kNum; jLen.num = static_cast<double>(len); bv.obj["byteLength"] = jLen;
        if (target != 0) {
            JVal jTgt; jTgt.type = JVal::kNum; jTgt.num = target; bv.obj["target"] = jTgt;
        }
        int idx = static_cast<int>(bufferViews.size());
        bufferViews.push_back(std::move(bv));
        return idx;
    }

    int ensureMaterial(const JVal& srcRoot, const uint8_t* srcBin, size_t srcBinLen, int origMatIdx) {
        if (auto it = origMatRemap.find(origMatIdx); it != origMatRemap.end()) return it->second;
        const JVal* mats = srcRoot.get("materials");
        if (origMatIdx < 0 || !mats || static_cast<size_t>(origMatIdx) >= mats->len()) {
            JVal m; m.type = JVal::kObj;
            JVal nm; nm.type = JVal::kStr; nm.str = "Lumen_Default"; m.obj["name"] = nm;
            JVal pbr; pbr.type = JVal::kObj;
            JVal r; r.type = JVal::kNum; r.num = 0.72; pbr.obj["roughnessFactor"] = r;
            JVal met; met.type = JVal::kNum; met.num = 0.0; pbr.obj["metallicFactor"] = met;
            m.obj["pbrMetallicRoughness"] = std::move(pbr);
            int idx = static_cast<int>(materials.size());
            materials.push_back(std::move(m));
            origMatRemap[origMatIdx] = idx;
            return idx;
        }

        JVal cloned = *mats->at(origMatIdx);
        auto copyTexRef = [&](JVal* texObj) {
            if (!texObj || texObj->type != JVal::kObj) return;
            const JVal* tiVal = texObj->get("index");
            if (!tiVal) return;
            int origTex = tiVal->asInt(-1);
            int newTex = ensureTexture(srcRoot, srcBin, srcBinLen, origTex);
            if (newTex >= 0) {
                JVal nv; nv.type = JVal::kNum; nv.num = newTex;
                texObj->obj["index"] = nv;
            }
        };
        if (auto it = cloned.obj.find("pbrMetallicRoughness"); it != cloned.obj.end()) {
            if (auto bct = it->second.obj.find("baseColorTexture"); bct != it->second.obj.end()) copyTexRef(&bct->second);
            if (auto mrt = it->second.obj.find("metallicRoughnessTexture"); mrt != it->second.obj.end()) copyTexRef(&mrt->second);
        }
        for (const char* k : {"normalTexture", "occlusionTexture", "emissiveTexture"}) {
            if (auto it = cloned.obj.find(k); it != cloned.obj.end()) copyTexRef(&it->second);
        }

        int idx = static_cast<int>(materials.size());
        materials.push_back(std::move(cloned));
        origMatRemap[origMatIdx] = idx;
        return idx;
    }

    int ensureTierMaterial(int tierKind) {
        if (auto it = tierMatRemap.find(tierKind); it != tierMatRemap.end()) return it->second;
        const char* name = "Lumen_Unified_Matte";
        double rough = 0.85;
        double metal = 0.0;
        const char* alphaMode = "OPAQUE";
        bool ds = false;
        if (tierKind == -104) {
            name = "Lumen_Unified_Water"; rough = 0.05; metal = 0.0;
        } else if (tierKind == -103) {
            name = "Lumen_Unified_Glass"; rough = 0.08; metal = 0.05; alphaMode = "BLEND"; ds = true;
        } else if (tierKind == -102) {
            name = "Lumen_Unified_Metal"; rough = 0.26; metal = 0.88;
        } else if (tierKind == -101) {
            name = "Lumen_Unified_Satin"; rough = 0.38; metal = 0.08;
        }

        JVal m; m.type = JVal::kObj;
        { JVal v; v.type = JVal::kStr; v.str = name; m.obj["name"] = v; }
        { JVal v; v.type = JVal::kStr; v.str = alphaMode; m.obj["alphaMode"] = v; }
        { JVal v; v.type = JVal::kBool; v.b = ds; m.obj["doubleSided"] = v; }
        JVal pbr; pbr.type = JVal::kObj;
        {
            JVal cf; cf.type = JVal::kArr;
            for (int k = 0; k < 4; ++k) { JVal o; o.type = JVal::kNum; o.num = 1.0; cf.arr.push_back(o); }
            pbr.obj["baseColorFactor"] = std::move(cf);
        }
        { JVal v; v.type = JVal::kNum; v.num = rough; pbr.obj["roughnessFactor"] = v; }
        { JVal v; v.type = JVal::kNum; v.num = metal; pbr.obj["metallicFactor"] = v; }
        m.obj["pbrMetallicRoughness"] = std::move(pbr);

        int idx = static_cast<int>(materials.size());
        materials.push_back(std::move(m));
        tierMatRemap[tierKind] = idx;
        return idx;
    }

    int ensureTexture(const JVal& srcRoot, const uint8_t* srcBin, size_t srcBinLen, int origTexIdx) {
        if (origTexIdx < 0) return -1;
        if (auto it = origTexRemap.find(origTexIdx); it != origTexRemap.end()) return it->second;
        const JVal* texs = srcRoot.get("textures");
        if (!texs || static_cast<size_t>(origTexIdx) >= texs->len()) return -1;
        JVal cloned = *texs->at(origTexIdx);
        bool hasAnyImg = false;
        int origImg = cloned.get("source") ? cloned.get("source")->asInt(-1) : -1;
        if (origImg >= 0) {
            int newImg = ensureImage(srcRoot, srcBin, srcBinLen, origImg);
            if (newImg < 0) return -1;
            JVal si; si.type = JVal::kNum; si.num = newImg;
            cloned.obj["source"] = si;
            hasAnyImg = true;
        }
        auto remapExtSource = [&](const char* extKey) -> bool {
            auto extIt = cloned.obj.find("extensions");
            if (extIt == cloned.obj.end() || extIt->second.type != JVal::kObj) return false;
            auto kIt = extIt->second.obj.find(extKey);
            if (kIt == extIt->second.obj.end() || kIt->second.type != JVal::kObj) return false;
            const JVal* srcV = kIt->second.get("source");
            if (!srcV) return false;
            int newImg = ensureImage(srcRoot, srcBin, srcBinLen, srcV->asInt(-1));
            if (newImg < 0) return false;
            JVal si; si.type = JVal::kNum; si.num = newImg;
            kIt->second.obj["source"] = si;
            return true;
        };
        if (remapExtSource("EXT_texture_webp")) hasAnyImg = true;
        if (remapExtSource("KHR_texture_basisu")) hasAnyImg = true;
        if (!hasAnyImg) return -1;

        if (const JVal* sVal = cloned.get("sampler")) {
            const JVal* srcSamplers = srcRoot.get("samplers");
            int os = sVal->asInt(-1);
            if (srcSamplers && os >= 0 && static_cast<size_t>(os) < srcSamplers->len()) {
                int ns = -1;
                if (auto sit = origSamplerRemap.find(os); sit != origSamplerRemap.end()) {
                    ns = sit->second;
                } else {
                    ns = static_cast<int>(samplers.size());
                    samplers.push_back(*srcSamplers->at(os));
                    origSamplerRemap[os] = ns;
                }
                JVal jns; jns.type = JVal::kNum; jns.num = ns;
                cloned.obj["sampler"] = jns;
            } else {
                cloned.obj.erase("sampler");
            }
        }
        int idx = static_cast<int>(textures.size());
        textures.push_back(std::move(cloned));
        origTexRemap[origTexIdx] = idx;
        return idx;
    }

    int ensureImage(const JVal& srcRoot, const uint8_t* srcBin, size_t srcBinLen, int origImgIdx) {
        if (origImgIdx < 0) return -1;
        if (auto it = origImgRemap.find(origImgIdx); it != origImgRemap.end()) return it->second;
        const JVal* imgs = srcRoot.get("images");
        const JVal* bvs = srcRoot.get("bufferViews");
        if (!imgs || !bvs || static_cast<size_t>(origImgIdx) >= imgs->len()) return -1;
        JVal cloned = *imgs->at(origImgIdx);
        int bvIdx = cloned.get("bufferView") ? cloned.get("bufferView")->asInt(-1) : -1;
        if (bvIdx < 0 || static_cast<size_t>(bvIdx) >= bvs->len()) return -1;
        const JVal* bv = bvs->at(bvIdx);
        size_t off = static_cast<size_t>(bv->get("byteOffset") ? bv->get("byteOffset")->asInt(0) : 0);
        size_t len = static_cast<size_t>(bv->get("byteLength") ? bv->get("byteLength")->asInt(0) : 0);
        if (len == 0 || off + len > srcBinLen) return -1;
        int newBv = appendBin(srcBin + off, len, 0);
        JVal jbv; jbv.type = JVal::kNum; jbv.num = newBv;
        cloned.obj["bufferView"] = jbv;
        int idx = static_cast<int>(images.size());
        images.push_back(std::move(cloned));
        origImgRemap[origImgIdx] = idx;
        return idx;
    }

    JVal packPrimitive(
        const std::vector<float>& pos,
        const std::vector<float>& norm,
        const std::vector<float>& uv,
        const std::vector<uint8_t>& col,
        const std::vector<int32_t>& idx,
        int matIdx) {

        int32_t V = static_cast<int32_t>(pos.size() / 3);
        int32_t I = static_cast<int32_t>(idx.size());

        float mn[3] = {1e30f, 1e30f, 1e30f}, mx[3] = {-1e30f, -1e30f, -1e30f};
        for (int32_t v = 0; v < V; ++v) {
            for (int k = 0; k < 3; ++k) {
                float val = pos[v * 3 + k];
                if (val < mn[k]) mn[k] = val;
                if (val > mx[k]) mx[k] = val;
            }
        }

        auto addAcc = [&](int bvIdx, int compType, int count, const char* typeStr, const float* min3, const float* max3) {
            JVal acc; acc.type = JVal::kObj;
            JVal jbv; jbv.type = JVal::kNum; jbv.num = bvIdx; acc.obj["bufferView"] = jbv;
            JVal jct; jct.type = JVal::kNum; jct.num = compType; acc.obj["componentType"] = jct;
            JVal jcn; jcn.type = JVal::kNum; jcn.num = count; acc.obj["count"] = jcn;
            JVal jtp; jtp.type = JVal::kStr; jtp.str = typeStr; acc.obj["type"] = jtp;
            if (min3 && max3) {
                JVal jmn; jmn.type = JVal::kArr;
                JVal jmx; jmx.type = JVal::kArr;
                for (int k = 0; k < 3; ++k) {
                    JVal a; a.type = JVal::kNum; a.num = min3[k]; jmn.arr.push_back(a);
                    JVal b; b.type = JVal::kNum; b.num = max3[k]; jmx.arr.push_back(b);
                }
                acc.obj["min"] = std::move(jmn);
                acc.obj["max"] = std::move(jmx);
            }
            int res = static_cast<int>(accessors.size());
            accessors.push_back(std::move(acc));
            return res;
        };

        int posBv = appendBin(reinterpret_cast<const uint8_t*>(pos.data()), pos.size() * sizeof(float), 34962);
        int posAcc = addAcc(posBv, 5126, V, "VEC3", mn, mx);
        JVal attrs; attrs.type = JVal::kObj;
        JVal jpa; jpa.type = JVal::kNum; jpa.num = posAcc; attrs.obj["POSITION"] = jpa;

        if (norm.size() == static_cast<size_t>(V) * 3) {
            int nBv = appendBin(reinterpret_cast<const uint8_t*>(norm.data()), norm.size() * sizeof(float), 34962);
            int nAcc = addAcc(nBv, 5126, V, "VEC3", nullptr, nullptr);
            JVal jna; jna.type = JVal::kNum; jna.num = nAcc; attrs.obj["NORMAL"] = jna;
        }
        if (uv.size() == static_cast<size_t>(V) * 2) {
            int uBv = appendBin(reinterpret_cast<const uint8_t*>(uv.data()), uv.size() * sizeof(float), 34962);
            int uAcc = addAcc(uBv, 5126, V, "VEC2", nullptr, nullptr);
            JVal jua; jua.type = JVal::kNum; jua.num = uAcc; attrs.obj["TEXCOORD_0"] = jua;
        }
        if (col.size() == static_cast<size_t>(V) * 4) {
            int cBv = appendBin(col.data(), col.size(), 34962);
            int cAcc = addAcc(cBv, 5121, V, "VEC4", nullptr, nullptr);
            JVal jnrm; jnrm.type = JVal::kBool; jnrm.b = true;
            accessors[cAcc].obj["normalized"] = jnrm;
            attrs.obj["COLOR_0"] = [&]() { JVal jca; jca.type = JVal::kNum; jca.num = cAcc; return jca; }();
        }

        bool use16 = V <= 65535;
        int idxAcc = -1;
        if (use16) {
            std::vector<uint16_t> idx16(I);
            for (int32_t i = 0; i < I; ++i) idx16[i] = static_cast<uint16_t>(idx[i]);
            int iBv = appendBin(reinterpret_cast<const uint8_t*>(idx16.data()), idx16.size() * 2, 34963);
            idxAcc = addAcc(iBv, 5123, I, "SCALAR", nullptr, nullptr);
        } else {
            int iBv = appendBin(reinterpret_cast<const uint8_t*>(idx.data()), idx.size() * 4, 34963);
            idxAcc = addAcc(iBv, 5125, I, "SCALAR", nullptr, nullptr);
        }

        JVal prim; prim.type = JVal::kObj;
        prim.obj["attributes"] = std::move(attrs);
        JVal jia; jia.type = JVal::kNum; jia.num = idxAcc; prim.obj["indices"] = jia;
        JVal jmd; jmd.type = JVal::kNum; jmd.num = 4; prim.obj["mode"] = jmd;
        if (matIdx >= 0) {
            JVal jmt; jmt.type = JVal::kNum; jmt.num = matIdx; prim.obj["material"] = jmt;
        }
        return prim;
    }

    int addMesh(const std::string& name, std::vector<JVal> prims) {
        JVal m; m.type = JVal::kObj;
        JVal nm; nm.type = JVal::kStr; nm.str = name; m.obj["name"] = nm;
        JVal pa; pa.type = JVal::kArr; pa.arr = std::move(prims); m.obj["primitives"] = std::move(pa);
        int idx = static_cast<int>(meshes.size());
        meshes.push_back(std::move(m));
        return idx;
    }

    void addNode(const std::string& name, int meshIdx, const Mat4* mat) {
        JVal n; n.type = JVal::kObj;
        JVal nm; nm.type = JVal::kStr; nm.str = name; n.obj["name"] = nm;
        JVal jmi; jmi.type = JVal::kNum; jmi.num = meshIdx; n.obj["mesh"] = jmi;
        if (mat) {
            JVal arr; arr.type = JVal::kArr;
            for (int i = 0; i < 16; ++i) {
                JVal v; v.type = JVal::kNum; v.num = mat->m[i]; arr.arr.push_back(v);
            }
            n.obj["matrix"] = std::move(arr);
        }
        int idx = static_cast<int>(nodes.size());
        nodes.push_back(std::move(n));
        sceneNodes.push_back(idx);
    }

    bool writeToFile(const char* outPath) {
        size_t endPad = (4 - (binBuf.size() & 3)) & 3;
        if (endPad > 0) binBuf.insert(binBuf.end(), endPad, 0);

        JVal root; root.type = JVal::kObj;
        {
            JVal asset; asset.type = JVal::kObj;
            JVal ver; ver.type = JVal::kStr; ver.str = "2.0"; asset.obj["version"] = ver;
            JVal gen; gen.type = JVal::kStr; gen.str = "LumenOOC"; asset.obj["generator"] = gen;
            root.obj["asset"] = std::move(asset);
        }
        {
            JVal sc; sc.type = JVal::kNum; sc.num = 0; root.obj["scene"] = sc;
            JVal sn; sn.type = JVal::kArr;
            for (int ni : sceneNodes) { JVal x; x.type = JVal::kNum; x.num = ni; sn.arr.push_back(x); }
            JVal sObj; sObj.type = JVal::kObj; sObj.obj["nodes"] = std::move(sn);
            JVal scenes; scenes.type = JVal::kArr; scenes.arr.push_back(std::move(sObj));
            root.obj["scenes"] = std::move(scenes);
        }
        auto setArr = [&](const char* k, std::vector<JVal>& vec) {
            if (vec.empty()) return;
            JVal a; a.type = JVal::kArr; a.arr = vec;
            root.obj[k] = std::move(a);
        };
        setArr("nodes", nodes);
        setArr("meshes", meshes);
        setArr("materials", materials);
        setArr("accessors", accessors);
        setArr("bufferViews", bufferViews);
        setArr("textures", textures);
        setArr("images", images);
        setArr("samplers", samplers);
        {
            JVal b; b.type = JVal::kObj;
            JVal bl; bl.type = JVal::kNum; bl.num = static_cast<double>(binBuf.size()); b.obj["byteLength"] = bl;
            JVal ba; ba.type = JVal::kArr; ba.arr.push_back(std::move(b));
            root.obj["buffers"] = std::move(ba);
        }

        std::string jsonStr;
        jsonStr.reserve(65536);
        dumpJson(jsonStr, root);
        size_t paddedJsonLen = (jsonStr.size() + 3) & ~size_t(3);
        size_t jsonPad = paddedJsonLen - jsonStr.size();
        uint32_t totalLen = static_cast<uint32_t>(12 + 8 + paddedJsonLen + 8 + binBuf.size());

        std::string tmp = std::string(outPath) + ".tmp";
        FILE* f = std::fopen(tmp.c_str(), "wb");
        if (!f) return false;
        auto w32 = [&](uint32_t v) { std::fwrite(&v, 4, 1, f); };
        w32(kGlbMagic);
        w32(2u);
        w32(totalLen);
        w32(static_cast<uint32_t>(paddedJsonLen));
        w32(kChunkJson);
        std::fwrite(jsonStr.data(), 1, jsonStr.size(), f);
        for (size_t i = 0; i < jsonPad; ++i) std::fputc(' ', f);
        w32(static_cast<uint32_t>(binBuf.size()));
        w32(kChunkBin);
        if (!binBuf.empty()) std::fwrite(binBuf.data(), 1, binBuf.size(), f);
        std::fflush(f);
        std::fclose(f);
        ::rename(tmp.c_str(), outPath);
        return true;
    }
};

// ------------------------ Chunk Builder Core ------------------------
struct OocBucket {
    std::string name;
    int bKey = -1;
    int origMat = -1;
    int prio = 0;
    bool doubleSided = false;
    bool bakeColor = false;
    std::vector<float> pos;
    std::vector<float> norm;
    std::vector<float> uv;
    std::vector<uint8_t> col;
    std::vector<int32_t> idx;
    bool hasUv = false;
    bool hasCol = false;
};

int computeMaterialPriority(const JVal* mat) {
    if (!mat || mat->type != JVal::kObj) return 0;
    std::string low = mat->get("name") ? toLowerAscii(mat->get("name")->asStr()) : "";
    std::string alphaMode = mat->get("alphaMode") ? mat->get("alphaMode")->asStr("OPAQUE") : "OPAQUE";
    const JVal* pbr = mat->get("pbrMetallicRoughness");
    double alpha = 1.0;
    if (pbr && pbr->get("baseColorFactor") && pbr->get("baseColorFactor")->len() >= 4) {
        alpha = pbr->get("baseColorFactor")->at(3)->asDouble(1.0);
    }
    const JVal* ext = mat->get("extensions");
    bool hasTrans = ext && ext->get("KHR_materials_transmission");
    if (alphaMode == "BLEND" || alpha < 0.95 || hasTrans ||
        low.find("glass") != std::string::npos || low.find("water") != std::string::npos ||
        low.find("oyna") != std::string::npos || low.find("suv") != std::string::npos) {
        return 3;
    }
    if (alphaMode == "MASK" ||
        low.find("grass") != std::string::npos || low.find("tree") != std::string::npos ||
        low.find("bush") != std::string::npos || low.find("foliage") != std::string::npos ||
        low.find("leaf") != std::string::npos || low.find("decal") != std::string::npos ||
        low.find("sticker") != std::string::npos || low.find("poster") != std::string::npos ||
        low.find("rug") != std::string::npos || low.find("carpet") != std::string::npos) {
        return 2;
    }
    double metallic = (pbr && pbr->get("metallicFactor")) ? pbr->get("metallicFactor")->asDouble(1.0) : 0.0;
    double roughness = (pbr && pbr->get("roughnessFactor")) ? pbr->get("roughnessFactor")->asDouble(1.0) : 0.8;
    if (metallic >= 0.45 || roughness <= 0.48 ||
        low.find("metal") != std::string::npos || low.find("steel") != std::string::npos ||
        low.find("alum") != std::string::npos || low.find("chrome") != std::string::npos ||
        low.find("frame") != std::string::npos || low.find("mullion") != std::string::npos) {
        return 1;
    }
    return 0;
}

int classifyTierKind(const JVal* mat) {
    if (!mat || mat->type != JVal::kObj) return -100;
    std::string low = mat->get("name") ? toLowerAscii(mat->get("name")->asStr()) : "";
    if (low.find("water") != std::string::npos || low.find("seawater") != std::string::npos ||
        low.find("poolwater") != std::string::npos || low.find("ocean") != std::string::npos) {
        return -104;
    }
    std::string alphaMode = mat->get("alphaMode") ? mat->get("alphaMode")->asStr("OPAQUE") : "OPAQUE";
    const JVal* pbr = mat->get("pbrMetallicRoughness");
    double alpha = (pbr && pbr->get("baseColorFactor") && pbr->get("baseColorFactor")->len() >= 4)
        ? pbr->get("baseColorFactor")->at(3)->asDouble(1.0) : 1.0;
    const JVal* ext = mat->get("extensions");
    if (alphaMode == "BLEND" || alpha < 0.97 || (ext && ext->get("KHR_materials_transmission")) ||
        low.find("glass") != std::string::npos || low.find("oyna") != std::string::npos) {
        return -103;
    }
    double metallic = (pbr && pbr->get("metallicFactor")) ? pbr->get("metallicFactor")->asDouble(1.0) : 0.0;
    if (metallic >= 0.45) return -102;
    double roughness = (pbr && pbr->get("roughnessFactor")) ? pbr->get("roughnessFactor")->asDouble(1.0) : 0.8;
    if (roughness <= 0.50) return -101;
    return -100;
}

void extractMatTint(const JVal* mat, float outRgba[4]) {
    outRgba[0] = 0.78f; outRgba[1] = 0.78f; outRgba[2] = 0.76f; outRgba[3] = 1.0f;
    if (!mat || mat->type != JVal::kObj) return;
    outRgba[0] = 1.0f; outRgba[1] = 1.0f; outRgba[2] = 1.0f; outRgba[3] = 1.0f;
    const JVal* pbr = mat->get("pbrMetallicRoughness");
    const JVal* cf = pbr ? pbr->get("baseColorFactor") : nullptr;
    if (cf && cf->len() >= 3) {
        outRgba[0] = static_cast<float>(std::clamp(cf->at(0)->asDouble(1.0), 0.0, 1.0));
        outRgba[1] = static_cast<float>(std::clamp(cf->at(1)->asDouble(1.0), 0.0, 1.0));
        outRgba[2] = static_cast<float>(std::clamp(cf->at(2)->asDouble(1.0), 0.0, 1.0));
        if (cf->len() >= 4) outRgba[3] = static_cast<float>(std::clamp(cf->at(3)->asDouble(1.0), 0.0, 1.0));
    }
}

void normalMatrix3(const Mat4& w, double nm[9]) {
    double a00 = w.m[0], a01 = w.m[4], a02 = w.m[8];
    double a10 = w.m[1], a11 = w.m[5], a12 = w.m[9];
    double a20 = w.m[2], a21 = w.m[6], a22 = w.m[10];
    double c00 = a11 * a22 - a12 * a21;
    double c01 = a12 * a20 - a10 * a22;
    double c02 = a10 * a21 - a11 * a20;
    double c10 = a02 * a21 - a01 * a22;
    double c11 = a00 * a22 - a02 * a20;
    double c12 = a01 * a20 - a00 * a21;
    double c20 = a01 * a12 - a02 * a11;
    double c21 = a02 * a10 - a00 * a12;
    double c22 = a00 * a11 - a01 * a10;
    double det = a00 * c00 + a01 * c01 + a02 * c02;
    if (std::abs(det) < 1e-10) {
        nm[0] = 1; nm[1] = 0; nm[2] = 0;
        nm[3] = 0; nm[4] = 1; nm[5] = 0;
        nm[6] = 0; nm[7] = 0; nm[8] = 1;
        return;
    }
    double invDet = 1.0 / det;
    nm[0] = c00 * invDet; nm[1] = c01 * invDet; nm[2] = c02 * invDet;
    nm[3] = c10 * invDet; nm[4] = c11 * invDet; nm[5] = c12 * invDet;
    nm[6] = c20 * invDet; nm[7] = c21 * invDet; nm[8] = c22 * invDet;
}

void appendPrimToBucket(
    const JVal& root,
    const uint8_t* binPtr,
    size_t binLen,
    const JVal& prim,
    const Mat4& world,
    const float* tintRgba,
    OocBucket& bk) {

    const JVal* attrs = prim.get("attributes");
    if (!attrs) return;
    int posIdx = attrs->get("POSITION") ? attrs->get("POSITION")->asInt(-1) : -1;
    AccView pv;
    if (!getAccView(root, binPtr, binLen, posIdx, pv)) return;
    if (pv.type != "VEC3" || pv.compType != 5126) return;
    AccView nv;
    bool hasNorm = getAccView(root, binPtr, binLen, attrs->get("NORMAL") ? attrs->get("NORMAL")->asInt(-1) : -1, nv)
        && nv.type == "VEC3" && nv.compType == 5126 && nv.count >= pv.count;
    AccView uv;
    bool hasUv = getAccView(root, binPtr, binLen, attrs->get("TEXCOORD_0") ? attrs->get("TEXCOORD_0")->asInt(-1) : -1, uv)
        && uv.type == "VEC2" && (uv.compType == 5126 || uv.compType == 5121 || uv.compType == 5123) && uv.count >= pv.count;
    AccView cv;
    bool hasColAttr = getAccView(root, binPtr, binLen, attrs->get("COLOR_0") ? attrs->get("COLOR_0")->asInt(-1) : -1, cv)
        && (cv.type == "VEC3" || cv.type == "VEC4")
        && (cv.compType == 5126 || cv.compType == 5121 || cv.compType == 5123)
        && cv.count >= pv.count;

    int32_t baseV = static_cast<int32_t>(bk.pos.size() / 3);
    if (hasUv && !bk.hasUv && baseV > 0) {
        bk.uv.resize(static_cast<size_t>(baseV) * 2, 0.0f);
    }
    if ((hasColAttr || bk.bakeColor) && !bk.hasCol) {
        bk.hasCol = true;
        if (baseV > 0) {
            bk.col.resize(static_cast<size_t>(baseV) * 4, 255);
        }
    }

    double nm[9];
    normalMatrix3(world, nm);
    const float tr = tintRgba ? tintRgba[0] : 1.0f;
    const float tg = tintRgba ? tintRgba[1] : 1.0f;
    const float tb = tintRgba ? tintRgba[2] : 1.0f;
    const float ta = tintRgba ? tintRgba[3] : 1.0f;

    for (int32_t v = 0; v < pv.count; ++v) {
        const uint8_t* pp = pv.ptr + v * pv.stride;
        double lx = readF32(pp), ly = readF32(pp + 4), lz = readF32(pp + 8);
        bk.pos.push_back(static_cast<float>(world.m[0] * lx + world.m[4] * ly + world.m[8] * lz + world.m[12]));
        bk.pos.push_back(static_cast<float>(world.m[1] * lx + world.m[5] * ly + world.m[9] * lz + world.m[13]));
        bk.pos.push_back(static_cast<float>(world.m[2] * lx + world.m[6] * ly + world.m[10] * lz + world.m[14]));

        if (hasNorm) {
            const uint8_t* np = nv.ptr + v * nv.stride;
            double nx = readF32(np), ny = readF32(np + 4), nz = readF32(np + 8);
            double wx = nm[0] * nx + nm[3] * ny + nm[6] * nz;
            double wy = nm[1] * nx + nm[4] * ny + nm[7] * nz;
            double wz = nm[2] * nx + nm[5] * ny + nm[8] * nz;
            double l = std::sqrt(wx * wx + wy * wy + wz * wz);
            if (l > 1e-6) { wx /= l; wy /= l; wz /= l; } else { wx = 0; wy = 1; wz = 0; }
            bk.norm.push_back(static_cast<float>(wx));
            bk.norm.push_back(static_cast<float>(wy));
            bk.norm.push_back(static_cast<float>(wz));
        } else {
            bk.norm.push_back(0.0f);
            bk.norm.push_back(0.0f);
            bk.norm.push_back(0.0f);
        }

        if (hasUv) {
            bk.hasUv = true;
            const uint8_t* up = uv.ptr + v * uv.stride;
            float u = 0.0f, vv = 0.0f;
            if (uv.compType == 5126) { u = readF32(up); vv = readF32(up + 4); }
            else if (uv.compType == 5121) { u = up[0] / 255.0f; vv = up[1] / 255.0f; }
            else if (uv.compType == 5123) { u = readU16(up) / 65535.0f; vv = readU16(up + 2) / 65535.0f; }
            bk.uv.push_back(u);
            bk.uv.push_back(vv);
        } else if (bk.hasUv) {
            bk.uv.push_back(0.0f);
            bk.uv.push_back(0.0f);
        }

        if (bk.hasCol) {
            float cr = 1.0f, cg = 1.0f, cb = 1.0f, ca = 1.0f;
            if (hasColAttr) {
                const uint8_t* cp = cv.ptr + v * cv.stride;
                bool vec4 = (cv.type == "VEC4");
                if (cv.compType == 5126) {
                    cr = readF32(cp); cg = readF32(cp + 4); cb = readF32(cp + 8);
                    if (vec4) ca = readF32(cp + 12);
                } else if (cv.compType == 5121) {
                    cr = cp[0] / 255.0f; cg = cp[1] / 255.0f; cb = cp[2] / 255.0f;
                    if (vec4) ca = cp[3] / 255.0f;
                } else if (cv.compType == 5123) {
                    cr = readU16(cp) / 65535.0f; cg = readU16(cp + 2) / 65535.0f; cb = readU16(cp + 4) / 65535.0f;
                    if (vec4) ca = readU16(cp + 6) / 65535.0f;
                }
            }
            auto toU8 = [](float x) -> uint8_t {
                int v = static_cast<int>(std::lround(std::clamp(x, 0.0f, 1.0f) * 255.0f));
                return static_cast<uint8_t>(std::clamp(v, 0, 255));
            };
            bk.col.push_back(toU8(cr * tr));
            bk.col.push_back(toU8(cg * tg));
            bk.col.push_back(toU8(cb * tb));
            bk.col.push_back(toU8(ca * ta));
        }
    }

    bool flip = mat3Det(world) < 0.0;
    AccView iv;
    int idxAcc = prim.get("indices") ? prim.get("indices")->asInt(-1) : -1;
    std::vector<int32_t> localIdx;
    if (idxAcc >= 0 && getAccView(root, binPtr, binLen, idxAcc, iv)) {
        localIdx.resize(iv.count);
        for (int32_t i = 0; i < iv.count; ++i) {
            const uint8_t* ip = iv.ptr + i * iv.stride;
            localIdx[i] = (iv.compType == 5121) ? *ip :
                          (iv.compType == 5123 ? static_cast<int32_t>(readU16(ip)) : readI32(ip));
        }
    } else {
        localIdx.resize(pv.count);
        for (int32_t i = 0; i < pv.count; ++i) localIdx[i] = i;
    }

    size_t startIdxCount = bk.idx.size();
    for (size_t i = 0; i + 2 < localIdx.size(); i += 3) {
        int32_t i0 = localIdx[i];
        int32_t i1 = localIdx[flip ? (i + 2) : (i + 1)];
        int32_t i2 = localIdx[flip ? (i + 1) : (i + 2)];
        if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= pv.count || i1 >= pv.count || i2 >= pv.count) continue;
        bk.idx.push_back(baseV + i0);
        bk.idx.push_back(baseV + i1);
        bk.idx.push_back(baseV + i2);
    }

    if (!hasNorm) {
        for (size_t i = startIdxCount; i + 2 < bk.idx.size(); i += 3) {
            int32_t v0 = bk.idx[i], v1 = bk.idx[i + 1], v2 = bk.idx[i + 2];
            double ax = bk.pos[v1 * 3 + 0] - bk.pos[v0 * 3 + 0];
            double ay = bk.pos[v1 * 3 + 1] - bk.pos[v0 * 3 + 1];
            double az = bk.pos[v1 * 3 + 2] - bk.pos[v0 * 3 + 2];
            double bx = bk.pos[v2 * 3 + 0] - bk.pos[v0 * 3 + 0];
            double by = bk.pos[v2 * 3 + 1] - bk.pos[v0 * 3 + 1];
            double bz = bk.pos[v2 * 3 + 2] - bk.pos[v0 * 3 + 2];
            float nx = static_cast<float>(ay * bz - az * by);
            float ny = static_cast<float>(az * bx - ax * bz);
            float nz = static_cast<float>(ax * by - ay * bx);
            for (int32_t vi : {v0, v1, v2}) {
                bk.norm[vi * 3 + 0] += nx;
                bk.norm[vi * 3 + 1] += ny;
                bk.norm[vi * 3 + 2] += nz;
            }
        }
        for (int32_t v = 0; v < pv.count; ++v) {
            int32_t vi = baseV + v;
            float nx = bk.norm[vi * 3 + 0], ny = bk.norm[vi * 3 + 1], nz = bk.norm[vi * 3 + 2];
            float l = std::sqrt(nx * nx + ny * ny + nz * nz);
            if (l > 1e-6f) {
                bk.norm[vi * 3 + 0] = nx / l;
                bk.norm[vi * 3 + 1] = ny / l;
                bk.norm[vi * 3 + 2] = nz / l;
            } else {
                bk.norm[vi * 3 + 0] = 0.0f;
                bk.norm[vi * 3 + 1] = 1.0f;
                bk.norm[vi * 3 + 2] = 0.0f;
            }
        }
    }
}

void optimizeBucketsWithNativeQemAndZFight(
    std::vector<OocBucket>& buckets,
    float qemRatio,
    float maxErrMeters,
    float minIslandMeters,
    int32_t& outZDupes,
    int32_t& outZShift) {

    // 1. Run C++ QEM per dense bucket in-process
    for (auto& bk : buckets) {
        int32_t V = static_cast<int32_t>(bk.pos.size() / 3);
        int32_t I = static_cast<int32_t>(bk.idx.size());
        if (I / 3 < 1800) continue;
        std::vector<uint8_t> pkt = lumenNativeDecimatePacket(
            bk.pos.data(),
            bk.norm.data(),
            bk.hasUv && bk.uv.size() == static_cast<size_t>(V) * 2 ? bk.uv.data() : nullptr,
            bk.hasCol && bk.col.size() == static_cast<size_t>(V) * 4 ? bk.col.data() : nullptr,
            bk.idx.data(),
            V,
            I,
            qemRatio,
            maxErrMeters,
            minIslandMeters);
        if (pkt.size() < 12) continue;
        int32_t outV = readI32(pkt.data());
        int32_t outI = readI32(pkt.data() + 4);
        int32_t flags = readI32(pkt.data() + 8);
        bool hasUv = (flags & 1) != 0;
        bool hasCol = (flags & 2) != 0;
        size_t off = 12;
        bk.pos.resize(static_cast<size_t>(outV) * 3);
        std::memcpy(bk.pos.data(), pkt.data() + off, bk.pos.size() * 4); off += bk.pos.size() * 4;
        bk.norm.resize(static_cast<size_t>(outV) * 3);
        std::memcpy(bk.norm.data(), pkt.data() + off, bk.norm.size() * 4); off += bk.norm.size() * 4;
        if (hasUv) {
            bk.uv.resize(static_cast<size_t>(outV) * 2);
            std::memcpy(bk.uv.data(), pkt.data() + off, bk.uv.size() * 4); off += bk.uv.size() * 4;
            bk.hasUv = true;
        } else {
            bk.uv.clear();
            bk.hasUv = false;
        }
        if (hasCol) {
            bk.col.resize(static_cast<size_t>(outV) * 4);
            std::memcpy(bk.col.data(), pkt.data() + off, bk.col.size()); off += bk.col.size();
            bk.hasCol = true;
        } else {
            bk.col.clear();
            bk.hasCol = false;
        }
        bk.idx.resize(outI);
        std::memcpy(bk.idx.data(), pkt.data() + off, bk.idx.size() * 4);
    }

    // 2. Pack Z-fighting packet and invoke native C++ solver in-process
    if (buckets.empty() || buckets.size() > 256) return;
    std::vector<uint8_t> zIn;
    auto pushI32 = [&](int32_t v) {
        const uint8_t* p = reinterpret_cast<const uint8_t*>(&v);
        zIn.insert(zIn.end(), p, p + 4);
    };
    pushI32(static_cast<int32_t>(buckets.size()));
    for (const auto& bk : buckets) {
        int32_t V = static_cast<int32_t>(bk.pos.size() / 3);
        int32_t I = static_cast<int32_t>(bk.idx.size());
        pushI32(V); pushI32(I); pushI32(bk.prio); pushI32(bk.doubleSided ? 1 : 0);
        const uint8_t* pp = reinterpret_cast<const uint8_t*>(bk.pos.data());
        zIn.insert(zIn.end(), pp, pp + static_cast<size_t>(V) * 12);
        const uint8_t* ip = reinterpret_cast<const uint8_t*>(bk.idx.data());
        zIn.insert(zIn.end(), ip, ip + static_cast<size_t>(I) * 4);
    }

    std::vector<uint8_t> zOut = lumenNativeResolveZFightingPacket(zIn.data(), zIn.size());
    zIn.clear(); zIn.shrink_to_fit();
    if (zOut.size() < 8) return;

    size_t r = 0;
    outZDupes += readI32(zOut.data() + r); r += 4;
    outZShift += readI32(zOut.data() + r); r += 4;
    for (auto& bk : buckets) {
        if (r + 8 > zOut.size()) break;
        int32_t outV = readI32(zOut.data() + r); r += 4;
        int32_t outI = readI32(zOut.data() + r); r += 4;
        size_t pb = static_cast<size_t>(outV) * 12;
        size_t ib = static_cast<size_t>(outI) * 4;
        if (r + pb + ib > zOut.size()) break;
        bk.pos.resize(static_cast<size_t>(outV) * 3);
        if (pb > 0) std::memcpy(bk.pos.data(), zOut.data() + r, pb); r += pb;
        bk.idx.resize(outI);
        if (ib > 0) std::memcpy(bk.idx.data(), zOut.data() + r, ib); r += ib;
    }
}

void buildChunkIntoWriter(
    const JVal& srcRoot,
    const uint8_t* srcBin,
    size_t srcBinLen,
    const std::vector<NodeGeom>& subsetNodes,
    int maxStaticBuckets,
    bool enableInstancing,
    float qemRatioOverride,
    float maxErrOverride,
    float minIslandOverride,
    const char* nodePrefix,
    DiskGlbWriter& writer,
    int32_t& outInstancedCount,
    int32_t& outTris,
    int32_t& outZDupes,
    int32_t& outZShift) {

    const JVal* meshes = srcRoot.get("meshes");
    const JVal* materials = srcRoot.get("materials");
    if (!meshes || subsetNodes.empty()) return;

    // 1. Hybrid Instancing partition
    std::vector<std::vector<NodeGeom>> instGroups;
    std::vector<NodeGeom> staticNodes;

    if (enableInstancing && subsetNodes.size() >= 12) {
        std::unordered_map<std::string, std::vector<NodeGeom>> bySig;
        for (const auto& n : subsetNodes) {
            if (mat3Det(n.world) < 0.0 || n.tris < 200) {
                staticNodes.push_back(n);
                continue;
            }
            const JVal* mesh = meshes->at(n.meshIdx);
            const JVal* prims = mesh ? mesh->get("primitives") : nullptr;
            if (!prims || prims->len() == 0) {
                staticNodes.push_back(n);
                continue;
            }
            std::string sig = std::to_string(n.tris) + "|" + std::to_string(prims->len());
            for (size_t p = 0; p < prims->len(); ++p) {
                const JVal* pr = prims->at(p);
                int mode = (pr && pr->get("mode")) ? pr->get("mode")->asInt(4) : 4;
                int mat = (pr && pr->get("material")) ? pr->get("material")->asInt(-1) : -1;
                const JVal* attrs = pr ? pr->get("attributes") : nullptr;
                int posAcc = (attrs && attrs->get("POSITION")) ? attrs->get("POSITION")->asInt(-1) : -1;
                int normAcc = (attrs && attrs->get("NORMAL")) ? attrs->get("NORMAL")->asInt(-1) : -1;
                int uvAcc = (attrs && attrs->get("TEXCOORD_0")) ? attrs->get("TEXCOORD_0")->asInt(-1) : -1;
                int idxAcc = (pr && pr->get("indices")) ? pr->get("indices")->asInt(-1) : -1;
                sig += ";" + std::to_string(mode) + "," + std::to_string(mat) + "," +
                       std::to_string(posAcc) + "," + std::to_string(normAcc) + "," +
                       std::to_string(uvAcc) + "," + std::to_string(idxAcc);
            }
            bySig[sig].push_back(n);
        }

        struct Cand { std::vector<NodeGeom> nodes; int saved; float score; };
        std::vector<Cand> cands;
        for (auto& kv : bySig) {
            int sz = static_cast<int>(kv.second.size());
            int minReq = kv.second[0].tris >= 320 ? 4 : 6;
            int saved = (sz - 1) * kv.second[0].tris;
            if (sz >= minReq && saved >= 4500) {
                cands.push_back({std::move(kv.second), saved, static_cast<float>(saved) / sz});
            } else {
                for (auto& x : kv.second) staticNodes.push_back(std::move(x));
            }
        }
        std::sort(cands.begin(), cands.end(), [](const Cand& a, const Cand& b) { return a.score > b.score; });

        int totalInst = 0;
        for (auto& c : cands) {
            if (instGroups.size() < 20 && (instGroups.empty() || totalInst + static_cast<int>(c.nodes.size()) <= 260)) {
                totalInst += static_cast<int>(c.nodes.size());
                instGroups.push_back(std::move(c.nodes));
            } else {
                for (auto& x : c.nodes) staticNodes.push_back(std::move(x));
            }
        }
    } else {
        staticNodes = subsetNodes;
    }

    // 2. Plan PBR-preserving material buckets (no lossy origMat % maxStaticBuckets!)
    std::unordered_map<int, int64_t> matTris;
    int32_t staticTrisRaw = 0;
    for (const auto& n : staticNodes) {
        staticTrisRaw += n.tris;
        const JVal* prims = meshes->at(n.meshIdx)->get("primitives");
        if (!prims) continue;
        for (size_t p = 0; p < prims->len(); ++p) {
            const JVal* pr = prims->at(p);
            if (!pr || (pr->get("mode") ? pr->get("mode")->asInt(4) : 4) != 4) continue;
            int origMat = pr->get("material") ? pr->get("material")->asInt(-1) : -1;
            const JVal* attrs = pr->get("attributes");
            AccView pv;
            int pTris = 1;
            if (attrs && attrs->get("POSITION") &&
                getAccView(srcRoot, srcBin, srcBinLen, attrs->get("POSITION")->asInt(-1), pv)) {
                int idxAcc = pr->get("indices") ? pr->get("indices")->asInt(-1) : -1;
                AccView iv;
                pTris = (idxAcc >= 0 && getAccView(srcRoot, srcBin, srcBinLen, idxAcc, iv))
                    ? (iv.count / 3) : (pv.count / 3);
            }
            matTris[origMat] += std::max(1, pTris);
        }
    }

    std::unordered_map<int, int> origMatToBucketKey;
    if (static_cast<int>(matTris.size()) <= maxStaticBuckets) {
        for (const auto& kv : matTris) {
            origMatToBucketKey[kv.first] = kv.first;
        }
    } else {
        struct MatRank { int mat; int hasTex; int64_t tris; };
        std::vector<MatRank> ranked;
        ranked.reserve(matTris.size());
        for (const auto& kv : matTris) {
            const JVal* mat = (kv.first >= 0 && materials && static_cast<size_t>(kv.first) < materials->len())
                ? materials->at(kv.first) : nullptr;
            const JVal* pbr = mat ? mat->get("pbrMetallicRoughness") : nullptr;
            int hasTex = (mat && (
                (pbr && (pbr->get("baseColorTexture") || pbr->get("metallicRoughnessTexture"))) ||
                mat->get("normalTexture") || mat->get("emissiveTexture") || mat->get("occlusionTexture"))) ? 1 : 0;
            ranked.push_back({kv.first, hasTex, kv.second});
        }
        std::sort(ranked.begin(), ranked.end(), [](const MatRank& a, const MatRank& b) {
            if (a.hasTex != b.hasTex) return a.hasTex > b.hasTex;
            return a.tris > b.tris;
        });
        int heroBudget = std::max(0, maxStaticBuckets - 5);
        for (int i = 0; i < static_cast<int>(ranked.size()); ++i) {
            int m = ranked[i].mat;
            if (i < heroBudget && ranked[i].hasTex) {
                origMatToBucketKey[m] = m;
            } else {
                const JVal* mat = (m >= 0 && materials && static_cast<size_t>(m) < materials->len())
                    ? materials->at(m) : nullptr;
                origMatToBucketKey[m] = classifyTierKind(mat);
            }
        }
    }

    std::map<int, OocBucket> bMap;
    for (const auto& n : staticNodes) {
        const JVal* prims = meshes->at(n.meshIdx)->get("primitives");
        if (!prims) continue;
        for (size_t p = 0; p < prims->len(); ++p) {
            const JVal* pr = prims->at(p);
            if (!pr || (pr->get("mode") ? pr->get("mode")->asInt(4) : 4) != 4) continue;
            int origMat = pr->get("material") ? pr->get("material")->asInt(-1) : -1;
            int bKey = origMatToBucketKey.count(origMat) ? origMatToBucketKey[origMat] : -100;
            const JVal* matObj = (origMat >= 0 && materials && static_cast<size_t>(origMat) < materials->len())
                ? materials->at(origMat) : nullptr;
            auto& bk = bMap[bKey];
            if (bk.pos.empty()) {
                bk.bKey = bKey;
                bk.origMat = origMat;
                if (bKey <= -100) {
                    bk.bakeColor = true;
                    bk.name = (bKey == -104) ? "Lumen_Unified_Water"
                        : (bKey == -103) ? "Lumen_Unified_Glass"
                        : (bKey == -102) ? "Lumen_Unified_Metal"
                        : (bKey == -101) ? "Lumen_Unified_Satin"
                        : "Lumen_Unified_Matte";
                    bk.doubleSided = (bKey == -103);
                    bk.prio = (bKey == -103 || bKey == -104) ? 3 : ((bKey == -101 || bKey == -102) ? 1 : 0);
                } else {
                    bk.name = (matObj && matObj->get("name")) ? matObj->get("name")->asStr("Mat") : "Default";
                    bk.doubleSided = (matObj && matObj->get("doubleSided")) ? matObj->get("doubleSided")->asBool(false) : false;
                    bk.prio = computeMaterialPriority(matObj);
                }
            }
            if (matObj && matObj->get("doubleSided") && matObj->get("doubleSided")->asBool(false)) {
                bk.doubleSided = true;
            }
            float tintRgba[4] = {1.0f, 1.0f, 1.0f, 1.0f};
            if (bk.bakeColor) extractMatTint(matObj, tintRgba);
            appendPrimToBucket(srcRoot, srcBin, srcBinLen, *pr, n.world, bk.bakeColor ? tintRgba : nullptr, bk);
        }
    }

    std::vector<OocBucket> buckets;
    buckets.reserve(bMap.size());
    for (auto& kv : bMap) {
        if (kv.second.idx.size() >= 3) buckets.push_back(std::move(kv.second));
    }
    bMap.clear();

    float qRatio = qemRatioOverride > 0.0f ? qemRatioOverride
        : (staticTrisRaw >= 2500000 ? 0.28f : (staticTrisRaw >= 700000 ? 0.36f : 0.60f));
    float mErr = maxErrOverride > 0.0f ? maxErrOverride
        : (staticTrisRaw >= 2500000 ? 0.010f : 0.006f);
    float mIsl = minIslandOverride > 0.0f ? minIslandOverride
        : (staticTrisRaw >= 700000 ? 0.030f : 0.0f);

    optimizeBucketsWithNativeQemAndZFight(buckets, qRatio, mErr, mIsl, outZDupes, outZShift);

    // Emit static batches
    for (size_t i = 0; i < buckets.size(); ++i) {
        const auto& bk = buckets[i];
        if (bk.idx.size() < 3) continue;
        outTris += static_cast<int32_t>(bk.idx.size() / 3);
        int matIdx = (bk.bKey <= -100)
            ? writer.ensureTierMaterial(bk.bKey)
            : writer.ensureMaterial(srcRoot, srcBin, srcBinLen, bk.origMat);
        JVal prim = writer.packPrimitive(
            bk.pos,
            bk.norm,
            bk.hasUv ? bk.uv : std::vector<float>{},
            bk.hasCol ? bk.col : std::vector<uint8_t>{},
            bk.idx,
            matIdx);
        std::string nName = (nodePrefix && *nodePrefix) ? (std::string(nodePrefix) + "_" + std::to_string(i)) : ("LumenOocBatch_" + std::to_string(i));
        std::vector<JVal> pv; pv.push_back(std::move(prim));
        int mIdx = writer.addMesh(nName, std::move(pv));
        writer.addNode(nName, mIdx, nullptr);
    }
    buckets.clear(); buckets.shrink_to_fit();

    // Emit hardware-instanced groups
    for (size_t g = 0; g < instGroups.size(); ++g) {
        const auto& grp = instGroups[g];
        const JVal* prims = meshes->at(grp[0].meshIdx)->get("primitives");
        if (!prims) continue;
        std::vector<JVal> canonPrims;
        Mat4 ident = identMat4();
        for (size_t p = 0; p < prims->len(); ++p) {
            const JVal* pr = prims->at(p);
            if (!pr || (pr->get("mode") ? pr->get("mode")->asInt(4) : 4) != 4) continue;
            OocBucket cb;
            cb.origMat = pr->get("material") ? pr->get("material")->asInt(-1) : -1;
            appendPrimToBucket(srcRoot, srcBin, srcBinLen, *pr, ident, nullptr, cb);
            if (cb.idx.size() < 3) continue;
            if (cb.idx.size() / 3 >= 350) {
                int32_t zd = 0, zs = 0;
                std::vector<OocBucket> one; one.push_back(std::move(cb));
                optimizeBucketsWithNativeQemAndZFight(one, 0.55f, 0.004f, 0.0f, zd, zs);
                cb = std::move(one[0]);
            }
            outTris += static_cast<int32_t>(cb.idx.size() / 3);
            int mIdx = writer.ensureMaterial(srcRoot, srcBin, srcBinLen, cb.origMat);
            canonPrims.push_back(writer.packPrimitive(
                cb.pos,
                cb.norm,
                cb.hasUv ? cb.uv : std::vector<float>{},
                cb.hasCol ? cb.col : std::vector<uint8_t>{},
                cb.idx,
                mIdx));
        }
        if (canonPrims.empty()) continue;
        int meshIdx = writer.addMesh("LumenOocInst_" + std::to_string(g), std::move(canonPrims));
        for (const auto& inst : grp) {
            writer.addNode(inst.name, meshIdx, &inst.world);
            outInstancedCount++;
        }
    }
}

} // namespace

/**
 * Out-of-Core mmap-based GLB splitter & optimizer.
 * Maps massive GLB files (300-600 MB+) directly in POSIX virtual memory (0 MB JVM heap),
 * splits interior floor chunks & exterior XZ HLOD sectors, runs C++ QEM + Z-fighting +
 * Hybrid Instancing per chunk, streams output `.opt.glb` files straight to disk, and
 * writes a lightweight `ooc_manifest.json` back for Kotlin texture compression & Filament mmap loading.
 */
extern "C" JNIEXPORT jstring JNICALL
Java_com_example_viewer_1flutter_renderer_optimizer_LumenOocChunker_nativeProcessOutOfCore(
    JNIEnv* env,
    jclass /*clazz*/,
    jstring jSrcPath,
    jstring jShellOutPath,
    jstring jStreamDir,
    jstring jManifestOutPath,
    jboolean isExterior,
    jboolean enableStreamingSplit) {

    const char* srcPath = env->GetStringUTFChars(jSrcPath, nullptr);
    const char* shellOutPath = env->GetStringUTFChars(jShellOutPath, nullptr);
    const char* streamDir = env->GetStringUTFChars(jStreamDir, nullptr);
    const char* manifestOutPath = env->GetStringUTFChars(jManifestOutPath, nullptr);

    auto releaseAll = [&]() {
        env->ReleaseStringUTFChars(jSrcPath, srcPath);
        env->ReleaseStringUTFChars(jShellOutPath, shellOutPath);
        env->ReleaseStringUTFChars(jStreamDir, streamDir);
        env->ReleaseStringUTFChars(jManifestOutPath, manifestOutPath);
    };

    MmapGuard mm;
    if (!mm.openFile(srcPath)) {
        LOGW_OOC("OOC: mmap failed for %s", srcPath);
        releaseAll();
        return nullptr;
    }

    if (readU32(mm.ptr) != kGlbMagic || readU32(mm.ptr + 4) != 2u) {
        releaseAll();
        return nullptr;
    }

    const uint8_t* jsonPtr = nullptr; size_t jsonLen = 0;
    const uint8_t* binPtr = nullptr; size_t binLen = 0;
    size_t pos = 12;
    while (pos + 8 <= mm.size) {
        uint32_t cLen = readU32(mm.ptr + pos);
        uint32_t cType = readU32(mm.ptr + pos + 4);
        size_t dStart = pos + 8;
        if (dStart + cLen > mm.size) break;
        if (cType == kChunkJson) { jsonPtr = mm.ptr + dStart; jsonLen = cLen; }
        else if (cType == kChunkBin) { binPtr = mm.ptr + dStart; binLen = cLen; }
        pos = dStart + ((cLen + 3) & ~size_t(3));
    }
    if (!jsonPtr || !binPtr || binLen == 0) {
        releaseAll();
        return nullptr;
    }

    JVal root;
    JsonParser parser(reinterpret_cast<const char*>(jsonPtr), jsonLen);
    if (!parser.parse(root)) {
        LOGW_OOC("OOC: JSON parse failed");
        releaseAll();
        return nullptr;
    }
    if ((root.get("animations") && root.get("animations")->len() > 0) ||
        (root.get("skins") && root.get("skins")->len() > 0)) {
        releaseAll();
        return nullptr;
    }
    if (const JVal* eu = root.get("extensionsUsed")) {
        for (size_t i = 0; i < eu->len(); ++i) {
            const std::string& e = eu->at(i)->asStr();
            if (e == "KHR_draco_mesh_compression" || e == "EXT_meshopt_compression") {
                releaseAll();
                return nullptr;
            }
        }
    }

    // Collect scene nodes + world AABBs
    const JVal* meshes = root.get("meshes");
    const JVal* nodes = root.get("nodes");
    const JVal* scenes = root.get("scenes");
    if (!meshes || !nodes || !scenes || scenes->len() == 0) {
        releaseAll();
        return nullptr;
    }

    size_t mc = meshes->len();
    std::vector<float> mMinX(mc, 1e30f), mMinY(mc, 1e30f), mMinZ(mc, 1e30f);
    std::vector<float> mMaxX(mc, -1e30f), mMaxY(mc, -1e30f), mMaxZ(mc, -1e30f);
    std::vector<int32_t> mTris(mc, 0);

    for (size_t m = 0; m < mc; ++m) {
        const JVal* prims = meshes->at(m)->get("primitives");
        if (!prims) continue;
        for (size_t p = 0; p < prims->len(); ++p) {
            const JVal* pr = prims->at(p);
            if (!pr || (pr->get("mode") ? pr->get("mode")->asInt(4) : 4) != 4) continue;
            int posIdx = pr->get("attributes") && pr->get("attributes")->get("POSITION")
                ? pr->get("attributes")->get("POSITION")->asInt(-1) : -1;
            AccView pv;
            if (!getAccView(root, binPtr, binLen, posIdx, pv)) continue;
            int idxIdx = pr->get("indices") ? pr->get("indices")->asInt(-1) : -1;
            AccView iv;
            mTris[m] += (idxIdx >= 0 && getAccView(root, binPtr, binLen, idxIdx, iv)) ? (iv.count / 3) : (pv.count / 3);
            for (int32_t v = 0; v < pv.count; ++v) {
                const uint8_t* pp = pv.ptr + v * pv.stride;
                float x = readF32(pp), y = readF32(pp + 4), z = readF32(pp + 8);
                mMinX[m] = std::min(mMinX[m], x); mMinY[m] = std::min(mMinY[m], y); mMinZ[m] = std::min(mMinZ[m], z);
                mMaxX[m] = std::max(mMaxX[m], x); mMaxY[m] = std::max(mMaxY[m], y); mMaxZ[m] = std::max(mMaxZ[m], z);
            }
        }
    }

    std::vector<NodeGeom> allNodes;
    allNodes.reserve(nodes->len());
    auto visit = [&](auto& self, int nodeIdx, const Mat4& parent, const std::string& inhName) -> void {
        if (nodeIdx < 0 || static_cast<size_t>(nodeIdx) >= nodes->len()) return;
        const JVal* n = nodes->at(nodeIdx);
        Mat4 world = mulMat4(parent, nodeLocalMat4(*n));
        std::string nm = (n->get("name") && !n->get("name")->asStr().empty()) ? n->get("name")->asStr() : inhName;
        int mIdx = n->get("mesh") ? n->get("mesh")->asInt(-1) : -1;
        if (mIdx >= 0 && static_cast<size_t>(mIdx) < mc && mMinX[mIdx] < 1e20f) {
            NodeGeom ng;
            ng.meshIdx = mIdx;
            ng.name = nm.empty() ? ("node_" + std::to_string(nodeIdx)) : nm;
            ng.world = world;
            ng.minX = ng.minY = ng.minZ = 1e30f;
            ng.maxX = ng.maxY = ng.maxZ = -1e30f;
            for (int c = 0; c < 8; ++c) {
                double cx = (c & 1) == 0 ? mMinX[mIdx] : mMaxX[mIdx];
                double cy = (c & 2) == 0 ? mMinY[mIdx] : mMaxY[mIdx];
                double cz = (c & 4) == 0 ? mMinZ[mIdx] : mMaxZ[mIdx];
                float wx = static_cast<float>(world.m[0] * cx + world.m[4] * cy + world.m[8] * cz + world.m[12]);
                float wy = static_cast<float>(world.m[1] * cx + world.m[5] * cy + world.m[9] * cz + world.m[13]);
                float wz = static_cast<float>(world.m[2] * cx + world.m[6] * cy + world.m[10] * cz + world.m[14]);
                ng.minX = std::min(ng.minX, wx); ng.minY = std::min(ng.minY, wy); ng.minZ = std::min(ng.minZ, wz);
                ng.maxX = std::max(ng.maxX, wx); ng.maxY = std::max(ng.maxY, wy); ng.maxZ = std::max(ng.maxZ, wz);
            }
            ng.tris = mTris[mIdx];
            allNodes.push_back(std::move(ng));
        }
        if (const JVal* ch = n->get("children")) {
            for (size_t i = 0; i < ch->len(); ++i) self(self, ch->at(i)->asInt(-1), world, nm);
        }
    };

    int sceneIdx = std::max(0, root.get("scene") ? root.get("scene")->asInt(0) : 0);
    const JVal* rootNodes = scenes->at(sceneIdx)->get("nodes");
    if (rootNodes) {
        Mat4 ident = identMat4();
        for (size_t i = 0; i < rootNodes->len(); ++i) visit(visit, rootNodes->at(i)->asInt(-1), ident, "");
    }
    if (allNodes.empty()) {
        releaseAll();
        return nullptr;
    }

    int32_t totalSrcTris = 0;
    for (const auto& n : allNodes) totalSrcTris += n.tris;

    // Split interior props vs shell nodes
    std::vector<NodeGeom> shellNodes;
    std::vector<NodeGeom> interiorNodes;
    if (isExterior && enableStreamingSplit && allNodes.size() >= 24) {
        for (auto& n : allNodes) {
            if (isInteriorProp(n)) interiorNodes.push_back(std::move(n));
            else shellNodes.push_back(std::move(n));
        }
        if (interiorNodes.size() < 8 || shellNodes.size() < 6) {
            for (auto& x : interiorNodes) shellNodes.push_back(std::move(x));
            interiorNodes.clear();
        }
    } else {
        shellNodes = std::move(allNodes);
    }

    // Group interior props into floor chunks
    struct FloorSpec {
        int floorIdx;
        float minY, maxY, cx, cy, cz, hx, hy, hz;
        std::string fileName;
        std::vector<NodeGeom> nodes;
    };
    std::vector<FloorSpec> floorSpecs;
    if (!interiorNodes.empty()) {
        float gMinY = 1e30f, gMaxY = -1e30f;
        for (const auto& n : interiorNodes) { gMinY = std::min(gMinY, n.minY); gMaxY = std::max(gMaxY, n.maxY); }
        float height = std::max(3.2f, gMaxY - gMinY);
        int count = std::clamp(static_cast<int>(height / 3.2f), 2, 16);
        float step = height / count;
        std::map<int, std::vector<NodeGeom>> byFloor;
        for (auto& n : interiorNodes) {
            int f = std::clamp(static_cast<int>((n.cy() - gMinY) / step), 0, count - 1);
            byFloor[f].push_back(std::move(n));
        }
        interiorNodes.clear(); interiorNodes.shrink_to_fit();
        for (auto& kv : byFloor) {
            float fmnY = 1e30f, fmxY = -1e30f, fmnX = 1e30f, fmxX = -1e30f, fmnZ = 1e30f, fmxZ = -1e30f;
            for (const auto& n : kv.second) {
                fmnY = std::min(fmnY, n.minY); fmxY = std::max(fmxY, n.maxY);
                fmnX = std::min(fmnX, n.minX); fmxX = std::max(fmxX, n.maxX);
                fmnZ = std::min(fmnZ, n.minZ); fmxZ = std::max(fmxZ, n.maxZ);
            }
            floorSpecs.push_back({
                kv.first, fmnY, fmxY, (fmnX + fmxX) * 0.5f, (fmnY + fmxY) * 0.5f, (fmnZ + fmxZ) * 0.5f,
                std::max(0.5f, (fmxX - fmnX) * 0.5f), std::max(0.5f, (fmxY - fmnY) * 0.5f), std::max(0.5f, (fmxZ - fmnZ) * 0.5f),
                "floor_" + std::to_string(kv.first) + "_interior.opt.glb",
                std::move(kv.second),
            });
        }
    }

    // Spatial HLOD partition for shell when massive multi-building site
    float sMinX = 1e30f, sMaxX = -1e30f, sMinZ = 1e30f, sMaxZ = -1e30f;
    int32_t shellTris = 0;
    for (const auto& n : shellNodes) {
        sMinX = std::min(sMinX, n.minX); sMaxX = std::max(sMaxX, n.maxX);
        sMinZ = std::min(sMinZ, n.minZ); sMaxZ = std::max(sMaxZ, n.maxZ);
        shellTris += n.tris;
    }
    float spanX = std::max(0.1f, sMaxX - sMinX), spanZ = std::max(0.1f, sMaxZ - sMinZ);
    float spanXZ = std::max(spanX, spanZ);
    bool enableHlod = isExterior && enableStreamingSplit &&
        ((spanXZ >= 72.0f && (shellTris >= 220000 || shellNodes.size() >= 350)) || (spanXZ >= 24.0f && shellTris >= 2200000));

    struct SectorSpec {
        int id;
        float cx, cy, cz, hx, hy, hz, sw;
        std::string fileName;
        std::vector<NodeGeom> nodes;
    };
    std::vector<SectorSpec> hlodSpecs;
    std::vector<NodeGeom> baseGlobalNodes;

    if (enableHlod) {
        int cols = (spanX > 110.0f || (spanX > 65.0f && shellTris >= 2500000)) ? 3 : (spanX >= 28.0f ? 2 : 1);
        int rows = (spanZ > 110.0f || (spanZ > 65.0f && shellTris >= 2500000)) ? 3 : (spanZ >= 28.0f ? 2 : 1);
        if (cols * rows >= 2) {
            float cw = spanX / cols, ch = spanZ / rows;
            std::vector<std::vector<NodeGeom>> cells(cols * rows);
            for (auto& n : shellNodes) {
                bool isSiteWide = (n.spanX() > spanX * 0.85f && n.spanZ() > spanZ * 0.85f);
                bool crossesCell = (n.spanX() > cw * 0.72f || n.spanZ() > ch * 0.72f);
                float maxHoriz = std::max(n.spanX(), n.spanZ());
                bool isLargeGroundSlab = (n.tris <= 2000) &&
                    (crossesCell || (maxHoriz > std::min(cw, ch) * 0.35f && (n.maxY - n.minY) <= maxHoriz * 0.15f));
                if (isSiteWide || isLargeGroundSlab) {
                    baseGlobalNodes.push_back(std::move(n));
                } else {
                    int c = std::clamp(static_cast<int>((n.cx() - sMinX) / cw), 0, cols - 1);
                    int r = std::clamp(static_cast<int>((n.cz() - sMinZ) / ch), 0, rows - 1);
                    cells[r * cols + c].push_back(std::move(n));
                }
            }
            shellNodes.clear(); shellNodes.shrink_to_fit();
            int nextId = 0;
            for (auto& bkt : cells) {
                if (bkt.empty()) continue;
                int32_t bt = 0; for (const auto& x : bkt) bt += x.tris;
                if ((bt >= 20000 || bkt.size() >= 45) && nextId < 9) {
                    float mnX = 1e30f, mnY = 1e30f, mnZ = 1e30f, mxX = -1e30f, mxY = -1e30f, mxZ = -1e30f;
                    for (const auto& x : bkt) {
                        mnX = std::min(mnX, x.minX); mnY = std::min(mnY, x.minY); mnZ = std::min(mnZ, x.minZ);
                        mxX = std::max(mxX, x.maxX); mxY = std::max(mxY, x.maxY); mxZ = std::max(mxZ, x.maxZ);
                    }
                    float hx = std::max(0.5f, (mxX - mnX) * 0.5f), hy = std::max(0.5f, (mxY - mnY) * 0.5f), hz = std::max(0.5f, (mxZ - mnZ) * 0.5f);
                    float rad = std::sqrt(hx * hx + hy * hy + hz * hz);
                    float sw = std::max(50.0f, std::max(rad * 4.5f, spanXZ * 1.9f));
                    hlodSpecs.push_back({
                        nextId, (mnX + mxX) * 0.5f, (mnY + mxY) * 0.5f, (mnZ + mxZ) * 0.5f,
                        hx, hy, hz, sw, "hlod_" + std::to_string(nextId) + "_lod0.opt.glb", std::move(bkt),
                    });
                    nextId++;
                } else {
                    for (auto& x : bkt) baseGlobalNodes.push_back(std::move(x));
                }
            }
            if (hlodSpecs.size() < 2) {
                for (auto& hs : hlodSpecs) for (auto& x : hs.nodes) shellNodes.push_back(std::move(x));
                for (auto& x : baseGlobalNodes) shellNodes.push_back(std::move(x));
                hlodSpecs.clear(); baseGlobalNodes.clear();
                enableHlod = false;
            }
        } else {
            enableHlod = false;
        }
    }

    int32_t outInstanced = 0, outShellTris = 0, outZDupes = 0, outZShift = 0;

    // Write shell GLB (either monolithic or HLOD base + embedded LOD1 proxies)
    {
        DiskGlbWriter shellWriter;
        if (enableHlod) {
            if (!baseGlobalNodes.empty()) {
                buildChunkIntoWriter(root, binPtr, binLen, baseGlobalNodes, 18, true, -1.0f, -1.0f, -1.0f, "",
                    shellWriter, outInstanced, outShellTris, outZDupes, outZShift);
            }
            for (const auto& sec : hlodSpecs) {
                std::string pfx = "HLOD_Proxy_" + std::to_string(sec.id);
                buildChunkIntoWriter(root, binPtr, binLen, sec.nodes, 6, false, 0.20f, 0.018f, 0.18f, pfx.c_str(),
                    shellWriter, outInstanced, outShellTris, outZDupes, outZShift);
            }
        } else {
            buildChunkIntoWriter(root, binPtr, binLen, shellNodes, 28, true, -1.0f, -1.0f, -1.0f, "",
                shellWriter, outInstanced, outShellTris, outZDupes, outZShift);
        }
        shellWriter.writeToFile(shellOutPath);
        mm.dropCacheAdvice();
    }

    // Stream each HLOD LOD0 sector directly to disk, releasing native scratch buffers cleanly between chunks
    for (auto& sec : hlodSpecs) {
        DiskGlbWriter secWriter;
        int32_t secInst = 0, secTris = 0;
        buildChunkIntoWriter(root, binPtr, binLen, sec.nodes, 24, true, -1.0f, -1.0f, -1.0f, "",
            secWriter, secInst, secTris, outZDupes, outZShift);
        std::string fPath = std::string(streamDir) + "/" + sec.fileName;
        secWriter.writeToFile(fPath.c_str());
        sec.nodes.clear(); sec.nodes.shrink_to_fit();
        mm.dropCacheAdvice();
    }

    // Stream each interior floor chunk directly to disk
    for (auto& fc : floorSpecs) {
        DiskGlbWriter fWriter;
        int32_t fInst = 0, fTris = 0;
        buildChunkIntoWriter(root, binPtr, binLen, fc.nodes, 24, true, -1.0f, -1.0f, -1.0f, "",
            fWriter, fInst, fTris, outZDupes, outZShift);
        std::string fPath = std::string(streamDir) + "/" + fc.fileName;
        fWriter.writeToFile(fPath.c_str());
        fc.nodes.clear(); fc.nodes.shrink_to_fit();
        mm.dropCacheAdvice();
    }

    // Emit lightweight OOC manifest JSON for Kotlin
    std::ostringstream mj;
    mj << "{";
    mj << "\"srcTris\":" << totalSrcTris << ",";
    mj << "\"outShellTris\":" << outShellTris << ",";
    mj << "\"instancedNodes\":" << outInstanced << ",";
    mj << "\"zFightDupes\":" << outZDupes << ",";
    mj << "\"zFightShift\":" << outZShift << ",";
    mj << "\"hlodSectors\":[";
    for (size_t i = 0; i < hlodSpecs.size(); ++i) {
        const auto& s = hlodSpecs[i];
        if (i > 0) mj << ",";
        mj << "{\"s\":" << s.id << ",\"cx\":" << s.cx << ",\"cy\":" << s.cy << ",\"cz\":" << s.cz
           << ",\"hx\":" << s.hx << ",\"hy\":" << s.hy << ",\"hz\":" << s.hz
           << ",\"sw\":" << s.sw << ",\"file\":\"" << s.fileName << "\"}";
    }
    mj << "],\"interiorChunks\":[";
    for (size_t i = 0; i < floorSpecs.size(); ++i) {
        const auto& f = floorSpecs[i];
        if (i > 0) mj << ",";
        mj << "{\"f\":" << f.floorIdx << ",\"minY\":" << f.minY << ",\"maxY\":" << f.maxY
           << ",\"cx\":" << f.cx << ",\"cy\":" << f.cy << ",\"cz\":" << f.cz
           << ",\"hx\":" << f.hx << ",\"hy\":" << f.hy << ",\"hz\":" << f.hz
           << ",\"file\":\"" << f.fileName << "\"}";
    }
    mj << "]}";

    std::string mText = mj.str();
    FILE* mf = std::fopen(manifestOutPath, "wb");
    if (mf) {
        std::fwrite(mText.data(), 1, mText.size(), mf);
        std::fclose(mf);
    }

    LOGI_OOC("NativeOOC: mmap processed %zu MB GLB (%d tris -> shell=%d tris, hlod=%zu, floors=%zu, instNodes=%d, zDupes=%d)",
             mm.size / (1024 * 1024), totalSrcTris, outShellTris, hlodSpecs.size(), floorSpecs.size(), outInstanced, outZDupes);

    releaseAll();
    return env->NewStringUTF(mText.c_str());
}
