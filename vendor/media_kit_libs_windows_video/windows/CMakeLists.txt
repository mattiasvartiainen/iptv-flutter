cmake_minimum_required(VERSION 3.14)

option(MEDIA_KIT_LIBS_AVAILABLE "package:media_kit libraries are available." ON)
project(media_kit_libs_windows_video LANGUAGES CXX)
add_compile_definitions(_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)

set(ASSET_CACHE "${CMAKE_BINARY_DIR}/iptv-media-kit-assets")
file(MAKE_DIRECTORY "${ASSET_CACHE}")

function(fetch_and_extract name url hash)
  set(archive "${ASSET_CACHE}/${name}")
  if(EXISTS "${archive}")
    file(SHA256 "${archive}" actual_hash)
    if(NOT actual_hash STREQUAL hash)
      message(FATAL_ERROR "Incorrect hash for ${archive}; remove this file and retry.")
    endif()
  else()
    file(DOWNLOAD "${url}" "${archive}" EXPECTED_HASH "SHA256=${hash}"
      TLS_VERIFY ON STATUS download_status)
    list(GET download_status 0 download_code)
    if(NOT download_code EQUAL 0)
      message(FATAL_ERROR "Failed to download ${url}: ${download_status}")
    endif()
  endif()
  set(destination "${ASSET_CACHE}/${name}.extracted")
  if(NOT EXISTS "${destination}/.complete")
    file(MAKE_DIRECTORY "${destination}")
    execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${archive}"
      WORKING_DIRECTORY "${destination}" RESULT_VARIABLE extract_result)
    if(NOT extract_result EQUAL 0)
      message(FATAL_ERROR "Failed to extract ${archive}")
    endif()
    file(WRITE "${destination}/.complete" "${hash}")
  endif()
endfunction()

if(FLUTTER_TARGET_PLATFORM STREQUAL "windows-arm64")
  set(mpv_archive "mpv-dev-aarch64-20241021-git-0f78584.7z")
  fetch_and_extract("${mpv_archive}"
    "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20241021/${mpv_archive}"
    "d445d02ab2ee60b1b5988f08ce4d2394cdcc594e98321b746a313313e96133ae")
  set(angle_archive "angle-1f6526a-win32-arm64.zip")
  fetch_and_extract("${angle_archive}"
    "https://github.com/swift-gamedev/angle-prebuilt/releases/download/angle-stable-chrome-158.0.8127.37-1f6526a/${angle_archive}"
    "0ace41f30eb98f476b7da88f1b6a62c25a00cbe0b8a787405d04d21821706e8f")
  set(angle_dir "${ASSET_CACHE}/${angle_archive}.extracted/angle")
  set(angle_runtime "${angle_dir}/out/Release")
  set(angle_extra "${angle_runtime}/vk_swiftshader_icd.json"
    "${angle_dir}/LICENSE" "${angle_dir}/SWIFTSHADER_LICENSE.txt"
    "${angle_dir}/VULKAN_LOADER_LICENSE.txt")
elseif(FLUTTER_TARGET_PLATFORM STREQUAL "windows-x64")
  set(mpv_archive "mpv-dev-x86_64-20230924-git-652a1dd.7z")
  set(mpv_sha256 "dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572")
  fetch_and_extract("${mpv_archive}"
    "https://github.com/media-kit/libmpv-win32-video-build/releases/download/2023-09-24/${mpv_archive}"
    "${mpv_sha256}")
  set(angle_archive "ANGLE.7z")
  set(angle_sha256 "cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a")
  fetch_and_extract("${angle_archive}"
    "https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/${angle_archive}"
    "${angle_sha256}")
  set(angle_dir "${ASSET_CACHE}/${angle_archive}.extracted")
  set(angle_runtime "${angle_dir}")
  set(angle_extra "${angle_dir}/zlib.dll")
else()
  message(FATAL_ERROR "Unsupported media_kit Windows target: ${FLUTTER_TARGET_PLATFORM}")
endif()

set(mpv_dir "${ASSET_CACHE}/${mpv_archive}.extracted")
set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv")
set(ANGLE_SRC "${CMAKE_BINARY_DIR}/ANGLE")
file(MAKE_DIRECTORY "${LIBMPV_SRC}/include" "${ANGLE_SRC}/lib")
file(COPY "${mpv_dir}/include/mpv/" DESTINATION "${LIBMPV_SRC}/include")
file(COPY "${mpv_dir}/libmpv-2.dll" "${mpv_dir}/libmpv.dll.a"
  DESTINATION "${LIBMPV_SRC}")
file(COPY "${angle_dir}/include/" DESTINATION "${ANGLE_SRC}/include")
if(FLUTTER_TARGET_PLATFORM STREQUAL "windows-arm64")
  file(COPY "${angle_runtime}/libEGL.dll.lib" "${angle_runtime}/libGLESv2.dll.lib"
    DESTINATION "${ANGLE_SRC}/lib")
else()
  file(COPY "${angle_dir}/lib/" DESTINATION "${ANGLE_SRC}/lib")
endif()

set(PLUGIN_NAME "media_kit_libs_windows_video_plugin")
add_library(${PLUGIN_NAME} SHARED "media_kit_libs_windows_video_plugin_c_api.cpp")
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin)

set(media_kit_libs_windows_video_bundled_libraries
  "${LIBMPV_SRC}/libmpv-2.dll"
  "${angle_runtime}/d3dcompiler_47.dll"
  "${angle_runtime}/libEGL.dll"
  "${angle_runtime}/libGLESv2.dll"
  "${angle_runtime}/vk_swiftshader.dll"
  "${angle_runtime}/vulkan-1.dll"
  ${angle_extra}
  PARENT_SCOPE)
