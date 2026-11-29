# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# OMR_TOOLS_IMPORTFILE for the iOS cross builds: the macOS build's hookgen, tracemerge and tracegen.
# OMR's own exported ImportTools.cmake declares directory-scoped imported targets, which OpenJ9's
# top-level CMakeLists can't see when OMR includes the file; these are GLOBAL.
# MB_HOST_TOOLS_DIR is passed with -D by build.sh.
foreach(tool IN ITEMS hookgen tracemerge tracegen)
	if(NOT TARGET ${tool})
		add_executable(${tool} IMPORTED GLOBAL)
		set_target_properties(${tool} PROPERTIES IMPORTED_LOCATION "${MB_HOST_TOOLS_DIR}/${tool}")
	endif()
endforeach()
