# Copyright (c) 2026 Challenger Deep SAS. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Build, validate and test the Data Standard packages. CI runs `make ci`;
# the same targets are meant to be run locally during development.

# The interface DARs the current sources build, named from each package's own
# daml.yaml. A glob over .daml/dist would also pick up DARs a previous version
# left behind, which then fail dars-check or get upgrade-checked by mistake.
# yaml_value prints a top-level scalar field of a daml.yaml, without surrounding
# quotes, a trailing comment or trailing whitespace (a CR line ending included).
yaml_value = sed -n -e '/^$(1):/!d' -e 's/^$(1):[[:space:]]*//' -e 's/[[:space:]][[:space:]]*\#.*//' -e 's/[[:space:]]*$$//' -e "s/^[\"']//" -e "s/[\"']$$//" -e p
yaml_field = $(shell $(call yaml_value,$(1)) $(2))
INTERFACE_DARS := $(foreach y,$(wildcard interfaces/*/daml.yaml),$(patsubst %/daml.yaml,%,$(y))/.daml/dist/$(call yaml_field,name,$(y))-$(call yaml_field,version,$(y)).dar)
DAML_PKGS := $(shell find interfaces examples tests-fixtures tests tests-codecs tests-crypto -name daml.yaml -not -path '*/.daml/*' -exec dirname {} \;)

.PHONY: build test validate lint headers-check clean ci dars dars-check upgrade-check

build:
	dpm build --all

# Run the three test packages in-memory: the token-free `tests` suite, the
# crypto-free `tests-codecs` golden-vector suite, and the secp256k1
# `tests-crypto` suite. All must run so no path silently stops being
# exercised in CI.
test:
	cd tests && dpm test
	cd tests-codecs && dpm test
	cd tests-crypto && dpm test

validate:
	@set -e; for dar in $(INTERFACE_DARS); do dpm validate-dar "$$dar"; done

# Lint each package from its own directory: damlc lint resolves cross-package
# imports through that package's built database, which a single whole-tree
# invocation cannot.
lint:
	@set -e; for pkg in $(DAML_PKGS); do \
	  echo "lint $$pkg"; \
	  ( cd "$$pkg" && dpm damlc lint $$(find daml -name '*.daml') ); \
	done

headers-check:
	@./scripts/check-headers.sh

# Refresh the committed DARs from a local build. The dars/ directory is the
# distribution channel DA asked for (DARs directly obtainable from the repo);
# it is committed by hand as part of a release PR and policed by dars-check.
dars: build
	@mkdir -p dars
	@cp $(INTERFACE_DARS) dars/
	@ls -1 dars/*.dar

# Prove the committed DARs are in sync with the source next to them: rebuild
# from source and compare package ids (the package id is the content hash, so
# any source drift flips it). Fails on a missing, stale, or diverged DAR.
dars-check:
	@set -e; \
	for dar in $(INTERFACE_DARS); do \
	  if [ ! -f "$$dar" ]; then echo "dars-check: $$dar not built, run make build"; exit 1; fi; \
	  name=$$(basename "$$dar"); \
	  if [ ! -f "dars/$$name" ]; then echo "dars-check: missing committed DAR dars/$$name"; exit 1; fi; \
	  built=$$(dpm inspect-dar "$$dar" --json | jq -r .main_package_id); \
	  committed=$$(dpm inspect-dar "dars/$$name" --json | jq -r .main_package_id); \
	  if [ "$$built" != "$$committed" ]; then \
	    echo "dars-check: $$name diverged (committed $$committed != built $$built)"; exit 1; \
	  fi; \
	  echo "dars-check: $$name OK ($$built)"; \
	done; \
	for dar in dars/*.dar; do \
	  name=$$(basename "$$dar"); \
	  case " $(notdir $(INTERFACE_DARS)) " in *" $$name "*) ;; *) \
	    echo "dars-check: stale committed DAR $$dar has no source package"; exit 1;; \
	  esac; \
	done

# Prove each data package is a smart-contract upgrade of its last release, with
# both the compiler and the participant checks. The baselines live outside
# dars/ because they are released artifacts, not ones this tree builds. A
# package without a baseline (the interfaces, which never upgrade in place) is
# not checked.
upgrade-check:
	@set -e; for base in upgrade-baselines/*.dar; do \
	  pkg=$$(basename "$$base" | sed -E 's/-[0-9]+\.[0-9]+\.[0-9]+\.dar$$//'); \
	  version=$$($(call yaml_value,version) interfaces/$$pkg/daml.yaml); \
	  built=interfaces/$$pkg/.daml/dist/$$pkg-$$version.dar; \
	  echo "upgrade-check: $$built against $$base"; \
	  dpm upgrade-check --both "$$base" "$$built"; \
	done

clean:
	dpm clean --all

ci: headers-check build validate upgrade-check test dars-check
