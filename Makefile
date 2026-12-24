# RT-011 (review roku__devops #6): EVERY declared target is phony — no target
# here produces a file under its own name (build output lives in build/ and
# phlix.zip, never beside a target label). An undeclared target whose name
# later collides with a root file/dir would be treated as up-to-date and
# silently skip its recipe, which is the fail-open class this repo legislated
# against elsewhere. CHECK97 R2 reddens a new target without a .PHONY entry.
.PHONY: all package package-signed install launch stop clean test test-unit test-integration lint lint-fix bslint validate validate-manifest validate-xml validate-routes check check-strict verify-runtime verify-package docs-api device-test-arm _run_rooibos _run_rooibos_unit _arm_rooibos_integration _run_rooibos_integration _update-manifest

# Roku IP address (set via environment or edit here)
ROKU_IP ?= 192.168.1.100
ROKU_DEV ?= rokudev
# ROKU_PASSWORD ships NO default (S-roku-068 / roku-077). The old repo-tracked
# placeholder was an invitation: anyone who ran a device leg without exporting
# their own password silently dialed a credential copied out of a public file,
# and the digest failure that followed read like a wrong password rather than a
# missing one. The value is the password set while enabling developer mode
# (README Installation step 1; docs/device-verification.md section 1) and must be
# supplied per invocation (ROKU_PASSWORD=... or the environment). All three
# device legs refuse BEFORE any network call — see 'define device_guard'.
# ROKU_IP/ROKU_DEV keep their LAN-plausible defaults because they are
# addresses, not secrets.
ROKU_PASSWORD ?=

# Package name
PKG_NAME = phlix
PKG_VERSION = $(shell bash $(CURDIR)/scripts/derive-version.sh --pkg-version)

# Source directories
SOURCE_DIR = source
TESTS_DIR = tests
LIB_DIR = $(SOURCE_DIR)/lib
COMPONENTS_DIR = components

# R8.8: Inject version from package.json into manifest at build time
BUILD_DIR = build
MANIFEST_SRC = manifest
MANIFEST_OUT = $(BUILD_DIR)/manifest

_update-manifest: $(MANIFEST_SRC) package.json
	@mkdir -p $(BUILD_DIR)
	@sed -e 's/^major_version=.*/major_version=$(shell $(CURDIR)/scripts/derive-version.sh --major)/' \
	      -e 's/^minor_version=.*/minor_version=$(shell $(CURDIR)/scripts/derive-version.sh --minor)/' \
	      -e 's/^build_version=.*/build_version=$(shell $(CURDIR)/scripts/derive-version.sh --build)/' \
	      $(MANIFEST_SRC) > $(MANIFEST_OUT)
	@# RT-007: an empty $$(shell ...) result would leave bare `major_version=`
	@# keys here; Roku needs parseable numeric stamps, and verify-package.sh
	@# (leg 6) holds the same law at the shipped-bytes surface. Assert now.
	@for k in major minor build; do \
		if ! grep -Eq "^$${k}_version=[0-9]+$$" $(MANIFEST_OUT); then \
			echo "ERROR: $(MANIFEST_OUT) lost its numeric $${k}_version stamp"; \
			exit 1; \
		fi; \
	done

all: package

