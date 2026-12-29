.PHONY: setup setup-signing generate run format lint debug unit ui test test-all asan tsan release check package install verify-installed update verify-update

SWIFT_DIRS := CaCrFrameIsle CaCrFrameIsleTests Config/Sparkle/Package.swift script/ReleaseSources.swift script/VerifyUpdate.swift

setup:
	brew bundle install --file=Brewfile --no-upgrade
	xcodebuild -version
	xcodegen --version
	swiftlint version
	xcrun swift-format --version

setup-signing:
	./script/signing.sh setup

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
	plutil -lint CaCrFrameIsle/Resources/Info.plist Config/CaCrFrameIsle.entitlements CaCrFrameIsle.xcodeproj/project.pbxproj
	./script/check.sh project
	./script/verify-isolation.sh
	/usr/bin/ruby script/verify-arguments.rb
	./script/verify-publishing.sh
	./script/verify-release-sources.sh

debug release:
	./script/check.sh $@

unit ui test test-all asan tsan:
	/usr/bin/ruby script/test-arguments.rb $@

check:
	$(MAKE) lint
	$(MAKE) debug
	$(MAKE) test
	$(MAKE) release

package install:
	./script/package.sh $@

update verify-update:
	./script/update.sh $@

verify-installed:
	./script/verify-app.sh "$${INSTALL_DIR:-/Applications}/CaCrFrameIsle.app" "$$(./script/signing.sh id)"
