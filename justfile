# Justfile

app := "/Applications/Nightscout Menu Bar.app"
xcodebuild := "xcodebuild -quiet -project NightscoutMenuBar.xcodeproj -scheme 'Nightscout Menu Bar' -derivedDataPath build"

# Run the tests with a separate app ID, away from the installed app's settings.
test:
    {{xcodebuild}} test -destination 'platform=macOS' 'PRODUCT_BUNDLE_IDENTIFIER=local.test.$(TARGET_NAME:rfc1034identifier)'

clean:
    rm -rf build

# Build the app, with the commit for the About window.
build:
    {{xcodebuild}} build -configuration Release -destination 'generic/platform=macOS' \
        "BUILD_COMMIT=g$(git describe --always --dirty --exclude '*')"

# Build the app, replace the installed one and start it.
install: build
    pkill -f "^{{app}}/" || true
    while pgrep -f "^{{app}}/" >/dev/null; do sleep 0.2; done
    rm -rf "{{app}}"
    ditto "build/Build/Products/Release/Nightscout Menu Bar.app" "{{app}}"
    open "{{app}}"

# Show the next version and its changelog.
release-preview level:
    ./release.sh {{level}}

# Commit, tag, push and publish a release.
release level:
    ./release.sh {{level}} --execute