# Create zip package for sideloading.
# C08 (review roku__crossfe C1 + roku__devops C1): Roku's Dev Application
# Installer requires the manifest at the ARCHIVE ROOT; the pre-fix recipe
# zipped $(MANIFEST_OUT) = build/manifest with `zip -r`, which stored it
# NESTED under build/ and made every packaged channel uninstallable (and
# package.yml published exactly that zip as the rolling "latest"). Cure:
# the directory trees keep their structure via `zip -r`; the version-derived
# manifest rides as a bare root member via `zip -j` (junk paths). `rm -f`
# first because zip UPDATES an existing archive — without it a stale zip
# could keep old-layout entries after the recipe itself was fixed. The
# target ends by opening its own output: scripts/verify-package.sh fails
# loudly on any layout regression, so `make package` (and with it `make
# install`, CI's package job, and package-signed.sh's
# phlix.zip input) can no longer produce a structurally invalid artifact
# silently.
# M-ROKU-20 (determinism): the same tree now rebuilds BYTE-IDENTICAL zips.
# The recipe stages a copy of the four payload trees plus the version-derived
# manifest, stamps every staged entry to a fixed timestamp, and feeds zip a
# C-locale-sorted file list ('zip -X -@', extra fields off) from inside the
# stage dir — so checkout mtimes and filesystem traversal order can no longer
# change the bytes. The digest is recorded next to the archive (phlix.zip.
# sha256) and CI (package.yml) uploads/publishes it beside the package.
package: _update-manifest
	@echo "Packaging version $(PKG_VERSION)..."
	@# RT-007: PKG_VERSION rides a $$(shell ...) assignment, which collapses
	@# to EMPTY when derive-version.sh fails - make does not propagate that
	@# exit through a variable assignment. Fail loud here (the same guard
	@# package-signed.sh runs) before staging an artifact with blank stamps.
	@if [ -z "$(strip $(PKG_VERSION))" ]; then \
		echo "ERROR: derive-version.sh produced no package version (see its diagnostics)"; \
		exit 1; \
	fi
	@rm -f $(PKG_NAME).zip $(PKG_NAME).zip.sha256
	@rm -rf $(BUILD_DIR)/pkg-stage
	@mkdir -p $(BUILD_DIR)/pkg-stage
	@cp -R source components images locale $(BUILD_DIR)/pkg-stage/
	@cp $(MANIFEST_OUT) $(BUILD_DIR)/pkg-stage/manifest
	@find $(BUILD_DIR)/pkg-stage -exec touch -t 200001010000.00 {} +
	@cd $(BUILD_DIR)/pkg-stage && find source components images locale manifest -type f | LC_ALL=C sort | zip -X -q "$(CURDIR)/$(PKG_NAME).zip" -@
	@bash "$(CURDIR)/scripts/verify-package.sh" "$(CURDIR)/$(PKG_NAME).zip"
	@cd "$(CURDIR)" && sha256sum "$(PKG_NAME).zip" > "$(PKG_NAME).zip.sha256"
	@cat "$(PKG_NAME).zip.sha256"

# Build a code-signed package. The artifact is named to the certificate's
# nature: the Roku-issued cert yields phlix-X.X.X.pkg (store submission); a
# self-signed cert yields phlix-X.X.X-dev-signed.pkg — a signing-chain smoke
# artifact only (never uploadable, and nothing installs a .pkg on a device:
# device testing runs 'make install' with phlix.zip) — scripts/package-signed.sh
# decides and states it.
# Truth pass (M-ROKU-10): the old comment demanded a "ROKU_DEV_PASSWORD"
# env var that no component ever read; signing credentials are the portal-
# issued certificate at ~/.phlix/phlix-signing.pem, consumed by the signer
# probe in scripts/package-signed.sh — no CLI auth session exists (the CLI
# names that comment once promised are not published packages, review CR-4).
# PKG_VERSION is passed explicitly
# because make does not export ordinary variables into recipes — without
# this the script could never stamp the real version.
package-signed:
	@echo "Building signed package..."
	@PKG_VERSION="$(PKG_VERSION)" bash scripts/package-signed.sh
	@echo "Done — see docs/publishing.md for artifact truth and submission steps."

