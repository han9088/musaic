cmake_minimum_required(VERSION 3.10)
project(musaic_audio_linux LANGUAGES CXX)

set(PLUGIN_NAME "musaic_audio_linux_plugin")
find_package(PkgConfig REQUIRED)
pkg_check_modules(GST REQUIRED IMPORTED_TARGET gstreamer-app-1.0)
pkg_check_modules(OPENAL REQUIRED IMPORTED_TARGET openal)

add_library(${PLUGIN_NAME} SHARED
  "musaic_audio_linux_plugin.cc"
  "audio_player.cc"
  "audio_player_messages.g.cc"
  "audio_effects.cc"
  "audio_effect_messages.g.cc"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter PkgConfig::GTK PkgConfig::GST PkgConfig::OPENAL)
set(musaic_audio_linux_bundled_libraries "" PARENT_SCOPE)
