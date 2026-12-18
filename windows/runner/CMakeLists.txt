cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Cible de l'application. Pour changer son nom, modifier BINARY_NAME dans le
# CMakeLists.txt racine, jamais ici, sinon `flutter run` ne fonctionnera plus.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})

# Version de l'application exposée au code natif.
target_compile_definitions(${BINARY_NAME} PRIVATE
  "FLUTTER_VERSION=\"${FLUTTER_VERSION}\""
  "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}"
  "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}"
  "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}"
  "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}"
)

# Désactive les macros min/max de Windows.h qui entrent en conflit avec la STL.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Dépendances : Flutter, wrapper, et DWM (barre de titre personnalisée / window_manager).
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Garantit que l'outil d'assemblage Flutter s'exécute avant le runner.
add_dependencies(${BINARY_NAME} flutter_assemble)
