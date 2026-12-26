.PHONY: setup generate run format lint unit ui test asan tsan release check

SWIFT_DIRS := CaCrFrameIsle CaCrFrameIsleTests

setup:
	brew bundle install --file=Brewfile --no-upgrade
	xcodebuild -version
	xcodegen --version
	swiftlint version
	xcrun swift-format --version

generate:
	xcodegen generate

run:
	./script/build_and_run.sh --verify

format:
	xcrun swift-format format --recursive --in-place $(SWIFT_DIRS)

lint:
	xcrun swift-format lint --recursive --strict $(SWIFT_DIRS)
	swiftlint lint --quiet --strict
	shellcheck script/*.sh
	actionlint
	plutil -lint CaCrFrameIsle/Resources/Info.plist CaCrFrameIsle.xcodeproj/project.pbxproj
	./script/check.sh project

unit ui test asan tsan release:
	./script/check.sh $@

check:
	$(MAKE) lint
	$(MAKE) test
	$(MAKE) release
