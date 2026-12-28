import 'dart:convert';
import 'dart:io';

import '../helpers/scratch_temp.dart';

import 'package:fl_clash/core/desktop/xray_child.dart';
import 'package:fl_clash/core/portal_document.dart';
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final binary = Platform.environment['PORTAL_XRAY_BIN'];

  test('IP-only SOCKS traffic follows the sniffed panel domain rule', () async {
    final home = scratchTempDir('portal-xray-routing-').absolute;
    await useAppPaths(home);
    await File(binary!).copy('${home.path}/xray');
    await Process.run('chmod', ['+x', '${home.path}/xray']);
    final direct = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final hosts = <String>[];
    var proxyConnections = 0;
    direct.listen((request) async {
      hosts.add(request.headers.host!);
      request.response.write('direct');
      await request.response.close();
    });
    // Record attempts at the selected SOCKS outbound, without going online.
    proxy.listen((socket) {
      proxyConnections++;
      socket.destroy();
    });
    try {
      final servers = parseXraySubscription(jsonEncode({
        'remarks': 'Estonia',
        'inbounds': [
          {'protocol': 'socks', 'tag': 'panel-in'},
        ],
        'outbounds': [
          {
            'protocol': 'socks',
            'tag': 'proxy',
            'settings': {
              'servers': [
                {'address': '127.0.0.1', 'port': proxy.port},
              ],
            },
          },
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
        'routing': {
          'domainStrategy': 'AsIs',
          'rules': [
            {
              'inboundTag': ['panel-in'],
              'domain': ['domain:ru', 'domain:vk.com'],
              'outboundTag': 'direct',
            },
            {'network': 'tcp,udp', 'outboundTag': 'proxy'},
          ],
        },
      }));
      final document = portalChildDocument(servers, selected: 'Estonia');
      expect(await DesktopXrayChild.start(document), isTrue);
      // SOCKS only reports the loopback IP; only HTTP sniffing sees this Host.
      Future<ProcessResult> request(String host) => Process.run('curl', [
        '--noproxy', '', '--socks5', '127.0.0.1:${DesktopXrayChild.port}',
        '--max-time', '4', '-sS', '-H', 'Host: $host',
        'http://127.0.0.1:${direct.port}/',
      ]);
      for (final host in ['gosuslugi.ru', 'vk.com']) {
        final result = await request(host);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        expect(result.stdout, 'direct');
      }
      expect(proxyConnections, 0);
      expect((await request('other.example')).exitCode, isNot(0));
      expect(proxyConnections, greaterThan(0));
      expect(hosts, ['gosuslugi.ru', 'vk.com']);
    } finally {
      await DesktopXrayChild.stop();
      await direct.close(force: true);
      await proxy.close();
      await trashDir(home);
    }
  }, skip: binary == null ? 'Set PORTAL_XRAY_BIN to exercise the real child.' : false);

  test('desktop proxy follows a real child becoming ready and stopping', () async {
    final home = scratchTempDir('portal-xray-live-').absolute;
    await useAppPaths(home);
    await File(binary!).copy('${home.path}/xray');
    await Process.run('chmod', ['+x', '${home.path}/xray']);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(TestProfiles.new),
    ]);
    globalState.container = container;
    final subscription = container.listen(proxyStateProvider, (_, _) {});
    try {
      container.read(patchClashConfigProvider.notifier).update(
        (s) => s.copyWith(mode: Mode.global),
      );
      container.read(runTimeProvider.notifier).value = 1;
      expect(subscription.read().isStart, isFalse);
      expect(await DesktopXrayChild.start(jsonEncode({
        'outbounds': [{'protocol': 'freedom', 'tag': 'direct'}],
      })), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(subscription.read().isStart, isTrue,
          reason: 'A ready child must enable the proxy without another user action.');
      expect(subscription.read().port, DesktopXrayChild.port);
      await DesktopXrayChild.stop();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(subscription.read().isStart, isFalse);
    } finally {
      await DesktopXrayChild.stop();
      subscription.close();
      container.dispose();
      await trashDir(home);
    }
  }, skip: binary == null ? 'Set PORTAL_XRAY_BIN to exercise the real child.' : false);
  test('real child traffic reaches the tray as bytes per second', () async {
    final home = scratchTempDir('portal-xray-traffic-').absolute;
    await useAppPaths(home);
    await File(binary!).copy('${home.path}/xray');
    await Process.run('chmod', ['+x', '${home.path}/xray']);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(TestProfiles.new),
    ]);
    globalState.container = container;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(List<int>.filled(65536, 65));
      await request.response.close();
    });

    try {
      container.read(patchClashConfigProvider.notifier).update((s) => s.copyWith(mode: Mode.global));
      expect(await DesktopXrayChild.start(jsonEncode({
        'outbounds': [{'protocol': 'freedom', 'tag': 'direct'}],
      })), isTrue);
      final action = container.read(commonActionProvider.notifier);
      await action.updateTraffic();
      final watch = Stopwatch()..start();
      final previous = DesktopXrayChild.totalTraffic();
      final response = await Process.run('curl', [
        '--noproxy', '', '--proxy', 'http://127.0.0.1:${DesktopXrayChild.port}',
        '--max-time', '5', '-sS', '-o', '/dev/null', '-w', '%{http_code}',
        'http://127.0.0.1:${server.port}/payload',
      ]);
      expect(response.exitCode, 0);
      expect(response.stdout, '200');
      await Future<void>.delayed(const Duration(seconds: 2));
      await action.updateTraffic();
      final traffic = container.read(trayTitleStateProvider).traffic;
      final bytes = DesktopXrayChild.totalTraffic().down - previous.down;
      final expectedRate = bytes / (watch.elapsedMicroseconds / 1000000);
      expect(bytes, greaterThanOrEqualTo(65536));
      expect(traffic.down, closeTo(expectedRate, expectedRate * 0.15),
          reason: 'Tray speed is bytes per second, not bytes per polling interval.');
      expect(container.read(totalTrafficProvider).down, greaterThanOrEqualTo(65536));
    } finally {
      await server.close(force: true);
      await DesktopXrayChild.stop();
      container.dispose();
      await trashDir(home);
    }
  }, skip: binary == null ? 'Set PORTAL_XRAY_BIN to exercise the real child.' : false);

}
