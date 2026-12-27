import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'app_localizations.dart';
import 'app_ports.dart';
import 'constant.dart';
import 'desktop_channel.dart';
import 'print.dart';
import 'subscription_reminders.dart';
import 'system.dart';

const _channelId = 'subscription';
const _windowsGuid = 'd1075ef0-c7d2-42bc-8f5c-c79bdf4d2c24';
const _windowsPreGuid = '6f1c3a52-8e47-4d0b-9b6e-2a5d7c9e41f8';

/// Notifications in the system tray or shade, with a link opened on tap.
class SystemNotifications implements NotificationPort, ExpiryReminderPort {
  SystemNotifications({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<void> Function(String url) openUrl = (url) =>
      launchUrl(Uri.parse(url));
  bool? _ready;
  int _nextId = 0;

  Future<bool> _prepare() async {
    if (_ready case final ready?) {
      return ready;
    }
    try {
      final initialized = await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('ic_service'),
          macOS: const DarwinInitializationSettings(
            requestBadgePermission: false,
          ),
          linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: WindowsInitializationSettings(
            appName: appSystemName,
            appUserModelId: isPreDesktopApp ? '$packageName.pre' : packageName,
            guid: isPreDesktopApp ? _windowsPreGuid : _windowsGuid,
          ),
        ),
        onDidReceiveNotificationResponse: _onTap,
      );
      _ready = initialized ?? false;
      if (_ready == true && system.isAndroid) {
        final granted = await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
        _ready = granted ?? true;
      }
    } catch (error) {
      commonPrint.log(
        'system notifications unavailable: $error',
        logLevel: LogLevel.warning,
      );
      _ready = false;
    }
    return _ready!;
  }

  void _onTap(NotificationResponse response) {
    final payload = response.payload;
    final url =
        payload?.startsWith(SubscriptionReminderScheduler.prefix) == true
        ? SubscriptionReminderScheduler.renewalUrl(payload)
        : payload;
    if (url != null && url.isNotEmpty) {
      unawaited(openUrl(url));
    }
  }

  @override
  Future<bool> show({
    required String title,
    required String body,
    required String channelName,
    String? url,
  }) async {
    if (!await _prepare()) {
      return false;
    }
    try {
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: body,
        payload: url,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            channelName,
            // Ids count from 0, and the VPN service holds 1 untagged; Android
            // tells notifications apart by tag and id, not by channel.
            tag: _channelId,
            importance: Importance.high,
            priority: Priority.high,
          ),
          macOS: const DarwinNotificationDetails(),
          linux: const LinuxNotificationDetails(),
          windows: const WindowsNotificationDetails(),
        ),
      );
      return true;
    } catch (error) {
      commonPrint.log(
        'system notification failed: $error',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  @override
  Future<List<ExpiryReminderPending>> getPending() async {
    if (!await _prepare()) {
      throw StateError('Notification permission not granted');
    }
    final requests = await _plugin.pendingNotificationRequests();
    return [
      for (final request in requests)
        ExpiryReminderPending(request.id, request.payload),
    ];
  }

  @override
  Future<void> schedule(ExpiryReminderRequest request) async {
    if (!await _prepare()) {
      throw StateError('Notification permission not granted');
    }
    await _plugin.zonedSchedule(
      id: request.id,
      title: request.title,
      body: request.body,
      payload: request.payload,
      // UTC represents an absolute instant, even if the device changes zone or
      // crosses daylight saving before this alarm fires.
      scheduledDate: tz.TZDateTime.from(request.at, tz.UTC),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          request.vibrate
              ? 'subscription-expiry-vibrate'
              : 'subscription-expiry-quiet',
          currentAppLocalizations.subscriptionExpiresSoon,
          icon: 'ic_service',
          tag: 'subscription-expiry',
          importance: Importance.high,
          priority: Priority.high,
          enableVibration: request.vibrate,
        ),
      ),
    );
  }

  @override
  Future<void> cancel(int id) =>
      _plugin.cancel(id: id, tag: 'subscription-expiry');
}

final systemNotifications = SystemNotifications();
