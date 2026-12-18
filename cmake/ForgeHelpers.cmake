# Helper functions shipped with forgecpp. Available after find_package(forgecpp).
#
#   forge_add_app(<name>
#       SOURCES <files...>
#       [LIBS <targets...>]          extra libraries to link
#       [CONFIG <file.toml>]         installed as <sysconfdir>/<name>/<name>.toml
#                                    (and searched there at runtime)
#       [SERVICE <file.service>]     installed as a systemd unit (your own), or generated:
#       [SYSTEMD]                    generate <name>.service (any of the options below implies it)
#       [RESTART never|on-failure|always]   restart policy (default on-failure)
#       [MAX_RESTARTS <n>]           restarts allowed within RESTART_WINDOW, then the unit
#                                    fails and stays down (default 3; 0 = unlimited)
#       [RESTART_WINDOW <s>]         default 600
#       [RESTART_DELAY <s>]          default 2
#       [WATCHDOG <s>]               hung main loop -> killed and restarted (default 30; 0 = off)
#       [DESCRIPTION <text>] [AFTER <units...>]
#       [USER <user> | DYNAMIC_USER] run as that user (default root), or as a user systemd makes
#                                    for the unit's lifetime; both drop every capability unless:
#       [CAPABILITIES <CAP_...>]     e.g. CAP_NET_BIND_SERVICE for a port below 1024 without root
#       [NETWORK_ONLINE]             wait for network-online.target (routes up) instead of
#                                    network.target; for a program that connects out at start
#       [NO_HARDENING]               leave out NoNewPrivileges, PrivateTmp, ProtectSystem=full,
#                                    ProtectHome=read-only, ProtectKernelModules, ProtectClock,
#                                    RestrictNamespaces, RestrictAddressFamilies, ... (the
#                                    generated unit has them; devices, /sys and real-time stay open)
#       [TEMPLATE]                   also <name>@.service: several instances on one device,
#                                    <name>@<instance> reads <sysconfdir>/<name>/<instance>.toml,
#                                    runs with --instance <instance> and its own StateDirectory;
#                                    forge-hub lists each as <name>@<instance>
#       [WEB <dir>]                  embed <dir> as the app's web pages (see forge_add_web)
#       [PCH]                        precompile <forge/forge.hpp> for this target (also: -DFORGE_PCH=ON
#                                    for every app and test). Faster edit-compile cycles (pump:
#                                    17.8 -> 11.9 s after editing one file), slower clean builds of
#                                    small projects (42 -> 54 s): a developer setting, off by default
#       [NO_INSTALL])
#
#   forge_add_package(<app> ...)    a Debian package of the application, targets <app>-deb and
#                                    <app>-install (see the function below)
#
#   forge_add_web(<target>
#       DIR <dir>                    every file under <dir> is compiled into <target>
#       [PREFIX <url prefix>])       URL prefix, default "/" (web/index.html -> /index.html)
#
#   forge_add_test(<name>
#       SOURCES <files...>
#       [LIBS <targets...>])         doctest-based test registered with CTest
#
#   forge_add_proto(<target>
#       PROTOS <files...>            .proto or .proto.in files, relative to ROOT
#       [ROOT <dir>]                 import root of the files, default: current source dir
#       [IMPORT_DIRS <dirs...>]      extra import roots (forgecpp's own protos are always found)
#       [VARS <NAME=VALUE...>]       values for @NAME@ in .proto.in files (bounds, base numbers)
#       [PYTHON <dir>])              also generate Python modules (*_pb2.py) into <dir>
#     nanopb C structs with fixed bounds, compiled into <target>, plus
#     <stem>.forge.hpp (names for JSON, forge::pb::type_of<T>). Include
#     "<stem>.forge.hpp". The configured .proto files (the wire contract to give
#     to the other end) are in <build>/forge_proto/<target>/proto/.
#     Needs on the build machine: protoc and Python 3 with the protobuf module.
#
#   forge_install_python(DIRECTORY <dir> [NANOPB] [COMPONENT <c>])
#     Install the Python modules under <dir> (e.g. the PYTHON dir of
#     forge_add_proto: <dir>/radio/radio_pb2.py) into site-packages, next to
#     forgecpp's forge package, so clients simply `from radio import radio_pb2`.
#     The directory is FORGE_PYTHON_SITEDIR (relative to the install prefix);
#     by default the interpreter's own for this prefix, else lib/python3.X/site-packages.
#     Yocto: -DFORGE_PYTHON_SITEDIR=${PYTHON_SITEPACKAGES_DIR}.
#     nanopb_pb2.py (made in the same directory) is installed only with NANOPB:
#     forgecpp's own install has it, next to the forge package, and an
#     application leaves it out so that two packages never own the same file.

include_guard(GLOBAL)
include(GNUInstallDirs)

set(_FORGE_EMBED_SCRIPT "${CMAKE_CURRENT_LIST_DIR}/ForgeEmbed.cmake")

if(TARGET forgecpp::forgecpp)
    set(_FORGE_LIB forgecpp::forgecpp)
else()
    set(_FORGE_LIB forgecpp)
endif()

# Where forgecpp's files are: in the source tree (this file under cmake/), or
# in an install, where forgecppConfig.cmake sets FORGECPP_DATADIR and
# FORGECPP_LIBEXECDIR from its own location (any libdir and datadir). The
# ../../../share fallback is for a ForgeHelpers.cmake included on its own.
if(NOT DEFINED FORGECPP_DATADIR AND EXISTS "${CMAKE_CURRENT_LIST_DIR}/../../../share/forgecpp/forge-proto.py")
    get_filename_component(FORGECPP_DATADIR "${CMAKE_CURRENT_LIST_DIR}/../../../share/forgecpp" ABSOLUTE)
