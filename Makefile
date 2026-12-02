SDK := $(shell xcrun --sdk iphoneos --show-sdk-path)
CLANG := $(shell xcrun --sdk iphoneos --find clang)
LIPO := $(shell xcrun --sdk iphoneos --find lipo)
VERSION := v3.2.8
TARGET := build/AntForestPort-$(VERSION).dylib
IOS14_TARGET := build/AntForestPort-$(VERSION)-iOS14.dylib
SOURCES := PortEntry.m antforest/AntForestManager.m antforest/StepSimulator.m \
           antforest/DebugTool/Tool.m antforest/DebugTool/UIView+Toast.m \
           $(wildcard antforest/Port/*.m) \
           $(wildcard antforest/Port/Rpc/*.m)
# Warnings that only ever fire from the vendored RVK/Ariver headers
# (`RVKJsBridge.h` redeclares `hash`, the protocol copies collide with the SDK's
# own WKNavigationDelegate/WKUIDelegate, and WKPreviewElementInfo is deprecated).
# They are not actionable here, and six lines of them per build was enough to
# push the real `error:` line out of the truncated CI log.
WARN := -Wno-duplicate-protocol -Wno-deprecated-declarations -Wno-incompatible-property-type

INCLUDES := -Iantforest -Iantforest/Port -Iantforest/Port/Rpc -Iantforest/Headers/PSDJsBridge -Iantforest/Headers/PSDJsBridge/Protocol -Iantforest/DebugTool
FRAMEWORKS := -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework WebKit

CFLAGS := -fobjc-arc $(INCLUDES) $(WARN)

# One object per source per slice, instead of handing all 51 sources to a single
# clang invocation.
#
# That single invocation is what made the CI build unusable: clang forks one job
# per core, so an 8-core / 8 GB runner had eight Objective-C translation units
# resident at once, one of them the 8.5k-line AntForestManager.m. The step then
# printed one `clang ...` line and sat there for two hours with no further
# output, and the log gave no way to tell which file it was chewing on.
# Per-file objects bound the memory to what -j allows, and every compile now
# prints its own line, so the log names the file in flight.
OBJDIR := build/obj

OBJ_15_ARM64   := $(patsubst %.m,$(OBJDIR)/ios15/arm64/%.o,$(SOURCES))
OBJ_15_ARM64E  := $(patsubst %.m,$(OBJDIR)/ios15/arm64e/%.o,$(SOURCES))
OBJ_14_ARM64   := $(patsubst %.m,$(OBJDIR)/ios14/arm64/%.o,$(SOURCES))
OBJ_14_ARM64E  := $(patsubst %.m,$(OBJDIR)/ios14/arm64e/%.o,$(SOURCES))

.PHONY: all clean test ios14

all: $(TARGET) $(IOS14_TARGET)

test:
	sh tests/check_water_gift_recheck.sh
	sh tests/check_reward_patrol_paths.sh
	sh tests/check_ocean_task_paths.sh
	sh tests/check_manor_automation_paths.sh
	sh tests/check_farm_task_paths.sh
	sh tests/check_auto_revive_paths.sh
	sh tests/check_port_modules.sh
	sh tests/check_rpc_catalog.sh
	python3 tools/coverage_report.py
	python3 tools/verify_generated.py
	python3 tools/verify_module_refs.py
	python3 tools/selftest_verify.py
	python3 tools/verify_doc_logs.py
	python3 tools/verify_makefile_sources.py
	python3 tools/verify_operation_names.py
	python3 tools/verify_module_config.py
	python3 tools/verify_settings_panel.py
	python3 tools/verify_imports.py
	python3 tools/verify_format_strings.py
	python3 tools/verify_doc_numbers.py
	python3 tools/verify_frameworks.py
	python3 tools/verify_signatures.py

$(OBJDIR)/ios15/arm64/%.o: %.m
	@mkdir -p $(dir $@)
	@printf '  CC  ios15/arm64   %s\n' '$<'
	@$(CLANG) -target arm64-apple-ios15.0 -isysroot $(SDK) $(CFLAGS) -c $< -o $@

$(OBJDIR)/ios15/arm64e/%.o: %.m
	@mkdir -p $(dir $@)
	@printf '  CC  ios15/arm64e  %s\n' '$<'
	@$(CLANG) -target arm64e-apple-ios15.0 -isysroot $(SDK) $(CFLAGS) -c $< -o $@

$(OBJDIR)/ios14/arm64/%.o: %.m
	@mkdir -p $(dir $@)
	@printf '  CC  ios14/arm64   %s\n' '$<'
	@$(CLANG) -target arm64-apple-ios14.0 -isysroot $(SDK) $(CFLAGS) -c $< -o $@

$(OBJDIR)/ios14/arm64e/%.o: %.m
	@mkdir -p $(dir $@)
	@printf '  CC  ios14/arm64e  %s\n' '$<'
	@$(CLANG) -target arm64e-apple-ios14.0 -isysroot $(SDK) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJ_15_ARM64) $(OBJ_15_ARM64E)
	@mkdir -p build
	@printf '  LD  %s <- arm64\n' '$@'
	@$(CLANG) -target arm64-apple-ios15.0 -isysroot $(SDK) -dynamiclib $(OBJ_15_ARM64) $(FRAMEWORKS) -o build/.arm64-ios15.dylib
	@printf '  LD  %s <- arm64e\n' '$@'
	@$(CLANG) -target arm64e-apple-ios15.0 -isysroot $(SDK) -dynamiclib $(OBJ_15_ARM64E) $(FRAMEWORKS) -o build/.arm64e-ios15.dylib
	@printf '  LIPO %s\n' '$@'
	@$(LIPO) -create build/.arm64-ios15.dylib build/.arm64e-ios15.dylib -output $@
	@rm -f build/.arm64-ios15.dylib build/.arm64e-ios15.dylib

$(IOS14_TARGET): $(OBJ_14_ARM64) $(OBJ_14_ARM64E)
	@mkdir -p build
	@printf '  LD  %s <- arm64\n' '$@'
	@$(CLANG) -target arm64-apple-ios14.0 -isysroot $(SDK) -dynamiclib $(OBJ_14_ARM64) $(FRAMEWORKS) -o build/.arm64-ios14.dylib
	@printf '  LD  %s <- arm64e\n' '$@'
	@$(CLANG) -target arm64e-apple-ios14.0 -isysroot $(SDK) -dynamiclib $(OBJ_14_ARM64E) $(FRAMEWORKS) -o build/.arm64e-ios14.dylib
	@printf '  LIPO %s\n' '$@'
	@$(LIPO) -create build/.arm64-ios14.dylib build/.arm64e-ios14.dylib -output $@
	@rm -f build/.arm64-ios14.dylib build/.arm64e-ios14.dylib

clean:
	rm -rf build