# Install to Roku device.
# Review CR-3: Roku's dev-mode installer is the device's own web form on
# port 80 at /plugin_install, HTTP digest auth (docs/device-verification.md
# step 3) — :8060 is ECP and documents only launch/keypress/query, so the
# old 'install/app on :8060' Basic target could never have worked. MN-30: the
# leg ran 'curl -v', echoing the digest user line into scrollback; now -sS
# like its siblings.
# M-ROKU-21: credentials no longer ride curl argv (-u user:pass is visible in
# ps to every local user); the whole request is described on stdin via
# 'curl --config -'. The raw-manifest form field was DROPPED too: since the
# C08 cure the version-injected manifest rides at the zip's root and is the
# single source the installer should see — feeding a second, un-injected
# 'manifest' field re-created the dual-source shape the C1 law forbids.
# ROK-6: the response is CAPTURED and judged, not dropped: curl -sS exits 0 on
# any HTTP status and the device's installer answers 200 even for 'Install
# Failure', so a bare pipe let make report success on a failed install. Each
# leg now writes the body to a mktemp file, reads the status via -w, and fails
# loud on a non-2xx status or an 'Install Failure' / 'Error Message' body.
# ROK-S6: one shared capture-and-judge macro for install/launch/stop. $(1) is
# the label used in the FAILED messages, $(2) the printf format of the
# 'curl --config -' stdin body (credentials never ride argv), $(3) the printf
# operands.
define roku_call
body=$$(mktemp) && \
	code=$$(printf '$(2)' $(3) \
		| curl -sS --config - -o "$$body" -w '%{http_code}') ; \
	rc=0; case "$$code" in 2??) ;; *) echo "$(1) FAILED: HTTP status $$code" >&2; rc=1;; esac; \
	if grep -qiE 'Install Failure|Error Message' "$$body"; then echo "$(1) FAILED: device reported:" >&2; grep -iE 'Install Failure|Error Message' "$$body" >&2; rc=1; fi; \
	rm -f "$$body"; exit $$rc
endef

# S-roku-068 (roku-077): the fail-loud half of dropping the ROKU_PASSWORD
# placeholder. Decided at MAKE parse time (ifeq on the expanded variable), so
# the password's own characters never enter a shell test and cannot break one;
# $(1) is the target name quoted in the refusal. Each device leg calls this as
# its first recipe line and refuses before any curl leaves the machine.
ifeq ($(strip $(ROKU_PASSWORD)),)
define device_guard
echo "ERROR: $(1): ROKU_PASSWORD is not set — this Makefile ships no device-password default (S-roku-068 / roku-077)." >&2; \
	echo "       Set it per invocation: make $(1) ROKU_PASSWORD=<developer-mode password> — the one you set while enabling dev mode (README 'Installation' step 1, docs/device-verification.md §1)." >&2; \
	exit 1
endef
else
define device_guard
:
endef
endif

install: package
	@$(call device_guard,install)
	@echo "Installing to Roku at $(ROKU_IP)..."
	@$(call roku_call,install,user = "%s:%s"\ndigest\nurl = "http://%s/plugin_install"\nrequest = "POST"\nform = "mysubmit=Install"\nform = "archive=@%s.zip"\nform = "passwd="\n,"$(ROKU_DEV)" "$(ROKU_PASSWORD)" "$(ROKU_IP)" "$(PKG_NAME)")

# Launch the dev channel (after install). S-roku-068 (roku-078): the old URL
# rode '?channel=dev' — not an ECP launch parameter at all; the path segment
# /launch/<channel-id> already names the channel ('dev' is the sideloaded
# developer channel), so the query was a bogus shape the docs' own ECP table
# (docs/debugging.md) does not carry. Dropped.
launch:
	@$(call device_guard,launch)
	@echo "Launching $(PKG_NAME)..."
	@$(call roku_call,launch,user = "%s:%s"\nurl = "http://%s:8060/launch/dev"\nrequest = "POST"\n,"$(ROKU_DEV)" "$(ROKU_PASSWORD)" "$(ROKU_IP)")

# Leave the dev channel. S-roku-068 (roku-078): the name promised ECP stop
# semantics the recipe never had — ECP has no per-channel stop route; this leg
# POSTs /keypress/home, i.e. sends the device HOME key, which backgrounds the
# running channel (the host-side way to leave a dev channel). The target name
# stays 'stop' — CHECK75 R6 pins the install/launch/stop trio and every doc
# cites 'make stop'; the honest arm is this comment plus the echo line, so the
# name no longer teaches the wrong ECP shape silently.
stop:
	@$(call device_guard,stop)
	@echo "Leaving $(PKG_NAME) on $(ROKU_IP) (ECP keypress/home — backgrounds the channel; ECP has no per-channel stop)..."
	@$(call roku_call,stop,user = "%s:%s"\nurl = "http://%s:8060/keypress/home"\nrequest = "POST"\n,"$(ROKU_DEV)" "$(ROKU_PASSWORD)" "$(ROKU_IP)")