endif()
if(NOT DEFINED FORGECPP_LIBEXECDIR AND DEFINED FORGECPP_DATADIR)
    get_filename_component(FORGECPP_LIBEXECDIR "${FORGECPP_DATADIR}/../../libexec/forgecpp" ABSOLUTE)
endif()

# forge/*.proto
if(NOT DEFINED FORGECPP_PROTO_DIR)
    if(EXISTS "${CMAKE_CURRENT_LIST_DIR}/../proto/forge/messages.proto")
        get_filename_component(FORGECPP_PROTO_DIR "${CMAKE_CURRENT_LIST_DIR}/../proto" ABSOLUTE)
    elseif(DEFINED FORGECPP_DATADIR AND EXISTS "${FORGECPP_DATADIR}/proto/forge/messages.proto")
        set(FORGECPP_PROTO_DIR "${FORGECPP_DATADIR}/proto")
    endif()
endif()

# nanopb (runtime sources and generator) and forge-proto.py.
if(NOT DEFINED FORGECPP_NANOPB_DIR)
    foreach(dir "${CMAKE_CURRENT_LIST_DIR}/../third_party/nanopb" "${FORGECPP_DATADIR}/nanopb")
        if(EXISTS "${dir}/generator/nanopb_generator.py")
            get_filename_component(FORGECPP_NANOPB_DIR "${dir}" ABSOLUTE)
            break()
        endif()
    endforeach()
endif()
if(NOT DEFINED FORGECPP_PROTO_GEN)
    foreach(file "${CMAKE_CURRENT_LIST_DIR}/../tools/forge-proto.py" "${FORGECPP_DATADIR}/forge-proto.py")
        if(EXISTS "${file}")
            get_filename_component(FORGECPP_PROTO_GEN "${file}" ABSOLUTE)
            break()
        endif()
    endforeach()
endif()

# The protoc installed with forgecpp (native builds), unless one is given; in
# a Yocto SDK, the one of the SDK (OECORE_NATIVE_SYSROOT).
if(NOT FORGE_PROTOC AND NOT CMAKE_CROSSCOMPILING)
    foreach(candidate "${FORGECPP_LIBEXECDIR}/protoc" "${FORGECPP_DATADIR}/protoc")
        if(EXISTS "${candidate}")
            set(FORGE_PROTOC "${candidate}")
            break()
        endif()
    endforeach()
endif()
if(NOT FORGE_PROTOC AND DEFINED ENV{OECORE_NATIVE_SYSROOT} AND EXISTS "$ENV{OECORE_NATIVE_SYSROOT}/usr/bin/protoc")
    set(FORGE_PROTOC "$ENV{OECORE_NATIVE_SYSROOT}/usr/bin/protoc")
endif()
# protoc that runs on the build machine.
function(_forge_protoc out)
    if(FORGE_PROTOC)
        set(${out} "${FORGE_PROTOC}" PARENT_SCOPE)
    elseif(Protobuf_PROTOC_EXECUTABLE)
        set(${out} "${Protobuf_PROTOC_EXECUTABLE}" PARENT_SCOPE)
    elseif(TARGET protobuf::protoc AND NOT CMAKE_CROSSCOMPILING)
        set(${out} "$<TARGET_FILE:protobuf::protoc>" PARENT_SCOPE)
    else()
        find_program(_forge_protoc_found protoc)
        if(NOT _forge_protoc_found)
            message(FATAL_ERROR "protoc not found: set FORGE_PROTOC to the protoc of the build machine")
        endif()
        set(${out} "${_forge_protoc_found}" PARENT_SCOPE)
    endif()
endfunction()

