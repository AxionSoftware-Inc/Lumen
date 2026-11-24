#include "EngineCApiInternal.hpp"

extern "C" {


TbeEngineHandle* tbe_engine_create(void) {
    auto created = tbe::api::create_session("C API Project");
    if (!created.ok() || !created.value.has_value()) {
        return nullptr;
    }
    auto* handle = new TbeEngineHandle{};
    handle->session = std::move(*created.value);
    return handle;
}

void tbe_engine_destroy(TbeEngineHandle* handle) {
    delete handle;
}

TbeApiStatusCode tbe_project_new(TbeEngineHandle* handle, const char* project_name) {
    if (handle == nullptr || handle->session == nullptr || project_name == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->new_project(project_name));
}

TbeApiStatusCode tbe_project_load_json(TbeEngineHandle* handle, const char* json) {
    if (handle == nullptr || handle->session == nullptr || json == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->load_project_json(json));
}

TbeApiStatusCode tbe_project_load_json_with_mode(TbeEngineHandle* handle, const char* json, int load_mode) {
    if (handle == nullptr || handle->session == nullptr || json == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->load_project_json_with_mode(json, static_cast<tbe::api::LoadMode>(load_mode)));
}

TbeApiStatusCode tbe_project_load_binary(TbeEngineHandle* handle, const uint8_t* data, size_t size) {
    if (handle == nullptr || handle->session == nullptr || data == nullptr || size == 0) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->load_project_binary(std::span<const uint8_t>(data, size)));
}

