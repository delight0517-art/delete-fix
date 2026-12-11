List<Map<String, String>> selectedIosApps(
  String request,
  List<Map<String, String>> apps,
) {
  final Set<int> numbers = <int>{};
  for (final RegExpMatch match in RegExp(
    r'\d+(?:\s*[,，]\s*\d+)+',
  ).allMatches(request)) {
    numbers.addAll(match.group(0)!.split(RegExp(r'\s*[,，]\s*')).map(int.parse));
  }
  for (final RegExpMatch match in RegExp(
    r'(?:앱|목록|번호)\s*(\d+)|(?<!\d)(\d+)\s*번',
  ).allMatches(request)) {
    numbers.add(int.parse(match.group(1) ?? match.group(2)!));
  }
  return numbers
      .where((int number) => number > 0 && number <= apps.length)
      .map((int number) => apps[number - 1])
      .toSet()
      .toList(growable: false);
}
