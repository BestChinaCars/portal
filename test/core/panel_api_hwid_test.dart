import 'package:fl_clash/core/panel_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('unrelated JSON is not a subscriber account', () async {
    final api = PanelApi(
      subscriptionUrl: 'https://panel.invalid/abc',
      get: (url, _) async =>
          '{"status":"OK","email":"support@example.invalid"}',
    );
    expect(await api.fetch(), isNull);
  });

  test('the scoped response exposes public subscriber data only', () async {
    final api = PanelApi(
      subscriptionUrl: 'https://panel.invalid/sub/abc',
      get: (url, _) async => '{"response":{"isFound":true,"user":{"username":"user","expiresAt":"2030-01-01T00:00:00Z"},"email":"webmaster@example.invalid"}}',
    );
    final result = await api.fetch();
    expect(result?.details['subscription-username'], 'user');
    expect(result?.expiresAt, DateTime.utc(2030));
    expect(result?.details['profile-email'], isNull);
  });

  test(
    'the info request is scoped to the same subscription and origin',
    () async {
      String? requested;
      final api = PanelApi(
        subscriptionUrl: 'https://panel.invalid/api/sub/abc#private',
        get: (url, _) async {
          requested = url;
          return '{"response":{"isFound":false}}';
        },
      );
      expect(await api.fetch(), isNull);
      expect(requested, 'https://panel.invalid/api/sub/abc/info');
    },
  );
  test(
    'panel resolver keeps device identity beside its client format',
    () async {
      Map<String, String>? seen;
      final api = PanelApi(
        subscriptionUrl: 'https://example.invalid/subscription/token',
        get: (_, headers) async {
          seen = headers;
          return null;
        },
      );
      await api.fetch(
        headers: const {
          'x-hwid': 'a1b2c3d4e5f60718',
          'x-device-os': 'Android',
        },
      );
      expect(seen, containsPair('x-hwid', 'a1b2c3d4e5f60718'));
      expect(seen, containsPair('User-Agent', 'Incy/3.9.9'));
    },
  );
}
