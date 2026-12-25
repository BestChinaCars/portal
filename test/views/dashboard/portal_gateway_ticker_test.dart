import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window/window.dart';

/// An idle, dark portal is a still picture: its endless clock must not run
/// at the display rate behind a black disc. It runs while the portal is lit
/// and during the short open/close transitions only.
void main() {
  testWidgets('a dark idle portal holds no active ticker', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: PortalGatewayCore(isStart: false, suspended: false, runTime: null),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.hasScheduledFrame, isFalse);

    // A widget that is animating keeps scheduling frames.
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: PortalGatewayCore(isStart: true, suspended: false, runTime: 0),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('connected portal animates on screen but not when hidden', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    try {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: PortalGatewayCore(
            isStart: true,
            suspended: false,
            runTime: 0,
            connections: 0,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a hidden window stops gateway frames until it is shown', (
    tester,
  ) async {
    const channel = MethodChannel('window');
    const codec = StandardMethodCodec();
    final window = desktopWindow;
    final initialListeners = window.listeners.length;
    Future<void> emit(String event) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(MethodCall('onEvent', {'name': event})),
              (_) {},
            );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    try {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: PortalGatewayCore(
            isStart: true,
            suspended: false,
            runTime: 0,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await emit('hide');
      expect(tester.binding.transientCallbackCount, 0);
      await emit('show');
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      expect(window.listeners.length, initialListeners);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });

  testWidgets('a gateway mounted into a hidden window has no frame clock', (
    tester,
  ) async {
    const channel = MethodChannel('window');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isVisible') return false;
      return null;
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    try {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: PortalGatewayCore(
            isStart: true,
            suspended: false,
            runTime: 0,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      messenger.setMockMethodCallHandler(channel, null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });
}