TbeApiStatusCode tbe_project_save_binary(TbeEngineHandle* handle, uint8_t** out_data, size_t* out_size) {
    if (handle == nullptr || handle->session == nullptr || out_data == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->save_project_binary();
    if (!result.ok() || !result.value.has_value()) {
        return apply_result(handle, result);
    }
    const auto& bytes = *result.value;
    *out_size = bytes.size();
    if (bytes.empty()) {
        *out_data = nullptr;
        handle->last_error.clear();
        return TBE_API_OK;
    }
    auto* buffer = static_cast<uint8_t*>(std::malloc(bytes.size()));
    if (buffer == nullptr) {
        handle->last_error = "failed to allocate binary buffer";
        return TBE_API_INTERNAL_ERROR;
    }
    std::memcpy(buffer, bytes.data(), bytes.size());
    *out_data = buffer;
    handle->last_error.clear();
    return TBE_API_OK;
}

void tbe_free_binary_buffer(uint8_t* buffer) {
    std::free(buffer);
}

TbeApiStatusCode tbe_get_primary_level_id(TbeEngineHandle* handle, uint64_t* out_level_id) {
    if (handle == nullptr || handle->session == nullptr || out_level_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->primary_level_id();
    if (result.ok() && result.value.has_value()) {
        *out_level_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_project_save_json(TbeEngineHandle* handle, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->save_project_json();
    if (!result.ok() || !result.value.has_value()) {
        return apply_result(handle, result);
    }
    const auto& json = *result.value;
    auto* buffer = static_cast<char*>(std::malloc(json.size() + 1));
    if (buffer == nullptr) {
        handle->last_error = "failed to allocate JSON buffer";
        return TBE_API_INTERNAL_ERROR;
    }
    std::memcpy(buffer, json.c_str(), json.size() + 1);
    *out_json = buffer;
    handle->last_error.clear();
    return TBE_API_OK;
}

TbeApiStatusCode tbe_get_engine_version(TbeEngineHandle* handle, char** out_version) {
    if (handle == nullptr || handle->session == nullptr || out_version == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(handle, handle->session->get_engine_version(), out_version);
}

TbeApiStatusCode tbe_get_core_version(TbeEngineHandle* handle, char** out_version) {
    if (handle == nullptr || handle->session == nullptr || out_version == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(handle, handle->session->get_core_version(), out_version);
}

TbeApiStatusCode tbe_get_api_version(TbeEngineHandle* handle, char** out_version) {
    if (handle == nullptr || handle->session == nullptr || out_version == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(handle, handle->session->get_api_version(), out_version);
}

TbeApiStatusCode tbe_get_schema_version(TbeEngineHandle* handle, int* out_version) {
    if (handle == nullptr || handle->session == nullptr || out_version == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->get_schema_version();
    if (result.ok() && result.value.has_value()) {
        *out_version = *result.value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_detect_schema_version_from_json(TbeEngineHandle* handle, const char* json, int* out_version) {
    if (handle == nullptr || handle->session == nullptr || json == nullptr || out_version == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->detect_schema_version_from_json(json);
    if (result.ok() && result.value.has_value()) {
        *out_version = *result.value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_migrate_project_json(TbeEngineHandle* handle, const char* json, int from_version, int to_version, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || json == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->migrate_project_json(json, from_version, to_version);
    if (!result.ok() || !result.value.has_value()) {
        return apply_result(handle, result);
    }
    auto* buffer = static_cast<char*>(std::malloc(result.value->size() + 1));
    if (buffer == nullptr) {
        handle->last_error = "failed to allocate migrated JSON buffer";
        return TBE_API_INTERNAL_ERROR;
    }
    std::memcpy(buffer, result.value->c_str(), result.value->size() + 1);
    *out_json = buffer;
    handle->last_error.clear();
    return TBE_API_OK;
}

TbeApiStatusCode tbe_get_last_migration_report(TbeEngineHandle* handle, TbeMigrationSummary* out_summary) {
    if (handle == nullptr || handle->session == nullptr || out_summary == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->get_last_migration_report();
    if (result.ok() && result.value.has_value()) {
        out_summary->from_version = result.value->from_version;
        out_summary->to_version = result.value->to_version;
        out_summary->migrated_count = result.value->migrated_count;
        out_summary->warning_count = result.value->warning_count;
        out_summary->error_count = result.value->error_count;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_get_last_repair_report(TbeEngineHandle* handle, TbeRepairSummary* out_summary) {
    if (handle == nullptr || handle->session == nullptr || out_summary == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->get_last_repair_report();
    if (result.ok() && result.value.has_value()) {
        out_summary->repaired_count = result.value->repaired_count;
        out_summary->warning_count = result.value->warning_count;
        out_summary->error_count = result.value->error_count;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_repair_current_project(TbeEngineHandle* handle, TbeRepairSummary* out_summary) {
    if (handle == nullptr || handle->session == nullptr || out_summary == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->repair_current_project();
    if (result.ok() && result.value.has_value()) {
        out_summary->repaired_count = result.value->repaired_count;
        out_summary->warning_count = result.value->warning_count;
        out_summary->error_count = result.value->error_count;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_export_project_package(TbeEngineHandle* handle, const char* path) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->export_project_package(path));
}

TbeApiStatusCode tbe_import_project_package(TbeEngineHandle* handle, const char* path, int load_mode) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->import_project_package(path, static_cast<tbe::api::LoadMode>(load_mode)));
}

TbeApiStatusCode tbe_export_render_scene_json(TbeEngineHandle* handle, const char* path) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->export_render_scene_json(path));
}


TbeApiStatusCode tbe_set_performance_profile(TbeEngineHandle* handle, int profile) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    if (!is_valid_performance_profile(profile)) {
        handle->last_error = "invalid performance profile";
        return TBE_API_INVALID_ARGUMENT;
    }
    return apply_result(handle, handle->session->set_performance_profile(
        static_cast<tbe::api::PerformanceProfile>(profile)
    ));
}

TbeApiStatusCode tbe_set_compute_mode(TbeEngineHandle* handle, int mode) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    if (!is_valid_compute_mode(mode)) {
        handle->last_error = "invalid compute mode";
        return TBE_API_INVALID_ARGUMENT;
    }
    return apply_result(handle, handle->session->set_compute_mode(
        static_cast<tbe::api::ComputeMode>(mode)
    ));
}

TbeApiStatusCode tbe_create_residential_template(TbeEngineHandle* handle, int building_count, int story_count, uint64_t* out_primary_level_id) {
    if (handle == nullptr || handle->session == nullptr || out_primary_level_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_residential_template(building_count, story_count);
    if (result.ok() && result.value.has_value()) {
        *out_primary_level_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_showcase_template(TbeEngineHandle* handle, int template_kind, uint64_t* out_primary_level_id) {
    if (handle == nullptr || handle->session == nullptr || out_primary_level_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_showcase_template(template_kind);
    if (result.ok() && result.value.has_value()) {
        *out_primary_level_id = result.value->value;
    }
    return apply_result(handle, result);
}

const char* tbe_get_last_error(const TbeEngineHandle* handle) {
    if (handle == nullptr) {
        return "engine handle is null";
    }
    return handle->last_error.c_str();
}

void tbe_free_string(char* value) {
    std::free(value);
}

void tbe_free_memory(void* value) {
    std::free(value);
}

} // extern "C"
