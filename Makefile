PHONY: build install check all

build:
	xcodebuild -project GamepadMouse.xcodeproj -scheme GamepadMouse -configuration Debug -destination 'generic/platform=macOS' build


install:
	cp -R "$$(xcodebuild -scheme GamepadMouse -showBuildSettings 2>/dev/null | grep CONFIGURATION_BUILD_DIR | cut -d '=' -f2 | sed 's/^[ \t]*//')/GamepadMouse.app" /Applications

check:
	./check_archs.sh

all: build check install
