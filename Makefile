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

$(TARGET): $(SOURCES)
	@mkdir -p build
	$(CLANG) -target arm64-apple-ios15.0 -isysroot $(SDK) -fobjc-arc -dynamiclib $(SOURCES) $(INCLUDES) -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework WebKit $(WARN) -o build/AntForestPort-arm64-ios15.dylib
	$(CLANG) -target arm64e-apple-ios15.0 -isysroot $(SDK) -fobjc-arc -dynamiclib $(SOURCES) $(INCLUDES) -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework WebKit $(WARN) -o build/AntForestPort-arm64e-ios15.dylib
	$(LIPO) -create build/AntForestPort-arm64-ios15.dylib build/AntForestPort-arm64e-ios15.dylib -output $@
	rm -f build/AntForestPort-arm64-ios15.dylib build/AntForestPort-arm64e-ios15.dylib

$(IOS14_TARGET): $(SOURCES)
	@mkdir -p build
	$(CLANG) -target arm64-apple-ios14.0 -isysroot $(SDK) -fobjc-arc -dynamiclib $(SOURCES) $(INCLUDES) -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework WebKit $(WARN) -o build/AntForestPort-arm64-ios14.dylib
	$(CLANG) -target arm64e-apple-ios14.0 -isysroot $(SDK) -fobjc-arc -dynamiclib $(SOURCES) $(INCLUDES) -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework WebKit $(WARN) -o build/AntForestPort-arm64e-ios14.dylib
	$(LIPO) -create build/AntForestPort-arm64-ios14.dylib build/AntForestPort-arm64e-ios14.dylib -output $@
	rm -f build/AntForestPort-arm64-ios14.dylib build/AntForestPort-arm64e-ios14.dylib

clean:
	rm -rf build
