PROFILES := profile profile-compare profile-time profile-allocations profile-leaks profile-guard profile-zombies
.PHONY: $(PROFILES) setup setup-signing generate run format lint analyze debug unit ui test test-all asan tsan ubsan malloc release check quality package install verify-installed update verify-update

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
	/usr/bin/python3 -I script/verify-diagnostics.py
	/usr/bin/ruby script/verify-arguments.rb
	./script/verify-publishing.sh
	./script/verify-release-sources.sh

debug release analyze:
	./script/check.sh $@

unit ui test test-all asan tsan ubsan malloc $(PROFILES):
	/usr/bin/ruby script/test-arguments.rb $@

# 本机只为宿主机阶段持有构建锁。测试入口自行构建并在入队前释放锁。
CHECK_MAKE := $(MAKE)
HOST_MAKE := cacr-build run -- $(MAKE)
ifeq ($(GITHUB_ACTIONS):$(RUNNER_ENVIRONMENT),true:github-hosted)
ifneq ($(filter VirtualMac%,$(shell /usr/sbin/sysctl -n hw.model)),)
HOST_MAKE := $(MAKE)
endif
endif

check quality:
	$(HOST_MAKE) lint
	$(HOST_MAKE) debug
	$(HOST_MAKE) analyze
	$(CHECK_MAKE) $(if $(filter quality,$@),test-all,test)
	$(HOST_MAKE) release

package install:
	./script/package.sh $@

update verify-update:
	./script/update.sh $@

verify-installed:
	./script/verify-app.sh "$${INSTALL_DIR:-/Applications}/CaCrFrameIsle.app" "$$(./script/signing.sh id)"