# Clean build artifacts (RT-008: the digest sibling and the version-derived
# build/ tree are build output too - 'clean' means clean).
clean:
	@echo "Cleaning..."
	rm -f $(PKG_NAME).zip $(PKG_NAME).zip.sha256
	rm -rf $(BUILD_DIR)

# ===========================================
# Testing
# ===========================================

# Run tests
test:
	@echo "Running tests..."
	@echo ""
	@# With a device configured (ROKU_HOST/ROKU_TEST_HOST) rooibos runs the
	@# ARMED annotation plan on hardware (make device-test-arm arms it offline;
	@# the suite ledger is tests/rooibos-NOTES.md — pre-S-roku-03 this leg was
	@# vacuous: zero annotations, no project config, dead --group flag).
	@# Without one, the headless BrightScript
	@# interpreter gate (brs) executes the pure-logic suites — it is a real
	@# test runner (red exits red), not a lint-substitute; see M-ROKU-18.
	@# S-roku-066 (roku-075): the engine is decided ONCE here and named
	@# BEFORE the suite runs, on every arm — the old banner only spoke from
	@# inside the branches, after dispatch had already committed to one.
	@if [ -n "$$ROKU_HOST" ] || [ -n "$$ROKU_TEST_HOST" ]; then engine=rooibos; \
	elif command -v rokuunit >/dev/null 2>&1; then engine=rokuunit; \
	else engine=headless-brs; fi; \
	echo "Engine: $$engine (host=$${ROKU_HOST:-$${ROKU_TEST_HOST:-none}})"; \
	if [ "$$engine" = rooibos ]; then \
		echo "Roku host detected ($$ROKU_HOST$$ROKU_TEST_HOST), attempting to run tests..."; \
		$(MAKE) _run_rooibos; \
	elif [ "$$engine" = rokuunit ]; then \
		echo "Running tests with rokuunit..."; \
		rokuunit; \
	else \
		echo "No Roku host configured — running the headless (brs) interpreter gate."; \
		node tests/scripts/run-headless-unit.mjs; \
	fi

# Internal target to run rooibos with host. The old form was vacuous by
# construction — no project config (annotation discovery yielded an empty
# plan) and the `npx --yes rooibos-roku` fallback could never execute (the
# package's bin is `rooibos`, so npm exec found no such executable).
# phlix-roku-003.
_run_rooibos: device-test-arm
	@if [ -x node_modules/.bin/rooibos ]; then \
		node_modules/.bin/rooibos --project bsconfig.rooibos.json; \
	elif command -v rooibos >/dev/null 2>&1; then \
		rooibos --project bsconfig.rooibos.json; \
	else \
		npx --yes -p rooibos-roku rooibos --project bsconfig.rooibos.json; \
	fi

# Run unit tests.
# BrightScript suites have two execution venues (M-ROKU-15/M-ROKU-18 truth):
#  - On a real Roku device/emulator (ROKU_HOST/ROKU_TEST_HOST set): rooibos
#    runs the ARMED annotation plan on hardware (make device-test-arm arms
#    and proves it offline). Pre-S-roku-03 this leg passed vacuously — zero
#    annotations, no project config, and a dead --group flag meant nothing
#    actually ran (phlix-roku-003; suite ledger: tests/rooibos-NOTES.md).
#  - Device-free (CI, workstations): the headless interpreter gate runs the
#    pure-logic suites in the brs BrightScript interpreter — a REAL gate:
#    failures exit non-zero. Suites that depend on device-only idioms are
#    excluded there with per-item reasons recorded in that script's EXCLUDED
#    maps and the W-min91 fixlog.
test-unit:
	@echo "Running unit tests..."
	@if [ -n "$$ROKU_HOST" ] || [ -n "$$ROKU_TEST_HOST" ]; then \
		echo "Roku host detected ($$ROKU_HOST$$ROKU_TEST_HOST), attempting to run unit tests..."; \
		$(MAKE) _run_rooibos_unit; \
	else \
		echo "No Roku host configured — running the headless (brs) unit gate."; \
		node tests/scripts/run-headless-unit.mjs; \
	fi

