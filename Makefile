APP = ClaudeBar
BUNDLE = build/$(APP).app
BIN = .build/release/$(APP)

.PHONY: all build bundle install uninstall btt test clean

all: bundle

# SwiftPM: a testable ClaudeBarCore library + the ClaudeBar daemon executable.
build:
	swift build -c release

test:
	swift test

# Wrap the daemon binary in a minimal .app bundle. macOS ties the Accessibility
# and Automation permissions to the bundle, so this beats a bare binary.
bundle: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS
	cp packaging/Info.plist $(BUNDLE)/Contents/
	cp $(BIN) $(BUNDLE)/Contents/MacOS/$(APP)
	codesign --force --sign - $(BUNDLE) 2>/dev/null || true
	@echo "Built $(BUNDLE)"

install: bundle
	./install.sh

uninstall:
	./uninstall.sh

# (Re)create just the BetterTouchTool items, e.g. after editing config skills.
btt:
	python3 packaging/btt_setup.py install

clean:
	rm -rf .build build