function(forge_add_proto target)
    cmake_parse_arguments(ARG "" "ROOT;PYTHON" "PROTOS;IMPORT_DIRS;VARS" ${ARGN})
    if(NOT ARG_PROTOS)
        message(FATAL_ERROR "forge_add_proto(${target}): PROTOS is required")
    endif()
    if(NOT FORGECPP_NANOPB_DIR OR NOT FORGECPP_PROTO_GEN)
        message(FATAL_ERROR "forge_add_proto: nanopb or forge-proto.py not found")
    endif()
    if(NOT ARG_ROOT)
        set(ARG_ROOT "${CMAKE_CURRENT_SOURCE_DIR}")
    endif()
    get_filename_component(root "${ARG_ROOT}" ABSOLUTE)
    _forge_protoc(protoc)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)

    # @NAME@ in .proto.in files.
    foreach(var ${ARG_VARS})
        if(NOT var MATCHES "^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
            message(FATAL_ERROR "forge_add_proto(${target}): VARS entry '${var}' is not NAME=VALUE")
        endif()
        set(${CMAKE_MATCH_1} "${CMAKE_MATCH_2}")
    endforeach()

    # Every file goes to <out>/proto (configured or copied): one import root.
    set(out "${CMAKE_CURRENT_BINARY_DIR}/forge_proto/${target}")
    set(protos)
    set(configured)
    set(outputs)
    set(sources)
    foreach(proto ${ARG_PROTOS})
        string(REGEX REPLACE "\\.in$" "" rel "${proto}")
        if(proto MATCHES "\\.in$")
            configure_file("${root}/${proto}" "${out}/proto/${rel}" @ONLY)
        else()
            configure_file("${root}/${proto}" "${out}/proto/${rel}" COPYONLY)
        endif()
        string(REGEX REPLACE "\\.proto$" "" stem "${rel}")
        list(APPEND protos "${rel}")
        list(APPEND configured "${out}/proto/${rel}")
        list(APPEND outputs "${out}/${stem}.pb.c" "${out}/${stem}.pb.h" "${out}/${stem}.forge.hpp")
        list(APPEND sources "${out}/${stem}.pb.c")
    endforeach()

    set(includes -I "${out}/proto")
    foreach(dir ${ARG_IMPORT_DIRS} ${FORGECPP_PROTO_DIR})
        list(APPEND includes -I "${dir}")
    endforeach()
    add_custom_command(
        OUTPUT ${outputs}
        COMMAND Python3::Interpreter "${FORGECPP_PROTO_GEN}" --protoc ${protoc} --nanopb "${FORGECPP_NANOPB_DIR}"
                --out "${out}" ${includes} ${protos}
        DEPENDS ${configured} "${FORGECPP_PROTO_GEN}"
        COMMENT "forge-proto ${target}"
        VERBATIM)

    if(ARG_PYTHON)
        file(MAKE_DIRECTORY "${ARG_PYTHON}")
        set(py_outputs "${ARG_PYTHON}/nanopb_pb2.py")
        foreach(rel ${protos})
            string(REGEX REPLACE "\\.proto$" "_pb2.py" py "${rel}")
            list(APPEND py_outputs "${ARG_PYTHON}/${py}")
        endforeach()
        add_custom_command(
            OUTPUT ${py_outputs}
            COMMAND ${protoc} --python_out=${ARG_PYTHON} -I "${FORGECPP_NANOPB_DIR}/generator/proto" nanopb.proto
            COMMAND ${protoc} --python_out=${ARG_PYTHON} -I "${FORGECPP_NANOPB_DIR}/generator/proto" ${includes} ${protos}
            DEPENDS ${configured}
            COMMENT "protoc --python_out ${target}"
            VERBATIM)
        list(APPEND sources ${py_outputs})
    endif()

    target_sources(${target} PRIVATE ${sources})
    target_include_directories(${target} PUBLIC $<BUILD_INTERFACE:${out}>)
    set_target_properties(${target} PROPERTIES FORGE_PROTO_DIR "${out}/proto")
    # Generated code triggers warnings we cannot fix.
    set_source_files_properties(${sources} PROPERTIES COMPILE_OPTIONS "-w")
    # A project with only CXX enabled compiles the .pb.c files as C++ (nanopb supports it).
    get_property(languages GLOBAL PROPERTY ENABLED_LANGUAGES)
    if(NOT "C" IN_LIST languages)
        list(FILTER sources INCLUDE REGEX "\\.pb\\.c$")
        set_source_files_properties(${sources} PROPERTIES LANGUAGE CXX)
    endif()
endfunction()

# Where Python modules go, relative to CMAKE_INSTALL_PREFIX (see forge_install_python).
function(_forge_python_sitedir out)
    if(DEFINED FORGE_PYTHON_SITEDIR AND NOT FORGE_PYTHON_SITEDIR STREQUAL "")
        set(${out} "${FORGE_PYTHON_SITEDIR}" PARENT_SCOPE)
        return()
    endif()
    set(dir "lib/python3/site-packages")
    if(CMAKE_CROSSCOMPILING AND CMAKE_SYSROOT)
        # The target's Python, from its sysroot (a Yocto SDK: lib/python3.12).
        file(GLOB _py_dirs LIST_DIRECTORIES true "${CMAKE_SYSROOT}/usr/lib/python3.*" "${CMAKE_SYSROOT}/usr/lib64/python3.*")
        list(FILTER _py_dirs EXCLUDE REGEX "python3\\.[0-9]+/.*|python3$")
        if(_py_dirs)
            list(GET _py_dirs 0 _py_dir)
            get_filename_component(_py_name "${_py_dir}" NAME)
            get_filename_component(_py_lib "${_py_dir}" DIRECTORY)
            get_filename_component(_py_lib "${_py_lib}" NAME)
            set(dir "${_py_lib}/${_py_name}/site-packages")
        endif()
    endif()
    find_package(Python3 QUIET COMPONENTS Interpreter)
    if(CMAKE_INSTALL_PREFIX STREQUAL "/usr" AND EXISTS "/usr/lib/python3/dist-packages" AND NOT CMAKE_CROSSCOMPILING)
        # A Debian or Ubuntu system prefix (a package, forge_add_package): the distribution's module directory.
        set(dir "lib/python3/dist-packages")
    elseif(Python3_Interpreter_FOUND AND NOT CMAKE_CROSSCOMPILING)
        # The interpreter's own directory when it is under the prefix (Debian:
        # /usr/local/lib/python3.X/dist-packages), else lib/python3.X/site-packages.
        execute_process(
            COMMAND "${Python3_EXECUTABLE}" -c
                "import sys,sysconfig,os;p=sysconfig.get_path('purelib');b=sys.argv[1];print(os.path.relpath(p,b) if p.startswith(b.rstrip('/')+'/') else 'lib/python%d.%d/site-packages'%sys.version_info[:2])"
                "${CMAKE_INSTALL_PREFIX}"
            OUTPUT_VARIABLE dir OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE rc)
        if(NOT rc EQUAL 0 OR dir STREQUAL "")
            set(dir "lib/python3/site-packages")
        endif()
    endif()
    set(FORGE_PYTHON_SITEDIR "${dir}" CACHE STRING "Python modules, relative to the install prefix")
    set(${out} "${dir}" PARENT_SCOPE)
endfunction()

function(forge_install_python)
    cmake_parse_arguments(ARG "NANOPB" "DIRECTORY;COMPONENT" "" ${ARGN})
    if(NOT ARG_DIRECTORY)
        message(FATAL_ERROR "forge_install_python: DIRECTORY is required")
    endif()
    _forge_python_sitedir(site)
    set(skip)
    if(NOT ARG_NANOPB)
        set(skip PATTERN "nanopb_pb2.py" EXCLUDE)
    endif()
    set(comp)
    if(ARG_COMPONENT)
        set(comp COMPONENT ${ARG_COMPONENT})
    endif()
    install(DIRECTORY "${ARG_DIRECTORY}/" DESTINATION "${site}" ${comp}
            FILES_MATCHING PATTERN "*.py" PATTERN "__pycache__" EXCLUDE ${skip})
endfunction()

# Precompiled <forge/forge.hpp>: parsed once per target instead of in every
# source file. FORGE_PCH=ON turns it on for every forge_add_app / forge_add_test.
option(FORGE_PCH "Precompile <forge/forge.hpp> for forge_add_app / forge_add_test targets" OFF)
function(_forge_pch target)
    if((FORGE_PCH OR ARGN) AND NOT CMAKE_VERSION VERSION_LESS 3.16)
        target_precompile_headers(${target} PRIVATE <forge/forge.hpp>)
    endif()
endfunction()

function(forge_add_app name)
    cmake_parse_arguments(ARG "NO_INSTALL;SYSTEMD;TEMPLATE;PCH;NO_HARDENING;DYNAMIC_USER;NETWORK_ONLINE"
        "CONFIG;SERVICE;WEB;RESTART;MAX_RESTARTS;RESTART_WINDOW;RESTART_DELAY;WATCHDOG;DESCRIPTION;USER"
        "SOURCES;LIBS;AFTER;CAPABILITIES" ${ARGN})
    if(NOT ARG_SOURCES)
        message(FATAL_ERROR "forge_add_app(${name}): SOURCES is required")
    endif()

    add_executable(${name} ${ARG_SOURCES})
    target_link_libraries(${name} PRIVATE ${_FORGE_LIB} ${ARG_LIBS})
    target_compile_features(${name} PRIVATE cxx_std_20)
    # An RPATH to the libraries it was linked with: for a host install under
    # /usr/local or /opt; not in a cross build (the image's loader finds them;
    # bitbake would strip it anyway). FORGE_INSTALL_RPATH overrides.
    if(NOT DEFINED FORGE_INSTALL_RPATH)
        if(CMAKE_CROSSCOMPILING)
            set(FORGE_INSTALL_RPATH OFF)
        else()
            set(FORGE_INSTALL_RPATH ON)
        endif()
    endif()
    if(FORGE_INSTALL_RPATH)
        set_target_properties(${name} PROPERTIES INSTALL_RPATH_USE_LINK_PATH ON)
    endif()
    _forge_pch(${name} ${ARG_PCH})
    target_compile_definitions(${name} PRIVATE
        FORGE_APP_INSTALLED_CONFIG="${CMAKE_INSTALL_FULL_SYSCONFDIR}/${name}/${name}.toml")
    if(ARG_WEB)
        forge_add_web(${name} DIR "${ARG_WEB}")
    endif()

    # Generated systemd unit: the restart policy lives in systemd.
    foreach(opt RESTART MAX_RESTARTS RESTART_WINDOW RESTART_DELAY WATCHDOG)
        if(DEFINED ARG_${opt})
            set(ARG_SYSTEMD ON)
        endif()
    endforeach()
    if(ARG_SYSTEMD AND NOT ARG_SERVICE)
        set(_flags)
        foreach(flag NO_HARDENING DYNAMIC_USER NETWORK_ONLINE)
            if(ARG_${flag})
                list(APPEND _flags ${flag})
            endif()
        endforeach()
        forge_generate_unit(${name} "${CMAKE_CURRENT_BINARY_DIR}/${name}.service"
            RESTART "${ARG_RESTART}" MAX_RESTARTS "${ARG_MAX_RESTARTS}" RESTART_WINDOW "${ARG_RESTART_WINDOW}"
            RESTART_DELAY "${ARG_RESTART_DELAY}" WATCHDOG "${ARG_WATCHDOG}" DESCRIPTION "${ARG_DESCRIPTION}"
            USER "${ARG_USER}" AFTER ${ARG_AFTER} CAPABILITIES ${ARG_CAPABILITIES} ${_flags})
        set(ARG_SERVICE "${CMAKE_CURRENT_BINARY_DIR}/${name}.service")
        if(ARG_TEMPLATE)
            forge_generate_unit(${name} "${CMAKE_CURRENT_BINARY_DIR}/${name}@.service" INSTANCE
                RESTART "${ARG_RESTART}" MAX_RESTARTS "${ARG_MAX_RESTARTS}" RESTART_WINDOW "${ARG_RESTART_WINDOW}"
                RESTART_DELAY "${ARG_RESTART_DELAY}" WATCHDOG "${ARG_WATCHDOG}" DESCRIPTION "${ARG_DESCRIPTION}"
                USER "${ARG_USER}" AFTER ${ARG_AFTER} CAPABILITIES ${ARG_CAPABILITIES} ${_flags})
            list(APPEND ARG_SERVICE "${CMAKE_CURRENT_BINARY_DIR}/${name}@.service")
        endif()
    endif()

    if(ARG_NO_INSTALL)
        return()
    endif()

    # Every file of the application is in the install component <name>, the
    # contents of its package (forge_add_package).
    install(TARGETS ${name} RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR} COMPONENT ${name})
    set(_units "")
    if(ARG_CONFIG)
        install(FILES ${ARG_CONFIG}
                DESTINATION ${CMAKE_INSTALL_FULL_SYSCONFDIR}/${name}
                RENAME ${name}.toml
                COMPONENT ${name})
        set_property(TARGET ${name} PROPERTY FORGE_CONFFILES "${CMAKE_INSTALL_FULL_SYSCONFDIR}/${name}/${name}.toml")
    endif()
    if(ARG_SERVICE)
        if(NOT DEFINED FORGE_SYSTEMD_UNIT_DIR)
            # systemd searches <prefix>/lib/systemd/system (also on lib64 systems).
            set(FORGE_SYSTEMD_UNIT_DIR "lib/systemd/system")
        endif()
        install(FILES ${ARG_SERVICE} DESTINATION ${FORGE_SYSTEMD_UNIT_DIR} COMPONENT ${name})
        foreach(_s IN LISTS ARG_SERVICE)
            get_filename_component(_u "${_s}" NAME)
            if(NOT _u MATCHES "@\\.service$")
                list(APPEND _units "${_u}")
            endif()
        endforeach()
    endif()
    set_property(TARGET ${name} PROPERTY FORGE_UNITS "${_units}")
    set_property(TARGET ${name} PROPERTY FORGE_USER "${ARG_USER}")