# Arm and prove the Rooibos device plan — OFFLINE convictions only, no
# device/emulator is contacted. Three layers, each fail-loud (phlix-roku-003
# legislated against the old vacuous pass):
#  1. rooibos-plan-preflight.mjs — static census: the annotation source files
#     must declare >=1 suite/describe/@it and every @it("Name") must bind to a
#     real `sub Name` in tests/unit (dangling or empty plan aborts here).
#  2. bsc build of bsconfig.rooibos.json — the SAME compiler+plugin invocation
#     the device CLI runs before sideloading; surfaces annotation-parse and
#     scope errors offline. (scripts/rooibos-needs-transpile.js exists because
#     brighterscript 0.73.8 emits cached original text for pure .brs files,
#     which silently dropped the plugin's Rooibos_init launch-hook edit —
#     without it the sideloaded build boots the app instead of the tests.)
#  3. staged-output grep — the compiled getTestSuiteClassMap must carry the
#     Phlix suite keys and staged main.brs must carry the launch hook, so an
#     empty plan can never re-introduce the vacuous green.
device-test-arm:
	@echo "Arming the Rooibos device plan (offline convictions only)..."
	@node scripts/rooibos-plan-preflight.mjs
	@rm -rf build/rooibos-staging
	@npx bsc --project bsconfig.rooibos.json
	@if ! grep -q '"PhlixRooibos' build/rooibos-staging/source/rooibos/RuntimeConfig.brs; then \
		echo "FAIL: staged getTestSuiteClassMap is empty of Phlix suites — the device plan would pass vacuously (phlix-roku-003)."; \
		exit 1; \
	fi
	@if ! grep -q 'Rooibos_init("RooibosScene")' build/rooibos-staging/source/main.brs; then \
		echo "FAIL: staged source/main.brs lacks the Rooibos_init launch hook — the sideloaded build would boot the app, not the tests."; \
		exit 1; \
	fi
	@if find build/rooibos-staging -name '*.spec.brs' ! -path '*/source/*' | grep -q .; then \
		echo "FAIL: a compiled Rooibos spec staged outside source/ — pkg:/tests never registers on the device main thread, so its suite classes would fault the class map (S-roku-03c registration law)."; \
		find build/rooibos-staging -name '*.spec.brs' ! -path '*/source/*'; \
		exit 1; \
	fi
	@for cls in $$(grep -oE '"PhlixRooibos[A-Za-z0-9_]*"' build/rooibos-staging/source/rooibos/RuntimeConfig.brs | tr -d '"' | sort -u); do \
		if ! grep -qs "^function $$cls(" build/rooibos-staging/source/phlix_tests/rooibos/*.spec.brs; then \
			echo "FAIL: suite class $$cls is mapped in the staged device plan but not defined in any staged source/ spec — the device class-map evaluation would fault (empty-plan-by-venue, phlix-roku-003)."; \
			exit 1; \
		fi; \
	done
	@echo "OK: device plan armed offline (suites mapped, launch hook staged, every class-map suite constructor registered on the main thread)."
	@echo "NOTE: the device leg itself (rooibos sideload + telnet verdict) still needs ROKU_HOST/ROKU_PASSWORD and is not executed here."

_run_rooibos_unit: device-test-arm
	@if [ -z "$$ROKU_HOST" ] && [ -z "$$ROKU_TEST_HOST" ]; then \
		echo "ERROR: the Rooibos device arm needs ROKU_HOST or ROKU_TEST_HOST (plus ROKU_PASSWORD)."; \
		echo "Offline proof of the plan: make device-test-arm — device-free unit gate: make test-unit."; \
		exit 1; \
	fi
	@# `--group unit` was a dead argument: rooibos 5.17 has no --group flag
	@# (yargs silently ignores unknowns), and the on-disk vendored framework
	@# must stay negated from bsconfig.rooibos.json so the plugin's
	@# addFrameworkFiles copies do not collide. The annotated plan IS the unit
	@# group; integration rides its OWN project (S-roku-20 armed
	@# bsconfig.rooibos.integration.json) so this unit leg stays
	@# live-server-free by venue.
	@if [ -x node_modules/.bin/rooibos ]; then \
		node_modules/.bin/rooibos --project bsconfig.rooibos.json; \
	elif command -v rooibos >/dev/null 2>&1; then \
		rooibos --project bsconfig.rooibos.json; \
	else \
		npx --yes -p rooibos-roku rooibos --project bsconfig.rooibos.json; \
	fi

# Run integration tests (device-only).
# These suites open real sockets from the Roku to a live Phlix server, so they
# require ROKU_HOST/ROKU_TEST_HOST — there is no device-free arm here and the
# recipe says so loudly instead of pretending. The legacy `elif rokuunit`
# branch was removed by S-roku-20 (phlix-roku-093): rokuunit is not vendored,
# `--group integration` was a dead argument, and its runner counted the old
# print-Skipping-and-return theater as passes — the exact inflation class this
# leg now legislates against (the suite itself fails loud when the server/
# session setup is absent; see tests/integration/ApiIntegration.test.brs).
# S-roku-067 pin: the `exit 1` in this recipe is the leg's own shell status;
# GNU Make wraps any failed recipe with its own status 2, so device-free
# `make test-integration` (and the `npm run test-integration` alias) exit 2.
# CLAUDE.md's Commands table is pinned to that measured truth — do not
# "fix" the prose back to 1; make's failure status cannot be changed.
test-integration:
	@echo "Running integration tests..."
	@if [ -n "$$ROKU_HOST" ] || [ -n "$$ROKU_TEST_HOST" ]; then \
		echo "Roku host detected ($$ROKU_HOST$$ROKU_TEST_HOST), arming and running the integration device plan..."; \
		$(MAKE) _run_rooibos_integration; \
	else \
		echo "ERROR: integration tests need a Roku device/emulator."; \
		echo "Set ROKU_HOST or ROKU_TEST_HOST (plus ROKU_PASSWORD) — the headless brs gate covers unit suites only."; \
		echo "Could not verify: the executed run needs a device + live server (phlix-roku-093)."; \
		echo "Integration test files:"; \
		if [ -d $(TESTS_DIR)/integration ]; then find $(TESTS_DIR)/integration -name "*.test.brs" -exec basename {} \; | head -5; else echo "  No integration tests found"; fi; \
		exit 1; \
	fi

# Armed integration device leg (S-roku-20): the SAME three-layer offline
# conviction shape as device-test-arm — integration preflight census (its own
# script; the unit preflight cannot see this venue without breaking contract
# 2), bsc build of the SEPARATE project bsconfig.rooibos.integration.json,
# then staged class-map/launch-hook/location/constructor greps — followed by
# the rooibos sideload. The UNIT plan (bsconfig.rooibos.json) is deliberately
# untouched: integration suites need a live server and a signed-in device,
# and make device-test-arm must never acquire that dependency. The executed
# device leg itself needs ROKU_HOST/ROKU_PASSWORD + a live server — the
# 'Could not verify' class by venue law (tests/rooibos-NOTES.md).
_arm_rooibos_integration:
	@echo "Arming the Rooibos INTEGRATION device plan (offline convictions only)..."
	@node scripts/rooibos-integration-preflight.mjs
	@rm -rf build/rooibos-integration-staging
	@npx bsc --project bsconfig.rooibos.integration.json
	@if ! grep -q '"PhlixRooibos' build/rooibos-integration-staging/source/rooibos/RuntimeConfig.brs; then \
		echo "FAIL: staged integration getTestSuiteClassMap is empty of Phlix suites — the device plan would pass vacuously (phlix-roku-093)."; \
		exit 1; \
	fi
	@if ! grep -q 'Rooibos_init("RooibosScene")' build/rooibos-integration-staging/source/main.brs; then \
		echo "FAIL: staged integration source/main.brs lacks the Rooibos_init launch hook — the sideloaded build would boot the app, not the tests."; \
		exit 1; \
	fi
	@if find build/rooibos-integration-staging -name '*.spec.brs' ! -path '*/source/*' | grep -q .; then \
		echo "FAIL: a compiled integration spec staged outside source/ — pkg:/tests never registers on the device main thread, so its suite classes would fault the class map (S-roku-03c registration law)."; \
		find build/rooibos-integration-staging -name '*.spec.brs' ! -path '*/source/*'; \
		exit 1; \
	fi
	@for cls in $$(grep -oE '"PhlixRooibos[A-Za-z0-9_]*"' build/rooibos-integration-staging/source/rooibos/RuntimeConfig.brs | tr -d '"' | sort -u); do \
		if ! grep -qs "^function $$cls(" build/rooibos-integration-staging/source/phlix_tests/rooibos/*.spec.brs; then \
			echo "FAIL: integration suite class $$cls is mapped in the staged device plan but not defined in any staged source/ spec — the device class-map evaluation would fault (S-roku-03c constructor law)."; \
			exit 1; \
		fi; \
	done
	@echo "OK: integration device plan armed offline (suites mapped, launch hook staged, every class-map suite constructor registered on the main thread)."
	@echo "NOTE: Could not verify — the executed run needs a device + live server + signed-in app registry (phlix-roku-093)."

_run_rooibos_integration:
	@if [ -z "$$ROKU_HOST" ] && [ -z "$$ROKU_TEST_HOST" ]; then \
		echo "ERROR: the Rooibos integration device leg needs ROKU_HOST or ROKU_TEST_HOST (plus ROKU_PASSWORD)."; \
		echo "Offline proof of the plan: make _arm_rooibos_integration — device-free unit gate: make test-unit."; \
		exit 1; \
	fi
	@$(MAKE) _arm_rooibos_integration
	@if [ -x node_modules/.bin/rooibos ]; then \
		node_modules/.bin/rooibos --project bsconfig.rooibos.integration.json; \
	elif command -v rooibos >/dev/null 2>&1; then \
		rooibos --project bsconfig.rooibos.integration.json; \
	else \
		npx --yes -p rooibos-roku rooibos --project bsconfig.rooibos.integration.json; \
	fi

# ===========================================
# Linting
# ===========================================

# Run linter (brighterscript = the real zero-error gate)
lint:
	@echo "Running brighterscript (bsc)..."
	npx bsc --project bsconfig.json

# Run bslint (BrightScript linter) - hard gate (fails on any issue)
bslint:
	@echo "Running bslint..."
	@output=$$(npx bslint --project bsconfig.json 2>&1); \
	ec=$$?; \
	if [ $$ec -ne 0 ]; then \
		echo "$$output"; \
		echo ""; \
		echo "bslint failed with exit code $$ec - failing build"; \
		exit 1; \
	fi; \
	if echo "$$output" | grep -qE "^\s*\[([0-9]+:[0-9]+:[0-9]+.[0-9]+)\].*- (error|warning)"; then \
		echo "$$output"; \
		echo ""; \
		echo "bslint found issues - failing build"; \
		exit 1; \
	fi
	@echo "  ✓ bslint passed"

# Fix common lint issues
lint-fix:
	@echo "Running lint fixes..."
	@echo "Removing trailing whitespace..."
	@find $(SOURCE_DIR) -name "*.brs" -exec sed -i 's/[[:space:]]*$//' {} \;
	@echo "  ✓ Trailing whitespace removed"
	@echo ""
	@echo "Lint fix complete. Review changes before committing."

# ===========================================
# Validation
# ===========================================

# Validate manifest
validate-manifest:
	@echo "Validating manifest..."
	@if grep -q "^title=" manifest; then \
		echo "  ✓ title field present"; \
	else \
		echo "ERROR: manifest missing title field"; \
		exit 1; \
	fi
	@if grep -q "^major_version=" manifest; then \
		echo "  ✓ major_version field present"; \
	else \
		echo "ERROR: manifest missing major_version field"; \
		exit 1; \
	fi
	@if grep -q "^minor_version=" manifest; then \
		echo "  ✓ minor_version field present"; \
	else \
		echo "ERROR: manifest missing minor_version field"; \
		exit 1; \
	fi
	@if grep -q "^build_version=" manifest; then \
		echo "  ✓ build_version field present"; \
	else \
		echo "ERROR: manifest missing build_version field"; \
		exit 1; \
	fi
	@echo "Manifest validation passed."

# Validate XML files — delegated to scripts/validate-xml.sh (estate CI-gate
# audit 2026-10-02). The old inline glob loop exited 0 VACUOUSLY whenever it
# discovered zero files (renamed dir / drifted path pattern validated nothing
# yet greened the gate). The script counts its discovery and fails loudly on a
# zero-file run; red-leg: tests/scripts/verify-runtime-portable.sh leg (13).
validate-xml:
	@bash "$(CURDIR)/scripts/validate-xml.sh" "$(abspath $(COMPONENTS_DIR))"

# ===========================================
# CI/CD helpers
# ===========================================

# Check all prerequisites
check:
	@echo "Checking prerequisites..."
	@command -v zip >/dev/null 2>&1 && echo "  ✓ zip available" || echo "  WARNING: zip not found"
	@command -v curl >/dev/null 2>&1 && echo "  ✓ curl available" || echo "  WARNING: curl not found"
	@command -v python3 >/dev/null 2>&1 && echo "  ✓ python3 available" || echo "  WARNING: python3 not found (needed by scripts/ helpers)"
	@command -v unzip >/dev/null 2>&1 && echo "  ✓ unzip available" || echo "  WARNING: unzip not found (needed by make verify-package)"
	@if [ -d .github/workflows ]; then \
		echo "  ✓ GitHub Actions configured"; \
	else \
		echo "  WARNING: .github/workflows not found"; \
	fi
	@if [ -f README.md ]; then \
		echo "  ✓ README.md exists"; \
	else \
		echo "  WARNING: README.md not found"; \
	fi
	@if [ -f DEVELOPER.md ]; then \
		echo "  ✓ DEVELOPER.md exists"; \
	else \
		echo "  WARNING: DEVELOPER.md not found"; \
	fi

# Strict variant for CI: same checks, but any WARNING line fails the target.
# The interactive `check` stays permissive (missing zip/curl is advisory locally).
check-strict:
	@out="$$($(MAKE) --no-print-directory check)"; rc=$$?; \
	echo "$$out"; \
	if [ $$rc -ne 0 ]; then exit $$rc; fi; \
	if echo "$$out" | grep -q "WARNING"; then \
		echo "ERROR: check-strict: one or more prerequisite WARNINGs"; \
		exit 1; \
	fi

verify-runtime:
	@bash "$(CURDIR)/scripts/verify-runtime.sh"

# C08 artifact gate: assert the sideload zip's on-disk layout (root manifest,
# no build/ entries, required trees). `make package` runs this on its own
# output; this standalone target lets a CI job open the exact artifact it is
# about to upload/release without rebuilding it.
verify-package:
	@bash "$(CURDIR)/scripts/verify-package.sh" "$(CURDIR)/$(PKG_NAME).zip"

# S280: client route gate — every URL this client issues must be tuple-exact
# against the vendored phlix-server manifest (tests/fixtures/server-route-manifest.json).
# Device-free by design: static scan + exact compare, runs anywhere Node runs.
validate-routes:
	@echo "Validating issued routes against the vendored server manifest (S280)..."
	@node tests/scripts/verify-route-manifest.mjs
	@echo "  ✓ route gate green"
	@echo "  ✓ route gate falsifiability:" && node tests/scripts/verify-route-manifest.mjs --self-test

# Full validation suite
validate: validate-manifest validate-xml validate-routes test
	@echo ""
	@echo "All validations passed."

# ===========================================
# Documentation
# ===========================================

# Generate API documentation
docs-api:
	@echo "Generating API documentation..."
	@echo "# Phlix Roku API Reference" > API.md
	@echo "" >> API.md
	@echo "## ApiClient Methods" >> API.md
	@grep -E "^        ' [A-Z].*" $(LIB_DIR)/ApiClient.brs | sed "s/        ' /- /" >> API.md
	@echo "" >> API.md
	@echo "API.md generated."

# Default target
.DEFAULT_GOAL := package
