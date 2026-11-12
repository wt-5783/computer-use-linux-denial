PYTHON ?= python3

.PHONY: build test check install install-native

build:
	$(PYTHON) build.py

test: build
	$(PYTHON) -m unittest discover -s tests -v

check: test
	$(PYTHON) -m py_compile build.py install.py install_native.py lib/denial_bridge.py bin/denial-wm bin/denial-toplevels bin/denial-mcp-dbus bin/niri bin/niri-ipcd

install:
	$(PYTHON) install.py

install-native:
	$(PYTHON) install_native.py
