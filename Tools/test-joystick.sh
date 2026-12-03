#!/bin/sh
# Host-only tests: no simulator, device, network, TV discovery, or signing.
set -eu
cd "$(dirname "$0")/.."
package="$PWD/build/joystick-tests"
mkdir -p "$package/Sources/JoystickCore" "$package/Tests/JoystickCoreTests"
cp Sources/Jellyfin/JellyfinDestination.swift Sources/Jellyfin/JellyfinAPI.swift "$package/Sources/JoystickCore/"
cp Sources/Plex/PlexAPI.swift Sources/Plex/PlexPlayback.swift "$package/Sources/JoystickCore/"
cp Tests/JellyfinDestinationTests.swift Tests/PlexAPITests.swift Tests/PlexPlaybackTests.swift "$package/Tests/JoystickCoreTests/"
cp Sources/Core/AppBranding.swift Sources/Core/RemoteWindowLayout.swift Sources/Core/RemoteControlMode.swift Sources/Core/TVDeviceSync.swift Sources/Core/RemoteInputAvailability.swift Sources/Core/RemoteKey.swift Sources/Core/JoystickInput.swift Sources/Core/CursorInput.swift Sources/Core/LiveKeyboardInput.swift Sources/Core/TVDriver.swift Sources/Core/TVDevice.swift \
  Sources/Drivers/AndroidTVPairingCode.swift Sources/Drivers/RokuDriver.swift Sources/Drivers/LGDriver.swift Sources/Drivers/SamsungDriver.swift Tests/Support/RemoteTransportStubs.swift "$package/Sources/JoystickCore/"
cp Shared/RemoteActivitySession.swift Shared/RemoteActivityPreferences.swift Sources/App/RemoteActivityController.swift "$package/Sources/JoystickCore/"
cp Sources/App/AppModel.swift Sources/App/DemoMode.swift Sources/Core/AppCatalog.swift Tests/Support/RemoteAppModelStubs.swift "$package/Sources/JoystickCore/"
cp Tests/RemoteWindowLayoutTests.swift Tests/RemoteModeTests.swift Tests/TVDeviceSyncTests.swift Tests/RemoteInputAvailabilityTests.swift Tests/JoystickInputTests.swift Tests/CursorInputTests.swift Tests/RemoteDriverTests.swift Tests/RemoteActivitySessionTests.swift Tests/RemoteActivityControllerTests.swift "$package/Tests/JoystickCoreTests/"
cp Sources/Discovery/DiscoveryScan.swift "$package/Sources/JoystickCore/"
cp Tests/DiscoveryScanTests.swift "$package/Tests/JoystickCoreTests/"
cat > "$package/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "JoystickCore", platforms: [.macOS(.v14)], targets: [
    .target(name: "JoystickCore"),
    .testTarget(name: "JoystickCoreTests", dependencies: ["JoystickCore"])
], swiftLanguageModes: [.v5])
PACKAGE
swift test --package-path "$package" --jobs 2
