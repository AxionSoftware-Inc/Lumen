#pragma once

#include "tbe/api/EngineCApi.h"
#include "tbe/api/EngineApi.hpp"

#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

struct TbeEngineHandle {
    std::unique_ptr<tbe::api::EngineSession> session{};
    std::string last_error{};
};

inline TbeApiStatusCode to_c_status(tbe::api::ApiStatus status) {
    switch (status) {
    case tbe::api::ApiStatus::Ok: return TBE_API_OK;
    case tbe::api::ApiStatus::InvalidArgument: return TBE_API_INVALID_ARGUMENT;
    case tbe::api::ApiStatus::NotFound: return TBE_API_NOT_FOUND;
    case tbe::api::ApiStatus::ValidationError: return TBE_API_VALIDATION_ERROR;
    case tbe::api::ApiStatus::InternalError: return TBE_API_INTERNAL_ERROR;
    }
    return TBE_API_INTERNAL_ERROR;
}

template <typename Result>
inline TbeApiStatusCode apply_result(TbeEngineHandle* handle, const Result& result) {
    if (handle == nullptr) {
        return TBE_API_INVALID_ARGUMENT;
    }
    handle->last_error = result.message;
    return to_c_status(result.status);
}

inline TbeApiStatusCode null_handle_error(TbeEngineHandle* handle) {
    if (handle != nullptr) {
        handle->last_error = "engine handle is null";
    }
    return TBE_API_INVALID_ARGUMENT;
}

inline TbeApiStatusCode invalid_argument_error(TbeEngineHandle* handle, const char* message) {
    if (handle != nullptr) {
        handle->last_error = message == nullptr ? "invalid argument" : message;
    }
    return TBE_API_INVALID_ARGUMENT;
}

inline bool is_valid_performance_profile(int value) {
    return value >= static_cast<int>(tbe::api::PerformanceProfile::BatterySaver) &&
        value <= static_cast<int>(tbe::api::PerformanceProfile::Performance);
}

inline bool is_valid_compute_mode(int value) {
    return value >= static_cast<int>(tbe::api::ComputeMode::InteractivePreview) &&
        value <= static_cast<int>(tbe::api::ComputeMode::FinalExact);
}

inline TbeApiStatusCode copy_string_result(TbeEngineHandle* handle, const tbe::api::ApiResult<std::string>& result, char** out_value) {
    if (!result.ok() || !result.value.has_value()) {
        return apply_result(handle, result);
    }
    auto* buffer = static_cast<char*>(std::malloc(result.value->size() + 1));
    if (buffer == nullptr) {
        handle->last_error = "failed to allocate string buffer";
        return TBE_API_INTERNAL_ERROR;
    }
    std::memcpy(buffer, result.value->c_str(), result.value->size() + 1);
    *out_value = buffer;
    handle->last_error.clear();
    return TBE_API_OK;
}

inline void copy_bim_cache_stats(
    const tbe::api::BimCacheStatsDTO& source,
    TbeBimCacheStats* target
) {
    target->format_version = source.format_version;
    target->source_valid = source.source_valid ? 1 : 0;
    target->source_object_count = static_cast<uint64_t>(source.source_object_count);
    target->source_triangle_count = static_cast<uint64_t>(source.source_triangle_count);
    target->chunk_count = static_cast<uint64_t>(source.chunk_count);
    target->primitive_count = static_cast<uint64_t>(source.primitive_count);
    target->bvh_node_count = static_cast<uint64_t>(source.bvh_node_count);
    target->byte_size = static_cast<uint64_t>(source.byte_size);
}
