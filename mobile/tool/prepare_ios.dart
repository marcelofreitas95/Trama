import 'dart:convert';
import 'dart:io';

void main() {
  final packageConfig = File('.dart_tool/package_config.json');
  final config =
      jsonDecode(packageConfig.readAsStringSync()) as Map<String, dynamic>;
  final packages = (config['packages'] as List).cast<Map<String, dynamic>>();
  final scanner = packages.singleWhere(
    (package) => package['name'] == 'mobile_scanner',
  );
  final scannerDirectory = Directory.fromUri(
    packageConfig.absolute.uri.resolve(scanner['rootUri'] as String),
  );
  final manifest = File.fromUri(
    scannerDirectory.uri.resolve('darwin/mobile_scanner/Package.swift'),
  );

  // mobile_scanner 7.5.0 requires FlutterFramework, which targets iOS 13.
  const oldTarget = '.iOS("12.0")';
  const newTarget = '.iOS("13.0")';
  final contents = manifest.readAsStringSync();
  if (contents.contains(newTarget)) return;
  if (!contents.contains(oldTarget)) {
    throw StateError('Unexpected iOS deployment target in ${manifest.path}');
  }
  manifest.writeAsStringSync(contents.replaceFirst(oldTarget, newTarget));
}
