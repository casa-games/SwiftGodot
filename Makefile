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

PREPARED_TOOLS_DIR=.build-tools
PREPARED_GENERATOR=$(PREPARED_TOOLS_DIR)/Generator
PREP_ENV=CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/module-cache"
PREP_SWIFT_BUILD_FLAGS=--disable-sandbox
PREP_GENERATOR_SOURCE=

.PHONY: prep prepare-generator

prep: prepare-generator

# SwiftPM plans build-tool plugins before building Generator. When the prepared
# binary is absent, use a temporary executable placeholder for that planning.
prepare-generator:
	@mkdir -p .build/module-cache
	@set -e; \
	if test -n "$(PREP_GENERATOR_SOURCE)"; then \
		bin="$(PREP_GENERATOR_SOURCE)"; \
	else \
		mkdir -p $(PREPARED_TOOLS_DIR); \
		placeholder=0; \
		if ! test -x "$(PREPARED_GENERATOR)"; then \
			: > "$(PREPARED_GENERATOR)"; \
			chmod +x "$(PREPARED_GENERATOR)"; \
			placeholder=1; \
		fi; \
		if ! $(PREP_ENV) swift build --force-resolved-versions $(PREP_SWIFT_BUILD_FLAGS) --product Generator; then \
			if test $$placeholder -eq 1; then rm -f "$(PREPARED_GENERATOR)"; fi; \
			exit 1; \
		fi; \
		bin="$$($(PREP_ENV) swift build --force-resolved-versions $(PREP_SWIFT_BUILD_FLAGS) --show-bin-path)/Generator"; \
	fi; \
	if ! test -x "$$bin"; then \
		echo "Generator is not executable: $$bin"; \
		exit 1; \
	fi; \
	mkdir -p $(PREPARED_TOOLS_DIR); \
	if ! cmp -s "$$bin" "$(PREPARED_GENERATOR)"; then \
		cp "$$bin" "$(PREPARED_GENERATOR)"; \
		chmod +x "$(PREPARED_GENERATOR)"; \
		echo "Updated $(PREPARED_GENERATOR)"; \
	else \
		chmod +x "$(PREPARED_GENERATOR)"; \
		echo "$(PREPARED_GENERATOR) is up to date"; \
	fi
