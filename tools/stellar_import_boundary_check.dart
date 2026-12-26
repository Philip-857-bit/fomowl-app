// Direct imports and exports only. Flutter analysis checks the Dart syntax.
import 'dart:io';

final _directive = RegExp(r'^\s*(?:import|export)\s+([^;]+);', multiLine: true);
final _quoted = RegExp(r"""['"]([^'"]+)['"]""");
final _blocked = RegExp(
  r'^lib/(src/rust/|services/(stellar/network/|storage/|stellar/.*/storage/))'
  r'|^lib/services/.*(storage_service|secure_store|_store|_storage|native_crypto)\.dart$'
  r'|^package:(http|dio|flutter_secure_storage|shared_preferences|flutter_rust_bridge)/'
  r'|^dart:(io|ffi)$',
);

String _resolve(Uri file, String specifier) {
  const prefix = 'package:fomowl_wallet/';
  final target = specifier.startsWith(prefix)
      ? Directory.current.uri.resolve(
          'lib/${specifier.substring(prefix.length)}',
        )
      : file.resolve(specifier);
  if (target.scheme != 'file') return specifier;
  final root = Directory.current.uri.path;
  return target.path.startsWith(root)
      ? target.path.substring(root.length)
      : target.path;
}

void main() {
  final screens = Directory('lib/screens/wallet/stellar');
  var checked = 0;
  if (screens.existsSync()) {
    for (final file
        in screens
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      checked++;
      final source = file.readAsStringSync().replaceAll(
        RegExp(r'/\*[\s\S]*?\*/'),
        ' ',
      );
      for (final directive in _directive.allMatches(source)) {
        // Also inspect alternate libraries in conditional directives.
        for (final literal in _quoted.allMatches(directive[1]!)) {
          final target = _resolve(file.absolute.uri, literal[1]!);
          if (_blocked.hasMatch(target)) {
            stderr.writeln(
              '${file.path} directly references $target. Use a view model.',
            );
            exitCode = 1;
          }
        }
      }
    }
  }
  stdout.writeln('Checked $checked Stellar presentation files.');
}
