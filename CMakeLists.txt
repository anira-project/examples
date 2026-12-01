# SPDX-License-Identifier: Apache-2.0

cmake_minimum_required(VERSION 3.25)

# Version from the nearest vX.Y.Z tag (0.0.0 without one) — before project().
include(cmake/tanh/git-version.cmake)
tanh_git_version(${CMAKE_CURRENT_SOURCE_DIR})

set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "The oldest macOS the examples run on")

project(anira-examples VERSION ${TANH_VERSION_SHORT} LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
# Each static library once on a link line (CMake 4.1+; Apple's ld warns about repeats).
set(CMAKE_LINK_LIBRARIES_STRATEGY REORDER_FREELY)

# Platform axes: TANH_OPERATING_SYSTEM, TANH_BINARY_FORMAT. Every OS decision keys on these.
include(cmake/tanh/platform.cmake)
# Windows: the DLL C runtime everywhere, as anira and the engines' prebuilt libraries have it
# (clap-wrapper would otherwise link the static one into the CLAP and VST3 wrappers).
if(TANH_OPERATING_SYSTEM STREQUAL "Windows")
    set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
endif()
if(TANH_OPERATING_SYSTEM STREQUAL "macOS")
    # clap-wrapper's AUv2 and standalone wrappers are Objective-C++.
    enable_language(OBJC OBJCXX)
endif()

# ------------------------------------------------------------------------------
# Options. The inference engines are anira's (ANIRA_WITH_*).
# ------------------------------------------------------------------------------
option(ANIRA_EXAMPLES_WITH_EFFECTS
       "The small audio examples: steerable-nafx, GuitarLSTM, the stateful LSTM, Silero VAD" ON)
option(ANIRA_EXAMPLES_WITH_RAVE
       "The RAVE examples (weights CC BY-NC 4.0, 50 to 130 MB per graph and engine)" OFF)
option(ANIRA_EXAMPLES_WITH_SPEECH
       "The speech-to-text examples: Moonshine, Parakeet, Nemotron (about 2.7 GB of ONNX weights)" OFF)
option(ANIRA_EXAMPLES_WITH_HANDS
       "The hand examples: hand tracking on the camera, and the hand synth (RAVE, CC BY-NC 4.0)" OFF)
set(ANIRA_EXAMPLES_CAMERA "" CACHE STRING
    "The camera: empty for the platform's (AVFoundation on Apple, OpenCV elsewhere), or opencv")
option(ANIRA_EXAMPLES_WITH_JUCE "Every example as a JUCE plugin (VST3, AU, Standalone)" ON)
option(ANIRA_EXAMPLES_WITH_CLAP "Every example as a CLAP plugin (CLAP, VST3, AUv2 through clap-wrapper)" ON)
option(ANIRA_EXAMPLES_WITH_STANDALONE "Every example as a standalone app (CHOC WebView UI, miniaudio)" ON)
option(ANIRA_EXAMPLES_WITH_MINIMAL_INFERENCE "Each engine's own API on the effects' weights, without anira" ON)
option(ANIRA_EXAMPLES_LINK_COMPILE_COMMANDS
       "Link build/compile_commands.json, which clangd reads, to this tree's" OFF)

if(ANIRA_EXAMPLES_LINK_COMPILE_COMMANDS)
    include(cmake/tanh/compile-commands.cmake)
    tanh_link_compile_commands()
endif()

# ------------------------------------------------------------------------------
# models (the submodule): anira, tanh-lib and the model libraries the examples use.
# ------------------------------------------------------------------------------
foreach(_model GUITAR_LSTM STATEFUL_LSTM STEERABLE_NAFX SILERO_VAD)
    set(ANIRA_MODELS_WITH_${_model} ${ANIRA_EXAMPLES_WITH_EFFECTS})
endforeach()
foreach(_model RAVE_DJEMBE RAVE_FUNK_DRUM RAVE_MAGNETIC_RESONATOR_PIANO)
    set(ANIRA_MODELS_WITH_${_model} ${ANIRA_EXAMPLES_WITH_RAVE})
endforeach()
if(ANIRA_EXAMPLES_WITH_SPEECH)
    set(ANIRA_MODELS_WITH_MOONSHINE_STREAMING ON)
    set(ANIRA_MODELS_WITH_PARAKEET_TDT ON)
    set(ANIRA_MODELS_WITH_NEMOTRON_ASR_STREAMING ON)
    set(ANIRA_MODELS_WITH_NEMOTRON_DIARIZATION ON)
endif()
if(ANIRA_EXAMPLES_WITH_HANDS)
    set(ANIRA_MODELS_WITH_HANDTRACKING ON)
    set(ANIRA_MODELS_WITH_RAVE_DJEMBE ON)
    set(ANIRA_MODELS_WITH_RAVE_MAGNETIC_RESONATOR_PIANO ON)
endif()
# anira and its engines linked statically into every binary: a plugin carries no DLL or shared
# library to find at load time (Windows would look for one in the host's folder and System32, which
# has an older onnxruntime.dll of its own, never next to the plugin), and its symbols stay its own
# (only anira_* are global in a static anira; a DLL or the plugin's export list shows none of them).
# A static anira has no LibTorch (shared-only), nor ExecuTorch next to LiteRT (two XNNPACKs).
set(BUILD_SHARED_LIBS OFF)
# Core ML through the models' temporary engine (core::coreml_engine(), until anira has one), on
# macOS (mobile not yet: its weights are compiled in, the Core ML packages with them).
if(TANH_OPERATING_SYSTEM STREQUAL "macOS")
    set(ANIRA_MODELS_COREML_ENGINE ON)
endif()
add_subdirectory(models)

message(STATUS "anira-examples ${TANH_VERSION_FULL} on ${TANH_OPERATING_SYSTEM} (${TANH_BINARY_FORMAT})")

# JUCE, clap, clap-helpers, clap-wrapper (cmake/dependencies.cmake).
include(cmake/dependencies.cmake)
# anira_example(): an example header on every target (cmake/examples.cmake).
include(cmake/examples.cmake)

add_subdirectory(common)
if(ANIRA_EXAMPLES_WITH_STANDALONE)
    add_subdirectory(targets/standalone)
endif()
add_subdirectory(effects)
if(ANIRA_EXAMPLES_WITH_MINIMAL_INFERENCE AND ANIRA_EXAMPLES_WITH_EFFECTS)
    add_subdirectory(targets/minimal-inference)
endif()
