.DEFAULT_GOAL := verify
JOBS ?= 4
DOCS_OUTPUT ?= $(CURDIR)/.build/docs
export PATH := $(CURDIR)/.build/tools:$(PATH)
.PHONY: toolchain verify build-docs preview-docs

toolchain:
	@test "$$(uname -m)" = arm64 && test "$$(sw_vers -productVersion)" = 27.2.1 || { echo "Requires a macOS 27.2.1 Apple silicon host"; exit 1; }
	@xcodebuild -version | grep -Fx "Xcode 27.2"
	@swift --version | grep -F "Apple Swift version 6.4.2 "
	@test "$$(xcrun --sdk macosx --show-sdk-version)" = 27.2

verify: toolchain
	JOBS=$(JOBS) scripts/verify-apple

build-docs: toolchain
	scripts/with-docs swift package --jobs $(JOBS) --force-resolved-versions --allow-writing-to-directory "$(DOCS_OUTPUT)" generate-documentation --target SwiftGodot --output-path "$(DOCS_OUTPUT)" --warnings-as-errors

preview-docs: toolchain
	scripts/with-docs swift package --force-resolved-versions preview-documentation --target SwiftGodot
