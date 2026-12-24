DENIAL_CFG := $(HOME)/.local/state/denial/plugins/configuration.json
DART ?= $(shell python3 -c "import json, os; p=os.path.expanduser('$(DENIAL_CFG)'); print(json.load(open(p))['dart'] if os.path.exists(p) else 'dart')")
FLUTTER ?= $(shell python3 -c "import json, os; p=os.path.expanduser('$(DENIAL_CFG)'); print(json.load(open(p))['flutter'] if os.path.exists(p) else 'flutter')")
RUNTIME ?= $(shell python3 -c "import json, os; p=os.path.expanduser('$(DENIAL_CFG)'); print(json.load(open(p))['runtime'] if os.path.exists(p) else '')")

.PHONY: setup-overrides format format-check analyze test check apply

setup-overrides:
	@test -n "$(RUNTIME)" || (echo "Denial build kit not found. Run 'denial-plugins prepare' first." >&2; exit 1)
	@printf 'dependency_overrides:\n  denial_sdk:\n    path: %s/packages/denial_sdk\n  denial_flutter_sdk:\n    path: %s/packages/denial_flutter_sdk\n' "$(RUNTIME)" "$(RUNTIME)" > pubspec_overrides.yaml
	@"$(FLUTTER)" pub get --offline || "$(FLUTTER)" pub get

format:
	@"$(DART)" format lib test

format-check:
	@"$(DART)" format --output=none --set-exit-if-changed lib test

analyze: setup-overrides
	@"$(DART)" analyze --fatal-infos lib test

test: setup-overrides
	@set -e; for t in test/*_test.dart; do "$(DART)" "$$t"; done

check: format-check analyze test

apply:
	@rm -f pubspec_overrides.yaml
	@denial-plugins add "$(CURDIR)"
	@denial-plugins apply