endfunction()

# forge_add_package(<app>
#     [VERSION <v>]               default: the project's version
#     [DESCRIPTION <text>]        default: the DESCRIPTION of forge_add_app
#     [MAINTAINER <text>] [HOMEPAGE <url>]
#     [DEPENDS <debian deps...>]  more than the shared libraries (dpkg-shlibdeps finds those)
#     [COMPONENTS <names...>]     more install components in the package (install(... COMPONENT <app>)
#                                 puts a file in it without this)
#     [CONFFILES <paths...>]      more configuration files dpkg keeps on upgrade (the app's TOML is one)
#     [ENABLE]                    enable and start the systemd unit at install (default: installed only)
#     [NO_BUNDLE])                depend on an installed forgecpp instead of carrying its libraries
# A Debian package of a forge_add_app application: target <app>-deb writes
# <build>/packages/<app>_<version>_<arch>.deb, target <app>-install writes it and
# installs it with `sudo apt-get install` (one command: cmake --build build --target <app>-install).
# Configure with -DCMAKE_INSTALL_PREFIX=/usr (then the TOML goes to /etc/<app>/).
# The package holds the binary, its TOML, its systemd unit and, unless NO_BUNDLE, the
# shared libraries of forgecpp's own directory (libforgecpp, its libzmq, ...) in
# <libdir>/<app>, found through the binary's RPATH; everything else comes from the
# distribution. Installing it reloads systemd and makes the unit's USER; removing it
# stops and disables the unit. Needs dpkg-deb and dpkg-shlibdeps (dpkg-dev).
function(forge_add_package name)
    cmake_parse_arguments(ARG "ENABLE;NO_BUNDLE" "VERSION;DESCRIPTION;MAINTAINER;HOMEPAGE"
        "DEPENDS;COMPONENTS;CONFFILES" ${ARGN})
    if(NOT TARGET ${name})
        message(FATAL_ERROR "forge_add_package(${name}): no target ${name} (forge_add_app first)")
    endif()
    if(NOT CMAKE_INSTALL_PREFIX STREQUAL "/usr")
        message(STATUS "forge_add_package(${name}): CMAKE_INSTALL_PREFIX is ${CMAKE_INSTALL_PREFIX}; "
                       "a Debian package normally installs under /usr (-DCMAKE_INSTALL_PREFIX=/usr)")
    endif()
    if(NOT ARG_VERSION)
        set(ARG_VERSION "${PROJECT_VERSION}")
    endif()
    if(NOT ARG_VERSION)
        set(ARG_VERSION "0.0.0")
    endif()
    if(NOT ARG_DESCRIPTION)
        set(ARG_DESCRIPTION "${name}, a forgecpp application")
    endif()
    if(NOT ARG_MAINTAINER)
        set(ARG_MAINTAINER "${name} maintainers")
    endif()
    get_target_property(_units ${name} FORGE_UNITS)
    get_target_property(_user ${name} FORGE_USER)
    get_target_property(_conf ${name} FORGE_CONFFILES)
    foreach(v _units _user _conf)
        if(NOT ${v})
            set(${v} "")
        endif()
    endforeach()
    list(APPEND _conf ${ARG_CONFFILES})

    # The libraries of forgecpp's own directory travel with the binary.
    if(NOT ARG_NO_BUNDLE AND TARGET forgecpp::forgecpp)
        set(_pkglib "${CMAKE_INSTALL_LIBDIR}/${name}")
        file(RELATIVE_PATH _rel "/${CMAKE_INSTALL_BINDIR}" "/${_pkglib}")
        set_target_properties(${name} PROPERTIES INSTALL_RPATH "$ORIGIN/${_rel}" INSTALL_RPATH_USE_LINK_PATH OFF)
        install(CODE "
            file(GET_RUNTIME_DEPENDENCIES
                EXECUTABLES \"$<TARGET_FILE:${name}>\"
                RESOLVED_DEPENDENCIES_VAR _deps
                UNRESOLVED_DEPENDENCIES_VAR _unresolved
                DIRECTORIES \"$<TARGET_FILE_DIR:forgecpp::forgecpp>\"
                POST_INCLUDE_REGEXES \"^$<TARGET_FILE_DIR:forgecpp::forgecpp>/\"
                POST_EXCLUDE_REGEXES \".*\")
            foreach(_d IN LISTS _deps)
                file(INSTALL \"\${_d}\" DESTINATION \"\${CMAKE_INSTALL_PREFIX}/${_pkglib}\" FOLLOW_SYMLINK_CHAIN)
            endforeach()"
            COMPONENT ${name})
    endif()

    set(_dir "${CMAKE_BINARY_DIR}/forge_package/${name}")
    file(MAKE_DIRECTORY "${_dir}/control")
    # Maintainer scripts (Debian Policy 6): systemd only where it runs (not in a chroot or container build).
    string(REPLACE ";" " " _unit_list "${_units}")
    set(_systemd "command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]")
    set(_postinst "#!/bin/sh\nset -e\nif [ \"$1\" = configure ]; then\n")
    if(_user)
        string(APPEND _postinst "    if ! getent passwd ${_user} >/dev/null; then\n"
            "        adduser --system --group --no-create-home --home /nonexistent ${_user} >/dev/null 2>&1 || "
            "useradd --system --user-group --no-create-home --shell /usr/sbin/nologin ${_user}\n    fi\n")
    endif()
    if(_units)
        string(APPEND _postinst "    if ${_systemd}; then\n        systemctl daemon-reload\n")
        if(ARG_ENABLE)
            string(APPEND _postinst "        systemctl enable --now ${_unit_list}\n")
        else()
            string(APPEND _postinst "        systemctl try-restart ${_unit_list}\n")
        endif()
        string(APPEND _postinst "    fi\n")
    endif()
    string(APPEND _postinst "fi\nexit 0\n")
    set(_prerm "#!/bin/sh\nset -e\n")
    set(_postrm "#!/bin/sh\nset -e\n")
    if(_units)
        string(APPEND _prerm "if [ \"$1\" = remove ] && ${_systemd}; then\n"
            "    systemctl disable --now ${_unit_list} || true\nfi\n")
        string(APPEND _postrm "if ${_systemd}; then\n    systemctl daemon-reload || true\nfi\n")
    endif()
    string(APPEND _prerm "exit 0\n")
    string(APPEND _postrm "exit 0\n")
    set(_conffiles "")
    foreach(c IN LISTS _conf)
        string(APPEND _conffiles "${c}\n")
    endforeach()
    foreach(f postinst prerm postrm conffiles)
        file(WRITE "${_dir}/control/${f}" "${_${f}}")
        file(CHMOD "${_dir}/control/${f}" PERMISSIONS OWNER_READ OWNER_WRITE OWNER_EXECUTE GROUP_READ
             GROUP_EXECUTE WORLD_READ WORLD_EXECUTE)
    endforeach()
    set(_extra "${_dir}/control/postinst;${_dir}/control/prerm;${_dir}/control/postrm")
    if(_conffiles)
        list(APPEND _extra "${_dir}/control/conffiles")
    endif()

    set(_projects "${CMAKE_BINARY_DIR};${PROJECT_NAME};${name};/")
    foreach(c IN LISTS ARG_COMPONENTS)
        list(APPEND _projects "${CMAKE_BINARY_DIR};${PROJECT_NAME};${c};/")
    endforeach()
    list(JOIN ARG_DEPENDS ", " _depends)
    set(_cfg "${_dir}/CPackConfig.cmake")
    file(GENERATE OUTPUT "${_cfg}" CONTENT "
set(CPACK_GENERATOR DEB)
set(CPACK_PACKAGE_NAME \"${name}\")
set(CPACK_PACKAGE_VERSION \"${ARG_VERSION}\")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY \"${ARG_DESCRIPTION}\")
set(CPACK_PACKAGE_DESCRIPTION \"${ARG_DESCRIPTION}\")
set(CPACK_PACKAGE_CONTACT \"${ARG_MAINTAINER}\")
set(CPACK_INSTALL_CMAKE_PROJECTS \"${_projects}\")
set(CPACK_CMAKE_GENERATOR \"${CMAKE_GENERATOR}\")
set(CPACK_SET_DESTDIR ON)
set(CPACK_INSTALL_PREFIX \"${CMAKE_INSTALL_PREFIX}\")
set(CPACK_PACKAGE_DIRECTORY \"${CMAKE_BINARY_DIR}/packages\")
set(CPACK_OUTPUT_CONFIG_FILE \"${_cfg}\")
set(CPACK_PACKAGE_FILE_NAME \"${name}-${ARG_VERSION}\")
set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
set(CPACK_DEBIAN_PACKAGE_SECTION net)
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS_PRIVATE_DIRS \"${CMAKE_INSTALL_PREFIX}/${CMAKE_INSTALL_LIBDIR}/${name}\")
set(CPACK_DEBIAN_PACKAGE_DEPENDS \"${_depends}\")
set(CPACK_DEBIAN_PACKAGE_HOMEPAGE \"${ARG_HOMEPAGE}\")
set(CPACK_DEBIAN_PACKAGE_CONTROL_EXTRA \"${_extra}\")
set(CPACK_DEBIAN_PACKAGE_CONTROL_STRICT_PERMISSION ON)
set(CPACK_STRIP_FILES ON)
set(CPACK_THREADS 0)
")
    add_custom_target(${name}-deb
        COMMAND "${CMAKE_CPACK_COMMAND}" --config "${_cfg}"
        DEPENDS ${name}
        COMMENT "Debian package of ${name} in ${CMAKE_BINARY_DIR}/packages"
        VERBATIM)
    add_custom_target(${name}-install
        COMMAND sh -c "sudo apt-get install -y --reinstall \"$(ls -t ${CMAKE_BINARY_DIR}/packages/${name}_*.deb | head -n 1)\""
        DEPENDS ${name}-deb
        USES_TERMINAL
        VERBATIM)
endfunction()

function(forge_add_test name)
    cmake_parse_arguments(ARG "" "" "SOURCES;LIBS" ${ARGN})
    if(TARGET forgecpp::testing)
        set(_testing forgecpp::testing)
    elseif(TARGET forgecpp_testing)
        set(_testing forgecpp_testing)
    else()
        message(FATAL_ERROR "forge_add_test(${name}): forgecpp was built without doctest")
    endif()

    add_executable(${name} ${ARG_SOURCES})
    target_link_libraries(${name} PRIVATE ${_testing} ${ARG_LIBS})
    target_compile_features(${name} PRIVATE cxx_std_20)
    _forge_pch(${name})
    add_test(NAME ${name} COMMAND ${name})
endfunction()

# Embed every file under DIR into <target>; served by the forgecpp HTTP server
# from memory. Edit the files and rebuild; or point [web].root at the directory
# to serve it from disk while developing (no rebuild needed).
function(forge_add_web target)
    cmake_parse_arguments(ARG "" "DIR;PREFIX;SYMBOL" "" ${ARGN})
    if(NOT ARG_DIR)
        message(FATAL_ERROR "forge_add_web(${target}): DIR is required")
    endif()
    if(NOT DEFINED ARG_PREFIX)
        set(ARG_PREFIX "/")
    endif()
    if(NOT ARG_PREFIX MATCHES "/$")
        string(APPEND ARG_PREFIX "/")
    endif()
    if(NOT ARG_SYMBOL)
        string(MAKE_C_IDENTIFIER "${target}_web_assets" ARG_SYMBOL)
        set(_register ON)
    else()
        set(_register OFF)  # explicit symbol: the caller registers the table itself
    endif()

    get_filename_component(_dir "${ARG_DIR}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    if(NOT IS_DIRECTORY "${_dir}")
        message(FATAL_ERROR "forge_add_web(${target}): ${_dir} is not a directory")
    endif()
    file(GLOB_RECURSE _files LIST_DIRECTORIES false CONFIGURE_DEPENDS "${_dir}/*")
    list(SORT _files)

    set(_manifest "")
    foreach(_f IN LISTS _files)
        file(RELATIVE_PATH _rel "${_dir}" "${_f}")
        string(APPEND _manifest "${_f}|${ARG_PREFIX}${_rel}\n")
    endforeach()

    set(_out "${CMAKE_CURRENT_BINARY_DIR}/forge_web/${ARG_SYMBOL}")
    file(MAKE_DIRECTORY "${_out}")
    file(WRITE "${_out}/manifest.txt.in" "${_manifest}")
    configure_file("${_out}/manifest.txt.in" "${_out}/manifest.txt" COPYONLY)  # only touch on change

    add_custom_command(
        OUTPUT "${_out}/${ARG_SYMBOL}.cpp"
        COMMAND "${CMAKE_COMMAND}"
                "-DMANIFEST=${_out}/manifest.txt"
                "-DOUTPUT=${_out}/${ARG_SYMBOL}.cpp"
                "-DSYMBOL=${ARG_SYMBOL}"
                "-DREGISTER=${_register}"
                -P "${_FORGE_EMBED_SCRIPT}"
        DEPENDS ${_files} "${_out}/manifest.txt" "${_FORGE_EMBED_SCRIPT}"
        COMMENT "Embedding web assets from ${ARG_DIR} into ${target}"
        VERBATIM)
    target_sources(${target} PRIVATE "${_out}/${ARG_SYMBOL}.cpp")
endfunction()

# forge_generate_unit(<name> <output> [RESTART ..] [MAX_RESTARTS ..] [RESTART_WINDOW ..]
#                     [RESTART_DELAY ..] [WATCHDOG ..] [DESCRIPTION ..] [USER ..] [AFTER ..] [NO_HARDENING])
# Writes a systemd unit for the application <name> (see forge_add_app).
set(_FORGE_HELPERS_DIR "${CMAKE_CURRENT_LIST_DIR}")
function(forge_generate_unit name output)
    cmake_parse_arguments(ARG "INSTANCE;NO_HARDENING;DYNAMIC_USER;NETWORK_ONLINE"
                          "RESTART;MAX_RESTARTS;RESTART_WINDOW;RESTART_DELAY;WATCHDOG;DESCRIPTION;USER"
                          "AFTER;CAPABILITIES" ${ARGN})
    foreach(pair "RESTART;on-failure" "MAX_RESTARTS;3" "RESTART_WINDOW;600" "RESTART_DELAY;2" "WATCHDOG;30")
        list(GET pair 0 key)
        list(GET pair 1 def)
        if("${ARG_${key}}" STREQUAL "")
            set(ARG_${key} "${def}")
        endif()
    endforeach()
    if(ARG_RESTART STREQUAL "never")
        set(ARG_RESTART "no")
    endif()
    if(NOT ARG_RESTART MATCHES "^(no|on-failure|always|on-abnormal|on-watchdog|on-abort|on-success)$")
        message(FATAL_ERROR "forge_add_app(${name}): RESTART must be never, on-failure or always (not ${ARG_RESTART})")
    endif()
    set(FORGE_UNIT_NAME "${name}")
    set(FORGE_UNIT_DESCRIPTION "${ARG_DESCRIPTION}")
    if(NOT FORGE_UNIT_DESCRIPTION)
        set(FORGE_UNIT_DESCRIPTION "${name} (forgecpp)")
    endif()
    # network.target: the interfaces are configured (enough to bind a port).
    # NETWORK_ONLINE waits for routes and addresses too (a program that
    # connects out at start); it delays boot, so it is asked for.
    set(FORGE_UNIT_AFTER "network.target")
    set(FORGE_UNIT_WANTS "")
    if(ARG_NETWORK_ONLINE)
        set(FORGE_UNIT_AFTER "network-online.target")
        set(FORGE_UNIT_WANTS "Wants=network-online.target\n")
    endif()
    foreach(u IN LISTS ARG_AFTER)
        string(APPEND FORGE_UNIT_AFTER " ${u}")
    endforeach()
    if(ARG_MAX_RESTARTS EQUAL 0)
        set(FORGE_UNIT_START_LIMIT_INTERVAL 0)  # no limit
        set(FORGE_UNIT_START_LIMIT_BURST 5)
    else()
        set(FORGE_UNIT_START_LIMIT_INTERVAL "${ARG_RESTART_WINDOW}")
        math(EXPR FORGE_UNIT_START_LIMIT_BURST "${ARG_MAX_RESTARTS} + 1")  # the first start counts too
    endif()
    set(FORGE_UNIT_RESTART "${ARG_RESTART}")
    set(FORGE_UNIT_RESTART_DELAY "${ARG_RESTART_DELAY}")
    set(FORGE_UNIT_WATCHDOG "${ARG_WATCHDOG}")
    set(FORGE_UNIT_EXEC "${CMAKE_INSTALL_FULL_BINDIR}/${name} --config ${CMAKE_INSTALL_FULL_SYSCONFDIR}/${name}/${name}.toml")
    set(FORGE_UNIT_STATE_DIR "${name}")
    if(ARG_INSTANCE)
        # Template unit <name>@.service: <name>@<instance> reads <sysconfdir>/<name>/<instance>.toml.
        set(FORGE_UNIT_NAME "${name}@")
        set(FORGE_UNIT_DESCRIPTION "${FORGE_UNIT_DESCRIPTION} (%i)")
        set(FORGE_UNIT_EXEC "${CMAKE_INSTALL_FULL_BINDIR}/${name} --config ${CMAKE_INSTALL_FULL_SYSCONFDIR}/${name}/%i.toml --instance %i")
        set(FORGE_UNIT_STATE_DIR "${name}/%i")
    endif()
    set(FORGE_UNIT_EXTRA "")
    if(ARG_USER AND ARG_DYNAMIC_USER)
        message(FATAL_ERROR "forge_add_app(${name}): USER and DYNAMIC_USER exclude each other")
    endif()
    if(ARG_USER)
        set(FORGE_UNIT_EXTRA "User=${ARG_USER}\n")
    elseif(ARG_DYNAMIC_USER)
        # A user that exists only while the unit runs; StateDirectory stays its own.
        set(FORGE_UNIT_EXTRA "DynamicUser=yes\n")
    endif()
    if(ARG_CAPABILITIES)
        # e.g. CAPABILITIES CAP_NET_BIND_SERVICE for port 80 without root.
        string(REPLACE ";" " " _caps "${ARG_CAPABILITIES}")
        string(APPEND FORGE_UNIT_EXTRA "AmbientCapabilities=${_caps}\nCapabilityBoundingSet=${_caps}\n")
    elseif(ARG_USER OR ARG_DYNAMIC_USER)
        string(APPEND FORGE_UNIT_EXTRA "CapabilityBoundingSet=\n")  # a plain user: no capability at all
    endif()
    if(NOT ARG_NO_HARDENING)
        # What a daemon never needs. Left out on purpose: PrivateDevices (UARTs,
        # IIO, GPIO), ProtectKernelTunables (libiio writes /sys), RestrictRealtime
        # (real-time threads), MemoryDenyWriteExecute (JIT in some libraries),
        # PrivateNetwork (the links). AF_NETLINK: libiio and systemd notify;
        # AF_CAN: the CAN bus ([can], forge::can).
        string(APPEND FORGE_UNIT_EXTRA
            "# Hardening (forge_add_app NO_HARDENING leaves it out)\n"
            "NoNewPrivileges=yes\n"
            "PrivateTmp=yes\n"
            "ProtectSystem=full\n"
            "ProtectHome=read-only\n"
            "ProtectControlGroups=yes\n"
            "ProtectKernelModules=yes\n"
            "ProtectKernelLogs=yes\n"
            "ProtectClock=yes\n"
            "ProtectHostname=yes\n"
            "ProtectProc=invisible\n"
            "RestrictNamespaces=yes\n"
            "RestrictSUIDSGID=yes\n"
            "RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK AF_CAN\n"
            "SystemCallArchitectures=native\n"
            "LockPersonality=yes\n")
    endif()
    configure_file("${_FORGE_HELPERS_DIR}/forge-app.service.in" "${output}" @ONLY)
endfunction()
