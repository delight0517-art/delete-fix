import '../lib/desktop/ios_manual_terminal_recipe.dart';

void main() async {
  final s = await IosManualTerminalRecipe.build(
    projectRoot: '/Users/rogan/Desktop/appDev/library-content-sns/11-1Isle/isle',
    coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
    bundleIdentifier: 'com.isle.app.isle.dev.dfbeta22',
    deviceNameHint: "Rogan's :)",
    siblingSuffixNote: '접미사 .dfbeta22 → com.isle.app.isle.dev.dfbeta22',
  );
  print(s);
}
