// Fixture process for tool/portal_agent/integration_test.go. Never imported
// by the app. It has no provider container and cannot perform any action.
import 'dart:convert';
import 'dart:io';
import 'package:fl_clash/agent/api.dart';

Future<void> main() async {
  final api = AgentApi(
    snapshot: () async => AgentView(
      state: const {
        'mode': 'simple',
        'desiredEngine': 'xray',
        'phase': 'Off',
        'generation': '1',
        'controlRevision': 'r1',
      },
      engines: const {
        'xray': {'usable': true},
      },
      available: const {'servers', 'doctor'},
      catalogs: const {
        's': {'scopeId': 's', 'items': []},
      },
      commit: (_, _, _) async => throw unsupported,
    ),
    approve: (_, _) async => false,
  );
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final event = jsonDecode(line) as Json;
    if (event['event'] == 'pending') {
      stdout.writeln(
        jsonEncode({
          'grantId': event['grantId'],
          'scopes': ['observe', 'diagnostics'],
        }),
      );
    }
    if (event['event'] == 'request') {
      stdout.writeln(
        jsonEncode({'id': event['id'], ...await api.handle(event)}),
      );
    }
  }
  api.dispose();
}
