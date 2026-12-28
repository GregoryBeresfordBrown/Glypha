.PHONY: game
game:
	mkdir -p build
	cd build && cmake -DCMAKE_BUILD_TYPE=Release ..
	cd build && cmake --build . --config Release

.PHONY: xcode
xcode:
	mkdir -p build
	cd build && cmake -GXcode ..
	open build/*.xcodeproj

# The compilers are named so that an Xcode with a space in its name works too.
XCODE_COMPILERS = "-DCMAKE_C_COMPILER=$$(xcrun -f clang)" "-DCMAKE_CXX_COMPILER=$$(xcrun -f clang++)"

# The Mac app, built by Xcode: build-mac/Release/Glypha III.app
.PHONY: mac
mac:
	mkdir -p build-mac
	cd build-mac && cmake -GXcode $(XCODE_COMPILERS) ..
	cd build-mac && xcodebuild -project Glypha.xcodeproj -target Glypha -configuration Release build

# iPhone and iPad. Sign with your own team:
#   make ios BUNDLE_ID=com.example.glypha TEAM_ID=ABCDE12345
.PHONY: ios
ios:
	mkdir -p build-ios
	cd build-ios && cmake -GXcode -DCMAKE_SYSTEM_NAME=iOS $(XCODE_COMPILERS) $(if $(BUNDLE_ID),-DGLYPHA_BUNDLE_ID=$(BUNDLE_ID)) $(if $(TEAM_ID),-DGLYPHA_TEAM_ID=$(TEAM_ID)) ..
	open build-ios/*.xcodeproj

.PHONY: mac_dist
mac_dist: clean game
	codesign --entitlements mac/Glypha.entitlements -fs "Developer ID Application" "build/Glypha III.app"
	cd build && zip -r "Glypha III.zip" "Glypha III.app"

.PHONY: qt
qt:
	mkdir -p build
	cd build && cmake -DHAVE_QT=true -DCMAKE_BUILD_TYPE=Release ..
	cmake --build build --config Release

.PHONY: qt_xcode
qt_xcode:
	mkdir -p build
	cd build && cmake -GXcode -DHAVE_QT=true ..
	open build/*.xcodeproj

.PHONY: clean
clean:
	rm -rf build*
