.DEFAULT_GOAL := verify
JOBS ?= 4
DOCS_OUTPUT ?= $(CURDIR)/.build/docs
export PATH := $(CURDIR)/.build/tools:$(PATH)
.PHONY: toolchain verify verify-modern build-docs preview-docs

toolchain:
	@python3 -IB scripts/check_host.py
	@xcodebuild -version | grep -Fx "Xcode 27.3"
	@swift --version | grep -F "Apple Swift version 6.4.4 "
	@test "$$(xcrun --sdk macosx --show-sdk-version)" = 27.3

verify: toolchain
	JOBS=$(JOBS) scripts/verify-apple

verify-modern: toolchain
	JOBS=$(JOBS) scripts/verify-apple --with-strict

build-docs: toolchain
	scripts/with-docs swift package --jobs $(JOBS) --force-resolved-versions --allow-writing-to-directory "$(DOCS_OUTPUT)" generate-documentation --target SwiftGodot --output-path "$(DOCS_OUTPUT)" --warnings-as-errors

preview-docs: toolchain
	scripts/with-docs swift package --force-resolved-versions preview-documentation --target SwiftGodot
