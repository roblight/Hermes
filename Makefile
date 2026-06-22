# Do not mind me. I'm just a nice wrapper around xcodebuild(1).

XCB           = xcodebuild
XCPIPE        =
CONFIGURATION = Debug
SCHEME        = Hermes
BUILD_DIR     = $(shell xcodebuild -project Hermes.xcodeproj -scheme $(SCHEME) -configuration $(CONFIGURATION) -showBuildSettings 2>/dev/null | awk '/^    BUILD_DIR = / {print $$3; exit}')
APP           = $(BUILD_DIR)/$(CONFIGURATION)/Hermes.app
HERMES        = $(APP)/Contents/MacOS/Hermes
DEBUGGER      = lldb

# Build without custom SYMROOT to avoid SPM issues
COMMON_OPTS   = -project Hermes.xcodeproj

all: hermes

hermes:
	$(XCB) $(COMMON_OPTS) -configuration $(CONFIGURATION) -scheme $(SCHEME) $(XCPIPE)

travis: COMMON_OPTS += CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO
travis: XCPIPE = | xcpretty -f `xcpretty-travis-formatter`
travis: hermes

run: hermes
	open "$(APP)"

dev: clean hermes
	open "$(APP)"
	log stream --style compact --predicate 'process == "Hermes"' --info

dbg: hermes
	$(DEBUGGER) $(HERMES)

install:
	$(XCB) $(COMMON_OPTS) -configuration Release -scheme Hermes
	rm -rf /Applications/Hermes.app
	cp -a $(BUILD_DIR)/Release/Hermes.app /Applications/

# Create an archive to share (for beta testing purposes).
archive: CONFIGURATION = Release
archive: SCHEME = 'Archive Hermes'
archive: hermes
	Scripts/repair_release_zip.sh "$(APP)" "$(BUILD_DIR)/$(CONFIGURATION)/Hermes-$$(agvtool mvers -terse1).zip"

# Used to be called 'archive'. Upload Hermes and update the website.
upload-release: CONFIGURATION = Release
upload-release: SCHEME = 'Upload Hermes Release'
upload-release: hermes

test:
	$(XCB) $(COMMON_OPTS) -scheme HermesTests test

test-verbose:
	$(XCB) $(COMMON_OPTS) -scheme HermesTests test | xcpretty

clean:
	$(XCB) $(COMMON_OPTS) -scheme $(SCHEME) clean
	rm -rf ~/Library/Developer/Xcode/DerivedData/Hermes-*

.PHONY: all hermes travis run dev dbg archive clean install archive upload-release test test-verbose
