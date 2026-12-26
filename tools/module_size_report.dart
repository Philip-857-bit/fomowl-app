// Check new handwritten app and native adapter modules, independently of the
// existing whole-project file size baseline.
import 'dart:io';

const _limit = 300;

// Mirror approved exception-register entries here as path -> review rationale.
const _exceptions = <String, String>{};

final _generated = RegExp(
  r'(^|/)(fixtures|generated|l10n|src/rust)/|(^|/)frb_generated|\.(g|freezed)\.dart$|_tests?\.rs$',
);
final _catchAll = RegExp(r'(^|_)(helpers?|utils?|common)(_|\.)');

void main(List<String> args) {
  if (args.length != 2 ||
      args.first != '--base' ||
      args.last.isEmpty ||
      args.last.startsWith('-')) {
    stderr.writeln(
      'Usage: dart run tools/module_size_report.dart --base <commit>',
    );
    exitCode = 2;
    return;
  }
  final diff = Process.runSync('git', [
    'diff',
    '--name-only',
    '-z',
    '--diff-filter=A',
    args.last,
    '--',
    'lib',
    'rust/src',
  ]);
  if (diff.exitCode != 0) {
    stderr.write(diff.stderr);
    exitCode = diff.exitCode;
    return;
  }
  final untracked = Process.runSync('git', [
    'ls-files',
    '--others',
    '--exclude-standard',
    '-z',
    '--',
    'lib',
    'rust/src',
  ]);
  if (untracked.exitCode != 0) {
    stderr.write(untracked.stderr);
    exitCode = untracked.exitCode;
    return;
  }
  final names = {
    ...(diff.stdout as String).split('\x00'),
    ...(untracked.stdout as String).split('\x00'),
  };
  var reviewed = 0;
  for (final name in names) {
    if (!(name.endsWith('.dart') || name.endsWith('.rs')) ||
        _generated.hasMatch(name)) {
      continue;
    }
    final lines = File(name).readAsLinesSync();
    if (lines
        .take(3)
        .any(
          (s) =>
              s.startsWith('// @generated') ||
              s.startsWith('// GENERATED CODE'),
        )) {
      continue;
    }
    reviewed++;
    if (name.contains('stellar') && _catchAll.hasMatch(name.split('/').last)) {
      stderr.writeln('$name needs a name describing its responsibility.');
      exitCode = 1;
    }
    if (lines.length > _limit) {
      final reason = _exceptions[name];
      stdout.writeln(
        '$name (${lines.length} lines) — ${reason ?? 'cohesion review required'}',
      );
      if (reason == null || reason.trim().isEmpty) exitCode = 1;
    }
  }
  stdout.writeln('Checked $reviewed new production modules.');
}
