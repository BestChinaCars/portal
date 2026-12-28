import 'dart:io';

import 'package:test/test.dart';

final _materialIcon = RegExp(r'\b(?:Animated)?Icons\.\w+');

/// Owner-deferred visual change; other Material icons remain forbidden.
const _deferred = <String>{
  'lib/views/proxies/list.dart:925 — Icons.power_settings_new is a Material icon; draw it in AppGlyphs and show it with GlyphIcon.',
};

void main() {
  test('lib draws its icons from AppGlyphs, not Material icons', () {
    final offenders = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File ||
          !entity.path.endsWith('.dart') ||
          entity.path.contains('/generated/')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final match = _materialIcon.firstMatch(lines[i]);
        if (match != null) {
          offenders.add(
            '${entity.path}:${i + 1} — ${match[0]} is a Material icon; '
            'draw it in AppGlyphs and show it with GlyphIcon.',
          );
        }
      }
    }

    final remaining = offenders
        .where((offender) => !_deferred.contains(offender))
        .toList();
    expect(remaining, isEmpty, reason: remaining.join('\n'));
  });
}
