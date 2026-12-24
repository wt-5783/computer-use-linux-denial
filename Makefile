PYTHON ?= python3
DART ?= dart

.PHONY: build test check check-native-policy install install-native

build:
	$(PYTHON) build.py

test: build
	$(PYTHON) -m unittest discover -s tests -v

check: test
	$(PYTHON) -m py_compile build.py install.py install_native.py lib/denial_bridge.py lib/denial_input.py bin/wtype bin/denial-wm bin/denial-toplevels bin/denial-mcp-dbus bin/niri bin/niri-ipcd

check-native-policy:
	$(DART) tests/native_text_policy_test.dart

install:
	$(PYTHON) install.py

install-native:
	$(PYTHON) install_native.py
