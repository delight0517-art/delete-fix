/// Which host/platform a Terminal or in-app native `xcodebuild` targets.
///
/// **Mac tab** → [macHost] (`platform=macOS`, Mac에서 `.app` 실행).
/// **iPhone tab** → [iosDevice] (`generic/platform=iOS`, 폰 설치).
enum NativeTerminalBuildDestination {
  macHost,
  iosDevice,
}
